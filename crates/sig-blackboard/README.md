# sig-blackboard

SIG's Blackboard (ADR-0010, ADR-0058), ported from the Elixir `Blackboard.*` modules to Rust.
Pure: no I/O, no clock, no randomness. Every call that needs the time takes it (`now`, Unix
milliseconds), so the same requests give the same answers natively, in wasm32 and on a WAL
replay.

## What it holds

| Module | Ported from | What it does |
| --- | --- | --- |
| `envelope` | `Blackboard.Envelope` | id, blackboard id, meta, value; `create`, `update_value` (revision + 1), `update_meta`, TTL expiry, `address`, tags, `validate` with the Elixir reason codes |
| `doc` | `Blackboard.Types`, `Core.Ets.normalize_doc/2` | the stored document (`id`, `bb_id`, `ns`, `kind`, `meta`, `value`, `indexes`, `refs`, `seq`, `inserted_at`), normalisation of a written map, the in-core filters |
| `store` | `Blackboard.Storage`, `Storage.Ets` (documents) | the store trait and `MemoryStore`: upsert keeps `seq` and `inserted_at`, sequence numbers per `(ns, bb_id)`, expired documents unseen, bounded oldest-first match (`since_seq`: the first `limit` after it, else the latest `limit`) |
| `log` | `Storage.Ets` (message log), `Sig.Blackboard` | `emit`/`fetch` per `(ns, topic)`, hot cache of 200, fetch cap 500, TTL garbage collection; keyed values (`write`, `read`, `delete` by `null` tombstone) |
| `wal` | `Blackboard.Wal`, `Wal.Memory` | append-only, seq from 1, inclusive replay window, explicit idempotency keys, a SHA-256 hash chain (`sum`) checked by `integrity` and `parse`; JSON Lines |
| `bus` | `Blackboard.Bus`, the PubSub adapter | subscriptions by topic glob and/or namespace glob, per-subscriber FIFO inboxes (newest 1000 kept, drops counted), `expire` events from garbage collection |
| `policy` | `Blackboard.Policy` (contract only in Elixir) | rules as data: subjects, actions, `ns`, `bb` globs, `${subject}`, first match wins, `default`; `forbidden` with a coded reason; match results shaped, never broadened |
| `project` | `Encodable`, `Searchable`, `Projectable`, `Identifiable` (contracts only in Elixir) | canonical JSON and content hash, index fields and tags, in-core text search, search-index and graph projections, projections declared as data, id forms |
| `board` | `Blackboard.Core.Ets` | policy, then WAL, then store, then bus; `put`, `get`, `update` (CAS on `precondition_rev`, one-level merge), `delete`, `find`, `list` (pagination of `ApiService.page/3`), `search`, `subscribe`, garbage collection, `from_wal`/`rebuild` |
| `facade` | `Blackboard` (module) | `post_message`, `post_task`, `claim_task`, `update_agent_status`, `active_agents` |
| `ops` | `Blackboard.ApiService` (as a JSON surface) | every operation behind one JSON request: `bb.*` |

A board without a policy is open, as the application's `policy: nil` is.

Behaviour as data, under `share/blackboard/`:

- `policy.yaml`: the example policy (owner does everything, an agent writes only its own
  namespace and claims tasks, everyone reads), applied by `sig bb` unless
  `$SIG_HOME/blackboard/policy.yaml` replaces it.
- `projections.yaml`: projections declared as filters plus field paths (a task board, agent
  status, a timeline).
- `projections.rhai`: optional projection rules as a Rhai `project(doc)` function, run by
  the host (`sig bb project`), not by this crate, which stays free of a script engine.

## The `bb.*` operations

sig-core's `eval(json)` routes every `bb.*` request here, natively and through the wasm32 C
ABI, so a browser tab runs a live blackboard: boards are named (`board`, default `default`)
and live as long as the module. Common fields: `now` (the board's clock is reused when
absent; it never moves backwards) and `as` (the acting subject, default `anonymous`). A
refused operation answers `{"ok": false, "error": <code>, "ctx": {...}}`; a malformed
request is an error.

