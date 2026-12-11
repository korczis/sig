defprotocol Blackboard.Searchable do
  @moduledoc """
  Blackboard Search Index Declaration Protocol (ADR‑0007)

  ## Purpose & Scope
  Protocol for declaring **search‑oriented fields** and **tags** derived from a Blackboard
  document. Implementations expose a **flat, bounded set of scalar fields** suitable for
  in‑core filtering (`indexes`) and for forwarding to external search engines (e.g., Meili).

  This protocol is **pure metadata extraction** — it performs no I/O and no indexing itself.
  Sinks use these declarations to build projection payloads.

  ## Contracts & Invariants (MUST)
  * **Scalars only:** strings, numbers, booleans, timestamps; no nested maps/lists.
  * **Deterministic:** same `{doc.id, meta.rev}` → identical outputs (key ordering stable).
  * **Bounded:** Callers may enforce caps; implementors SHOULD keep sets compact.
  * **Redaction‑aware:** Respect schema PII policy (omit/hash according to caller policy).
  * **Purity:** No side effects; pure derivation from the document.

  ## Typical Fields
  * `title`, `subtitle`, `kind`, `ns`, `tags`, `author`, `created_at`, `updated_at`.
  * Domain fields (e.g., `priority`, `status`) as scalars; heavy blobs excluded.

  ## LLM Notes
  * Prefer stable, human‑meaningful field names; avoid churn.
  * Put only signal‑bearing data into indexes; noise hurts recall and perf.
  """

  @typedoc "Flat scalar map used for in‑core indexes and external search payloads."
  @type fields :: %{
          optional(String.t() | atom()) => String.t() | number() | boolean() | DateTime.t()
        }

  @typedoc "List of facet‑like tags for quick filtering."
  @type tags :: [String.t()]

  @doc """
  Extract **searchable fields** from the document. Must be deterministic and contain only scalars.

  **Returns:** `%{field => scalar}`.
  """
  @spec index_fields(map()) :: fields()
  def index_fields(doc)

  @doc """
  Extract **search tags** (facets) from the document. Order does not matter; duplicates should be removed.

  **Returns:** `[tag]`.
  """
  @spec search_tags(map()) :: tags()
  def search_tags(doc)
end
