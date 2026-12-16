#!/usr/bin/env bash
# sig's self-hosted runner (ADRs 0007 and 0008), run on a fleet machine that has a gh CLI logged
# in with admin on the repository. Every job gets a fresh container under the neutral host name
# `sig-ci`: the public job log names no machine, and nothing a job installs reaches the next.
# The container runs on the Docker host DOCKER_HOST names (the local daemon when unset), x86_64
# or arm64: the image tag and the runner's labels follow that host's `docker info`, never the
# machine this script runs on, so one gh login can drive a Docker host that has none.
#
#   scripts/runner.sh build [instance]      build the image on the instance's Docker host
#   scripts/runner.sh serve [instance]      loop: mint a one-job JIT config, run a container
#   scripts/runner.sh install [instance]    a systemd user unit that keeps `serve` running
#   scripts/runner.sh status [instance]     the unit, the containers and the runners GitHub lists
#   scripts/runner.sh uninstall [instance]  stop and remove the unit
#   scripts/runner.sh cache <kind>          in a job: use the host's cargo cache, if it has one
#   scripts/runner.sh --self-test
#
# An instance (`default` when none is named) is one runner loop with its own unit
# (sig-ci-runner.service for `default`, sig-ci-runner-<instance>.service otherwise) and its own
# container and runner names (sig-ci-<instance>-<time>). It reads the optional env file
# ~/.config/sig-ci-runner/<instance>.env, which wins over the environment: the env file names the
# Docker host (DOCKER_HOST, and DOCKER_API_VERSION for an older daemon) and may set
# SIG_RUNNER_CPUS, SIG_RUNNER_MEMORY, SIG_RUNNER_CACHE_GB and SIG_RUNNER_PARALLEL. No file of
# this repository names a host.
#
# The cargo cache lives on the Docker host (I022): every container of a slot mounts the slot's
# named volume `<label>-<instance>-cache` (`...-cache-<n>` for slot n > 1) at /var/cache/sig-ci and
# gets SIG_RUNNER_CACHE pointing at it. A Rust job's `scripts/runner.sh cache <kind>` step links
# ~/.cargo/registry, ~/.cargo/git and the workspace's `target` (one directory per job kind and
# toolchain) into it, so the job restores nothing from GitHub; where SIG_RUNNER_CACHE is unset (a
# hosted runner) the step does nothing and actions/cache restores as before. A slot runs one
# container at a time, so no two cargo processes ever share a volume. SIG_RUNNER_CACHE_GB (default
# 20) caps it: a job that finds it larger clears its build output first; 0 mounts no volume.
# SIG_RUNNER_PARALLEL (1, the default, or 2) runs that many slots, the host's caps split between.
#
# Labels (ADR 0007): every runner carries `<label>-deploy`, which the jobs of main (a deploy, a
# scheduled production check) ask for; a pull request's jobs ask for `<label>`, which an instance
# with SIG_RUNNER_ROLE=deploy does not carry, so such an instance is a slot no pull request can
# take and a deploy never waits behind pull-request CI. `gitleaks` is a capability, not a guess
# from the architecture: a runner carries it only when the image's gitleaks runs on its Docker
# host at the pin (it dies with SIGILL on an old arm64 kernel, ADR 0008), and Privacy asks for it.
#
# The workflows use the runner only when the repository variable SIG_RUNNER names its label
# (`gh variable set SIG_RUNNER --body sig-ci`), and never for a pull request from a fork; deleting
# the variable sends every job back to GitHub-hosted runners without a commit.
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
INSTANCE=default
ARCH=
GITLEAKS=
PARALLEL=1
# Where a job's container mounts its slot's cache volume: not under ~/.cache, which Docker would
# create root-owned for the mount and Playwright then could not write.
CACHE_DIR=/var/cache/sig-ci

die() { echo "runner: $*" >&2; exit 1; }

conf_dir() { echo "${XDG_CONFIG_HOME:-$HOME/.config}/sig-ci-runner"; }

# Selects an instance: checks its name, reads its env file, then the settings it may override.
select_instance() {
  local name="${1:-default}" env
  [[ "$name" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] \
    || die "an instance is named by lowercase letters, digits and dashes, not '$name'"
  INSTANCE="$name"
  env="$(conf_dir)/$name.env"
  if [ -f "$env" ]; then
    set -a
    # shellcheck disable=SC1090
    . "$env"
    set +a
  fi
  REPO="${SIG_REPO:-korczis/sig}"
  LABEL="${SIG_RUNNER_LABEL:-sig-ci}"
  CPUS="${SIG_RUNNER_CPUS:-}"
  MEMORY="${SIG_RUNNER_MEMORY:-}"
  ROLE="${SIG_RUNNER_ROLE:-any}"
  case "$ROLE" in
    any | deploy) ;;
    *) die "SIG_RUNNER_ROLE is any (pull requests and deploys) or deploy (deploys only), not '$ROLE'" ;;
  esac
  CACHE_GB="${SIG_RUNNER_CACHE_GB:-20}"
  [[ "$CACHE_GB" =~ ^(0|[1-9][0-9]{0,3})$ ]] \
    || die "SIG_RUNNER_CACHE_GB is whole GiB of cargo cache on the host (0: none), not '$CACHE_GB'"
  PARALLEL="${SIG_RUNNER_PARALLEL:-1}"
  case "$PARALLEL" in
    1 | 2) ;;
    *) die "SIG_RUNNER_PARALLEL is 1 or 2 (a host runs at most two heavy jobs), not '$PARALLEL'" ;;
  esac
}

