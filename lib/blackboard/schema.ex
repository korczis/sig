defmodule Blackboard.Schema do
  @moduledoc """
  Blackboard Validation & Evolution Behaviour (ADR‑0007)

  ## Purpose & Scope
  Behaviour that defines **schema validation**, **schema evolution (migration)**, and
  extraction of **canonical scalar fields** used to populate in‑core `indexes` and
  projection metadata. This layer ensures documents conform to declared shapes,
  evolve safely over time, and expose predictable, bounded index fields.

  Implementations may build on JSON Schema, Ecto‑style changesets, NimbleOptions, or
  custom validators — the contracts below are **engine‑agnostic** but **normative**.

  ## Responsibilities (MUST)
  * Validate `value` against `schema_ref` and return structured errors on failure.
  * Migrate `value` **deterministically** between schema versions, non‑destructively.
  * Emit **canonical scalar fields** for `indexes` (bounded, scalars only).
  * Surface **redaction/PII** declarations for projection sinks (optional but recommended).

  ## Invariants
  * `validate/2` MUST be **pure** and **side‑effect free**.
  * `migrate/3` MUST be **idempotent** and deterministic for the same input.
  * `canonical_fields/2` MUST return only **flat scalars** (string/number/boolean/timestamp) and
    MUST respect configured caps (e.g., count/size limits enforced by the caller).
  * Unknown `schema_ref` MUST yield `{:error, :invalid, %{reason: :schema_unknown}}` unless explicitly disabled.

  ## Telemetry
  Implementations MAY emit: `[:bb, :schema, :validate]`, `[:bb, :schema, :migrate]` with `duration_ms`.

  ## Security & Privacy
  Schemas SHOULD annotate PII fields and redaction strategies so sinks (e.g., Meilisearch)
  can omit/hash sensitive data. See `pii_policy/2` callback.

  ## LLM Notes
  * Keep schemas stable and versioned (`schema://<ns>/<name>@<version>`).
  * Avoid embedding large blobs in canonical fields.
  * Prefer additive, backward‑compatible changes; provide migrations for breaking changes.
  """

  alias Blackboard.Types

  @typedoc "Opaque schema reference identifier (e.g., `schema://bb/message@1`)."
  @type schema_ref :: String.t()

  @typedoc "Structured validation error: path, code, message, and optional details."
  @type validation_error :: %{
          required(:path) => [String.t() | integer()],
          required(:code) => String.t() | atom(),
          required(:message) => String.t(),
          optional(:details) => map()
        }

  @typedoc "Validation result on success (normalized value)."
  @type valid :: {:ok, value :: term()}

  @typedoc "Validation failure with detailed errors."
  @type invalid :: {:error, :invalid, [validation_error()]}

  @typedoc "Migration result (new value + optional notes)."
  @type migrated :: {:ok, new_value :: term(), notes :: map()}

  @typedoc "Migration failure with diagnostic context."
  @type migration_error :: {:error, Types.error_code(), Types.error_ctx()}

  @typedoc "Flat scalar map extracted for in‑core indexes."
  @type canonical :: %{optional(String.t() | atom()) => Types.scalar()}

  @typedoc "Redaction policy descriptor used by sinks."
  @type pii_policy_desc :: %{
          # paths to omit from projection
          optional(:exclude) => [String.t()],
          # paths to hash (sha256/blake2)
          optional(:hash) => [String.t()],
          # paths to mask (****)
          optional(:mask) => [String.t()],
          # explicit allow‑list (precedence rules impl‑defined)
          optional(:allow) => [String.t()]
        }

  @doc """
  Validate a payload value against the declared `schema_ref`.
  MUST be pure, side‑effect free, and return either a normalized value or structured errors.

  **Returns:** `{:ok, value}` | `{:error, :invalid, [validation_error]}` | `{:error, code, ctx}` (for system errors).
  """
  @callback validate(schema_ref(), value :: term()) ::
              valid() | invalid() | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Migrate a payload value from `from_ref` to `to_ref`. MUST be deterministic and idempotent
  for the same input. SHOULD avoid destructive data loss; if unavoidable, include `notes` describing
  drops/defaults applied.

  **Returns:** `{:ok, new_value, notes}` | `{:error, code, ctx}`.
  """
  @callback migrate(from_ref :: schema_ref(), to_ref :: schema_ref(), value :: term()) ::
              migrated() | migration_error()

  @doc """
  Extract a **flat map of scalar fields** used for in‑core filtering/indexes. Implementations MAY validate
  against `schema_ref` before extraction or assume the value is already validated. Returned map MUST be
  bounded (enforced by caller) and contain only scalars.

  **Returns:** `%{field => scalar}` | `{:error, code, ctx}`.
  """
  @callback canonical_fields(schema_ref(), value :: term()) ::
              canonical() | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Return a **redaction policy** for the given `schema_ref` to guide sinks when projecting
  to external systems (e.g., remove/hash PII fields). Implementations MAY return `%{}` when
  no redaction is required.

  **Returns:** `%{exclude|hash|mask|allow => [paths]}` | `{:error, code, ctx}`.
  """
  @callback pii_policy(schema_ref(), opts :: map()) ::
              pii_policy_desc() | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Human/machine‑readable description of supported schemas, versions, and compatibility ranges.
  SHOULD include a list like `[%{ref: ..., supersedes: [...], compatible_with: [...]}]`.
  """
  @callback describe() :: %{required(:schemas) => list(map())}
end
