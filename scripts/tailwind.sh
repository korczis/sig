#!/bin/sh
# The tailwind CLI at the version .tailwind-version pins, fetched once from the tailwindcss
# GitHub release (the standalone binary, which ships the typography plugin the site uses) and
# checked against the release's sha256sums.txt, then run with the given arguments.
# `sig site build` compiles the site's stylesheet through it. The CLI is kept under target/, which
# the Pages build caches with the cargo target.
#   scripts/tailwind.sh --input=assets/css/site.css --output=_site/assets/site.css --minify
set -eu
cd "$(dirname "$0")/.."
version="$(tr -d '[:space:]' < .tailwind-version)"
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) target=macos-arm64 ;;
  Darwin-x86_64) target=macos-x64 ;;
  Linux-x86_64) target=linux-x64 ;;
  Linux-aarch64 | Linux-arm64) target=linux-arm64 ;;
  *) echo "tailwind.sh: no tailwindcss build for $(uname -s)-$(uname -m)" >&2; exit 2 ;;
esac
dir="target/tailwind"
bin="$dir/tailwindcss-$version-$target"
if [ ! -x "$bin" ]; then
  command -v curl >/dev/null || { echo "tailwind.sh: curl is not installed" >&2; exit 2; }
  mkdir -p "$dir"
  url="https://github.com/tailwindlabs/tailwindcss/releases/download/v$version"
  curl -fsSL --retry 3 -o "$bin.part" "$url/tailwindcss-$target"
  curl -fsSL --retry 3 -o "$dir/sha256sums-$version.txt" "$url/sha256sums.txt"
  want="$(awk -v f="tailwindcss-$target" '$2 == f || $2 == "./" f || $2 == "*" f {print $1}' \
    "$dir/sha256sums-$version.txt")"
  if command -v sha256sum >/dev/null; then
    got="$(sha256sum "$bin.part" | cut -d' ' -f1)"
  else
    got="$(shasum -a 256 "$bin.part" | cut -d' ' -f1)"
  fi
  if [ -z "$want" ] || [ "$want" != "$got" ]; then
    rm -f "$bin.part"
    echo "tailwind.sh: tailwindcss-$target $version: checksum '$got' is not '$want'" >&2
    exit 1
  fi
  chmod +x "$bin.part"
  mv "$bin.part" "$bin"
fi
exec "$bin" "$@"