unit() {
  if [ "$INSTANCE" = default ]; then echo sig-ci-runner.service
  else echo "sig-ci-runner-$INSTANCE.service"; fi
}
prefix() { echo "$LABEL-$INSTANCE"; }
# A slot's cache volume on the Docker host: slot 1 keeps the instance's plain name.
volume() {
  if [ "${1:-1}" = 1 ]; then echo "$(prefix)-cache"; else echo "$(prefix)-cache-$1"; fi
}

# GitHub's label for an architecture `docker info` reports.
arch_label() {
  case "$1" in
    x86_64 | amd64) echo X64 ;;
    aarch64 | arm64) echo ARM64 ;;
    *) return 1 ;;
  esac
}

# The caps of a job's container on a host with $1 CPUs and $2 bytes of memory: 3 CPUs and 6 GiB,
# or the host's CPUs and three quarters of its memory when that is less, split between the
# PARALLEL containers of the instance (at least one CPU each).
caps() {
  local cpus=3 mib n=$(($1 / PARALLEL))
  [ "$n" -ge 1 ] || n=1
  [ "$n" -lt 3 ] && cpus="$n"
  mib=$(($2 * 3 / 4 / PARALLEL / 1048576))
  [ "$mib" -gt 6144 ] && mib=6144
  echo "$cpus ${mib}m"
}

# Asks the Docker host for its architecture, CPUs and memory once. `docker info --format` prints
# empty fields and exits 0 when it cannot reach the daemon, so an empty architecture is refused.
resolve_host() {
  local info a n m c mem
  info="$(docker info --format '{{.Architecture}}|{{.NCPU}}|{{.MemTotal}}' 2>/dev/null || true)"
  IFS='|' read -r a n m <<<"$info"
  ARCH="$(arch_label "$a")" \
    || die "the Docker host reports architecture '$a', not x86_64 or aarch64 (is it reachable?)"
  read -r c mem <<<"$(caps "${n:-0}" "${m:-0}")"
  CPUS="${CPUS:-$c}"
  MEMORY="${MEMORY:-$mem}"
}

rust_version() { awk '$1 == "rust" {print $2}' "$here/.tool-versions"; }
runner_version() { sed -n 's/^ARG RUNNER_VERSION=//p' "$here/ci/runner/Dockerfile"; }
playwright_version() {
  sed -n 's/.*"@playwright\/test": *"\([0-9.]*\)".*/\1/p' "$here/e2e/package.json" | head -n 1
}
node_version() { cat "$here/.node-version" 2>/dev/null; }
# The privacy job's gitleaks pin (ci.yml's env), the one source the image is built from.
gitleaks_pin() { sed -n "s/^ *$1: *//p" "$here/.github/workflows/ci.yml" | head -1; }
# The yarn every workflow installs; more than one version is refused.
yarn_version() {
  local v; v="$(grep -ho 'yarn@[0-9][0-9.]*' "$here"/.github/workflows/*.yml | sort -u)"
  [ "$(wc -l <<<"$v")" -eq 1 ] && echo "${v#yarn@}"
}
# The tag names every pin the image carries, so a changed pin builds a new image (serve).
image() {
  local arch; arch="$(tr '[:upper:]' '[:lower:]' <<<"$ARCH")"
  echo "sig-ci-runner:$(rust_version)-$(runner_version)-pw$(playwright_version)-n$(node_version)-gl$(gitleaks_pin GITLEAKS_VERSION)-$arch"
}

# The labels a job asks for: GitHub adds none to a JIT runner, so they are all named here.
jit_args() {
  printf '%s\n' -f "name=$1" -F runner_group_id=1 -f work_folder=_work \
    -f 'labels[]=self-hosted' -f 'labels[]=Linux' -f "labels[]=$ARCH" -f "labels[]=$LABEL-deploy"
  [ "$ROLE" = deploy ] || printf '%s\n' -f "labels[]=$LABEL"
  [ -z "$GITLEAKS" ] || printf '%s\n' -f 'labels[]=gitleaks'
}

# Whether the image's gitleaks runs on this Docker host at the pin: the capability label is
# measured once per `serve`, on the host the jobs run on.
probe_gitleaks() {
  local got
  got="$(docker run --rm --entrypoint gitleaks "$(image)" version 2>/dev/null)" || got=
  if [ "$got" = "$(gitleaks_pin GITLEAKS_VERSION)" ]; then GITLEAKS=1; else GITLEAKS=; fi
  if [ -n "$GITLEAKS" ]; then echo "runner: gitleaks runs here: label gitleaks" >&2
  else echo "runner: gitleaks does not run on this Docker host: no gitleaks label" >&2; fi
}

