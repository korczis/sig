defmodule Blackboard.Wal do
  @moduledoc """
  Blackboard Write‑Ahead Log Behaviour (ADR‑0007)

  ## Purpose & Scope
  Normative behaviour for the **Write‑Ahead Log (WAL)** — the **sole source of truth** for
  committed mutations in the Blackboard system. Implementations MUST guarantee that a
  successful `append/2` is **durable** before the caller is acknowledged and that events
  can be **replayed in order** to reconstruct state and (re)drive projections.

  This behaviour defines **durability, ordering, idempotency, snapshotting, compaction,**
  and **replay** contracts. It is implementation‑agnostic (`:disk_log`, DETS‑segmented files,
  Mnesia journal, etc.) as long as the invariants are met.

  ## Invariants (MUST)
  * **Durability:** `append/2` MUST fsync/persist before returning `{:ok, wal_seq}`.
  * **Ordering:** Each committed event has a strictly increasing `wal_seq` (no reuse).
  * **Idempotency:** Re‑appending the same logical event (same idempotency key) MUST
    return the **existing** `wal_seq` without duplicating the record.
  * **Integrity:** WAL segments MUST include checksums. `integrity_check/1` reports corruption.
  * **Replay:** `replay/4` MUST deliver events **in order**, once per replay session.
  * **Snapshots:** `snapshot/2` MUST be consistent at a declared cutover `wal_seq`.
  * **Compaction/GC:** MUST preserve recoverability to the configured retention horizon.

  ## Telemetry (MUST emit)
  * `[:bb, :wal, :append]` — measurements: `duration_ms`, `bytes`; tags: `bb_id`, `op`
  * `[:bb, :wal, :replay]` — measurements: `events`, `duration_ms`; tags: `from_seq`
  * `[:bb, :snapshot, :rotate]` — measurements: `duration_ms`, `size_bytes`; tags: `cutover_seq`

  ## Security
  WAL does not perform ACLs; policy MUST be enforced by the API before calling `append/2`.

  ## LLM Notes
  * Never acknowledge API writes before WAL durability succeeds.
  * Consumers rely on WAL for **rebuilds**; keep event schema stable and versioned.
  * Use `content_hash` or `{DOCID, REV}` as the idempotency key.
  """

  alias Blackboard.Types

  @typedoc "Logical WAL sequence number (strictly increasing)."
  @type wal_seq :: non_neg_integer()

  @typedoc "Operation on a document recorded in WAL."
  @type op :: :create | :update | :delete | :expire

  @typedoc "A single immutable WAL event (logical shape)."
  @type wal_event :: %{
          required(:op) => op,
          required(:doc) => Types.document(),
          optional(:changes) => map(),
          # system or monotonic time (ns/ms)
          required(:ts) => integer(),
          # idempotency key; default `{bb}:{id}:{rev}`
          optional(:key) => String.t()
        }

  @typedoc "Append options."
  @type append_opts :: %{
          optional(:idempotency_key) => String.t(),
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Replay window target."
  @type to_seq :: wal_seq | :end

  @typedoc "Replay handler — either MFA or unary function. Must return `:ok` per event."
  @type handler :: {module(), atom(), list()} | (wal_event() -> :ok | {:error, term()})

  @typedoc "Replay options."
  @type replay_opts :: %{
          optional(:batch_size) => pos_integer(),
          # soft budget per invocation
          optional(:max_ms) => pos_integer(),
          # reserved; events always include docs in v1
          optional(:with_docs?) => boolean()
        }

  @typedoc "Snapshot options."
  @type snapshot_opts :: %{
          optional(:label) => String.t(),
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "GC/compaction options."
  @type gc_opts :: %{
          # recoverability horizon
          optional(:retain_hours) => pos_integer(),
          optional(:target_bytes) => pos_integer()
        }

  @typedoc "Snapshot metadata returned by `snapshot/2`."
  @type snapshot_meta :: %{
          required(:cutover_seq) => wal_seq,
          required(:created_at) => Types.timestamp(),
          required(:bytes) => non_neg_integer(),
          optional(:label) => String.t()
        }

  @typedoc "Integrity report returned by `integrity_check/1`."
  @type integrity_report :: %{
          required(:ok?) => boolean(),
          required(:last_good_seq) => wal_seq,
          optional(:errors) => [map()]
        }

  @typedoc "Opaque implementation description useful for observability."
  @type description :: %{
          # e.g., "disk_log", "dets_segmented"
          required(:engine) => String.t(),
          required(:path) => String.t(),
          required(:segment_bytes) => non_neg_integer(),
          required(:last_seq) => wal_seq
        }

  @doc """
  Append a single immutable event to the WAL. The call **MUST** durably persist the record
  before returning `{:ok, wal_seq}`. If the same logical event (by `idempotency_key` or
  `{bb_id, doc_id, rev}`) is appended twice, the implementation MUST NOT duplicate the record,
  and MUST return the original `wal_seq`.
  """
  @callback append(wal_event(), append_opts()) ::
              {:ok, wal_seq()} | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Replay events in order from `from_seq` (inclusive) to `to_seq` (inclusive or `:end`).
  The `handler` will be invoked **once per event** in the window and MUST return `:ok`.
  Implementations SHOULD honor `replay_opts.batch_size` and `replay_opts.max_ms` as soft budgets.

  Returns `{:ok, %{from: wal_seq, to: wal_seq, count: non_neg_integer}}` on success.
  """
  @callback replay(from_seq :: wal_seq(), to_seq(), handler(), replay_opts()) ::
              {:ok, %{from: wal_seq(), to: wal_seq(), count: non_neg_integer()}}
              | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Create a point‑in‑time snapshot at the current (or specified) cutover sequence.
  The snapshot MUST be crash‑consistent and sufficient to rebuild state when paired
  with subsequent WAL replay.
  """
  @callback snapshot(cutover :: :current | wal_seq(), snapshot_opts()) ::
              {:ok, snapshot_meta()} | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Run compaction / garbage collection according to policy while preserving the ability
  to replay from at least the configured retention horizon.
  """
  @callback gc(gc_opts()) :: :ok | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Return the last committed sequence number known to this WAL instance.
  MUST be monotonic non‑decreasing across the life of the process.
  """
  @callback last_seq() :: wal_seq()

  @doc """
  Verify WAL integrity (checksums, segment continuity) and return a report.
  Implementations SHOULD attempt to continue after minor issues and include
  diagnostics in the report.
  """
  @callback integrity_check(opts :: map()) ::
              {:ok, integrity_report()} | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Describe the active WAL engine and configuration for observability and debugging.
  MUST include `engine`, `path`, `segment_bytes`, and `last_seq`.
  """
  @callback describe() :: description()
end
