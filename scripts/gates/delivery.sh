#!/usr/bin/env bash
# The delivery gate (rule project.landed-work-names-its-issue): a plan issue is DONE only when
# Majordomus reads a merge in the history back to it.
#   scripts/gates/delivery.sh [--baseline FILE] [--base FILE]
#   scripts/gates/delivery.sh --self-test
# Asks `majordomus plan delivery --at HEAD --format json` (the history only: no branch, forge or
# clock, so CI and a laptop read the same answer) and fails when an issue whose status is DONE
# is below the stage `merged` and scripts/gates/delivery-baseline.json does not list it, when a
# listed issue is proven (remove its entry), when an entry names an id the plan does not hold,
# and when the list grew against the base (--base FILE, else the baseline at DELIVERY_BASE, else
# at the merge base with origin/main). In a pull request's CI, SIG_PR_BRANCH, SIG_PR_TITLE and
# SIG_PR_NUMBER describe the merge to come (`--merge-branch`, `--merge-title`, `--merge-number`),
# so a change that stamps its own issue DONE is judged as it will land.
# Majordomus 1.5.0 reads this plan's three-digit ids (I016) only from a branch path component
# equal to the issue's slug: a title or subject naming "(I016)" proves nothing yet (it matches
# I and four digits), and neither does `worktree create --issue`'s `feature/I016-<slug>`.
# Needs majordomus and jq. Exit 0 clean, 1 refused, 2 usage or a missing tool.
set -euo pipefail
usage="usage: scripts/gates/delivery.sh [--baseline F] [--base F] | --self-test"
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
baseline="$root/scripts/gates/delivery-baseline.json"
rel="scripts/gates/delivery-baseline.json"
base=""
self_test=0
while [ $# -gt 0 ]; do
  case "$1" in
    --baseline) baseline="$2"; shift 2 ;;
    --base) base="$2"; shift 2 ;;
    --self-test) self_test=1; shift ;;
    *) echo "$usage" >&2; exit 2 ;;
  esac
done
command -v jq >/dev/null || { echo "delivery: jq is required" >&2; exit 2; }

if [ "$self_test" = 1 ]; then
  # A stub majordomus on PATH answers with a fixed delivery reading; each case plants one defect.
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/sig-delivery-test.XXXXXX")"
  trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$tmp/bin"
  cat > "$tmp/bin/majordomus" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$DELIVERY_STUB_ARGS"
cat "$DELIVERY_STUB_READING"
STUB
  chmod +x "$tmp/bin/majordomus"
  reading() { # <id:status:stage>...
    local first=1
    printf '{"schema":"stub","issues":['
    for spec in "$@"; do
      IFS=: read -r id status stage <<<"$spec"
      [ "$first" = 1 ] || printf ','
      first=0
      printf '{"issue":"%s","status":"%s","stage":"%s"}' "$id" "$status" "$stage"
    done
    printf ']}\n'
  }
  list() { # <id>...
    local first=1
    printf '{"version":1,"issues":['
    for id in "$@"; do
      [ "$first" = 1 ] || printf ','
      first=0
      printf '{"issue":"%s","reason":"test"}' "$id"
    done
    printf ']}\n'
  }
  failures=0
  # expect <exit> <text the gate must print> <case> <args...>
  expect() {
    local want="$1" says="$2" name="$3" got=0
    shift 3
    PATH="$tmp/bin:$PATH" DELIVERY_STUB_READING="$tmp/reading.json" \
      DELIVERY_STUB_ARGS="$tmp/args" bash "$here/delivery.sh" "$@" >"$tmp/out" 2>&1 || got=$?
    if [ "$got" = "$want" ] && grep -qF -- "$says" "$tmp/out"; then
      echo "ok   $name (exit $got)"
    else
      echo "FAIL $name: exit $got, expected $want saying '$says'"
      sed 's/^/     /' "$tmp/out"
      failures=$((failures + 1))
    fi
  }
  list I001 > "$tmp/one.json"
  reading I001:DONE:none I002:DONE:merged I003:READY:none > "$tmp/reading.json"
  expect 0 "delivery: 1 DONE issue(s) proven merged, 1 listed" \
    "a proven issue and a listed one pass" --baseline "$tmp/one.json" --base "$tmp/one.json"
  reading I001:DONE:none I002:DONE:branch > "$tmp/reading.json"
  expect 1 "I002 is DONE and its stage at HEAD is branch" \
    "a DONE issue no merge names is refused" --baseline "$tmp/one.json" --base "$tmp/one.json"
  reading I001:DONE:released I002:DONE:merged > "$tmp/reading.json"
  expect 1 "I001 is listed and proven (released): remove its entry" \
    "a listed issue that is proven is refused" --baseline "$tmp/one.json" --base "$tmp/one.json"
  list I001 I009 > "$tmp/two.json"
  reading I001:DONE:none > "$tmp/reading.json"
  expect 1 "I009 is listed and the plan has no such issue" \
    "an entry for an unknown id is refused" --baseline "$tmp/two.json" --base "$tmp/two.json"
  reading I001:DONE:none I009:READY:none > "$tmp/reading.json"
  expect 1 "I009 is listed here and not at the base" \
    "a baseline that grew is refused" --baseline "$tmp/two.json" --base "$tmp/one.json"
  echo '{"issues":null}' > "$tmp/none.json"
  reading I001:DONE:none I009:READY:none > "$tmp/reading.json"
  expect 0 "introduced: no baseline at the base" \
    "the change that introduces the baseline passes" --baseline "$tmp/two.json" --base "$tmp/none.json"
  reading I001:DONE:none > "$tmp/reading.json"
  SIG_PR_BRANCH=feature/slug SIG_PR_TITLE="feat: x (I001)" SIG_PR_NUMBER=7 \
    expect 0 "listed" "a pull request's merge is passed to Majordomus" \
    --baseline "$tmp/one.json" --base "$tmp/one.json"
  grep -qF -- "--merge-branch feature/slug --merge-title feat: x (I001) --merge-number 7" \
    "$tmp/args" || { echo "FAIL the merge flags were not passed: $(cat "$tmp/args")"; failures=$((failures + 1)); }
  echo 'not json' > "$tmp/reading.json"
  expect 2 "cannot read" "an unreadable reading is refused" \
    --baseline "$tmp/one.json" --base "$tmp/one.json"
  if [ "$failures" -gt 0 ]; then
    echo "delivery self-test: $failures case(s) failed" >&2
    exit 1
  fi
  echo "delivery self-test: every case passed"
  exit 0
