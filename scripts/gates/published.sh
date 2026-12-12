#!/usr/bin/env bash
# The at-finish publication gate (rule fleet.done-means-deployed-and-verified, issue I002):
#   scripts/gates/published.sh [<head>]
# Work is done only when all three hold for <head> (default: HEAD):
#   1. on the trunk: <head> is an ancestor of origin/main, after `git fetch origin main`;
#   2. served: production's revision.txt names a commit that contains <head>;
#   3. verified: the latest pages.yml run for that served commit has a successful
#      "Verify production" job (which needs the deploy, the build and CI before it).
# Exit 0 when all three hold, 10 when one does not hold yet, 12 when it cannot tell (no network,
# no gh, an answer it cannot read). `majordomus finish --outcome completed` runs it live through
# .ai/repo/ci/gates.yaml (publication_current in .ai/repo/policy.yaml).
# SIG_PAGES_URL overrides the site root (default https://korczis.github.io/sig/) and SIG_GH the
# gh command; scripts/gates/published.test.sh uses both with local fakes.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 12

pages="${SIG_PAGES_URL:-https://korczis.github.io/sig/}"
case "$pages" in */) ;; *) pages="$pages/" ;; esac
gh="${SIG_GH:-gh}"

# A verdict is a line of its own; majordomus finish quotes the first FAIL line of a refusal.
not_yet() { echo "FAIL published: not yet: $*"; exit 10; }
cannot_tell() { echo "published: cannot tell: $*"; exit 12; }

head="$(git rev-parse --verify --quiet "${1:-HEAD}^{commit}")" \
  || cannot_tell "'${1:-HEAD}' is not a commit here"

# 1. On the trunk.
git fetch --quiet origin main 2>/dev/null || cannot_tell "git fetch origin main failed"
git merge-base --is-ancestor "$head" origin/main
case $? in
  0) echo "published: $head is on origin/main" ;;
  1) not_yet "$head is not on origin/main ($(git rev-parse --short origin/main))" ;;
  *) cannot_tell "git merge-base could not compare $head with origin/main" ;;
esac

# 2. Served: production names a build that contains the head (containment, not equality: a later
# landing serves the earlier one too).
served="$(curl -fsS --max-time 30 "${pages}revision.txt?nocache=$head-$$" | tr -d '[:space:]')" \
  || cannot_tell "${pages}revision.txt did not answer"
echo "$served" | grep -Eqx '[0-9a-f]{40}' \
  || cannot_tell "${pages}revision.txt names '$served', not a 40-hex commit"
git cat-file -e "$served^{commit}" 2>/dev/null \
  || git fetch --quiet origin "$served" 2>/dev/null \
  || cannot_tell "production serves $served, a commit this clone does not have"
git merge-base --is-ancestor "$head" "$served"
case $? in
  0) echo "published: production serves $served, which contains $head" ;;
  1) not_yet "production serves $served, which does not contain $head" ;;
  *) cannot_tell "git merge-base could not compare $head with $served" ;;
esac

# 3. Verified: the latest Pages run for the served commit passed Verify production.
command -v "$gh" >/dev/null 2>&1 || cannot_tell "gh is not installed"
run="$("$gh" run list --workflow pages.yml --commit "$served" --limit 1 \
  --json databaseId --jq '.[0].databaseId // empty' 2>/dev/null)" \
  || cannot_tell "gh run list failed"
[ -n "$run" ] || not_yet "no pages.yml run for $served"
echo "$run" | grep -Eqx '[0-9]+' || cannot_tell "gh run list answered '$run', not a run id"
verify="$("$gh" run view "$run" --json jobs \
  --jq '.jobs[] | select(.name | test("(^|/ )Verify production$")) | "\(.status) \(.conclusion)"' \
  2>/dev/null)" || cannot_tell "gh run view $run failed"
[ -n "$verify" ] || not_yet "run $run has no Verify production job (yet)"
[ "$(echo "$verify" | wc -l | tr -d ' ')" = 1 ] || cannot_tell "run $run has several Verify jobs"
case "$verify" in
  "completed success") echo "published: run $run verified $served on production" ;;
  completed\ *) not_yet "Verify production of run $run concluded '${verify#completed }'" ;;
  *) not_yet "Verify production of run $run is '${verify%% *}'" ;;
esac

echo "published: $head is on main, served and verified"
exit 0
