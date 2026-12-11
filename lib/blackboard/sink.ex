defmodule Blackboard.Sink do
  @moduledoc """
  Blackboard External Projection Behaviour (ADR‑0007)

  ## Purpose & Scope
  Behaviour for **projection consumers** that subscribe to Blackboard mutation streams
  and materialize them in external systems (e.g., **Meilisearch**, **Kuzu**). Sinks are
  **independent** processes supervised under `Blackboard.Sync.Supervisor`. They must be
  **idempotent**, fault‑tolerant, and replay‑capable using WAL cursors.

  ## Responsibilities
  * Subscribe to one or more **Bus topics** (usually `blackboard:{bb}:messages`).
  * Ingest events, **map** documents to target shapes, and **upsert/delete** downstream.
  * Maintain a **cursor** (`wal_seq`) for at‑least‑once recovery (replay from WAL on start).
  * Handle backoff, retries, and a **dead‑letter queue (DLQ)** for persistent failures.

  ## Invariants (MUST)
  * **Idempotency:** Upsert/delete operations MUST be idempotent per `{doc_id, rev}` or `content_hash`.
  * **Ordering:** Do not rely on global order; tolerate duplicates and reordering.
  * **Cursor Safety:** Commit (`ack/2`) only **after** downstream commit succeeds.
  * **Backpressure:** On retryable errors, return `{:retry, backoff_ms, state}` with exponential backoff + jitter.
  * **DLQ:** On non‑recoverable errors, return `{:error, code, state}`; framework writes to DLQ and continues.

  ## Telemetry (SHOULD emit)
  * `[:bb, :sink, :attempt]`, `[:bb, :sink, :ok]`, `[:bb, :sink, :error]` — tags: `sink`, `op`; measurements: `duration_ms`.
  * `[:bb, :sink, :lag]` — measurements: `wal_seq_delta` (now − last_ack_seq).

  ## Security
  Sinks MUST respect schema redaction/PII policies declared at the schema layer.

  ## LLM Notes
  * Use the `Blackboard.Projectable` protocol to obtain **target‑ready** shapes.
  * Store `last_ack_seq` durably (e.g., lightweight state file or adapter DB table).
  * Make batch sizes tunable; prefer small, idempotent batches.
  """

  alias Blackboard.Types

  @typedoc "Opaque sink state held by the implementation."
  @type state :: term()

  @typedoc "A normalized Blackboard event delivered to the sink."
  @type bb_event :: %{
          required(:op) => Types.event_op(),
          required(:doc) => Types.document(),
          required(:key) => String.t(),
          optional(:wal_seq) => non_neg_integer(),
          optional(:ts) => integer()
        }

  @typedoc "Initialization options for sinks."
  @type init_opts :: %{
          optional(:bb_id) => Types.bb_id() | :all,
          optional(:topics) => [Types.topic()],
          optional(:start_from) => :last_ack | :begin | non_neg_integer(),
          optional(:batch_size) => pos_integer(),
          optional(:max_in_flight) => pos_integer(),
          optional(:retry_min_ms) => pos_integer(),
          optional(:retry_max_ms) => pos_integer(),
          optional(:retry_jitter) => float(),
          optional(:dlq_topic) => Types.topic() | nil,
          optional(:labels) => map()
        }

  @typedoc "Return shape for `cursor/1`."
  @type cursor_info :: %{
          required(:wal_seq) => non_neg_integer(),
          optional(:updated_at) => Types.timestamp()
        }

  @typedoc "Return shape for `describe/0`."
  @type description :: %{
          # module or configured name
          required(:name) => String.t(),
          # e.g., "meilisearch:index=messages"
          required(:target) => String.t(),
          optional(:labels) => map()
        }

  @typedoc "Outcome of handling an event (single or batch)."
  @type handle_result ::
          {:ok, state()}
          # backoff ms
          | {:retry, non_neg_integer(), state()}
          # non‑recoverable; framework DLQs
          | {:error, Types.error_code(), state()}

  @doc """
  Initialize sink process. Called once per sink instance under supervision.

  **Returns:** `{:ok, state}` | `{:error, code, ctx}`.
  """
  @callback init(init_opts()) :: {:ok, state()} | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Handle a **single event** delivered from the bus or replay. The implementation MUST be
  **idempotent** with respect to `{doc_id, rev}` and SHOULD coalesce downstream writes
  when possible. On success, return `{:ok, state}`; on retryable errors, return
  `{:retry, backoff_ms, state}`; on non‑recoverable errors, return `{:error, code, state}`.
  """
  @callback handle_event(bb_event(), state()) :: handle_result()

  @doc """
  Handle a **batch** of events. Semantics mirror `handle_event/2`. Implementations MAY
  short‑circuit on the first failure or attempt partial success; in both cases, they MUST
  ensure idempotency on subsequent replays.
  """
  @callback handle_batch([bb_event()], state()) :: handle_result()

  @doc """
  Record that all events up to and including `wal_seq` have been durably applied downstream.
  Persist the cursor so the sink can resume from the next event on restart.
  """
  @callback ack(wal_seq :: non_neg_integer(), state()) ::
              {:ok, state()} | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Return the last acknowledged cursor (`wal_seq`) and optional timestamp.
  """
  @callback cursor(state()) :: cursor_info()

  @doc """
  Human/machine‑readable description of the sink target and configuration (non‑PII).
  """
  @callback describe() :: description()
end
