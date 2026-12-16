#!/usr/bin/env bash
# sig's self-hosted runner (ADR 0007), run on a fleet machine that has Docker and a gh CLI logged
# in with admin on the repository. Every job gets a fresh container under the neutral host name
# `sig-ci`: the public job log names no machine, and nothing a job installs reaches the next.
#
#   scripts/runner.sh build      build the image (ci/runner/Dockerfile, Rust from .tool-versions)
#   scripts/runner.sh serve      loop: mint a one-job JIT config, run one container, repeat
#   scripts/runner.sh install    a systemd user unit that keeps `serve` running (needs linger)
#   scripts/runner.sh status     the unit, the container and the runners GitHub lists
#   scripts/runner.sh uninstall  stop and remove the unit
#   scripts/runner.sh --self-test
#
# The workflows use the runner only when the repository variable SIG_RUNNER names its label
# (`gh variable set SIG_RUNNER --body sig-ci`), and never for a pull request from a fork; deleting
# the variable sends every job back to GitHub-hosted runners without a commit.
set -euo pipefail

REPO="${SIG_REPO:-korczis/sig}"
LABEL="${SIG_RUNNER_LABEL:-sig-ci}"
CPUS="${SIG_RUNNER_CPUS:-3}"
MEMORY="${SIG_RUNNER_MEMORY:-6g}"
UNIT=sig-ci-runner.service
here="$(cd "$(dirname "$0")/.." && pwd)"

die() { echo "runner: $*" >&2; exit 1; }

rust_version() { awk '$1 == "rust" {print $2}' "$here/.tool-versions"; }
runner_version() { sed -n 's/^ARG RUNNER_VERSION=//p' "$here/ci/runner/Dockerfile"; }
playwright_version() {
  sed -n 's/.*"@playwright\/test": *"\([0-9.]*\)".*/\1/p' "$here/e2e/package.json" | head -n 1
}
image() { echo "sig-ci-runner:$(rust_version)-$(runner_version)-pw$(playwright_version)"; }

# The labels a job asks for: GitHub adds none to a JIT runner, so they are all named here.
jit_args() {
  printf '%s\n' -f "name=$1" -F runner_group_id=1 -f work_folder=_work \
    -f 'labels[]=self-hosted' -f 'labels[]=Linux' -f 'labels[]=X64' -f "labels[]=$LABEL"
}

build() {
  local rust; rust="$(rust_version)"
  [ -n "$rust" ] || die ".tool-versions pins no rust"
  local pw; pw="$(playwright_version)"
  [ -n "$pw" ] || die "e2e/package.json pins no @playwright/test"
  docker build --pull -t "$(image)" --build-arg "RUST_VERSION=$rust" \
    --build-arg "PLAYWRIGHT_VERSION=$pw" --build-arg "NODE_VERSION=$(cat "$here/.node-version")" \
    "$here/ci/runner"
}

# One job: register a one-time runner, run it in a fresh container, then remove its
# registration (a no-op when the runner already removed itself after its job).
one() {
  local name out id env
  name="$LABEL-$(date -u +%Y%m%d%H%M%S)"
  mapfile -t args < <(jit_args "$name")
  out="$(gh api -X POST "repos/$REPO/actions/runners/generate-jitconfig" "${args[@]}")" \
    || { echo "runner: could not mint a JIT config" >&2; return 1; }
  id="$(jq -r .runner.id <<<"$out")"
  env="$(mktemp)"; chmod 600 "$env"
  # The JIT config goes in through a 0600 env file, never a command line `ps` shows.
  printf 'ACTIONS_RUNNER_INPUT_JITCONFIG=%s\n' "$(jq -r .encoded_jit_config <<<"$out")" >"$env"
  docker run --rm --name "$name" --hostname "$LABEL" --cpus "$CPUS" --memory "$MEMORY" \
    --env-file "$env" "$(image)" ./run.sh || true
  rm -f "$env"
  gh api -X DELETE "repos/$REPO/actions/runners/$id" >/dev/null 2>&1 || true
}

serve() {
  docker image inspect "$(image)" >/dev/null 2>&1 || build
  local delay=5
  while :; do
    if one; then delay=5; else delay=$((delay < 300 ? delay * 2 : 300)); fi
    sleep "$delay"
  done
}

