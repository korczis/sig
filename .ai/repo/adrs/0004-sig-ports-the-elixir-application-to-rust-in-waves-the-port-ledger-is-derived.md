---
schema: adr/v1
id: adr-0004
kind: adr
title: SIG ports the Elixir application to Rust in waves; the port ledger is derived
status: accepted
date: 2026-12-11
tags:
  - architecture
  - migration
  - deploy
provenance:
  origin: authored
---

# 4. SIG ports the Elixir application to Rust in waves; the port ledger is derived

## Context

ADR 0001 made SIG Rust, wasm32 and Rhai ("no more elixir for this"), but the older
Elixir/Phoenix application stayed beside the Rust workspace: about 740 files under `lib/`
(the OSINT providers alone are over 500), a supervision tree, a router with LiveView pages, an
`/api` scope and more than fifty Mix tasks. ADR 0003 then made GitHub Pages the only deploy
target, so the Phoenix application has no host.

On 2026-12-11 the owner ordered, verbatim: "vse portuj z elixir -> rust, deploy sig, over, ze
serviruje" (port everything from Elixir to Rust, deploy SIG, verify that it serves). The
owner's standing rules add two constraints: everything is derived, never hand-typed, and every
capability is visible on the product's landing page.

A plan written as prose would go stale on the first commit, and a hand-kept checklist of
modules would miss new ones. Many modules under `lib/sig/` also read like business plans in
their moduledocs, and some are reached by nothing at all; porting them would be waste.

## Decision

1. **Waves.** The port runs in five waves, each declared in `share/port/map.yaml` with its
   goal: (1) the data core and the Pages site generator (OSINT, blackboard, `sig-site`);
   (2) LLM access and agents; (3) every web surface on Pages (LiveView pages become static or
   wasm pages, the read API a generated JSON API with OpenAPI on Pages, the write and stream
   API a stdio MCP server, live LLM surfaces a `sig` subcommand); (4) the governance Mix tasks
   that still matter become `sig` subcommands; (5) the Phoenix runtime is retired.
2. **The plan is rules, the ledger is derived.** `map.yaml` maps module globs to a target (a
   crate, a `sig` subcommand, a Pages page, or `drop` with a reason) and a wave; it never lists
   modules. `sig port status` scans `lib/**/*.ex` for modules, owned lines and mentions, and
   writes the ledger (`--json`, schema `sig.port.ledger/v1`) that the Pages site renders as
   the landing's "Port to Rust" section and a `/port/` page.
3. **Evidence, not claims.** A module is ported only when a marker
   `//! port: <module glob>` sits in a source of its area's target crate that holds Rust code.
   `sig port status --check` fails on a module that matches no area, on a marker in the wrong
   crate, on a marker claiming a dropped module, and on a marker without code; `cargo test`
   runs that check on this repository, so new Elixir code cannot appear unmapped.
4. **Drop rules.** A module is dropped, not ported, when it is
   - unreachable: reached from no root (the supervision tree of `Sig.Application`, the
     endpoint and router, a Mix task, configuration, a release script, run-time discovery)
     nor from any module those reach. This rule is itself derived (`reachable: false`), so a
     module that becomes reachable leaves it, and a dead one joins it, without an edit. The
     areas being ported now (OSINT, blackboard) come before it, so their dead modules are
     reported as drop proposals (`unreachable`) for their porters to judge;
   - business-plan prose: moduledocs over stub logic that nothing runs;
   - Elixir-only governance (file naming, Mix task notation, Phoenix route and ExUnit
     coverage), work owned elsewhere (Majordomus owns decisions, changelog, versions and
     commits), or a dormant host (Fly.io, Gigalixir, GitLab; ADR 0003);
   - the BEAM and Phoenix runtime (application, endpoint, router, Ecto repo, telemetry, plugs),
     which exists only to serve a node.
5. **Retirement.** The Phoenix application is retired, and `lib/`, `mix.exs` and the Elixir
   tests deleted, once its last live surface is in Rust or wasm on Pages: when every area of
   waves 1 to 4 is `ported` or `dropped`. A rule whose globs match nothing afterwards is
   reported `empty` and deleted.

## Alternatives rejected

- A prose migration plan or a hand-kept module checklist: stale on the first commit, and
  blind to new modules.
- Porting module by module without a reachability judgement: dead code and business-plan
  modules would be rewritten for nothing.
- Counting a port as done when the target crate exists: a crate is a start, not evidence. A
  started target makes its modules `in-progress`; only a marker over real code makes them
  `ported`.

## Consequences

- Progress is a number anyone can recompute: `sig port status` gives the same bytes for the
  same tree, and the Pages site shows it.
- Porters add a marker beside the Rust code they write; a marker in the wrong crate or over
  an empty file fails the check, so the number cannot be inflated by a claim.
- Dropped lines count toward "done" as soon as the map drops them, because nothing is owed for
  them; they leave the tree with the Phoenix application in wave 5. The ledger reports ported
  and dropped percentages separately so the two are never confused.
- The reachability judgement is a static reading of the source (aliases, nested modules,
  router scopes, templates). It over-approximates (a module named in a plain string counts as
  reached), which errs toward porting rather than dropping; dynamic dispatch that it cannot
  see is declared as a `roots.dynamic` rule with the file pattern that proves it.
