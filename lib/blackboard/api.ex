defmodule Blackboard.Api do
  @moduledoc """
  Blackboard Public Façade Behaviour (ADR‑0007)

  ## Purpose & Scope
  Normative **behaviour (interface)** for the Blackboard public API. Implementations MUST:
  1) enforce **CAS** via `meta.rev`,
  2) commit to **WAL first → Storage second → PubSub broadcast** sequencing,
  3) accept **any ID form** (hierarchical, slug, surrogate) and emit **slug** by default,
  4) keep in‑core filtering limited to simple predicates; full‑text/graph go to sinks.

  This module defines **callbacks and types** only (no logic). All adapters (single‑node, clustered,
  cache‑accelerated) must conform to these contracts. See `Blackboard.Types` for canonical shapes.

  ## Public API (Callbacks)
  - `put/2` — create or upsert a document.
  - `get/2` — fetch by ID.
  - `update/3` — CAS‑guarded partial update.
  - `delete/2` — tombstone a document.
  - `match/2` — bounded, in‑core filtering over envelope fields.
  - `subscribe/2` — PubSub topic subscription for real‑time events.

  ## Data Contracts
  - **IDs**: Accept `{hierarchical | slug | surrogate}`; emit **slug**; provide canonical fields in responses.
  - **Document**: envelope with `meta.rev` (monotonic per `(bb_id, id)`), `tags`, bounded `indexes` (scalars only), and `refs`.
  - **Events**: at‑least‑once delivery; use `{doc_id, rev}` (or `content_hash`) to dedupe downstream.

  ## Telemetry (MUST emit downstream)
  - `[:bb, :wal, :append]`, `[:bb, :store, :upsert|:delete|:read]`, `[:bb, :pubsub, :broadcast]` as defined in the contracts spec.

  ## Configuration
  Adapter‑specific; e.g., WAL segment sizes, cache adapter, sink enablement. This behaviour does not read config.

  ## Concurrency & Failure
  - Per‑document **in‑order** processing; `rev` monotonic.
  - WAL append MUST be durable before acknowledging writes.
  - On partial failure (e.g., WAL ok, storage error), implementers MUST reconcile on recovery (replay).

  ## Security/ACL
  If a `Blackboard.Policy` is configured, policy checks MUST precede WAL on mutating calls and MUST gate subscriptions.

  ## Extension Points
  - Storage, WAL, Cache, Bus, Sink adapters; Schema registry; Policy module.

  ## LLM Notes
  - Never bypass WAL for writes.
  - Prefer `match/2` for envelope filters; use sinks for heavy queries.
  - Keep `indexes` small; avoid embedding large blobs.

  ## Examples (shape only)
      iex> # facade usage (pseudocode)
      iex> api = MyBlackboardImpl
      iex> {:ok, doc} = api.put(%{bb_id: "bb~acme~chat", value: %{text: "hi"}}, %{ttl: 60})
      iex> {:ok, doc2} = api.get(doc.id, %{})
      iex> :ok = elem(api.delete(doc.id, %{}), 0)
  """

  alias Blackboard.Types

  @typedoc "Opaque stream type for enumerable result sets (lazy stream or cursor)."
  @type stream :: any()

  @typedoc "Write options for create/upsert/update operations."
  @type write_opts :: %{
          optional(:precondition_rev) => Types.rev(),
          optional(:ttl) => pos_integer() | :infinity,
          optional(:return) => :doc | :ack,
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Fetch options for read operations."
  @type get_opts :: %{
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Delete options for tombstone operations."
  @type delete_opts :: %{
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Filter/match options (bounded pagination/cursoring)."
  @type match_opts :: %{
          optional(:limit) => non_neg_integer(),
          optional(:after) => term(),
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Subscribe options."
  @type subscribe_opts :: %{
          optional(:timeout_ms) => pos_integer()
        }

  @doc """
  Create or upsert a document. If the payload lacks an `id`, the implementation MUST assign one (ULID‑based).
  **Sequencing:** WAL append → Storage upsert → PubSub broadcast.

  **Returns:** `{:ok, Document}` on success; `{:error, code, ctx}` on failure.
  """
  @callback put(Types.document() | map(), write_opts()) :: Types.result(Types.document())

  @doc """
  Fetch a document by ID (any accepted form). Implementations MUST normalize ID forms.

  **Returns:** `{:ok, Document}` | `:not_found` | `{:error, code, ctx}`.
  """
  @callback get(Types.doc_id(), get_opts()) ::
              {:ok, Types.document()}
              | :not_found
              | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  CAS‑guarded partial update. The implementation MUST enforce `opts.precondition_rev`.
  **Sequencing:** WAL append → Storage upsert → PubSub broadcast.

  **Returns:** `{:ok, Document}` | `{:error, :conflict, ctx}` | `{:error, code, ctx}`.
  """
  @callback update(Types.doc_id(), map(), write_opts()) ::
              {:ok, Types.document()}
              | {:error, :conflict, Types.error_ctx()}
              | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Tombstone a document by ID.
  **Sequencing:** WAL append (delete op) → Storage delete/tombstone → PubSub broadcast.

  **Returns:** `:ok` | `:not_found` | `{:error, code, ctx}`.
  """
  @callback delete(Types.doc_id(), delete_opts()) ::
              :ok | :not_found | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Bounded in‑core filtering over envelope fields (ns/kind/tags/indexes). Implementations MUST NOT implement
  full‑text or graph traversal here; delegate to sinks instead. Results SHOULD be streamed/cursored.

  **Returns:** `stream` (enumerable) | `{:error, code, ctx}`.
  """
  @callback match(Types.filters(), match_opts()) ::
              stream | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Subscribe the caller to blackboard events for a given scope (`bb_id` or explicit topic). Implementations MUST
  validate scope and return a subscription reference on success.

  **Returns:** `{:ok, reference()}` | `{:error, code, ctx}`.
  """
  @callback subscribe(Types.bb_id() | Types.topic(), subscribe_opts()) ::
              {:ok, reference()} | {:error, Types.error_code(), Types.error_ctx()}
end
