#!/usr/bin/env bash
# The coverage gate (issue I014): line coverage of each crate may only rise.
#   cargo llvm-cov --workspace --locked --json --summary-only --output-path target/coverage.json
#   scripts/gates/coverage.sh [--baseline FILE] [--base FILE] target/coverage.json
#   scripts/gates/coverage.sh --self-test
# Reads the llvm-cov JSON export, sums the line counts of every file under crates/<crate>/src/
# per crate, and fails when a crate's line coverage is below its floor in
# scripts/gates/coverage-baseline.json, when a crate has no floor, when a floor names a crate
# the report does not have, or when a floor is lower than at the base commit (--base FILE, else
# the baseline at COVERAGE_BASE, else at the merge base with origin/main). A floor is a percent
# rounded down to one decimal; raise it when a crate rises (the run prints the measured value).
# Needs jq.
set -euo pipefail
usage="usage: scripts/gates/coverage.sh [--baseline F] [--base F] <report.json> | --self-test"
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
baseline="$root/scripts/gates/coverage-baseline.json"
base=""
report=""
self_test=0
while [ $# -gt 0 ]; do
  case "$1" in
    --baseline) baseline="$2"; shift 2 ;;
    --base) base="$2"; shift 2 ;;
    --self-test) self_test=1; shift ;;
    -*) echo "$usage" >&2; exit 2 ;;
    *) report="$1"; shift ;;
  esac
done
command -v jq >/dev/null || { echo "coverage: jq is required" >&2; exit 2; }

if [ "$self_test" = 1 ]; then
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/sig-coverage-test.XXXXXX")"
  trap 'rm -rf "$tmp"' EXIT
  # A fake llvm-cov export: one file per crate with <covered> of 1000 lines, plus a test file
  # that must not count.
  fake() {
    jq -n --argjson core "$1" --argjson cli "$2" '{data: [{files: [
      {filename: "/w/crates/sig-core/src/lib.rs", summary: {lines: {count: 1000, covered: $core}}},
      {filename: "/w/crates/sig-cli/src/main.rs", summary: {lines: {count: 1000, covered: $cli}}},
      {filename: "/w/crates/sig-cli/tests/e2e.rs", summary: {lines: {count: 1000, covered: 0}}}
    ]}], type: "llvm.coverage.json.export"}'
  }
  echo '{"crates": {"sig-core": 80.0, "sig-cli": 50.0}}' > "$tmp/floors.json"
  failures=0
  # expect <exit> <text the gate must print> <case> <args...>
  expect() {
    local want="$1" says="$2" name="$3" got=0
    shift 3
    bash "$here/coverage.sh" "$@" >"$tmp/out" 2>&1 || got=$?
    if [ "$got" = "$want" ] && grep -qF -- "$says" "$tmp/out"; then
      echo "ok   $name (exit $got)"
    else
      echo "FAIL $name: exit $got, expected $want saying '$says'"
      sed 's/^/     /' "$tmp/out"
      failures=$((failures + 1))
    fi
  }
  fake 800 505 > "$tmp/at.json"
  expect 0 "ok   sig-cli 50.50%" "every crate at or above its floor passes" \
    --baseline "$tmp/floors.json" --base "$tmp/floors.json" "$tmp/at.json"
  fake 799 600 > "$tmp/below.json"
  expect 1 "sig-core 79.90% is below its floor" "a planted drop is refused" \
    --baseline "$tmp/floors.json" --base "$tmp/floors.json" "$tmp/below.json"
  echo '{"crates": {"sig-core": 80.0}}' > "$tmp/partial.json"
  expect 1 "sig-cli has no floor" "a crate without a floor is refused" \
    --baseline "$tmp/partial.json" --base "$tmp/partial.json" "$tmp/at.json"
  echo '{"crates": {"sig-core": 80.0, "sig-cli": 50.0, "sig-gone": 10.0}}' > "$tmp/extra.json"
  expect 1 "sig-gone has a floor and no coverage" "a floor for a missing crate is refused" \
    --baseline "$tmp/extra.json" --base "$tmp/extra.json" "$tmp/at.json"
  echo '{"crates": {"sig-core": 79.0, "sig-cli": 50.0}}' > "$tmp/lowered.json"
  expect 1 "sig-core floor 79.0 is lower than 80.0 at the base" "a lowered floor is refused" \
    --baseline "$tmp/lowered.json" --base "$tmp/floors.json" "$tmp/below.json"
  echo '{"crates": {"sig-core": 80.05, "sig-cli": 50.0}}' > "$tmp/precise.json"
  expect 1 "has more than one decimal" "a floor with two decimals is refused" \
    --baseline "$tmp/precise.json" --base "$tmp/floors.json" "$tmp/at.json"
  echo 'not json' > "$tmp/broken.json"
  expect 2 "cannot read" "an unreadable report is refused" \
    --baseline "$tmp/floors.json" --base "$tmp/floors.json" "$tmp/broken.json"
  if [ "$failures" -gt 0 ]; then
    echo "coverage --self-test: $failures case(s) failed" >&2
    exit 1
  fi
  echo "coverage --self-test: every case holds"
  exit 0
