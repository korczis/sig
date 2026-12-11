defmodule Blackboard.Bus do
  @moduledoc """
  Blackboard PubSub Abstraction Behaviour (ADR‑0007)

  ## Purpose & Scope
  Behaviour (interface) that abstracts the **event bus** used by the Blackboard core to
  fan‑out **immutable mutation events** to interested consumers (UI, sinks, services).
  Typical backends are `Phoenix.PubSub` or Erlang `:pg`. This layer centralizes topic
  naming, subscription semantics, and delivery guarantees, keeping the rest of the system
  decoupled from concrete PubSub engines.

  ## Responsibilities
  * Provide **topic derivation** from a scope (e.g., `bb_id`).
  * **Broadcast** events after WAL commit & storage apply (sequenced by the API façade).
  * **Subscribe** callers to topics and return a stable subscription reference.
  * Optionally support **unsubscribe** and **presence/health** reporting.

  ## Delivery Contract (MUST)
  * **At‑least‑once:** duplicate deliveries are possible; consumers MUST deduplicate using
    the event key `{bb_id}:{doc_id}:{rev}` or `content_hash`.
  * **Best effort:** broadcast SHOULD be non‑blocking; the bus MUST NOT delay API acks
    after WAL durability (broadcast errors are surfaced via telemetry/alerts).
  * **Ordering:** no global ordering is guaranteed. Implementations SHOULD preserve
    per‑publisher FIFO when feasible, but consumers MUST NOT rely on it.

  ## Topics
  * Message stream: `"blackboard:" <> bb_slug <> ":messages"` (e.g., `blackboard:bb~acme~chat:messages`).
  * System channel: `"blackboard:system"` (snapshots, gc, compaction notifications).
  * Audit channel:  `"blackboard:" <> bb_slug <> ":audit"` (optional security/audit trail).

  ## Telemetry (SHOULD emit)
  * `[:bb, :pubsub, :broadcast]` — tags: `topic`, `op`; measurements: `count`.

  ## Security
  Access control is enforced by the API layer. The Bus SHOULD assume callers are authorized.

  ## LLM Notes
  * Use `topic_for/1` to derive topics; do not construct strings ad‑hoc in other layers.
  * Treat `payload` as **immutable** and ready for downstream idempotent handling.
  """

  alias Blackboard.Types

  @typedoc "Subscription reference returned by the backend upon successful subscribe."
  @type sub_ref :: reference()

  @typedoc "Scope for topic derivation: a `bb_id` (any form) or an explicit topic string."
  @type scope :: Types.bb_id() | Types.topic()

  @typedoc "Arbitrary payload conforming to `Blackboard.Types.event()` (recommended)."
  @type payload :: map()

  @typedoc "Broadcast options."
  @type broadcast_opts :: %{
          optional(:async?) => boolean(),
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Subscribe options."
  @type subscribe_opts :: %{
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Unsubscribe options."
  @type unsubscribe_opts :: %{
          optional(:timeout_ms) => pos_integer()
        }

  @doc """
  Convert a scope (`bb_id` or explicit topic) into a **canonical topic** string.
  Implementations MUST accept any `bb_id` form (hierarchical, slug, surrogate) and
  emit topics using the **slug** variant.
  """
  @callback topic_for(scope()) :: Types.topic()

  @doc """
  Broadcast a **single immutable payload** to the given topic. The call SHOULD be best‑effort
  and non‑blocking. Failures MUST be surfaced via returned error or telemetry.

  **Returns:** `:ok` | `{:error, code, ctx}`.
  """
  @callback broadcast(topic :: Types.topic(), payload(), broadcast_opts()) ::
              :ok | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Subscribe the caller to a topic and return a **subscription reference**. The backend MUST
  ensure that subsequent deliveries are sent to the calling process according to its model
  (e.g., messages in mailbox for `Phoenix.PubSub`).

  **Returns:** `{:ok, sub_ref}` | `{:error, code, ctx}`.
  """
  @callback subscribe(topic :: Types.topic(), subscribe_opts()) ::
              {:ok, sub_ref()} | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Unsubscribe the caller from a topic using a previously obtained reference or the topic
  string. MUST be idempotent.

  **Returns:** `:ok` | `{:error, code, ctx}`.
  """
  @callback unsubscribe(topic_or_ref :: Types.topic() | sub_ref(), unsubscribe_opts()) ::
              :ok | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Return a backend description useful for observability (engine name, cluster mode, node
  membership). MUST NOT include PII.
  """
  @callback describe() :: %{
              # e.g., "phoenix_pubsub", "pg"
              required(:engine) => String.t(),
              optional(:cluster?) => boolean(),
              optional(:nodes) => [atom()]
            }
end
