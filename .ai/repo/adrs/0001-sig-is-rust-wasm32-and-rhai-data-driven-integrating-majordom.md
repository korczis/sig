---
schema: adr/v1
id: adr-0001
kind: adr
title: SIG is Rust, wasm32 and Rhai, data-driven, integrating Majordomus and AlgoGlyph through their own surfaces
status: proposed
date: 2026-12-10
tags:
  - architecture
  - integration
provenance:
  origin: authored
---

# 1. SIG is Rust, wasm32 and Rhai, data-driven, integrating Majordomus and AlgoGlyph through their own surfaces

## Context

The owner ordered on 2026-12-10, verbatim: "cely to ted okamzite predelej na rust/wasm/rhai -
presne jako majordomus.dev ... a do budoucna at se to da integrovat vzajemne, zapamatuj si pres
.ai, no more elixir for this, small single purposed derived/infered/dynamic/generic/data-driven/
rhai-powered". A first slice had been started in Elixir; it was discarded unfinished. The Rust workspace was
built in a scratch repository and then merged, with its history, into this repository's root
(`Cargo.toml`, `crates/`, `share/`, `scripts/wasm.sh`), beside the older Phoenix application,
which it does not depend on.

Majordomus (`apps/majordomus-core`, `apps/majordomus-cli`) and AlgoGlyph (`crates/*`) already
share one shape: a portable `rlib` core asked for a wasm32 `cdylib` with
`cargo rustc --crate-type cdylib`, a C ABI without a binding generator
(alloc / eval / free, a framed `[status][len LE][bytes]` answer, a contract version), a host
CLI, and behaviour declared as data plus Rhai. SIG has to integrate with both, and later be
integrated by them.

## Decision

- SIG is Rust: `crates/sig-core` (pure, no I/O, native and wasm32 through `eval(json)` and the
  `sig_*` C ABI) and `crates/sig-cli` (the `sig` host). No Elixir, no other runtime.
- Behaviour is data plus Rhai: an intent is `share/intents/<kind>.yaml` (requested domains,
  output, Majordomus task and scope, steps with dependencies) and `<kind>.rhai` (one function
  per step). A new intent needs no Rust change.
- SIG consumes the other two through their own public surfaces and never reimplements them:
  the `majordomus` CLI for task governance (start, finish with a verification command, in the
  private ledger repository), and the AlgoGlyph MCP server over stdio for algorithms
  (`algoglyph_topological-sort` orders an intent's steps; SIG verifies every answer
  independently and checks the install manifest's digests first).
- The policy lives in the host functions the Rhai engine calls, so a script orders work but
  cannot bypass a read or flow decision.

## Alternatives rejected

- Elixir, inside the existing `sig` Phoenix application or as a standalone mix project: a
  second runtime beside the two platforms SIG integrates with, and no wasm32 path.
- Linking Majordomus or AlgoGlyph crates directly: couples SIG to their internals; their CLI
  and MCP surfaces are the contracts they keep stable.

## Consequences

- SIG's core can run in a browser next to AlgoGlyph's lab module and Majordomus's core.
- Mutual integration has a defined seam: Majordomus or AlgoGlyph can call `sig_eval` (wasm32)
  or `sig` (CLI), as SIG calls theirs.
- Every intent is reviewable as data; every run leaves a Majordomus task and an evidence file.
