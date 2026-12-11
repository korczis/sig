#!/bin/sh
# Build sig-core as the wasm32 module (the majordomus-core / algoglyph-kernels pattern: an rlib
# crate asked for a cdylib) and prove it in Node: the same policy decisions as the native tests.
set -eu
cd "$(dirname "$0")/.."
command -v cargo >/dev/null || { echo "wasm.sh: cargo is not installed" >&2; exit 2; }
cargo rustc -p sig-core --release --quiet --target wasm32-unknown-unknown --crate-type cdylib
mkdir -p dist
cp target/wasm32-unknown-unknown/release/sig_core.wasm dist/sig_core.wasm
node scripts/wasm-check.mjs dist/sig_core.wasm
