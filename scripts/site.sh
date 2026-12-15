#!/bin/sh
# Build the SIG page for GitHub Pages into the given directory (default _site):
#   scripts/site.sh [out] [commit]
# The stylesheet is site/src/site.css compiled by the tailwind CLI that .tailwind-version pins
# (scripts/tailwind.sh); Flowbite's and ECharts' JS come from site/node_modules
# (`yarn --cwd site install`). revision.txt and api/health.json name the commit the page was built
# from, so a production check can tell which build Pages serves. api/ is the static JSON API, each
# file derived at build time and described by api/openapi.json (site/api/openapi.json):
#   api/knowledge.json  this repository's own public .ai layer at the commit (scripts/knowledge.sh,
#                       which needs cargo)
#   api/features.json   every feature and the existence matrix (scripts/features.mjs)
#   api/projects.json   the owner's related public projects, from the GitHub API
#                       (scripts/projects.mjs; GITHUB_TOKEN when set, SIG_PROJECTS_FIXTURE offline)
#   api/webmcp.json     the WebMCP tools (scripts/api.mjs webmcp, from site/api/webmcp.json)
# and scripts/api.mjs refuses a build whose api/ files and documented paths differ.
# scripts/page.mjs then renders index.html (the features grid, the project cards and the tool
# and API tables) and llms.txt from those files. Ask SIG (site/src/ask.js) answers from
# api/knowledge.json with assets/sig_core.wasm (scripts/wasm.sh); site/src/tools.js registers
# the WebMCP tools through site/src/webmcp.js; site/src/landing.js draws the existence heatmap
# through site/src/viz.js.
#
# SIG_SITE_PREBUILT=<dir> is for a local preview on a machine that cannot build Rust: it copies
# <dir>/sig_core.wasm and <dir>/knowledge.json instead of running scripts/wasm.sh and
# scripts/knowledge.sh, and the page names the commit those records were built from (a commit
# argument must equal it). CI never takes this path: it is refused when CI or GITHUB_ACTIONS is
# set, so every deployed page builds both itself.
set -eu
cd "$(dirname "$0")/.."
out="${1:-_site}"
prebuilt="${SIG_SITE_PREBUILT:-}"
if [ -n "$prebuilt" ]; then
  if [ -n "${CI:-}" ] || [ -n "${GITHUB_ACTIONS:-}" ]; then
    echo "site.sh: SIG_SITE_PREBUILT is for a local preview; CI builds sig_core.wasm and" \
      "api/knowledge.json itself" >&2
    exit 2
  fi
  for f in sig_core.wasm knowledge.json; do
    test -f "$prebuilt/$f" || { echo "site.sh: SIG_SITE_PREBUILT=$prebuilt has no $f" >&2; exit 2; }
  done
  read_commit='process.stdout.write(String(JSON.parse(fs.readFileSync(process.argv[1])).commit))'
  built="$(node -e "const fs = require('fs'); $read_commit" "$prebuilt/knowledge.json")"
  commit="${2:-$built}"
  if [ "$commit" != "$built" ]; then
    echo "site.sh: the prebuilt knowledge.json is from $built, not $commit" >&2
    exit 2
  fi
else
  commit="${2:-$(git rev-parse HEAD)}"
fi
echo "$commit" | grep -Eqx '[0-9a-f]{40}' \
  || { echo "site.sh: '$commit' is not a 40-hex commit" >&2; exit 2; }
for f in flowbite/dist/flowbite.min.js echarts/dist/echarts.min.js; do
  test -f "site/node_modules/$f" \
    || { echo "site.sh: run 'yarn --cwd site install --frozen-lockfile' first" >&2; exit 2; }
done
short="$(echo "$commit" | cut -c1-7)"
rm -rf "$out"
mkdir -p "$out/assets" "$out/api"
cp site/node_modules/flowbite/dist/flowbite.min.js "$out/assets/flowbite.min.js"
cp site/node_modules/echarts/dist/echarts.min.js "$out/assets/echarts.min.js"
# The page's scripts: Ask SIG and the core it shares with the WebMCP tools (webmcp.js, tools.js),
# the landing's interactivity and its one chart layer.
for f in core.js ask.js webmcp.js tools.js viz.js landing.js; do
  cp "site/src/$f" "$out/assets/$f"
done
# Ask SIG's core and records, built and proved in Node by scripts/wasm.sh and scripts/knowledge.sh.
if [ -n "$prebuilt" ]; then
  cp "$prebuilt/sig_core.wasm" "$out/assets/sig_core.wasm"
  cp "$prebuilt/knowledge.json" "$out/api/knowledge.json"
else
  scripts/wasm.sh
  cp dist/sig_core.wasm "$out/assets/sig_core.wasm"
  scripts/knowledge.sh "$commit" "$out/api/knowledge.json"
fi
echo "$commit" > "$out/revision.txt"
printf '{"status":"ok","commit":"%s"}\n' "$commit" > "$out/api/health.json"
cp site/api/openapi.json "$out/api/openapi.json"
node scripts/features.mjs "$out/api/features.json" "$commit"
node scripts/projects.mjs "$out/api/projects.json"
node scripts/api.mjs webmcp site/api/webmcp.json site/api/openapi.json > "$out/api/webmcp.json"
node scripts/api.mjs check "$out"
node scripts/page.mjs site/index.html "$out" "$commit"
scripts/tailwind.sh --input=site/src/site.css --output="$out/assets/site.css" --minify
touch "$out/.nojekyll"
echo "site.sh: built $out from $short"
