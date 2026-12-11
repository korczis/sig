#!/bin/sh
# share/api/openapi.json: the OpenAPI document of SigWeb.ApiSpec, as the Phoenix app serves it,
# with sorted keys (jq -S), so the Rust site generator (`sig site build`) reads a file instead
# of the BEAM. Regenerate after an API change; CI runs --check, which fails when the checked-in
# file differs from what the code declares. Deleted with the Phoenix API (port wave 3).
#   scripts/openapi.sh           # write share/api/openapi.json
#   scripts/openapi.sh --check   # exit 1 when it is stale
set -eu
cd "$(dirname "$0")/.."
command -v jq >/dev/null || { echo "openapi.sh: jq is not installed" >&2; exit 2; }
target=share/api/openapi.json
tmp="$(mktemp)"
trap 'rm -f "$tmp" "$tmp.json"' EXIT
# The encoder the app's /api/openapi.json uses: OpenApiSpex's Jason encoder drops nil fields.
mix run --no-start --no-compile -e '
  SigWeb.ApiSpec.spec() |> OpenApiSpex.OpenApi.json_encoder().encode!() |> IO.write()
' >"$tmp"
jq -S . "$tmp" >"$tmp.json"
if [ "${1:-}" = "--check" ]; then
  if cmp -s "$tmp.json" "$target"; then
    echo "openapi.sh: $target is current"
  else
    diff -u "$target" "$tmp.json" | head -40 >&2 || true
    echo "openapi.sh: $target is stale: run scripts/openapi.sh and commit it" >&2
    exit 1
  fi
else
  mkdir -p "$(dirname "$target")"
  cp "$tmp.json" "$target"
  echo "openapi.sh: wrote $target"
fi