install() {
  command -v systemctl >/dev/null || die "systemd is needed"
  [ "$(loginctl show-user "$USER" -p Linger --value 2>/dev/null)" = yes ] \
    || die "enable linger first: sudo loginctl enable-linger $USER"
  build
  mkdir -p "$HOME/.config/systemd/user"
  cat >"$HOME/.config/systemd/user/$UNIT" <<EOF
[Unit]
Description=sig self-hosted runner, one container per job (ADR 0007)
After=network-online.target docker.service

[Service]
Environment=SIG_REPO=$REPO SIG_RUNNER_LABEL=$LABEL SIG_RUNNER_CPUS=$CPUS SIG_RUNNER_MEMORY=$MEMORY
ExecStart=$here/scripts/runner.sh serve
Restart=always
RestartSec=10

[Install]
WantedBy=default.target
EOF
  systemctl --user daemon-reload
  systemctl --user enable --now "$UNIT"
  systemctl --user --no-pager status "$UNIT" | head -5
}

status() {
  systemctl --user --no-pager status "$UNIT" 2>/dev/null | head -5 || true
  docker ps --filter "name=^$LABEL-" --format '{{.Names}}\t{{.Status}}'
  gh api "repos/$REPO/actions/runners" -q '.runners[]|[.name,.status,.busy]|@tsv'
}

uninstall() {
  systemctl --user disable --now "$UNIT" 2>/dev/null || true
  rm -f "$HOME/.config/systemd/user/$UNIT"
  systemctl --user daemon-reload
}

self_test() {
  local fail=0 t
  t="$(mktemp -d)"; trap 'rm -rf "$t"' RETURN
  mkdir -p "$t/ci/runner"
  printf 'rust 1.2.3\nnodejs 9\n' >"$t/.tool-versions"
  printf 'ARG RUNNER_VERSION=4.5.6\nFROM x\n' >"$t/ci/runner/Dockerfile"
  mkdir -p "$t/e2e"; printf '{\n  "devDependencies": {\n    "@playwright/test": "7.8.9"\n  }\n}\n' >"$t/e2e/package.json"
  local saved="$here"; here="$t"
  [ "$(image)" = "sig-ci-runner:1.2.3-4.5.6-pw7.8.9" ] && echo "ok    the image is tagged by its pins" \
    || { echo "FAIL  image tag: $(image)"; fail=1; }
  local a; a="$(jit_args n1 | tr '\n' ' ')"
  for want in 'name=n1' 'labels[]=self-hosted' "labels[]=$LABEL" 'runner_group_id=1'; do
    case "$a" in *"$want"*) ;; *) echo "FAIL  JIT request lacks $want"; fail=1;; esac
  done
  [ $fail -eq 0 ] && echo "ok    a JIT request names every label a job asks for"
  : >"$t/.tool-versions"
  (build) 2>/dev/null && { echo "FAIL  build ran without a rust pin"; fail=1; } \
    || echo "ok    build refuses a .tool-versions without rust"
  here="$saved"
  # Every workflow job that may run here routes through the one expression in the workflows.
  local wf; for wf in "$here"/.github/workflows/*.yml; do
    if grep -q 'runs-on: ubuntu-latest' "$wf"; then
      echo "FAIL  $(basename "$wf") has a job pinned to ubuntu-latest"; fail=1
    fi
  done
  [ $fail -eq 0 ] && echo "ok    no workflow job bypasses the runner choice"
  # setup-node's `cache: yarn` needs yarn before Node is installed; the image has none (hosted
  # runners do), so a job asking for it fails here (Verify production, 2026-12-16).
  local yarn_cache=0; for wf in "$here"/.github/workflows/*.yml; do
    if grep -qE '^[[:space:]]*cache:[[:space:]]*yarn' "$wf"; then
      echo "FAIL  $(basename "$wf") asks setup-node for a yarn cache"; fail=1; yarn_cache=1
    fi
  done
  [ $yarn_cache -eq 0 ] && echo "ok    no workflow asks setup-node for a yarn cache the image cannot serve"
  [ $fail -eq 0 ] && echo "self-test: ok" || { echo "self-test: FAILED"; return 1; }
}

case "${1:-}" in
  build) build ;;
  serve) serve ;;
  install) install ;;
  status) status ;;
  uninstall) uninstall ;;
  --self-test) self_test ;;
  *) sed -n '2,17p' "$0"; exit 2 ;;
esac
