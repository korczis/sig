# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this
repository.

SIG is the owner's private receptionist: it answers people about the owner and the owner's
projects from the Majordomus `.ai/` layers of the owner's repositories, keeps public, personal
and client domains apart, and drafts replies the owner sends. It is Rust (`crates/sig-core`,
pure and also wasm32; `crates/sig-cli`, the `sig` host) with behaviour as data plus Rhai under
`share/`. `README.md` says how it works; ADR 0006 under `.ai/repo/adrs/` says what it is.

- `just verify`: cargo fmt, clippy `-D warnings`, the tests, and the wasm32 proof in Node.
- `just gates`: every gate that needs no build (`.ai/repo/ci/gates.yaml`), each with its
  self-test; `just readme` rewrites the derived regions of the public Markdown (figures, tables,
  counts), which the pre-commit hook and the gate `readme` refuse when stale.
- `just site-check`: the GitHub Pages page (`site/`, `scripts/site.sh`) built and checked by
  the Playwright suite in `e2e/`. Node comes from `.node-version`, Rust from `.tool-versions`.
- CI is `.github/workflows/ci.yml`; `pages.yml` deploys `main` to https://korczis.github.io/sig/
  and `verify.yml` checks production in a real browser.

<!-- majordomus:begin 32c8a2522746 f2d9a1017395dba3 -->
# CLAUDE.md

Claude Code bootstrap. The repository's provider-neutral AI context lives under
[`.ai/`](.ai/); nothing specific to Claude is needed here.

Read `README.md`, then [`.ai/README.md`](.ai/README.md), and follow its
discovery protocol: the effective rules under `.ai/repo/rules/` with their
dependencies, the workflows and knowledge the task needs, and never `.ai/local/`.

Before working under a path, run `majordomus context resolve <path>` (or read the
`README.md` chain from `.ai/` down to that directory): each document adds to its
ancestors and the nearest one does not replace them. A provider's own nested-file
loading is an optimisation; the Majordomus resolution is what applies.

This repository is supervised by Majordomus. Run `majordomus context` before working;
the task lifecycle is `.ai/repo/workflows/task-lifecycle.md`; the default profile is
`implementation`. `AGENTS.md` carries the same bootstrap for every
other worker, and a rule that exists in one of these files and not in `.ai/` is a bug.

Linked git worktrees of this repository live at `<repository>-wt/<branch>` — the primary
checkout's sibling named with `-wt`, then the branch name with its hierarchy kept — derived
from git and never chosen or registered; the primary checkout hosts the trunk. Before
implementing, run `majordomus worktree` to see which branch and worktree you are in and
whether that is where the branch belongs; start new work with `majordomus worktree create
<branch>` and continue in the path it prints; bring a misplaced worktree home with
`majordomus worktree migrate` rather than continuing where you are. `majordomus worktree
guard` refuses a feature branch committed elsewhere wherever the pre-commit hook asks it;
the policy's `enforcement` says whether it does, and `majordomus doctor` proves the wiring.
<!-- majordomus:end -->
