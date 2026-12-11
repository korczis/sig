---
schema: adr/v1
id: adr-0005
kind: adr
title: SIG retires the Phoenix application; the port ledger becomes a record
status: accepted
date: 2026-12-11
tags:
  - architecture
  - migration
  - deploy
provenance:
  origin: authored
---

# 5. SIG retires the Phoenix application; the port ledger becomes a record

## Context

ADR 0004 ported the Elixir/Phoenix application to Rust in five waves and set the condition
of its retirement (point 5): every area of the derived port ledger `ported` or `dropped`. At
commit `d76fcddf199df11e60d112683da19c62a6c504f9` `sig port status --check` reported it:
792 modules in 738 files, 126,269 lines; 68,390 lines (54.2 %) ported, 57,879 lines (45.8 %)
dropped with a reason, nothing in progress, to do or unmapped; done 100.0 %.

Production was already the static GitHub Pages site (ADR 0003): nothing served the Phoenix
application, and the only parts of the Elixir tree the Pages build still used were ExDoc
(`mix docs`, the API reference under `docs/api/`) and a few facts the site read from `lib/`,
`test/` and `mix.exs` (LiveView route and ExUnit test counts, backend names, the router's
former URLs).

Deleting `lib/` takes away the ledger's input: once it is gone `sig port status` can only
report every rule `empty`, and the landing page and `/port/` would lose the story they tell.

## Decision

1. **Retire the application.** Delete everything that exists only for the BEAM: `lib/`,
   `test/`, `mix.exs`, `mix.lock`, `config/`, `rel/`, `priv/` (none of it is read by the
   site or the crates), the Elixir tool configuration (`.formatter.exs`, `.credo.exs`,
   `.sobelow-conf`), the container and host files of the Phoenix deploy (`Dockerfile`,
   `Dockerfile.optimized`, `docker-compose*.yml`, `docker/`, `.dockerignore`, `fly.toml` and
   `meilisearch-fly.toml` (dormant since ADR 0003, deployed by no workflow), `nix/`,
   `monitoring/`, `.slugignore`), the Mix git hooks, the escripts and livebooks, the Elixir-only
   scripts, the `garden/` study clones and `.gitmodules` (ADR-0008 kept them read-only for the
   Elixir work), the Phoenix asset bundle, the Elixir editor tasks, and the root and `docs/`
   reports that describe only the Elixir implementation. The CI jobs `elixir` and `assets`
   go; the Pages build no longer installs the BEAM.
2. **Replace ExDoc with rustdoc.** The Pages build runs `cargo doc --no-deps --workspace`
   (warnings are errors) and `sig site build` publishes it at `docs/api/` with an index of
   every crate; the site's link checker covers the rustdoc pages too. The quality page reads a
   Cobertura report of the Rust suite (`cargo llvm-cov`, in the `rust` job) instead of
   ExCoveralls; the landing counts Rust tests and crates.
3. **Freeze the ledger.** Before the deletion, `sig port freeze --commit d76fcddf…` wrote the
   done ledger to `share/port/ledger.json` with the commit whose `lib/` it counted and the
   browser routes of the retired router. After the deletion `share/port/map.yaml` reported all
   41 of its rules `empty` (0 modules, 0 lines), so the map was deleted as ADR 0004 point 5
   prescribes, and with it the code that derived a ledger from Elixir sources.
4. **Keep judging the record.** Without a map, `sig port status --check` judges the record
   against the tree on every run (and in `cargo test`): every module it calls ported must still
   be claimed by a port marker over Rust code in its area's crate, markers must not claim
   dropped modules or sit in the wrong crate, no `.ex` file or `mix.exs` may come back, and the
   record must add up and be 100 % done. The site keeps telling the story from the record: the
   landing's port section and `/port/` show its numbers with a retirement note, module rows link
   to their files at the frozen commit, and the 404 page and redirects still lead each former
   URL to the page that replaced it.

## Alternatives rejected

- Keeping `lib/` as a read-only archive: it would keep `mix`, the BEAM and Postgres in every
  developer's way, and git already keeps the tree at the frozen commit, which the record links.
- Deleting the ledger with the map: the landing and `/port/` would lose the one derived account
  of what was ported, what was dropped and why.
- Hand-writing the final numbers into the templates: they were derived for the whole port, and
  the record keeps them derived and checked.

## Consequences

- The repository builds, tests and deploys with Rust, Node and the tailwind CLI only; CI has
  no Mix job, and `.tool-versions` pins only Rust.
- The record's numbers no longer change; its evidence is re-derived on every build, so deleting
  a ported module's Rust code, or a marker claiming a dropped module, fails `sig port status
  --check`.
- Elixir-era documents that stay (the legacy ADRs in `docs/adrs/`, the changelog, the knowledge
  garden, `docs/root/`) are history; their links into the deleted tree point at the frozen
  commit on GitHub.
- A checkout that still holds Elixir work keeps it: git does not delete modified files on a
  merge, it reports them, and the Elixir tree stays readable at the frozen commit.
