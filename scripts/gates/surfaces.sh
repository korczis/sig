#!/usr/bin/env bash
# The surface gates of the pre-push hook (rule fleet.public-surfaces-stay-modern, issue I021):
#   scripts/gates/surfaces.sh --pre-push [remote]   git's pre-push lines on stdin
#   scripts/gates/surfaces.sh --paths               changed paths on stdin, one per line
#   scripts/gates/surfaces.sh --self-test
# When the pushed commits change a public surface's sources (the class `surfaces` of
# .ai/repo/ci/gates.yaml: site/, published Markdown, the page builders, these gates and the
# vendored audit), it runs the Markdown gate (scripts/gates/markdown.mjs), then builds the work
# tree's site into _site and runs the site gate on it (scripts/gates/site-audit.mjs --build _site),
# and refuses the push on the first refusal. A push of anything else runs neither.
# The commits a push sends are <remote sha>..<local sha>; a new branch is judged from its merge
# base with <remote>/main. SURFACES_MARKDOWN and SURFACES_SITE replace the two gate commands
# (the self-test's stubs). Exit 0 holds or nothing to judge, 1 refused, 2 usage.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
zero=0000000000000000000000000000000000000000

usage() {
  echo "usage: scripts/gates/surfaces.sh (--pre-push [remote] | --paths | --self-test)" >&2
  exit 2
}

