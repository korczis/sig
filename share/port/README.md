# The port ledger

SIG is moving from the Elixir/Phoenix application under `lib/` to the Rust workspace under
`crates/`, in waves ([ADR 0004](../../.ai/repo/adrs/0004-sig-ports-the-elixir-application-to-rust-in-waves-the-port-ledger-is-derived.md)).
The ledger that tracks that move is derived, never typed:

- [`map.yaml`](map.yaml) holds the plan as **rules only**: module globs, mapped to a target,
  a wave and a reason. It never lists modules.
- `sig port status` scans `lib/**/*.ex` for the modules, their owned lines and the module names
  their code mentions; judges each module's reachability from the map's roots; reads the port
  markers in `crates/<crate>/src/**/*.rs`; and sums everything per area, per wave and in total.

```sh
sig port status                      # the table, in wave order, with the totals
sig port status --json               # the ledger as JSON on stdout
sig port status --out site/port.json # the ledger written to a file (for the Pages site)
sig port status --check              # exit 10 on an unmapped module or a false port claim
just sig-port                        # the same check from the repository root
```

Options: `--root DIR` (default: `$SIG_ROOT`, else this repository), `--map FILE` (default:
`<root>/share/port/map.yaml`). Exit codes: 0 done, 10 `--check` failed, 2 usage or map error.

## Rules (`map.yaml`)

| Key | Meaning |
| --- | --- |
| `sources` | `elixir` (scanned for `**/*.ex`), `templates` (extensions read for module mentions only), `rust` (the workspace holding `<crate>/src`). |
| `roots.modules` | Module globs that run without being named: the OTP application, endpoint, router, every Mix task. |
| `roots.files` | Path globs outside `lib/` whose every module mention is a root (`config/*.exs`, release scripts). |
| `roots.dynamic` | Modules reached by run-time discovery: a module glob plus a regular expression the module's file must match, with the reason. |
| `waves` | `wave`, `title`, `goal`. |
| `areas` | `id`, `title`, `modules` (globs), `target`, `wave`, `reason`, optional `reachable`. |

A module belongs to the **first** area, in file order, whose globs match it and whose
`reachable` filter (when set) equals the module's reachability. In a glob, `**` is zero or
more whole segments (`Sig.OSINT.**` matches `Sig.OSINT` and everything under it) and `*` stays
within one segment (`SigWeb.*HTML`).

Targets (`target.kind`):

| Kind | Fields | Evidence crate |
| --- | --- | --- |
| `crate` | `crate`, optional `module` | `crate` |
| `cli` | `command` (`sig llm`), optional `crate` | `crate`, default `sig-cli` |
| `static-site` | `crate`, `page` (`/osint/`) | `crate` |
| `drop` | none; `reason` says why | none |

Drop reasons used: **business-plan prose** (moduledocs over stub logic, reached by nothing),
**dead code** (derived: the `dead-code` area takes every module no root reaches, with
`reachable: false`), **Elixir-only governance** (tasks that judge `.ex` files, Mix notation,
Phoenix routes or ExUnit), **owned elsewhere** (Majordomus owns decisions, changelog, versions,
commits), **dormant host** (Fly.io, GitLab; ADR 0003), and the **Phoenix runtime** itself,
retired in the last wave.

## Port markers

A module is **ported** when a Rust source in its area's evidence crate claims it:

```rust
//! port: Sig.OSINT.ProviderRegistry
//! port: Sig.OSINT.Providers.**, Sig.OSINT.Provider
```

The marker is a `//!` or `///` comment whose text starts with `port:`, followed by one or more
module globs separated by commas or spaces. It counts only in
`crates/<crate>/src/**/*.rs`, only in the crate the area targets, and only in a file that holds
a Rust item outside comments (`fn`, `struct`, `enum`, `trait`, `impl`, `mod`, `type`, `const`,
`static`).

## Statuses

| Status | Module | Area |
| --- | --- | --- |
| `dropped` | its area's target is `drop` | the target is `drop` |
| `ported` | a valid marker claims it | every module is ported |
| `in-progress` | the target is started: its crate exists (`<rust>/<crate>/Cargo.toml`) and, when the target names a module (`module`, or a cli command's subcommand: `sig dev doctor` -> `dev`), `src/<module>.rs` or `src/<module>/mod.rs` exists | some module is ported, or the target is started |
| `todo` | none of the above | none of the above |
| `empty` | never | its globs match no scanned module (a warning: delete the rule once its Elixir is gone) |

`--check` fails (exit 10) when a module matches no area (`unmapped`), when a marker claims a
module whose area drops it, when a marker sits in another crate than the area's evidence crate,
or when a marker's file holds no Rust item. A marker matching no module is a warning (its Elixir
may have been deleted). `cargo test` runs the check on this repository
(`crates/sig-cli/tests/port.rs`), so new Elixir code cannot appear unmapped.

## Ledger JSON (`sig.port.ledger/v1`)

Deterministic: sorted, no clock, the same tree gives the same bytes. Percentages are numbers
with one decimal.

```text
{
  schema: "sig.port.ledger/v1",
  sources: { map, elixir, rust },                  // paths, relative to the root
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
  check: { ok, failures: [string], warnings: [string] }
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
- **`/port/` page:** one row per `areas[]` grouped by `wave`: `id`, `title`, `target_label`,
  `status`, `counts.modules`, `counts.lines`, `counts.done_percent`, `reason`, plus
  `counts.unreachable` as the drop proposals; the module drill-down from `modules[]` filtered
  by `area`, linking `file:line` and `evidence`; `check.failures` and `check.warnings` shown
  as they are.
