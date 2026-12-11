# The port record

SIG moved from the Elixir/Phoenix application under `lib/` to the Rust workspace under
`crates/` in five waves ([ADR 0004](../../.ai/repo/adrs/0004-sig-ports-the-elixir-application-to-rust-in-waves-the-port-ledger-is-derived.md)),
tracked by a ledger derived from the code. When it reached 100 % (every module ported or
dropped) the application was retired ([ADR 0005](../../.ai/repo/adrs/0005-sig-retires-the-phoenix-application-the-port-ledger-becomes-a-record.md)),
and its last ledger became this directory's record:

- [`ledger.json`](ledger.json) is the ledger `sig port status` derived from `lib/` at
  [d76fcddf199d](https://github.com/korczis/sig/tree/d76fcddf199df11e60d112683da19c62a6c504f9/lib), written by
  `sig port freeze --commit d76fcddf199d` with the commit and the browser routes of the retired
  router. 792 modules in 738 files, 126,269 lines: 54.2 % ported, 45.8 % dropped with a reason.
- The rules it was derived from, [`map.yaml`](https://github.com/korczis/sig/blob/d76fcddf199df11e60d112683da19c62a6c504f9/share/port/map.yaml)
  (module globs mapped to a target, a wave and a reason), were deleted with `lib/`: every one of
  its 41 rules then matched no module (`empty`), which is the condition ADR 0004 set for
  deleting a rule.

`sig port status` reads the record (`--record FILE`, default `<root>/share/port/ledger.json`)
and judges it again against the tree:

```sh
sig port status            # the table, in wave order, with the totals
sig port status --json     # the record, with this tree's markers, evidence and check
sig port status --check    # exit 10 when the check fails
just sig-port              # the same check from the repository root
```

`--check` fails (exit 10) when:

- a module the record calls `ported` is no longer claimed by a port marker over Rust code in its
  area's evidence crate (deleting the Rust port of a module is caught);
- a marker claims a module its area drops, sits in another crate than the area's evidence
  crate, or sits in a file without a Rust item;
- an Elixir source comes back (`lib/**/*.ex`, `mix.exs`);
- the record does not add up (its modules' lines per status are not its totals or an area's
  counts) or is not 100 % done.

A marker that matches no module of the record is a warning (a typo). `cargo test` runs the
check on this repository (`crates/sig-cli/tests/port.rs`). Exit codes: 0 done, 10 `--check`
failed, 2 usage or record error.

Evidence crates (`areas[].target.kind`): `crate` and `static-site` targets name their
`crate`; a `cli` target's crate is its `crate`, default `sig-cli`; a `drop` has none.

## Port markers

A module is **ported** when a Rust source in its area's evidence crate claims it:

```rust
//! port: Sig.OSINT.ProviderRegistry
//! port: Sig.OSINT.Providers.**, Sig.OSINT.Provider
```

The marker is a `//!` or `///` comment whose text starts with `port:`, followed by one or more
module globs separated by commas or spaces. It counts only in
`crates/<crate>/src/**/*.rs`, only in the crate the module's area targets, and only in a file
that holds a Rust item outside comments (`fn`, `struct`, `enum`, `trait`, `impl`, `mod`,
`type`, `const`, `static`).

## Statuses

| Status | Module | Area |
| --- | --- | --- |
| `dropped` | its area's target is `drop` | the target is `drop` |
| `ported` | a valid marker claimed it when the record was frozen, and one still does | every module is ported |

The derived ledger also knew `in-progress`, `todo`, `unmapped` and `empty`; a frozen record has
none of them, since only a done ledger is frozen.

## Ledger JSON (`sig.port.ledger/v1`)

Deterministic: sorted, no clock, the same tree gives the same bytes. Percentages are numbers
with one decimal. `markers`, `modules[].evidence`, `sources` and `check` are derived again from
the tree on every run; everything else is the record.

```text
{
  schema: "sig.port.ledger/v1",
  retired: { elixir_commit, decision },            // the commit whose lib/ was counted, ADR 0005
  sources: { record, elixir, rust },               // paths, relative to the root
  roots: { modules[], files[], dynamic[{modules, contains, reason}], reached: Tally },
  totals: Counts,
  waves: [ { wave, title, goal, areas: [area id], counts: Counts } ],   // by wave number
  areas: [ {
    id, title, wave, reason, status, globs[], started,
    target: { kind, crate?, module?, command?, page? },
    target_label,                                  // "crate sig-osint", "cli `sig llm`", "site /osint/ (sig-site)", "drop"
    counts: Counts
  } ],                                             // in map order
  markers: [ { file, line, crate, glob, matches, has_code } ],
  modules: [ { module, file, line, lines, area|null, status|null, reachable, evidence? } ],
  routes: [ { path, module } ],                    // the Phoenix router's browser routes
  check: { ok, failures: [string], warnings: [string] }   // judged again on every run
}

Tally  = { modules, lines }
Counts = { modules, files, lines,
           todo: Tally, in_progress: Tally, ported: Tally, dropped: Tally, unmapped: Tally,
           unreachable: Tally,             // mapped to a port target, yet reached by no root
           done_percent,                   // (ported + dropped) lines / lines
           ported_percent, dropped_percent }
```

What the Pages site reads:

- **Landing, "Port to Rust" section:** `totals.done_percent` (the headline),
  `totals.ported_percent` and `totals.dropped_percent` (the two parts of one progress bar),
  `totals.lines` and `totals.modules` (the denominator), and per wave `waves[].wave`,
  `waves[].title` and `waves[].counts.done_percent`.
- **`/port/` page:** `retired` (the retirement note, its commit and decision), one row per
  `areas[]` grouped by `wave`: `id`, `title`, `target_label`, `status`, `counts.modules`,
  `counts.lines`, `counts.done_percent`, `reason`, plus `counts.unreachable`; the module
  drill-down from `modules[]` filtered by `area`, linking `file:line` at
  `retired.elixir_commit` and `evidence` at the built commit; `check.failures` and
  `check.warnings` shown as they are.
- **404 page and redirects:** `routes`, each former URL led to the page that replaced its
  module's area.