# Is this path a public surface's source?
surface() {
  case "$1" in
    .ai/repo/rules/vendor/*) return 1 ;;
    *.test.mjs) return 1 ;;
    site/* | *.md | scripts/site.sh | scripts/tailwind.sh | scripts/knowledge.sh) ;;
    scripts/gates/site-audit* | scripts/gates/markdown* | scripts/gates/baseline.mjs) ;;
    scripts/gates/surfaces.sh | scripts/vendor/site-audit/*) ;;
    scripts/*.mjs) ;; # the page builders (the case's * spans /, so after the gates above)
    *) return 1 ;;
  esac
}

# The changed paths on stdin; runs both gates when one is a surface.
judge() {
  local hit="" p
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    # Read every line: a reader that stops early breaks the pipe it reads.
    if [ -z "$hit" ] && surface "$p"; then hit="$p"; fi
  done
  if [ -z "$hit" ]; then
    echo "surfaces: no public surface changed; site-audit and the Markdown gate are not needed"
    return 0
  fi
  echo "surfaces: $hit (and maybe more) is a public surface: the Markdown gate, then site-audit"
  # A hook runs with GIT_DIR and friends set: the gates' own git calls must find the repository
  # from the work tree, as they do outside a hook. Left set, site.sh failed in a linked worktree
  # and scripts/knowledge.sh's `git init` of a temporary tree re-initialized the shared git
  # directory as bare (core.bare = true for every worktree).
  # shellcheck disable=SC2046 # one variable name per word
  unset $(git rev-parse --local-env-vars)
  if [ -n "${SURFACES_MARKDOWN:-}" ]; then
    bash -c "$SURFACES_MARKDOWN" || { echo "surfaces: the Markdown gate refused the push" >&2; return 1; }
  else
    node "$root/scripts/gates/markdown.mjs" \
      || { echo "surfaces: the Markdown gate refused the push" >&2; return 1; }
  fi
  if [ -n "${SURFACES_SITE:-}" ]; then
    bash -c "$SURFACES_SITE" || { echo "surfaces: site-audit refused the push" >&2; return 1; }
  else
    (
      cd "$root"
      export GITHUB_TOKEN="${GITHUB_TOKEN:-$(gh auth token 2>/dev/null || true)}"
      yarn --cwd site install --frozen-lockfile --non-interactive >/dev/null
      yarn --cwd e2e install --frozen-lockfile --non-interactive >/dev/null
      ./scripts/site.sh _site >/dev/null
      node scripts/gates/site-audit.mjs --build _site
    ) || { echo "surfaces: site-audit refused the push (or the site did not build)" >&2; return 1; }
  fi
}

# git's pre-push lines (<local ref> <local sha> <remote ref> <remote sha>) to changed paths.
changed() {
  local remote="$1" lsha rsha from
  while read -r _ lsha _ rsha; do
    [ -n "${lsha:-}" ] && [ "$lsha" != "$zero" ] || continue
    if [ "$rsha" = "$zero" ] || ! git -C "$root" cat-file -e "$rsha^{commit}" 2>/dev/null; then
      from="$(git -C "$root" merge-base "$lsha" "$remote/main" 2>/dev/null || true)"
    else
      from="$rsha"
    fi
    if [ -n "$from" ]; then
      git -C "$root" diff --name-only "$from" "$lsha"
    else
      git -C "$root" ls-tree -r --name-only "$lsha"
    fi
  done
}

self_test() {
  local tmp failures=0
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/sig-surfaces-test.XXXXXX")"
  trap 'rm -rf "$tmp"' RETURN
  # expect <exit> <text> <case> <stdin> [env...]
  expect() {
    local want="$1" says="$2" name="$3" input="$4" got=0
    shift 4
    printf '%s' "$input" | env "$@" bash "$here/surfaces.sh" --paths >"$tmp/out" 2>&1 || got=$?
    if [ "$got" = "$want" ] && grep -qF -- "$says" "$tmp/out"; then
      echo "ok   $name (exit $got)"
    else
      echo "FAIL $name: exit $got, expected $want saying '$says'"
      sed 's/^/     /' "$tmp/out"
      failures=$((failures + 1))
    fi
  }
  local ok="SURFACES_MARKDOWN=echo markdown-ran" site="SURFACES_SITE=echo site-ran"
  expect 0 "no public surface changed" "a push of Rust alone runs neither gate" \
    $'Cargo.toml\ncrates/sig-core/src/lib.rs\n' "$ok" "$site"
  expect 0 "no public surface changed" "a vendored rule and a test are not surfaces" \
    $'.ai/repo/rules/vendor/fleet/rules/x.md\nscripts/page.test.mjs\n' "$ok" "$site"
  expect 0 "site-ran" "a change to site/ runs both gates" $'site/layout.html\n' "$ok" "$site"
  expect 0 "markdown-ran" "a published Markdown file runs both gates" $'crates/README.md\n' \
    "$ok" "$site"
  expect 1 "the Markdown gate refused the push" "a Markdown refusal refuses the push" \
    $'README.md\n' "SURFACES_MARKDOWN=exit 1" "$site"
  expect 1 "site-audit refused the push" "a site-audit refusal refuses the push" \
    $'site/src/site.css\n' "$ok" "SURFACES_SITE=exit 1"
  # shellcheck disable=SC2016 # expanded by the gate's shell, not here
  expect 0 "clean-env" "the gates run without the hook's GIT_DIR" $'site/layout.html\n' \
    "$ok" 'SURFACES_SITE=test -z "${GIT_DIR:-}" && echo clean-env' GIT_DIR=/nonexistent
  # The pushed range: a repository with origin/main, a branch that changes README.md.
  local repo="$tmp/repo" base head
  git init -q "$repo"
  git -C "$repo" -c user.email=t@example.org -c user.name=t commit -q --allow-empty -m base
  base="$(git -C "$repo" rev-parse HEAD)"
  git -C "$repo" update-ref refs/remotes/origin/main "$base"
  echo x >"$repo/README.md"
  git -C "$repo" add README.md
  git -C "$repo" -c user.email=t@example.org -c user.name=t commit -q -m readme
  head="$(git -C "$repo" rev-parse HEAD)"
  root="$repo"
  local got
  got="$(printf 'refs/heads/b %s refs/heads/b %s\n' "$head" "$zero" | changed origin)"
  if [ "$got" = "README.md" ]; then echo "ok   a new branch is judged from its merge base"
  else echo "FAIL a new branch: got '$got'"; failures=$((failures + 1)); fi
  got="$(printf 'refs/heads/b %s refs/heads/b %s\n' "$head" "$head" | changed origin)"
  if [ -z "$got" ]; then echo "ok   a push of nothing new changes nothing"
  else echo "FAIL a push of nothing new: got '$got'"; failures=$((failures + 1)); fi
  got="$(printf '(delete) %s refs/heads/b %s\n' "$zero" "$head" | changed origin)"
  if [ -z "$got" ]; then echo "ok   a deletion changes nothing"
  else echo "FAIL a deletion: got '$got'"; failures=$((failures + 1)); fi
  if [ "$failures" -gt 0 ]; then
    echo "surfaces --self-test: $failures case(s) failed" >&2
    return 1
  fi
  echo "surfaces --self-test: every case holds"
}

case "${1:-}" in
  --pre-push) changed "${2:-origin}" | sort -u | judge ;;
  --paths) judge ;;
  --self-test) self_test ;;
  *) usage ;;
esac