fi

command -v majordomus >/dev/null || { echo "delivery: majordomus is required" >&2; exit 2; }
args=(plan delivery --at HEAD --format json --repo "$root")
if [ -n "${SIG_PR_BRANCH:-}" ]; then
  args+=(--merge-branch "$SIG_PR_BRANCH" --merge-title "${SIG_PR_TITLE:-}")
  [ -n "${SIG_PR_NUMBER:-}" ] && args+=(--merge-number "$SIG_PR_NUMBER")
fi
reading="$(majordomus "${args[@]}" 2>/dev/null)" || true
if ! jq -e '.issues | type == "array"' >/dev/null 2>&1 <<<"$reading"; then
  echo "delivery: cannot read \`majordomus ${args[*]}\`" >&2
  exit 2
fi
jq -e '.issues | type == "array"' "$baseline" >/dev/null 2>&1 ||
  { echo "delivery: cannot read $baseline" >&2; exit 2; }
if [ -z "$base" ]; then
  ref="${DELIVERY_BASE:-$(git -C "$root" merge-base HEAD origin/main 2>/dev/null || true)}"
  base="$(mktemp "${TMPDIR:-/tmp}/sig-delivery-base.XXXXXX")"
  trap 'rm -f "$base"' EXIT
  # No baseline at the base: this is the change that introduces it, so nothing can have grown.
  git -C "$root" show "$ref:$rel" > "$base" 2>/dev/null || echo '{"issues":null}' > "$base"
fi

errors="$(jq -r --slurpfile listed "$baseline" --slurpfile was "$base" '
  ($listed[0].issues | map(.issue)) as $ids
  | (if $was[0].issues == null then $ids else ($was[0].issues | map(.issue)) end) as $before
  | (.issues | map({key: .issue, value: .}) | from_entries) as $plan
  | ([.issues[] | select(.status == "DONE")
      | select(.stage | IN("merged", "released", "deployed") | not)
      | select(.issue | IN($ids[]) | not)
      | "\(.issue) is DONE and its stage at HEAD is \(.stage): no merge names it (branch <type>/<slug>, rule project.landed-work-names-its-issue)"]
    + [$ids[] | select($plan[.] == null)
      | "\(.) is listed and the plan has no such issue"]
    + [$ids[] | select($plan[.] != null)
      | select($plan[.].stage | IN("merged", "released", "deployed"))
      | "\(.) is listed and proven (\($plan[.].stage)): remove its entry"]
    + [$ids[] | select(IN($before[]) | not)
      | "\(.) is listed here and not at the base: the baseline may only shrink"])
  | .[]' <<<"$reading")"
if [ -n "$errors" ]; then
  sed 's/^/delivery: /' <<<"$errors" >&2
  exit 1
fi
proven="$(jq '[.issues[] | select(.status == "DONE")
  | select(.stage | IN("merged", "released", "deployed"))] | length' <<<"$reading")"
listed="$(jq '.issues | length' "$baseline")"
introduced=""
jq -e '.issues == null' "$base" >/dev/null 2>&1 && introduced=" (introduced: no baseline at the base)"
echo "delivery: $proven DONE issue(s) proven merged, $listed listed in $rel$introduced"
