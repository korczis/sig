defmodule Blackboard.Policy do
  @moduledoc """
  Blackboard Authorization & Tenancy Behaviour (ADR‑0007)

  ## Purpose & Scope
  Normative behaviour for **authorization**, **tenancy scoping**, and **subscription gating**
  across the Blackboard system. This layer decides *who* may perform *which action* on *what*
  (board, message/document, or subscription scope). It is intentionally minimal and
  implementation‑agnostic (RBAC, ABAC, custom rules). The API façade MUST call this
  behaviour **before WAL append** for all mutating operations and **before** opening
  subscriptions.

  ## Responsibilities (MUST)
  * Evaluate permissions for CRUD (`put`, `update`, `delete`, `get`, `match`) and `subscribe`.
  * Enforce **tenancy boundaries** based on `bb_id`/`ns` and subject claims.
  * Provide a way to **shape filters** so `match/2` cannot escape tenant scope.
  * Optionally emit **audit** hooks for security monitoring.

  ## Invariants
  * Authorization checks MUST be **pure** and **side‑effect free**.
  * Denials MUST return `{:error, :forbidden, ctx}` with minimally helpful diagnostics
    (e.g., `{reason: :missing_role, required: "writer"}`).
  * Filter shaping MUST NOT broaden access; it may only **restrict** a query.

  ## Telemetry
  Implementations MAY emit `[:bb, :policy, :authorize]` with `duration_ms`, tags `{action, decision}`.

  ## LLM Notes
  * Keep policies explicit and small; prefer table‑driven rules when possible.
  * Treat `subject` as opaque principal (e.g., user id, agent id, JWT claims map).
  * Do not leak PII in denial reasons; prefer coded reasons.
  """

  alias Blackboard.Types

  @typedoc "Opaque principal (user/agent/service) presented for authorization."
  @type subject :: term()

  @typedoc "Action verb checked by the policy layer."
  @type action :: :put | :update | :delete | :get | :match | :subscribe

  @typedoc "Resource target of the authorization check."
  @type resource ::
          Types.bb_id()
          | Types.document()
          | %{required(:bb_id) => Types.bb_id(), optional(any()) => any()}

  @typedoc "Additional context for decisions (request metadata, headers, IP, etc.)."
  @type ctx :: map()

  @typedoc "A shaped filters list guaranteed to be **no broader** than the caller's request."
  @type shaped_filters :: Types.filters()

  @typedoc "Description of policy engine and effective roles for observability."
  @type description :: %{
          # e.g., "rbac", "abac", "custom"
          required(:engine) => String.t(),
          optional(:roles) => [String.t()],
          optional(:tenants) => [String.t()],
          optional(:notes) => map()
        }

  @doc """
  Authorize an `action` by `subject` on a `resource`.

  * For CRUD, `resource` may be a **document** (on update/delete) or a **board scope** (`bb_id`).
  * For `match`, `resource` SHOULD include `{bb_id, ns}` where possible.
  * For `subscribe`, `resource` is the target **topic scope** (typically `bb_id`).

  **Returns:** `:ok` on allow, or `{:error, :forbidden, ctx}` on deny.
  """
  @callback authorize(action(), subject(), resource(), ctx()) ::
              :ok | {:error, :forbidden, Types.error_ctx()}

  @doc """
  Shape a set of **in‑core filters** according to the subject's tenancy and policy. The returned
  filter set MUST be **no broader** than the incoming `filters` (it may add `ns`/tenant constraints
  or tighten predicates). Use this in `match/2` to ensure queries do not cross tenant boundaries.

  **Returns:** `{:ok, shaped_filters}` | `{:error, :forbidden, ctx}`.
  """
  @callback shape_filters(subject(), resource(), Types.filters()) ::
              {:ok, shaped_filters()} | {:error, :forbidden, Types.error_ctx()}

  @doc """
  Optional audit callback invoked by the API façade after a decision is made. Implementations
  SHOULD be non‑blocking and best‑effort. Returning an error MUST NOT affect the main flow.

  **Params:** action, subject, resource, outcome (`:allow | :deny`), context map.
  """
  @callback audit(action(), subject(), resource(), outcome :: :allow | :deny, ctx()) ::
              :ok | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  List effective roles/tenants for the `subject` within an optional board scope. Useful for
  diagnostics and admin tooling. MUST NOT expose sensitive claims.
  """
  @callback describe_subject(subject(), scope :: Types.bb_id() | nil) :: %{
              optional(:roles) => [String.t()],
              optional(:tenants) => [String.t()],
              optional(:attrs) => map()
            }

  @doc """
  Describe the policy engine configuration for observability.
  """
  @callback describe() :: description()
end
