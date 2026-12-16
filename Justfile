# SIG: the owner's private receptionist (Rust, wasm32, Rhai). `just` lists the recipes.
set shell := ["bash", "-euo", "pipefail", "-c"]

default:
    @just --list

# Formatting, lints, tests and the wasm proof: what a change to crates/ must pass
verify:
    cargo fmt --all --check
    cargo clippy --all-targets --quiet -- -D warnings
    cargo test --quiet
    ./scripts/wasm.sh

# Core unit tests, federation fixtures and the end-to-end runs (real Majordomus, AlgoGlyph)
test:
    cargo test

# The wasm32 module of sig-core, proved in Node with the same decisions as the native core
wasm:
    ./scripts/wasm.sh

# The release binary on PATH
install:
    cargo install --path crates/sig-cli --locked

# Configuration, capability integrity and every intent's step graph
check:
    cargo run --quiet -p sig-cli -- check

# SIG Dev Federation: read-only inventory of ~/dev into the private registry, then the doctor
dev-scan:
    cargo run --quiet --release -p sig-cli -- dev scan
    cargo run --quiet --release -p sig-cli -- dev doctor

# The knowledge base: every .ai/repo layer under the configured roots into the private index
know-scan:
    cargo run --quiet --release -p sig-cli -- know scan
    cargo run --quiet --release -p sig-cli -- know layers

# Ask the knowledge base: the top facts with the file each comes from, bounded by the audience
ask question audience="public":
    cargo run --quiet --release -p sig-cli -- ask "{{question}}" --audience "{{audience}}"

# The knowledge base as an MCP server over stdio, bounded by the audience
mcp audience="public":
    cargo run --quiet --release -p sig-cli -- mcp --audience "{{audience}}"

# The site for GitHub Pages (every page, its cards, sitemap, static API), built into _site/; needs
# rsvg-convert (brew install librsvg) for the Open Graph cards
site:
    yarn --cwd site install --frozen-lockfile --non-interactive
    ./scripts/site.sh _site

# The site built (scripts/links.mjs judges it), the builders' tests at 100 % coverage, and the
# Playwright suite in e2e/ against :8099: every route, the landing, Ask SIG, WebMCP, Alpine
site-check: site
    #!/usr/bin/env bash
    set -euo pipefail
    node --test --experimental-test-coverage \
      --test-coverage-include='scripts/*.mjs' --test-coverage-include=site/src/webmcp.js \
      --test-coverage-include=site/src/search.js \
      --test-coverage-exclude='scripts/*.test.mjs' --test-coverage-exclude=scripts/wasm-check.mjs \
      --test-coverage-lines=100 --test-coverage-branches=100 --test-coverage-functions=100 \
      'scripts/*.test.mjs'
    python3 -m http.server -d _site 8099 >/dev/null 2>&1 &
    server=$!
    trap 'kill "$server"' EXIT
    for _ in $(seq 1 20); do curl -fsS http://127.0.0.1:8099/ >/dev/null && break; sleep 0.5; done
    cd e2e
    yarn install --frozen-lockfile --non-interactive
    BASE_URL=http://127.0.0.1:8099/ EXPECTED_SHA="$(git rev-parse HEAD)" yarn test

# Every gate that needs no build, with each self-test (README.md, Gates); also coverage, published
gates:
    node scripts/gates/existence.mjs
    node scripts/gates/existence.mjs --self-test
    bash scripts/gates/docs.sh
    bash scripts/gates/docs.sh --self-test
    bash scripts/gates/coverage.sh --self-test
    bash scripts/gates/published.test.sh
    bash scripts/runner.sh --self-test
    bash scripts/gates/delivery.sh
    bash scripts/gates/delivery.sh --self-test
    python3 scripts/gates/ci-runs-once.py --worktree .
    python3 scripts/gates/ci-runs-once.py --self-test
    python3 scripts/gates/rules-resolve.py .
    python3 scripts/gates/rules-resolve.py --self-test
    node scripts/readme.mjs --check
    node scripts/readme.mjs --self-test
    node scripts/gates/markdown.mjs
    node scripts/gates/markdown.mjs --self-test
    node scripts/gates/site-audit.mjs --self-test
    bash scripts/gates/surfaces.sh --self-test

# site-audit of a fresh build under /sig/ against its baseline, then the planted defects (Chromium)
site-audit: site
    yarn --cwd e2e install --frozen-lockfile --non-interactive
    node scripts/gates/site-audit.mjs --build _site
    node scripts/gates/site-audit.mjs --self-test --build _site

# Rewrite every derived region of the public Markdown (figures, tables, counts) from the data
readme:
    node scripts/readme.mjs

# Refuse a stale derived region or a tool table that misses a tool (the gate readme)
readme-check:
    node scripts/readme.mjs --check

# The privacy gate: gitleaks over HEAD and origin's branches, then its self-test (needs gitleaks)
privacy:
    bash scripts/gates/privacy.sh
    bash scripts/gates/privacy.sh --self-test

# Line coverage per crate (cargo llvm-cov) against its floor in scripts/gates/coverage-baseline.json
coverage:
    CARGO_INCREMENTAL=0 cargo llvm-cov --workspace --locked --json --summary-only \
      --output-path target/coverage.json
    bash scripts/gates/coverage.sh target/coverage.json

# Is HEAD (or the given commit) on main, served by production and verified there? 0, 10 or 12
published head="HEAD":
    bash scripts/gates/published.sh {{head}}
