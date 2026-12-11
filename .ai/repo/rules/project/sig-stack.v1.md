---
id: project.sig-stack
version: 1
kind: rule
title: SIG is Rust, wasm32 and Rhai, data-driven
description: SIG code is Rust (a pure core shipped natively and as wasm32, a host CLI); behaviour is data plus Rhai; no other runtime.
statement: SIG is written in Rust with its core portable to wasm32, intents are YAML plus Rhai under share/, and no other implementation runtime is introduced.
status: active
class: blocking
depends_on: []
tags: [architecture]
---

# Rationale

ADR 0001. The owner's order (2026-12-10): Rust, wasm32 and Rhai, exactly like Majordomus and
AlgoGlyph, small, single-purpose, derived, generic, data-driven; no Elixir.

# Required behaviour

- `crates/sig-core` stays free of I/O and builds for `wasm32-unknown-unknown`
  (`scripts/wasm.sh` builds it and proves it in Node).
- A new intent is `share/intents/<kind>.yaml` plus `<kind>.rhai`; Rust changes only when a new
  host capability is needed, and then as a host function that enforces the policy itself.
- Majordomus and AlgoGlyph are reached only through their CLI and MCP surfaces.

# Failure behaviour

A reviewer refuses a change that adds another runtime, puts I/O in the core, or hard-codes an
intent in Rust.

# Verification

`just verify` (fmt, clippy, unit and end-to-end tests, the wasm32 proof).