fi

[ -n "$report" ] || { echo "$usage" >&2; exit 2; }
measured="$(jq -r '
  [.data[].files[]
    | select(.filename | test("/crates/[^/]+/src/"))
    | {crate: (.filename | capture("/crates/(?<c>[^/]+)/src/").c),
       n: .summary.lines.count, c: .summary.lines.covered}]
  | group_by(.crate)[]
  | "\(.[0].crate) \(map(.c) | add) \(map(.n) | add)"' "$report" 2>/dev/null)" \
  || { echo "coverage: cannot read $report as an llvm-cov JSON export" >&2; exit 2; }
[ -n "$measured" ] \
  || { echo "coverage: $report holds no file under crates/<crate>/src/" >&2; exit 2; }
jq -e '.crates | type == "object"' "$baseline" >/dev/null 2>&1 \
  || { echo "coverage: cannot read the floors of $baseline" >&2; exit 2; }

if [ -z "$base" ]; then
  rev="${COVERAGE_BASE:-$(git -C "$root" merge-base HEAD origin/main 2>/dev/null || true)}"
  rel="${baseline#"$root"/}"
  if [ -n "$rev" ] && git -C "$root" cat-file -e "$rev:$rel" 2>/dev/null; then
    base="$(mktemp "${TMPDIR:-/tmp}/sig-coverage-base.XXXXXX")"
    trap 'rm -f "$base"' EXIT
    git -C "$root" show "$rev:$rel" > "$base"
  else
    echo "coverage: no floors at ${rev:-origin/main} to compare with; the lowering check is skipped"
  fi
fi

errors=0
fail() { echo "ERROR $*"; errors=$((errors + 1)); }
while read -r crate covered count; do
  pct="$(awk -v c="$covered" -v n="$count" 'BEGIN { printf "%.2f", (n ? 100 * c / n : 100) }')"
  floor="$(jq -r --arg c "$crate" '.crates[$c] // empty' "$baseline")"
  if [ -z "$floor" ]; then
    fail "$crate has no floor in $baseline (measured $pct%)"
    continue
  fi
  if awk -v p="$pct" -v f="$floor" 'BEGIN { exit !(p + 0 < f + 0) }'; then
    fail "$crate $pct% is below its floor $floor ($covered of $count lines)"
  else
    echo "ok   $crate $pct% (floor $floor, $covered of $count lines)"
  fi
done <<< "$measured"
for crate in $(jq -r '.crates | keys[]' "$baseline"); do
  echo "$measured" | grep -q "^$crate " || fail "$crate has a floor and no coverage in $report"
  floor="$(jq -r --arg c "$crate" '.crates[$c]' "$baseline")"
  echo "$floor" | grep -Eqx '[0-9]+(\.[0-9])?' \
    || fail "$crate floor $floor has more than one decimal"
  if [ -n "$base" ]; then
    was="$(jq -r --arg c "$crate" '.crates[$c] // empty' "$base")"
    if [ -n "$was" ] && awk -v f="$floor" -v w="$was" 'BEGIN { exit !(f + 0 < w + 0) }'; then
      fail "$crate floor $floor is lower than $was at the base: a floor may only rise"
    fi
  fi
done
if [ "$errors" -gt 0 ]; then
  echo "coverage: $errors error(s)"
  exit 1
fi
echo "coverage: every crate is at or above its floor"
