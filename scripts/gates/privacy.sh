#!/usr/bin/env bash
# The privacy gate (rule project.no-private-data-public): gitleaks over what GitHub holds or is
# about to hold, never over every ref of a working clone.
#   scripts/gates/privacy.sh             HEAD and every origin branch (CI: every ref of its clone)
#   scripts/gates/privacy.sh --all       every ref of this clone
#   scripts/gates/privacy.sh --pre-push <remote>   the refs git hands a pre-push hook, on stdin
#   scripts/gates/privacy.sh --self-test
# A working clone of this repository holds history GitHub must never get: ADR 0003 published a
# fresh root and kept the GitLab history (with the tokens it carried) only locally, under
# refs/archive/*, refs/remotes/gitlab/*, old tags and old local branches. `--all` there reports
# those commits, so the default scans HEAD plus the remote-tracking branches of origin: the
# public history and what this checkout would add to it. A CI clone is a copy of GitHub, so
# under CI=true the default is every ref, as before.
# The pre-push mode judges exactly what a push sends: for each updated ref, the commits the
# remote does not have yet (`<sha> --not --remotes=<remote>`). It refuses first a ref whose
# history shares no commit with the remote's trunk (the archived history, or a branch created
# from it: Majordomus I4684 bases a new worktree on gitlab/main when gitlab/HEAD exists).
# Exit 0 clean, 1 a leak or a refused ref, 2 usage or gitleaks missing.
set -euo pipefail
usage="usage: scripts/gates/privacy.sh [--all | --pre-push <remote> | --self-test]"
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
config="$root/.gitleaks.toml"
trunk="${SIG_TRUNK:-main}"
mode="default"
remote="origin"
case "${1:-}" in
  "") ;;
  --all) mode="all" ;;
  --pre-push) mode="pre-push"; remote="${2:-origin}" ;;
  --self-test) mode="self-test" ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
command -v gitleaks >/dev/null || {
  echo "privacy: gitleaks is required (brew install gitleaks; CI pins it in ci.yml)" >&2
  exit 2
}

# scan <git log options...>: gitleaks over those commits, redacted, with the repository config.
scan() {
  gitleaks git --redact --no-banner --exit-code 1 --config "$config" \
    --log-opts="$*" "$root"
}

if [ "$mode" = "default" ]; then
  if [ "${CI:-}" = "true" ]; then
    echo "privacy: CI clone, every ref"
    scan --all
  else
    echo "privacy: HEAD and every branch of origin"
    scan HEAD --remotes=origin
  fi
  exit
fi

if [ "$mode" = "all" ]; then
  echo "privacy: every ref of this clone"
  scan --all
  exit
fi

if [ "$mode" = "pre-push" ]; then
  zero="0000000000000000000000000000000000000000"
  failures=0
  have_trunk=0
  git -C "$root" rev-parse -q --verify "refs/remotes/$remote/$trunk" >/dev/null && have_trunk=1
  while read -r local_ref local_sha remote_ref _remote_sha; do
    [ -n "${local_ref:-}" ] || continue
    if [ "$local_sha" = "$zero" ]; then
      echo "privacy: $remote_ref is deleted; a deletion sends no commit"
      continue
    fi
    if [ "$have_trunk" = 1 ] &&
      ! git -C "$root" merge-base "$local_sha" "refs/remotes/$remote/$trunk" >/dev/null; then
      echo "privacy: refused $local_ref -> $remote_ref: its history shares no commit with" \
        "$remote/$trunk, so it is history GitHub never had (ADR 0003). A branch created from" \
        "gitlab/main is the usual cause: recreate it from $remote/$trunk." >&2
      failures=$((failures + 1))
      continue
    fi
    new="$(git -C "$root" rev-list --count "$local_sha" --not "--remotes=$remote")"
    if [ "$new" = 0 ]; then
      echo "privacy: $local_ref -> $remote_ref sends no commit $remote lacks"
      continue
    fi
    echo "privacy: $local_ref -> $remote_ref: $new commit(s) $remote lacks"
    scan "$local_sha" --not "--remotes=$remote" || failures=$((failures + 1))
  done
  [ "$failures" = 0 ] || { echo "privacy: $failures ref(s) refused" >&2; exit 1; }
  exit 0
fi

