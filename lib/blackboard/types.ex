defmodule Blackboard.Types do
  @moduledoc """
  Blackboard Types

  ## Purpose & Scope
  Canonical **typespecs** and **contracts vocabulary** for the Blackboard system (ADR‑0007).
  This module declares identifier forms, envelope shapes, filter/query types, event payloads,
  and error/result aliases used by behaviours across the codebase. It is implementation‑agnostic
  and must remain stable to maximize compatibility for adapters and sinks.

  ## Public API (Types Only)
  Exposes the following `@type/@typedoc` definitions for use in behaviours and protocols:

  * Identifier types: `bb_id`, `doc_id`, `ulid`, including hierarchical/slug/surrogate forms.
  * Envelope types: `document`, `meta`, `ref`, `indexes`, `scalar`, `rev`, `timestamp`.
  * Filters & queries: `filter`, `filters`.
  * PubSub contracts: `topic`, `event_op`, `event`.
  * Error taxonomy & result aliases: `error_code`, `error_ctx`, `result/1`.

  ## Data Contracts
  * **Identifiers** MUST be accepted in any form (hierarchical, slug, surrogate) by public APIs,
    and emitted as **slug** by default.
  * **Document** envelope carries `meta.rev` (monotonic CAS fence), time fields, optional `ttl`,
    `tags`, bounded `indexes` (scalars only), and `refs` to other documents.
  * **Event** payloads are at‑least‑once; consumers MUST be idempotent by `{doc_id, rev}` or `content_hash`.

  ## Telemetry
  This module defines no telemetry. See ADR‑0007 §Telemetry for required event names.

  ## Configuration
  None. Pure types module; adapters read config in their own namespaces.

  ## Concurrency & Failure
  N/A (types only).

  ## Security/ACL
  N/A (types only). Policy checks are defined at the API layer.

  ## Extension Points
  Downstream behaviours (`Blackboard.Api`, `Blackboard.Wal`, `Blackboard.Storage`, `Blackboard.Sink`, …)
  and protocols (`Blackboard.Identifiable`, `Blackboard.Projectable`, …) import these types.

  ## LLM Notes
  * Treat this module as **source of truth** for names and shapes used across contracts.
  * Do **not** introduce implementation‑specific fields here.
  * Keep identifiers reversible; do not hard‑code delimiters outside of ID helpers.

  ## Examples
      iex> is_binary("bb~acme~chat") and is_binary("msg~bb~acme~chat~01J5Z8MZ9C7W2M8XKD1J8J0H2K")
      true
  """

  @typedoc """
  **ULID** represented as a 26‑character Crockford Base32 string (ASCII).
  The contract guarantees **time‑ordered** lexicographic sorting.
  """
  @type ulid :: String.t()

  @typedoc """
  **Hierarchical Blackboard ID** – internal form: `"bb:" <> tenant <> ":" <> space`.
  Example: `"bb:acme:chat"`.
  """
  @type bb_id_hier :: String.t()

  @typedoc """
  **REST‑safe Blackboard ID (slug)** – reversible 1:1 mapping of the hierarchical form.
  Example: `"bb~acme~chat"`.
  """
  @type bb_id_slug :: String.t()

  @typedoc """
  **Surrogate Blackboard ID** – opaque ULID variant.
  Example: `"bb_ulid_01H9MZ3A0X3Q4K1Q1C2D3E4F5G"`.
  """
  @type bb_id_surrogate :: String.t()

  @typedoc "Unified Blackboard ID** – any accepted external form (hierarchical, slug, or surrogate)."
  @type bb_id :: bb_id_hier | bb_id_slug | bb_id_surrogate

  @typedoc """
  **Hierarchical Document ID** – internal form: `"msg:" <> BBID‑hier <> ":" <> ULID`.
  Example: `"msg:bb:acme:chat:01J5Z8MZ9C7W2M8XKD1J8J0H2K"`.
  """
  @type doc_id_hier :: String.t()

  @typedoc """
  **REST‑safe Document ID (slug)** – reversible 1:1 mapping of the hierarchical form.
  Example: `"msg~bb~acme~chat~01J5Z8MZ9C7W2M8XKD1J8J0H2K"`.
  """
  @type doc_id_slug :: String.t()

  @typedoc """
  **Surrogate Document ID** – opaque ULID variant.
  Example: `"msg_ulid_01J5Z8MZ9C7W2M8XKD1J8J0H2K"`.
  """
  @type doc_id_surrogate :: String.t()

  @typedoc "**Unified Document ID** – any accepted external form (hierarchical, slug, or surrogate)."
  @type doc_id :: doc_id_hier | doc_id_slug | doc_id_surrogate

  @typedoc "Monotonic document revision (CAS fence)."
  @type rev :: non_neg_integer()

  @typedoc "RFC3339/ISO8601 timestamp (UTC)."
  @type timestamp :: DateTime.t()

  @typedoc "Scalar values allowed in `indexes`: string | number | boolean | timestamp."
  @type scalar :: String.t() | number() | boolean() | DateTime.t()

  @typedoc "Key‑value map of **bounded** scalar fields exposed for in‑core filtering."
  @type indexes :: %{optional(String.t() | atom()) => scalar}

  @typedoc "Relationship to another document."
  @type ref :: %{required(:rel) => String.t(), required(:id) => doc_id}

  @typedoc "Document metadata block (schema, revision, times, ttl, tags, provenance, content hash)."
  @type meta :: %{
          optional(:schema_ref) => String.t() | nil,
          optional(:schema_version) => String.t() | nil,
          required(:rev) => rev,
          required(:created_at) => timestamp,
          required(:updated_at) => timestamp,
          optional(:ttl) => pos_integer() | nil,
          optional(:tags) => [String.t()],
          optional(:provenance) => %{
            required(:origin) => String.t(),
            required(:actor) => String.t(),
            optional(:trace_id) => String.t() | nil
          },
          optional(:content_hash) => binary()
        }

  @typedoc "Blackboard document envelope (logical shape; not tied to a struct)."
  @type document :: %{
          required(:id) => doc_id,
          required(:bb_id) => bb_id,
          required(:ns) => String.t(),
          required(:kind) => String.t(),
          required(:meta) => meta,
          required(:value) => term(),
          optional(:indexes) => indexes,
          optional(:refs) => [ref]
        }

  @typedoc "In‑core filters (strict subset; complex queries delegated to sinks)."
  @type filter ::
          {:ns, String.t()}
          | {:kind, String.t()}
          | {:tags_in, [String.t()]}
          | {:index, String.t() | atom(), scalar()}
          | {:index_in, String.t() | atom(), [scalar()]}

  @typedoc "List of filters applied conjunctively (AND)."
  @type filters :: [filter]

  @typedoc "PubSub topic string (e.g., `blackboard:bb~acme~chat:messages`)."
  @type topic :: String.t()

  @typedoc "Event operation: upsert | delete | expire | conflict."
  @type event_op :: :upsert | :delete | :expire | :conflict

  @typedoc "PubSub event payload emitted on each mutation or TTL expiration."
  @type event :: %{
          required(:topic) => topic,
          required(:key) => String.t(),
          required(:op) => event_op,
          required(:doc) => document,
          optional(:wal_seq) => non_neg_integer()
        }

  @typedoc "Canonical machine‑readable error codes for all behaviours."
  @type error_code ::
          :not_found
          | :conflict
          | :invalid
          | :forbidden
          | :unavailable
          | :timeout
          | :too_large
          | :unsupported
          | :internal

  @typedoc "Structured context map accompanying an error (diagnostics, limits, field names, etc.)."
  @type error_ctx :: map()

  @typedoc "Generic ok/error tuple used across behaviours."
  @type result(t) :: {:ok, t} | {:error, error_code, error_ctx}
end