build() {
  local rust; rust="$(rust_version)"
  [ -n "$rust" ] || die ".tool-versions pins no rust"
  local pw; pw="$(playwright_version)"
  [ -n "$pw" ] || die "e2e/package.json pins no @playwright/test"
  local node; node="$(node_version)"
  [ -n "$node" ] || die ".node-version pins no Node"
  local yarn; yarn="$(yarn_version)" || die "the workflows install no single yarn@<version>"
  local gl key; gl=(--build-arg "GITLEAKS_VERSION=$(gitleaks_pin GITLEAKS_VERSION)")
  for key in GITLEAKS_VERSION GITLEAKS_SHA256_X64 GITLEAKS_SHA256_ARM64; do
    [ -n "$(gitleaks_pin "$key")" ] || die "ci.yml pins no $key"
    gl+=(--build-arg "$key=$(gitleaks_pin "$key")")
  done
  [ -n "$ARCH" ] || resolve_host
  docker build --pull -t "$(image)" --build-arg "RUST_VERSION=$rust" \
    --build-arg "PLAYWRIGHT_VERSION=$pw" --build-arg "NODE_VERSION=$node" \
    --build-arg "YARN_VERSION=$yarn" "${gl[@]}" "$here/ci/runner"
}

# What a slot's container mounts for the host's cargo cache, and the env that tells a job so;
# nothing when SIG_RUNNER_CACHE_GB is 0.
cache_args() {
  [ "$CACHE_GB" = 0 ] && return 0
  printf '%s\n' -v "$(volume "$1"):$CACHE_DIR" -e "SIG_RUNNER_CACHE=$CACHE_DIR" \
    -e "SIG_RUNNER_CACHE_GB=$CACHE_GB"
}

# Docker creates a new volume owned by root; the job runs as the image's runner user.
prepare_cache() {
  [ "$CACHE_GB" = 0 ] && return 0
  docker run --rm --user root --entrypoint chown -v "$(volume "$1"):$CACHE_DIR" "$(image)" \
    runner:runner "$CACHE_DIR"
}

# One job of slot $1: register a one-time runner, run it in a fresh container, then remove its
# registration (a no-op when the runner already removed itself after its job).
one() {
  local slot="${1:-1}" name out id env
  name="$(prefix)-$(date -u +%Y%m%d%H%M%S)"
  [ "$slot" = 1 ] || name="$name-$slot"
  mapfile -t args < <(jit_args "$name")
  mapfile -t mounts < <(cache_args "$slot")
  out="$(gh api -X POST "repos/$REPO/actions/runners/generate-jitconfig" "${args[@]}")" \
    || { echo "runner: could not mint a JIT config" >&2; return 1; }
  id="$(jq -r .runner.id <<<"$out")"
  env="$(mktemp)"; chmod 600 "$env"
  # The JIT config goes in through a 0600 env file, never a command line `ps` shows; the docker
  # CLI reads the file here, also for a remote Docker host.
  printf 'ACTIONS_RUNNER_INPUT_JITCONFIG=%s\n' "$(jq -r .encoded_jit_config <<<"$out")" >"$env"
  docker run --rm --name "$name" --hostname "$LABEL" --cpus "$CPUS" --memory "$MEMORY" \
    "${mounts[@]}" --env-file "$env" "$(image)" ./run.sh || true
  rm -f "$env"
  gh api -X DELETE "repos/$REPO/actions/runners/$id" >/dev/null 2>&1 || true
}

slot() {
  local delay=5
  prepare_cache "$1"
  while :; do
    if one "$1"; then delay=5; else delay=$((delay < 300 ? delay * 2 : 300)); fi
    sleep "$delay"
  done
}

# One slot runs in the foreground; with SIG_RUNNER_PARALLEL=2 each slot is a child, and a TERM or
# INT stops both by pid while a running job's container finishes (systemd stops the whole unit).
serve() {
  resolve_host
  docker image inspect "$(image)" >/dev/null 2>&1 || build
  probe_gitleaks
  [ "$PARALLEL" = 1 ] && { slot 1; return; }
  local n pids=()
  for n in $(seq 1 "$PARALLEL"); do slot "$n" & pids+=($!); done
  trap 'kill "${pids[@]}" 2>/dev/null; exit 143' TERM INT
  wait
}