# --self-test: a local origin, a clone, and a token generated here (so no literal one is ever in
# this file). Every case runs the gate's own copy from its real place in a throwaway repository.
tmp="$(mktemp -d "${TMPDIR:-/tmp}/sig-privacy-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
export GIT_CONFIG_NOSYSTEM=1 HOME="$tmp/home"
# A hook's git environment would point every git call below at the real repository.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY \
  GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX
mkdir -p "$HOME"
g() { git -c core.hooksPath=/dev/null -c init.defaultBranch=main "$@"; }
token() { printf 'ghp_%s' "$(head -c 96 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 36)"; }

g init -q --bare "$tmp/origin.git"
repo="$tmp/repo"
g init -q "$repo"
mkdir -p "$repo/scripts/gates"
cp "$here/privacy.sh" "$repo/scripts/gates/privacy.sh"
printf '[extend]\nuseDefault = true\n' > "$repo/.gitleaks.toml"
g -C "$repo" add -A
g -C "$repo" commit -q -m "a clean root"
g -C "$repo" remote add origin "$tmp/origin.git"
g -C "$repo" push -q origin main
g -C "$repo" fetch -q origin
# A stale local branch with a token, never pushed: the case the finding of 2026-12-15 met.
g -C "$repo" checkout -q -b stale
printf 'GITHUB_TOKEN=%s\n' "$(token)" > "$repo/stale.env"
g -C "$repo" add -A
g -C "$repo" commit -q -m "a token on a branch never pushed"
g -C "$repo" checkout -q main
# History GitHub never had: an unrelated root, as gitlab/main is here.
g -C "$repo" checkout -q --orphan archived
g -C "$repo" commit -q -m "an unrelated root"
g -C "$repo" checkout -q main

failures=0
# expect <exit> <text the gate must print> <case> <stdin file or -> <args...>
expect() {
  local want="$1" says="$2" name="$3" input="$4" got=0
  shift 4
  if [ "$input" = "-" ]; then input=/dev/null; fi
  (cd "$repo" && CI="" bash scripts/gates/privacy.sh "$@" <"$input") >"$tmp/out" 2>&1 || got=$?
  if [ "$got" = "$want" ] && grep -qF -- "$says" "$tmp/out"; then
    echo "ok   $name (exit $got)"
  else
    echo "FAIL $name: exit $got, expected $want saying '$says'"
    sed 's/^/     /' "$tmp/out"
    failures=$((failures + 1))
  fi
}
pushline() { # <local ref> <sha>
  printf '%s %s refs/heads/x 0000000000000000000000000000000000000000\n' "$1" "$2" \
    > "$tmp/stdin"
}

expect 0 "HEAD and every branch of origin" "the default passes beside a stale leaking branch" -
expect 1 "leaks found" "--all reports the stale branch, as the old local command did" - --all
pushline refs/heads/stale "$(g -C "$repo" rev-parse stale)"
expect 1 "leaks found: 1" "a push of the leaking branch is refused" \
  "$tmp/stdin" --pre-push origin
pushline refs/heads/archived "$(g -C "$repo" rev-parse archived)"
expect 1 "shares no commit with origin/main" "a push of unrelated history is refused" \
  "$tmp/stdin" --pre-push origin
g -C "$repo" checkout -q -b clean
echo clean > "$repo/clean.txt"
g -C "$repo" add -A
g -C "$repo" commit -q -m "a clean change"
pushline refs/heads/clean "$(g -C "$repo" rev-parse clean)"
expect 0 "1 commit(s) origin lacks" "a push of a clean branch passes" "$tmp/stdin" --pre-push origin
pushline refs/heads/main "$(g -C "$repo" rev-parse main)"
expect 0 "sends no commit origin lacks" "a push of what origin has scans nothing" \
  "$tmp/stdin" --pre-push origin
printf 'refs/heads/gone 0000000000000000000000000000000000000000 refs/heads/gone %s\n' \
  "$(g -C "$repo" rev-parse main)" > "$tmp/stdin"
expect 0 "a deletion sends no commit" "a deletion passes" "$tmp/stdin" --pre-push origin
printf 'TOKEN=%s\n' "$(token)" > "$repo/head.env"
g -C "$repo" add -A
g -C "$repo" commit -q -m "a token at HEAD"
expect 1 "leaks found" "the default reports a token at HEAD" -
expect 2 "usage" "an unknown option is refused" - --bogus
if [ "$failures" -gt 0 ]; then
  echo "privacy self-test: $failures case(s) failed" >&2
  exit 1
fi
echo "privacy self-test: every case passed"
