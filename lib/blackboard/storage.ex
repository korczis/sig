defmodule Blackboard.Storage do
  @moduledoc """
  Blackboard Hot State Store Behaviour (ADR‑0007)

  ## Purpose & Scope
  Behaviour (interface) for the **materialized state store** that serves fast reads and
  bounded in‑core scans. The Storage is **not** the source of truth (WAL is). It is a
  **derived, rebuildable view** of blackboard state maintained in lock‑step with the WAL
  and refreshed on recovery via **snapshot + replay**.

  Implementations may use ETS, DETS, Mnesia, Nebulex/Cachex (as a front), or a hybrid.
  They MUST honor the invariants below regardless of the engine choice.

  ## Invariants (MUST)
  * **WAL‑sequenced:** Mutations apply **only after** WAL append success and MUST be
    applied in **WAL order** per document.
  * **Idempotent apply:** Re‑applying the same WAL event (same `{doc_id, rev}`) MUST be a no‑op.
  * **Cold‑start tolerant:** MUST support **reset from snapshot** and **catch‑up replay**.
  * **Bounded scans:** `match/2` is **bounded** (limits/cursors); heavy queries are out of scope.
  * **TTL aware:** Expiration MUST cause removals to become visible to reads and emit `:expire` upstream (via core/GC orchestration).

  ## Non‑Goals
  * Full‑text and graph queries (delegate to sinks).
  * Cross‑document transactional semantics (beyond per‑doc ordering).

  ## Telemetry (SHOULD emit)
  * `[:bb, :store, :read]` — duration_ms; tags: `shard`
  * `[:bb, :store, :upsert]` — duration_ms; tags: `shard`
  * `[:bb, :store, :delete]` — duration_ms; tags: `shard`
  * `[:bb, :store, :apply]` — duration_ms; tags: `op`

  ## Security/ACL
  None at this layer; policy is enforced by the API façade prior to mutation.

  ## LLM Notes
  * Treat Storage as a **cacheable materialization**. Never attempt to become the SoT.
  * Keep `indexes` small; prefer using sinks for search/graph.
  * Prefer sharded ETS tables with explicit key = `{bb_id, doc_id}` for locality.
  """

  alias Blackboard.Types

  @typedoc "Opaque stream type for enumerable scans (cursor/iterator)."
  @type stream :: any()

  @typedoc "Read options."
  @type read_opts :: %{
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Upsert options (applied after WAL success)."
  @type upsert_opts :: %{
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Delete options."
  @type delete_opts :: %{
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Match/scan options (bounded)."
  @type match_opts :: %{
          optional(:limit) => non_neg_integer(),
          # engine‑specific cursor token
          optional(:after) => term(),
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Options for applying WAL events to storage."
  @type apply_opts :: %{
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Snapshot payload provided by WAL or snapshot manager (engine‑specific)."
  @type snapshot_payload :: term()

  @typedoc "Reset options for snapshot hydration."
  @type reset_opts :: %{
          # default: true (drop/recreate tables)
          optional(:truncate?) => boolean(),
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Maintenance return describing store status."
  @type stats :: %{
          required(:docs) => non_neg_integer(),
          required(:memory_bytes) => non_neg_integer(),
          optional(:shards) => non_neg_integer(),
          optional(:engine) => String.t()
        }

  @doc """
  Read one document by ID (any accepted external form). The adapter MUST normalize
  the ID and return the current materialized document if present.

  **Returns:** `{:ok, Document}` | `:not_found` | `{:error, code, ctx}`.
  """
  @callback read(Types.doc_id(), read_opts()) ::
              {:ok, Types.document()}
              | :not_found
              | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Upsert a document into the hot store **after** its WAL append has succeeded.
  Operation MUST be idempotent for the same `{doc_id, rev}`.

  **Returns:** `:ok` | `{:error, code, ctx}`.
  """
  @callback upsert(Types.document(), upsert_opts()) ::
              :ok | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Delete (or tombstone) a document from the hot store. MUST be safe to call repeatedly
  for the same `doc_id`.

  **Returns:** `:ok` | `:not_found` | `{:error, code, ctx}`.
  """
  @callback delete(Types.doc_id(), delete_opts()) ::
              :ok | :not_found | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Bounded scan over the materialized view using **in‑core filters** (ns/kind/tags/indexes).
  Implementations SHOULD return a lazy stream or cursorable enumerable and MUST apply
  `limit`/`after` semantics if provided.

  **Returns:** `stream` | `{:error, code, ctx}`.
  """
  @callback match(Types.filters(), match_opts()) ::
              stream | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Apply a single WAL event to the store in WAL order. MUST be **idempotent** for
  the same `{doc.id, meta.rev}`. Create/update/delete semantics follow the event `op`.

  **Returns:** `:ok` | `{:error, code, ctx}`.
  """
  @callback apply_event(
              wal_event :: %{
                required(:op) => :create | :update | :delete | :expire,
                required(:doc) => Types.document(),
                optional(:changes) => map(),
                optional(:wal_seq) => non_neg_integer()
              },
              apply_opts()
            ) :: :ok | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Reset the store to a **snapshot state** (engine‑specific payload) prior to catch‑up replay.
  When `truncate?` is true (default), the adapter MUST drop and recreate all internal tables.

  **Returns:** `:ok` | `{:error, code, ctx}`.
  """
  @callback reset_from_snapshot(snapshot_payload(), reset_opts()) ::
              :ok | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Return runtime statistics for observability (doc counts, memory, shards, engine name).
  """
  @callback stats() :: stats()

  @doc """
  Describe the storage engine and configuration for debugging (non‑PII). SHOULD include
  engine name, sharding strategy, and key layout.
  """
  @callback describe() :: map()
end
