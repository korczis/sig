# ADR-0058: Blackboard storage: one working path

## Metadata

- **Status**: Accepted
- **Date**: 2026-12-10
- **Tags**: blackboard, storage, architecture
- **Version**: 1.0.0
- **Impact Level**: High



## Summary

The blackboard keeps **one working path**: the `Blackboard` facade, over
`Blackboard.Core.Ets`, over `Blackboard.Storage.Ets`, with `Blackboard.Wal.Memory` as its
log, all started by the application supervisor (`lib/sig/application.ex`). `Blackboard.Storage.Ets` again implements the
`Blackboard.Storage` behaviour as a document store. `Blackboard.Impl` and the modules only it
or nothing reached (`Sig.Blackboard.Supervisor`, `Sig.Supervisor`, `Blackboard.Storage.Mnesia`,
`Blackboard.GC`) are deleted. This amends [ADR-0010](adr-0010-blackboard-system-architecture.md),
whose layering it keeps.

## Context

Two blackboard APIs existed, and neither worked end to end:

- **`Blackboard.Impl`** called `put_message/3`, `get_message/2`, `delete_message/2`,
  `create_blackboard/1` and `delete_blackboard/1` on its storage backend. No storage module
  defines them, so every `Impl.put` failed with `UndefinedFunctionError`. Its callers were
  LLM interaction logging (`Sig.LLM.Client`, enabled in `config/config.exs`, so every
  `Client.generate` reached it), `Sig.Agents.BasicAgent` and `Sig.Agents.Wrapper`.
- **The facade** (`Blackboard.post_message/3`, `get_message/2`, `claim_task/2`,
  `find_messages/2`, `subscribe/2`) drives `Blackboard.Core.Ets`, which calls the
  `Blackboard.Storage` behaviour (`read`, `upsert`, `delete`, `match`, `apply_event`,
  `reset_from_snapshot`). Commit 2b559fb (2025-09-12) replaced `Blackboard.Storage.Ets`'s
  document store with an ns/topic message log and kept only an `upsert` bridge, which threw
  away the document's `id` and `kind`. From then on `get_message`, `claim_task`, `update` and
  `delete` hit undefined `read`/`delete`, a `kind:` given to `post_message` was lost (so
  `{:kind, ...}` never matched), and the document's id was not the stored one.

What actually runs (evidence):

- `lib/sig/application.ex` starts `Blackboard.Server` and `Blackboard.Storage.Ets`.
  `Blackboard.Server` initialises `Blackboard.Core.Ets` with `Blackboard.Storage.Ets` and
  `Blackboard.Wal.Memory`.
- `Sig.Supervisor` (`lib/sig/supervisor.ex`) is not a child of anything: the application's
  top supervisor only borrows its name. It was the only place naming
  `Sig.Blackboard.Supervisor` (`lib/blackboard/supervisor.ex`), the only supervisor of
  `Blackboard.Impl`.
- `Blackboard.Storage.Mnesia` and `Blackboard.GC` appear only as commented-out children in
  `application.ex`; nothing else references Mnesia storage except `Blackboard.GC`.
- ADR-0010 names the layers (behaviour contract, `Blackboard.Core` orchestration, storage
  backends, PubSub and WAL) and `Blackboard.Storage` as the storage contract. It does not
  designate `Blackboard.Impl`'s storage calls; no ADR does.

## Decision

1. **The facade path is the blackboard.** `Blackboard` -> `Blackboard.Core.Ets` ->
   `Blackboard.Storage.Ets` (+ `Blackboard.Wal.Memory`, PubSub on `Sig.PubSub`).
2. **`Blackboard.Storage.Ets` implements `Blackboard.Storage` again**, restoring the document
   store 2b559fb removed: whole documents keyed by `id`, in a table owned by the storage
   GenServer, next to the append-only message log (`emit/1`, `fetch/3`) that
   `Sig.Blackboard`'s keyed values use. Each new document gets a `seq` within its
   `{ns, bb_id}` and an `inserted_at` (Unix ms); `match/2` filters on `ns`, `kind`,
   `bb_id`/`topic`, `tags_in`, `index`, `index_in` and `since_seq`, honours `limit`, and
   expired documents (`meta.ttl`) are neither read nor matched (GC removes them).
3. **Contracts, made to hold:**
   - `find_messages/2` returns the matching documents as a list, or `{:error, code, ctx}`
     (the `Blackboard.Api` contract and the facade's own examples; the `{:ok, list}` shape
     existed only because of the 2b559fb bridge).
   - `post_message/3` returns the stored document, with `seq` and `inserted_at`, and keeps
     `kind`, `tags`, `indexes` and `ttl`.
   - `Core.Ets.put/2` refuses a map without `:value` and storage refuses an empty id
     (`{:error, :invalid, ctx}`); `Core.Ets.subscribe/2` returns `{:ok, ref}` as
     `Blackboard.Api` requires, and `Blackboard.subscribe/2` keeps returning `:ok`.
   - `limit` reaches storage (`Core.Ets` used to drop it, so every query returned up to 100).
   - Timestamps have millisecond precision, so `updated_at` orders updates within a second.
4. **The WAL table is owned by `Blackboard.Server`.** It used to be created by the first
   process to append (a request, a LiveView), so the log died with that process.
5. **`Blackboard.Impl`'s callers use the facade:** LLM logging posts `kind:
   "llm_interaction"` with `request_id`/`agent_id`/`backend`/`model` indexes;
   `BasicAgent` and `Wrapper` were ported to the facade first and then deleted with
   `Sig.Agents.Supervisor` (2026-12-11): nothing started any of the three.
6. **Deleted:** `Blackboard.Impl`, `Sig.Blackboard.Supervisor`, `Sig.Supervisor`,
   `Blackboard.Storage.Mnesia`, `Blackboard.GC`, and the unstarted agent chain
   `Sig.Agents.Supervisor`, `Sig.Agents.Wrapper`, `Sig.Agents.BasicAgent`.

## Consequences

### Positive Consequences

- One path, and it works: post, read, claim, update, delete, match and subscribe, each
  covered by `test/blackboard/{core_test,integration_test}.exs` against the processes the
  application starts.
- Filters do what they say: a `kind:` given to `post_message` is found by `{:kind, kind}`
  (regression test in `test/blackboard/integration_test.exs`).
- LLM interactions and agent messages are actually recorded instead of crashing.

### Negative Consequences

- No durable storage: documents and the WAL live in ETS and are lost when the VM stops.
  Mnesia was never wired; a durable backend is new work that implements `Blackboard.Storage`
  (and a durable `Blackboard.Wal`), not a revival of the deleted module.
- `match/2` scans the documents table; it is bounded by `limit` but not indexed. Heavy
  queries belong in sinks (ADR-0010).

## Implementation Notes

- Storage: `lib/blackboard/storage/ets.ex`; orchestration: `lib/blackboard/core/ets.ex`;
  facade: `lib/blackboard.ex`; WAL ownership: `lib/blackboard/server.ex`,
  `lib/blackboard/wal/memory.ex`.
- Tests: `test/blackboard/core_test.exs` (storage, WAL, core),
  `test/blackboard/integration_test.exs` (the app-started system, including the kind round
  trip and paging), `test/blackboard_regression_test.exs`.

## References

- [ADR-0010: Blackboard System Architecture](adr-0010-blackboard-system-architecture.md)
- `lib/blackboard/storage.ex` (`Blackboard.Storage` behaviour), `lib/blackboard/api.ex`
  (`Blackboard.Api` behaviour)
- Commit 2b559fb (the document store's removal), commit 0ac677c (the API controller moved
  onto the facade)
