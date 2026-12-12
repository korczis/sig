#!/usr/bin/env bash
# Proves scripts/gates/published.sh against local fakes (issue I002): a temporary repository whose
# origin is a local bare repository, a local HTTP server standing in for production
# (SIG_PAGES_URL), and a stub gh on PATH that answers for a pages.yml run. Every exit code the
# gate has is reached: 10 (not on main, not served, not verified, verify failed or running),
# 0 (on main, served by a later build, verified) and 12 (production or origin unreachable, gh
# missing, a revision.txt that is not a commit).
#   bash scripts/gates/published.test.sh
set -euo pipefail
gate="$(cd "$(dirname "$0")" && pwd)/published.sh"
command -v python3 >/dev/null || { echo "published.test: python3 is required" >&2; exit 2; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/sig-published-test.XXXXXX")"
server=""
cleanup() {
  [ -n "$server" ] && kill "$server" 2>/dev/null
  rm -rf "$tmp"
}
trap cleanup EXIT

export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
export GIT_CONFIG_NOSYSTEM=1 HOME="$tmp/home"
mkdir -p "$HOME"
g() { git -c core.hooksPath=/dev/null -c init.defaultBranch=main "$@"; }

# The repository: the gate's own copy under scripts/gates/, so it runs from its real place.
repo="$tmp/repo"
g init -q --bare "$tmp/origin.git"
g init -q "$repo"
mkdir -p "$repo/scripts/gates"
cp "$gate" "$repo/scripts/gates/published.sh"
g -C "$repo" add -A
g -C "$repo" commit -q -m first
first="$(g -C "$repo" rev-parse HEAD)"
echo two > "$repo/two.txt"
g -C "$repo" add -A
g -C "$repo" commit -q -m second
second="$(g -C "$repo" rev-parse HEAD)"
echo three > "$repo/three.txt"
g -C "$repo" add -A
g -C "$repo" commit -q -m third
third="$(g -C "$repo" rev-parse HEAD)"
g -C "$repo" remote add origin "$tmp/origin.git"
g -C "$repo" push -q origin "$first:refs/heads/main"

# Production: a directory served over HTTP on a free port.
www="$tmp/www"
mkdir -p "$www"
port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])')"
python3 -m http.server --bind 127.0.0.1 --directory "$www" "$port" >/dev/null 2>&1 &
server=$!
export SIG_PAGES_URL="http://127.0.0.1:$port/"
echo "$first" > "$www/revision.txt"
for _ in $(seq 1 40); do
  curl -fsS "${SIG_PAGES_URL}revision.txt" >/dev/null 2>&1 && break
  sleep 0.25
done

# gh: answers `run list` with a run id and `run view` with one Verify production job, both as
# gh's --jq filter would print them; the state comes from files the cases write.
bin="$tmp/bin"
mkdir -p "$bin"
cat > "$bin/gh" <<EOF
#!/usr/bin/env bash
case "\$1 \$2" in
  "run list") cat "$tmp/gh-run" ;;
  "run view") cat "$tmp/gh-verify" ;;
  *) echo "stub gh: unexpected \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$bin/gh"
export PATH="$bin:$PATH" SIG_GH=gh
echo 4242 > "$tmp/gh-run"
echo "completed success" > "$tmp/gh-verify"

failures=0
# expect <exit> <text the gate must print> <case> [<head>]
expect() {
  local want="$1" says="$2" name="$3"
  shift 3
  local got=0
  (cd "$repo" && bash scripts/gates/published.sh "$@") >"$tmp/out" 2>&1 || got=$?
  if [ "$got" = "$want" ] && grep -qF -- "$says" "$tmp/out"; then
    echo "ok   $name (exit $got: $(tail -n 1 "$tmp/out"))"
  else
    echo "FAIL $name: exit $got, expected $want saying '$says'"
    sed 's/^/     /' "$tmp/out"
    failures=$((failures + 1))
  fi
}

expect 10 "is not on origin/main" "a head that is not on main" "$second"
g -C "$repo" push -q origin "$third:refs/heads/main"
expect 10 "which does not contain" "a head on main that production does not serve yet" "$second"
echo "$second" > "$www/revision.txt"
expect 0 "served and verified" "the served head, verified" "$second"
expect 0 "served and verified" "an earlier head, contained in the served build" "$first"
expect 10 "which does not contain" "a head on main newer than the served build" "$third"
echo "in_progress " > "$tmp/gh-verify"
expect 10 "is 'in_progress'" "Verify production still running" "$second"
echo "completed failure" > "$tmp/gh-verify"
expect 10 "concluded 'failure'" "Verify production failed" "$second"
: > "$tmp/gh-verify"
expect 10 "has no Verify production job" "a run without a Verify production job" "$second"
: > "$tmp/gh-run"
expect 10 "no pages.yml run" "no pages.yml run for the served commit" "$second"
echo 4242 > "$tmp/gh-run"
echo "completed success" > "$tmp/gh-verify"
echo "not-a-commit" > "$www/revision.txt"
expect 12 "not a 40-hex commit" "a revision.txt that names no commit" "$second"
echo "$second" > "$www/revision.txt"
SIG_GH=gh-is-not-installed expect 12 "gh is not installed" "gh missing" "$second"
SIG_PAGES_URL="http://127.0.0.1:9/" expect 12 "did not answer" "production unreachable" "$second"
g -C "$repo" remote set-url origin "$tmp/no-such-origin.git"
expect 12 "git fetch origin main failed" "origin unreachable" "$second"
g -C "$repo" remote set-url origin "$tmp/origin.git"
expect 12 "is not a commit here" "a head that is not a commit" deadbeef

if [ "$failures" -gt 0 ]; then
  echo "published.test: $failures case(s) failed" >&2
  exit 1
fi
echo "published.test: every case holds"