# In a job's container: when the runner mounted the host's cache (SIG_RUNNER_CACHE), link the cargo
# registry and git checkouts and the workspace's `target` into it and answer host=true in
# GITHUB_OUTPUT, so the workflow skips actions/cache; elsewhere answer host=false and touch nothing.
# `target` is one directory per job kind (rust, wasm, coverage, site: the actions/cache keys'
# split) and toolchain; an older toolchain's directory of the kind is removed, and a cache over
# SIG_RUNNER_CACHE_GB loses its build output (the registry stays) before the job builds.
cache() {
  local kind="${1:-}" root="${SIG_RUNNER_CACHE:-}" out="${GITHUB_OUTPUT:-/dev/stdout}"
  local rust used max cargo d
  [[ "$kind" =~ ^[a-z][a-z0-9]{0,15}$ ]] \
    || die "a cache kind is lowercase letters and digits, not '$kind'"
  if [ -z "$root" ]; then
    echo "runner: no cache on this runner's host: actions/cache restores from GitHub" >&2
    echo "host=false" >>"$out"; return 0
  fi
  [ -d "$root" ] && [ -w "$root" ] || die "SIG_RUNNER_CACHE=$root is not a writable directory"
  rust="$(rust_version)"; [ -n "$rust" ] || die ".tool-versions pins no rust"
  max="${SIG_RUNNER_CACHE_GB:-20}"
  [[ "$max" =~ ^[1-9][0-9]{0,3}$ ]] || die "SIG_RUNNER_CACHE_GB is whole GiB, not '$max'"
  used="$(du -sm "$root" | cut -f1)"
  if [ "$used" -gt $((max * 1024)) ]; then
    echo "runner: the host cache holds $used MiB, over $max GiB: its build output is cleared" >&2
    rm -rf "$root/target"
  fi
  for d in "$root/target/$kind-"[0-9]*; do
    [ "$d" = "$root/target/$kind-$rust" ] || rm -rf "$d"
  done
  mkdir -p "$root/cargo/registry" "$root/cargo/git" "$root/target/$kind-$rust"
  cargo="${CARGO_HOME:-$HOME/.cargo}"; mkdir -p "$cargo"
  for d in registry git; do
    [ -L "$cargo/$d" ] || rm -rf "${cargo:?}/$d"
    ln -sfn "$root/cargo/$d" "$cargo/$d"
  done
  [ -L "$here/target" ] || rm -rf "${here:?}/target"
  ln -sfn "$root/target/$kind-$rust" "$here/target"
  echo "runner: cargo cache on this runner's host: $kind-$rust, $used MiB in all" >&2
  echo "host=true" >>"$out"
}

install() {
  command -v systemctl >/dev/null || die "systemd is needed"
  [ "$(loginctl show-user "$USER" -p Linger --value 2>/dev/null)" = yes ] \
    || die "enable linger first: sudo loginctl enable-linger $USER"
  resolve_host
  build
  mkdir -p "$HOME/.config/systemd/user"
  # The unit names the instance only; `serve` reads the instance's env file, so the Docker host
  # stays in that file.
  cat >"$HOME/.config/systemd/user/$(unit)" <<EOF
[Unit]
Description=sig self-hosted runner $INSTANCE, one container per job (ADRs 0007 and 0008)
After=network-online.target docker.service

[Service]
Environment=SIG_REPO=$REPO SIG_RUNNER_LABEL=$LABEL SIG_RUNNER_CPUS=$CPUS SIG_RUNNER_MEMORY=$MEMORY
Environment=SIG_RUNNER_ROLE=$ROLE SIG_RUNNER_CACHE_GB=$CACHE_GB SIG_RUNNER_PARALLEL=$PARALLEL
ExecStart=$here/scripts/runner.sh serve $INSTANCE
Restart=always
RestartSec=10

[Install]
WantedBy=default.target
EOF
  systemctl --user daemon-reload
  systemctl --user enable --now "$(unit)"
  systemctl --user --no-pager status "$(unit)" | head -5
}

status() {
  systemctl --user --no-pager status "$(unit)" 2>/dev/null | head -5 || true
  docker ps --filter "name=^$(prefix)-" --format '{{.Names}}\t{{.Status}}'
  docker volume ls --filter "name=^$(prefix)-cache" --format '{{.Name}}'
  gh api "repos/$REPO/actions/runners" -q '.runners[]|[.name,.status,.busy]|@tsv'
}

uninstall() {
  systemctl --user disable --now "$(unit)" 2>/dev/null || true
  rm -f "$HOME/.config/systemd/user/$(unit)"
  systemctl --user daemon-reload
}

# Each `runs-on` that names SIG_RUNNER sends main to `<label>-deploy` and a pull request to
# `<label>`; a job that asks for an architecture or omits the deploy label is listed.
routing() {
  awk '
    /runs-on:/ { if (blk != "") check(); blk = ""; n = 5; at = FILENAME ":" FNR }
    n > 0 { blk = blk $0 "\n"; n--; if (n == 0) check() }
    function check() {
      if (blk ~ /SIG_RUNNER/ && (blk !~ /refs\/heads\/main/ || blk !~ /-deploy/ || blk ~ /X64|ARM64/)) {
        print "routing: " at; bad++
      }
      blk = ""
    }
    END { if (blk != "") check(); exit bad > 0 }
  ' "$1"/*.yml
}

