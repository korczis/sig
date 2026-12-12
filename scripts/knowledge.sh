#!/bin/sh
# Write api/knowledge.json: this repository's own public .ai layer at one commit, and nothing else.
#   scripts/knowledge.sh <commit> <out.json>
# The layer comes from git (`git archive <commit> .ai`), never from the working tree, into a fresh
# temporary root that holds only it. `sig know scan` reads that root, and only it, with
# site/api/know.config.yaml as its configuration, which maps this repository to the public domain
# and anything else to personal; scripts/api.mjs then refuses anything but this one public layer.
# Neither ~/dev nor the private $SIG_HOME is read. SIG_BIN names a built sig binary; without it,
# sig-cli is built first.
set -eu
cd "$(dirname "$0")/.."
test $# -eq 2 || { echo "usage: scripts/knowledge.sh <commit> <out.json>" >&2; exit 2; }
commit="$1"
out="$2"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/root/sig" "$tmp/home"
git archive --format=tar "$commit" .ai | tar -x -C "$tmp/root/sig"
# `sig know` reads only the files git lists: every file of the archive, past any ignore rule.
git -C "$tmp/root/sig" init -q
git -C "$tmp/root/sig" add -f -A .ai
cp site/api/know.config.yaml "$tmp/home/config.yaml"
if [ -z "${SIG_BIN:-}" ]; then
  cargo build -q -p sig-cli --locked
  SIG_BIN="${CARGO_TARGET_DIR:-target}/debug/sig"
fi
SIG_HOME="$tmp/home" SIG_SHARE="$PWD/share" "$SIG_BIN" know scan --root "$tmp/root" >/dev/null
node scripts/api.mjs knowledge "$tmp/home/know/index.json" "$commit" > "$out"