`bb.contract` lists every operation and the contract version (`sig.blackboard/1`). The
list is `OPS` in `src/ops.rs`; it is not repeated here.

Filters are one-key objects: `{"ns": "chat"}`, `{"kind": "task"}`, `{"bb_id": "b"}` (alias
`topic`), `{"tags_in": ["a"]}`, `{"index": ["author", "alice"]}`,
`{"index_in": ["status", ["a", "b"]]}`, `{"since_seq": 2}`. Unknown filters are ignored.

## The host: `sig bb`

`crates/sig-cli/src/bb.rs` runs the blackboard over a file-backed WAL,
`$SIG_HOME/blackboard/<board>.wal.jsonl`: `put`, `get`, `update`, `delete`, `list`,
`search`, `project`, `tail` (`--follow`), `replay`, `verify`, `repair`, `stats`. See
`crates/README.md`; `crates/sig-cli/tests/bb.rs` proves it on the real binary.

## Parity

`tests/parity.rs` ports the Elixir suites module by module (`test/blackboard/core_test.exs`,
`test/blackboard/integration_test.exs`, `test/sig/blackboard_keyed_api_test.exs`,
`test/sig/blackboard_property_test.exs`, `test/sig/blackboard/message_log_test.exs`,
`test/blackboard_regression_test.exs`): same inputs, same observable results. Count them with
`cargo test -p sig-blackboard --test parity`. `tests/behaviour.rs` covers what Elixir declared
and never built, or what the port adds: the shipped policy and projections, policy shaping,
bus scoping and inbox bounds, TTL expiry events, search ranking, projections, id forms and a
WAL replay that reproduces a board exactly.

Left out, being Elixir plumbing: GenServer start and restart (a restart is a WAL replay
here), ETS table types, telemetry events, keyword-list versus map options
(`test/blackboard_opts_fix_test.exs` tests only that conversion), adapter modules passed as
values (`init/1` with a missing adapter cannot be written in Rust), sinks (no sink exists),
`hot_swap` (BEAM code loading), and timing SLOs. `test/blackboard/compliance_test.exs` is
commented out in the Elixir tree.

## Port ledger

Every module of the ported Elixir area carries a port marker (`//! port: <module>`) in the
file that replaces it, so `sig port status` reports the `blackboard` area ported:
`Blackboard.Envelope` (`envelope`), `Types` (`doc`), `Storage` and `Storage.Ets` (`store`),
`Sig.Blackboard` (`log`), `Wal` and `Wal.Memory` (`wal`), `Bus` (`bus`), `Policy`
(`policy`), the protocols `Encodable`, `Searchable`, `Projectable` and `Identifiable`
(`project`), `Core`, `Core.Ets`, the `Api` contract and `Server` (`board`), and the
`Blackboard` facade (`facade`).

The rest of the namespace is judged in `share/port/map.yaml`, each with its reason:
`ApiService` and `Api.Behaviour` (the HTTP/SSE service layer) move to wave 3 with the
controller, as tools of `sig mcp`; `Behaviour`, `Schema`, `Sink` and `Renderable` are
dropped as contracts nothing implements; `Telemetry` is dropped with the BEAM node's
dashboards; `EnhancedServer`, the owner's unfinished work in progress, is dropped from the
port and its Elixir file left alone.

Where the port differs on purpose: a refused document never reaches the WAL (the Elixir core
appended before storage refused it); `get` authorises against the found document rather
than an unknown board; `content_hash` is computed from the value instead of left empty; ids
are generated from the clock and the next WAL seq, not from random bytes.

## Verify

```sh
cargo test -p sig-blackboard
./scripts/wasm.sh   # the bb.* cases in scripts/wasm-check.mjs, in Node
```