# Each workflow restores its cargo cache from GitHub only where the host-cache step answers
# host=false: every actions/cache sits right below the `if:` on its answer, and as many
# `scripts/runner.sh cache <kind>` steps as caches give one.
cache_steps() {
  awk '
    FNR == 1 { if (prev_file != "") done(); prev_file = FILENAME; caches = 0; steps = 0; last = "" }
    /uses: actions\/cache@/ {
      caches++
      if (last !~ /if: steps\.hostcache\.outputs\.host != .true./) { print "cache: " FILENAME ":" FNR; bad++ }
    }
    /run: bash scripts\/runner\.sh cache [a-z][a-z0-9]*$/ { steps++ }
    { last = $0 }
    function done() { if (caches != steps) { print "cache: " prev_file " has " caches " caches, " steps " steps"; bad++ } }
    END { if (prev_file != "") done(); exit bad > 0 }
  ' "$1"/*.yml
}

self_test() {
  unset SIG_RUNNER_CACHE SIG_RUNNER_CACHE_GB SIG_RUNNER_PARALLEL
  local fail=0 t
  t="$(mktemp -d)"; trap 'rm -rf "$t"' RETURN
  ok() { echo "ok    $*"; }
  bad() { echo "FAIL  $*"; fail=1; }
  mkdir -p "$t/ci/runner" "$t/e2e" "$t/conf/sig-ci-runner"
  printf 'rust 1.2.3\nnodejs 9\n' >"$t/.tool-versions"
  printf 'ARG RUNNER_VERSION=4.5.6\nFROM x\n' >"$t/ci/runner/Dockerfile"
  printf '{\n  "devDependencies": {\n    "@playwright/test": "7.8.9"\n  }\n}\n' \
    >"$t/e2e/package.json"
  mkdir -p "$t/.github/workflows"; printf '24.1.0\n' >"$t/.node-version"
  printf '    env:\n      GITLEAKS_VERSION: 8.1.2\n      GITLEAKS_SHA256_X64: aa\n      GITLEAKS_SHA256_ARM64: bb\n        run: npm install --global yarn@1.2.3\n' \
    >"$t/.github/workflows/ci.yml"
  local saved="$here"; here="$t"

  # Each architecture as the Docker host reports it (a stub stands in for `docker info`).
  local row stub want_arch want_tag want_caps got
  for row in 'x86_64|8|16719253504 X64 x64 3/6144m' 'aarch64|4|8240128000 ARM64 arm64 3/5893m' \
    'aarch64|2|4000000000 ARM64 arm64 2/2861m'; do
    read -r stub want_arch want_tag want_caps <<<"$row"
    got="$(
      docker() { echo "$stub"; }
      select_instance default; resolve_host
      echo "$ARCH $(image) $CPUS/$MEMORY $(jit_args n1 | tr '\n' ' ')"
    )" || true
    case "$got" in
      "$want_arch sig-ci-runner:1.2.3-4.5.6-pw7.8.9-n24.1.0-gl8.1.2-$want_tag $want_caps "*) ;;
      *) bad "docker info '$stub' gives '${got%% -f*}'"; continue ;;
    esac
    local w
    for w in 'name=n1' 'labels[]=self-hosted' 'labels[]=Linux' "labels[]=$want_arch" \
      'labels[]=sig-ci' 'runner_group_id=1'; do
      case "$got" in *"$w"*) ;; *) bad "the $want_arch JIT request lacks $w" ;; esac
    done
    ok "a $want_arch Docker host: labels, image tag ($want_tag) and caps ($want_caps)"
  done
  # An architecture GitHub has no label for, and a Docker host that cannot be reached.
  for stub in 'riscv64|4|8000000000' '|0|0'; do
    if (docker() { echo "$stub"; }; select_instance default; resolve_host) 2>/dev/null; then
      bad "docker info '$stub' was taken"
    else ok "docker info '$stub' is refused"; fi
  done
  # SIG_RUNNER_CPUS and SIG_RUNNER_MEMORY win over the derived caps.
  got="$(docker() { echo 'x86_64|8|16719253504'; }; SIG_RUNNER_CPUS=1 SIG_RUNNER_MEMORY=2g
    select_instance default; resolve_host; echo "$CPUS/$MEMORY")" || true
  [ "$got" = 1/2g ] && ok "set caps win over derived ones" || bad "set caps gave $got"

  # Instances: names, units, env files.
  printf 'DOCKER_HOST=ssh://builder@docker-host.invalid\nSIG_RUNNER_CPUS=2\n' \
    >"$t/conf/sig-ci-runner/arm64.env"
  got="$(XDG_CONFIG_HOME="$t/conf" DOCKER_HOST='' SIG_RUNNER_CPUS=3
    select_instance arm64; echo "$(unit) $(prefix) $DOCKER_HOST $CPUS")" || true
  [ "$got" = 'sig-ci-runner-arm64.service sig-ci-arm64 ssh://builder@docker-host.invalid 2' ] \
    && ok "an instance reads its env file, which wins, and has its own unit and names" \
    || bad "instance arm64 gave '$got'"
  got="$(XDG_CONFIG_HOME="$t/conf" DOCKER_HOST=''
    select_instance; echo "$(unit) $(prefix) $DOCKER_HOST")" || true
  [ "$got" = 'sig-ci-runner.service sig-ci-default ' ] \
    && ok "the default instance keeps sig-ci-runner.service and reads no other instance's file" \
    || bad "the default instance gave '$got'"
  local name
  for name in '../x' 'A' '-x' 'a b'; do
    (select_instance "$name") 2>/dev/null && bad "instance name '$name' was taken" || true
  done
  ok "an instance name outside [a-z0-9-] is refused"

  # build hands docker every pin: a stub records the arguments it was given.
  got="$(docker() { [ "$1" = info ] && echo 'x86_64|8|16719253504' || echo "$*"; }
    select_instance default; build)" || true
  for w in RUST_VERSION=1.2.3 PLAYWRIGHT_VERSION=7.8.9 NODE_VERSION=24.1.0 YARN_VERSION=1.2.3 \
    GITLEAKS_VERSION=8.1.2 GITLEAKS_SHA256_X64=aa GITLEAKS_SHA256_ARM64=bb; do
    case "$got" in *"--build-arg $w"*) ;; *) bad "build does not pass $w" ;; esac
  done
  ok "build passes the rust, Playwright, Node, yarn and gitleaks pins"
  # A second yarn version, and a missing gitleaks checksum, are refused before a build.
  printf '        run: npm install --global yarn@9.9.9\n' >"$t/.github/workflows/pages.yml"
  (docker() { echo 'x86_64|8|16719253504'; }; select_instance default; build) >/dev/null 2>&1 \
    && bad "build ran with two yarn versions" || ok "build refuses two yarn versions"
  rm "$t/.github/workflows/pages.yml"
  sed -i.bak '/GITLEAKS_SHA256_ARM64/d' "$t/.github/workflows/ci.yml"
  (docker() { echo 'x86_64|8|16719253504'; }; select_instance default; build) >/dev/null 2>&1 \
    && bad "build ran without an arm64 gitleaks checksum" \
    || ok "build refuses a missing gitleaks checksum"
  : >"$t/.node-version"
  (docker() { echo 'x86_64|8|16719253504'; }; select_instance default; build) 2>/dev/null \
    && bad "build ran without a Node pin" || ok "build refuses a .node-version without Node"
  : >"$t/.tool-versions"
  (docker() { echo 'x86_64|8|16719253504'; }; select_instance default; build) 2>/dev/null \
    && bad "build ran without a rust pin" \
    || ok "build refuses a .tool-versions without rust"
  # The deploy label on every runner, `<label>` only off the deploy role, and gitleaks only where
  # the image's gitleaks answers the pin (a SIGILL exits 132; another version is no match).
  local l; l="$(select_instance default; ARCH=X64; jit_args n | tr '\n' ' ')"
  case "$l" in *" labels[]=sig-ci-deploy "*" labels[]=sig-ci "*) ok "a runner takes deploys and pull requests" ;;
    *) bad "a default runner lacks sig-ci-deploy or sig-ci: $l" ;; esac
  case "$l" in *gitleaks*) bad "a runner not probed carries gitleaks" ;; *) ;; esac
  l="$(SIG_RUNNER_ROLE=deploy; select_instance default; ARCH=X64; jit_args n | tr '\n' ' ')"
  case "$l" in *" labels[]=sig-ci "*) bad "a deploy-role runner takes pull requests: $l" ;;
    *" labels[]=sig-ci-deploy "*) ok "a SIG_RUNNER_ROLE=deploy runner takes deploys only" ;;
    *) bad "a deploy-role runner lacks sig-ci-deploy: $l" ;; esac
  (SIG_RUNNER_ROLE=both; select_instance default) 2>/dev/null \
    && bad "SIG_RUNNER_ROLE=both was accepted" || ok "an unknown SIG_RUNNER_ROLE is refused"
  local probe want
  for probe in 'echo 8.1.2|1' 'return 132|' 'echo 8.0.0|'; do
    want="${probe#*|}"
    got="$(docker() { eval "${probe%|*}"; }; select_instance default; ARCH=ARM64
      probe_gitleaks 2>/dev/null; jit_args n | tr '\n' ' ')"
    case "$got" in *'labels[]=gitleaks'*) [ -n "$want" ] || bad "gitleaks label after '${probe%|*}'" ;;
      *) [ -z "$want" ] || bad "no gitleaks label after '${probe%|*}'" ;; esac
  done
  ok "the gitleaks label follows what the image's gitleaks answers on the Docker host"
  # The host's cargo cache (I022). Its knobs are refused when malformed.
  local v
  for v in x -1 01 12345; do
    (SIG_RUNNER_CACHE_GB="$v"; select_instance default) 2>/dev/null \
      && bad "SIG_RUNNER_CACHE_GB=$v was accepted" || true
  done
  for v in 0 3 x; do
    (SIG_RUNNER_PARALLEL="$v"; select_instance default) 2>/dev/null \
      && bad "SIG_RUNNER_PARALLEL=$v was accepted" || true
  done
  ok "a malformed SIG_RUNNER_CACHE_GB or a SIG_RUNNER_PARALLEL other than 1 or 2 is refused"
  # Two slots split the host's caps.
  got="$(docker() { echo 'x86_64|8|16719253504'; }; SIG_RUNNER_PARALLEL=2
    select_instance default; resolve_host; echo "$CPUS/$MEMORY")" || true
  [ "$got" = 3/5979m ] && ok "two slots split the host's memory ($got each)" \
    || bad "two slots on an 8-CPU, 16 GB host gave $got"
  got="$(docker() { echo 'aarch64|2|4000000000'; }; SIG_RUNNER_PARALLEL=2
    select_instance default; resolve_host; echo "$CPUS/$MEMORY")" || true
  [ "$got" = 1/1430m ] && ok "two slots on a 2-CPU host get a CPU each" \
    || bad "two slots on a 2-CPU, 4 GB host gave $got"
  # A job's container mounts its slot's volume and is told where; SIG_RUNNER_CACHE_GB=0 mounts none.
  local gh_stub='case "$*" in *POST*) echo "{\"runner\":{\"id\":7},\"encoded_jit_config\":\"e30=\"}" ;; esac'
  local mount='-v sig-ci-default-cache:/var/cache/sig-ci -e SIG_RUNNER_CACHE=/var/cache/sig-ci'
  got="$(gh() { eval "$gh_stub"; }; docker() { echo "docker $*"; }
    select_instance default; ARCH=X64 CPUS=3 MEMORY=6g; one 1)" || true
  case "$got" in *"--memory 6g $mount -e SIG_RUNNER_CACHE_GB=20 --env-file "*) ;;
    *) bad "slot 1's container does not mount its cache: $got" ;; esac
  case "$got" in *"--name sig-ci-default-"[0-9]*" --hostname"*) ;;
    *) bad "slot 1's container is not named sig-ci-default-<time>: $got" ;; esac
  got="$(gh() { eval "$gh_stub"; }; docker() { echo "docker $*"; }
    SIG_RUNNER_PARALLEL=2 SIG_RUNNER_CACHE_GB=8
    select_instance default; ARCH=X64 CPUS=3 MEMORY=6g; one 2)" || true
  case "$got" in *"-v sig-ci-default-cache-2:/var/cache/sig-ci "*"SIG_RUNNER_CACHE_GB=8 "*) ;;
    *) bad "slot 2's container does not mount its own cache: $got" ;; esac
  case "$got" in *"--name sig-ci-default-"[0-9]*"-2 --hostname"*) ;;
    *) bad "slot 2's container is not named sig-ci-default-<time>-2: $got" ;; esac
  got="$(gh() { eval "$gh_stub"; }; docker() { echo "docker $*"; }; SIG_RUNNER_CACHE_GB=0
    select_instance default; ARCH=X64 CPUS=3 MEMORY=6g; one 1; prepare_cache 1)" || true
  case "$got" in *SIG_RUNNER_CACHE*|*" -v "*|*chown*) bad "SIG_RUNNER_CACHE_GB=0 still mounts: $got" ;;
    *) ;; esac
  got="$(docker() { echo "docker $*"; }; select_instance default; ARCH=X64; prepare_cache 2)" || true
  case "$got" in
    *"--user root --entrypoint chown -v sig-ci-default-cache-2:/var/cache/sig-ci "*" runner:runner /var/cache/sig-ci") ;;
    *) bad "prepare_cache does not hand the volume to the runner user: $got" ;; esac
  ok "a job's container mounts its slot's cache volume, and SIG_RUNNER_CACHE_GB=0 mounts none"
  # In the job: off the runner nothing is linked and actions/cache runs; on it, registry, git and
  # target link into the volume, an older toolchain of the kind goes and an over-cap cache loses
  # its build output but keeps the registry.
  local hc="$t/hc" ch="$t/cargo-home"
  printf 'rust 1.2.3\n' >"$t/.tool-versions"
  mkdir -p "$hc/target/rust-1.0.0" "$hc/target/wasm-1.2.3" "$ch/registry" "$t/target"
  got="$(SIG_RUNNER_CACHE='' GITHUB_OUTPUT="$t/out" CARGO_HOME="$ch"; cache rust 2>/dev/null
    cat "$t/out"; [ -L "$t/target" ] || [ -L "$ch/registry" ] && echo linked)" || true
  [ "$got" = host=false ] && ok "off the runner the cache step answers host=false and links nothing" \
    || bad "off the runner the cache step gave '$got'"
  : >"$t/out"
  got="$(SIG_RUNNER_CACHE="$hc" SIG_RUNNER_CACHE_GB=20 GITHUB_OUTPUT="$t/out" CARGO_HOME="$ch"
    cache rust 2>/dev/null && cache rust 2>/dev/null; cat "$t/out"
    readlink "$t/target" "$ch/registry" "$ch/git"; ls "$hc/target")" || true
  [ "$got" = "$(printf '%s\n' host=true host=true "$hc/target/rust-1.2.3" "$hc/cargo/registry" \
    "$hc/cargo/git" rust-1.2.3 wasm-1.2.3)" ] \
    && ok "on the runner registry, git and target link into the host cache, twice alike" \
    || bad "on the runner the cache step gave '$got'"
  touch "$hc/cargo/registry/kept" "$hc/target/wasm-1.2.3/built"
  got="$(du() { printf '2048\t%s\n' "$2"; }; SIG_RUNNER_CACHE="$hc" SIG_RUNNER_CACHE_GB=1
    GITHUB_OUTPUT=/dev/null CARGO_HOME="$ch"; cache wasm 2>/dev/null
    { ls "$hc/cargo/registry"; ls "$hc/target/wasm-1.2.3"; ls "$hc/target"; } | tr '\n' ' ')" \
    || true
  [ "$got" = "kept wasm-1.2.3 " ] \
    && ok "a cache over SIG_RUNNER_CACHE_GB loses its build output and keeps the registry" \
    || bad "an over-cap cache gave '$got'"
  for v in Rust ../x '' rust-1; do
    (SIG_RUNNER_CACHE="$hc" GITHUB_OUTPUT=/dev/null CARGO_HOME="$ch"; cache "$v") 2>/dev/null \
      && bad "cache kind '$v' was taken" || true
  done
  (SIG_RUNNER_CACHE="$t/none" GITHUB_OUTPUT=/dev/null CARGO_HOME="$ch"; cache rust) 2>/dev/null \
    && bad "a missing SIG_RUNNER_CACHE directory was taken" || true
  ok "a malformed cache kind and a missing cache directory are refused"
  # Every actions/cache of the workflows waits for the host-cache step's answer.
  mkdir -p "$t/wfc"
  printf '      - id: hostcache\n        run: bash scripts/runner.sh cache rust\n      - uses: actions/cache@v6\n' \
    >"$t/wfc/c.yml"
  cache_steps "$t/wfc" >/dev/null 2>&1 \
    && bad "an actions/cache the host-cache answer does not skip passed" \
    || ok "the cache-step check refuses an actions/cache that runs on the runner too"
  # The routing: every job asks for `<label>-deploy` on main and `<label>` elsewhere, and Privacy
  # asks for the gitleaks capability, not an architecture. A planted job routed the old way fails.
  # shellcheck disable=SC2016 # the ${{ }} is a planted workflow expression, not a shell one
  mkdir -p "$t/wf"; printf 'jobs:\n  a:\n    runs-on: >-\n      ${{ vars.SIG_RUNNER || %s }}\n' \
    "'ubuntu-latest'" >"$t/wf/old.yml"
  routing "$t/wf" >/dev/null 2>&1 && bad "a job without the deploy label passed the routing check" \
    || ok "the routing check refuses a job main cannot send to the deploy label"
  here="$saved"
  if routing "$here/.github/workflows"; then ok "every self-hosted job routes main to the deploy label"
  else bad "a workflow job does not route main to the deploy label"; fi
  # Every workflow job that may run here routes through the one expression in the workflows.
  local wf; for wf in "$here"/.github/workflows/*.yml; do
    if grep -q 'runs-on: ubuntu-latest' "$wf"; then
      bad "$(basename "$wf") has a job pinned to ubuntu-latest"
    fi
  done
  [ $fail -eq 0 ] && ok "no workflow job bypasses the runner choice"
  if cache_steps "$here/.github/workflows"; then
    ok "every actions/cache of the workflows is skipped where the runner's host has the cache"
  else bad "a workflow restores a GitHub cache on the runner too"; fi
  # setup-node's `cache: yarn` needs yarn before Node is installed; the image has none (hosted
  # runners do), so a job asking for it fails here (Verify production, 2026-12-16).
  local yarn_cache=0; for wf in "$here"/.github/workflows/*.yml; do
    if grep -qE '^[[:space:]]*cache:[[:space:]]*yarn' "$wf"; then
      bad "$(basename "$wf") asks setup-node for a yarn cache"; yarn_cache=1
    fi
  done
  [ $yarn_cache -eq 0 ] && ok "no workflow asks setup-node for a yarn cache the image cannot serve"
  [ $fail -eq 0 ] && echo "self-test: ok" || { echo "self-test: FAILED"; return 1; }
}

usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; }

case "${1:-}" in
  build) select_instance "${2:-}"; build ;;
  serve) select_instance "${2:-}"; serve ;;
  install) select_instance "${2:-}"; install ;;
  status) select_instance "${2:-}"; status ;;
  uninstall) select_instance "${2:-}"; uninstall ;;
  cache) cache "${2:-}" ;;
  --self-test) self_test ;;
  *) usage; exit 2 ;;
esac
