#!/bin/sh
# Build the SIG page for GitHub Pages into the given directory (default _site):
#   scripts/site.sh [out] [commit]
# The stylesheet is site/src/site.css compiled by the tailwind CLI that .tailwind-version pins
# (scripts/tailwind.sh); Flowbite's JS comes from site/node_modules (`yarn --cwd site install`).
# revision.txt and api/health.json name the commit the page was built from, so a production
# check can tell which build Pages serves. api/ is the static JSON API: api/openapi.json
# (site/api/openapi.json) describes every file under api/, api/knowledge.json is this repository's
# own public .ai layer at the commit (scripts/knowledge.sh, which needs cargo), and
# scripts/api.mjs refuses a build whose api/ files and documented paths differ. Ask SIG
# (site/src/ask.js) answers from api/knowledge.json with assets/sig_core.wasm (scripts/wasm.sh).
set -eu
cd "$(dirname "$0")/.."
out="${1:-_site}"
commit="${2:-$(git rev-parse HEAD)}"
echo "$commit" | grep -Eqx '[0-9a-f]{40}' || { echo "site.sh: '$commit' is not a 40-hex commit" >&2; exit 2; }
test -f site/node_modules/flowbite/dist/flowbite.min.js \
  || { echo "site.sh: run 'yarn --cwd site install --frozen-lockfile' first" >&2; exit 2; }
short="$(echo "$commit" | cut -c1-7)"
rm -rf "$out"
mkdir -p "$out/assets" "$out/api"
scripts/tailwind.sh --input=site/src/site.css --output="$out/assets/site.css" --minify
cp site/node_modules/flowbite/dist/flowbite.min.js "$out/assets/flowbite.min.js"
# Ask SIG: the page's script and the core it runs, built and proved in Node by scripts/wasm.sh.
scripts/wasm.sh
cp dist/sig_core.wasm "$out/assets/sig_core.wasm"
cp site/src/ask.js "$out/assets/ask.js"
sed -e "s/{{commit}}/$commit/g" -e "s/{{commit_short}}/$short/g" site/index.html > "$out/index.html"
if grep -q '{{' "$out/index.html"; then
  echo "site.sh: index.html keeps a placeholder" >&2
  exit 1
fi
echo "$commit" > "$out/revision.txt"
printf '{"status":"ok","commit":"%s"}\n' "$commit" > "$out/api/health.json"
cp site/api/openapi.json "$out/api/openapi.json"
scripts/knowledge.sh "$commit" "$out/api/knowledge.json"
node scripts/api.mjs check "$out"
touch "$out/.nojekyll"
echo "site.sh: built $out from $short"
