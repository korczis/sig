defprotocol Blackboard.Projectable do
  @moduledoc """
  Blackboard Projection Mapping Protocol (ADR‑0007)

  ## Purpose & Scope
  Protocol that maps a **Blackboard document** (envelope) into **projection‑ready forms**
  for external systems. In v1 we target:

  * **Meilisearch** (full‑text index)
  * **KuzuDB** (property graph: nodes/edges)

  The protocol returns **idempotent, deterministic** shapes that sinks can upsert/delete
  without additional domain knowledge. It deliberately avoids any network I/O — sinks
  perform the actual side‑effects using these shapes.

  ## Contracts & Invariants (MUST)
  * **Idempotency:** For the same `{doc.id, meta.rev}` the returned projection MUST be
    byte‑identical (or compare‑equal for maps/lists) — enabling deduplication in sinks.
  * **Determinism:** Field ordering and normalization MUST be stable (sorted keys, etc.).
  * **Bounds:** Output MUST respect configured caps (field counts/lengths) enforced by sinks.
  * **Redaction:** Projection MUST honor schema‑level PII policy (omit/hash/mask where declared).
  * **Purity:** No side effects and no I/O in protocol implementations.

  ## Deletion Semantics
  Deletions use dedicated functions (`to_meili_delete/1`, `to_kuzu_delete/1`) so sinks can
  issue **exact delete** operations (by index/key or node/edge identity) without rehydrating
  full payloads.

  ## LLM Notes
  * Use `c:Blackboard.Schema.canonical_fields/2` for stable scalar fields.
  * Prefer human‑readable titles/subtitles in Meili docs; keep heavy blobs out.
  * Encode graph identities deterministically (labels + canonical IDs).
  """

  @typedoc "Meilisearch index name (lowercase snake or kebab)."
  @type meili_index :: String.t()

  @typedoc "Primary key used by Meilisearch (stable, typically DOCID slug)."
  @type meili_pk :: String.t()

  @typedoc "Meilisearch upsert payload: index + id + flat document map."
  @type meili_doc :: %{
          required(:index) => meili_index(),
          required(:id) => meili_pk(),
          required(:doc) => map()
        }

  @typedoc "Kuzu graph op — normalized, idempotent changes for sinks to apply."
  @type kuzu_op ::
          {:node_upsert, label :: String.t(), id :: String.t(), props :: map()}
          | {:edge_upsert, label :: String.t(), from_id :: String.t(), to_id :: String.t(),
             props :: map()}
          | {:node_delete, label :: String.t(), id :: String.t()}
          | {:edge_delete, label :: String.t(), from_id :: String.t(), to_id :: String.t()}

  @typedoc "List of Kuzu operations to represent the current document state."
  @type kuzu_changes :: [kuzu_op()]

  @doc """
  Produce a **Meilisearch upsert** mapping for the given document. MUST be deterministic and
  idempotent for the same `{doc.id, meta.rev}`. **Redaction** rules (if any) MUST already be
  applied (e.g., PII fields removed/hashed) by the implementation.

  **Returns:** `{:ok, %{index, id, doc}}` | `{:skip, reason}` | `{:error, code, ctx}`.
  """
  @spec to_meili(map()) :: {:ok, meili_doc()} | {:skip, term()} | {:error, atom(), map()}
  def to_meili(doc)

  @doc """
  Produce a **Kuzu graph change set** (nodes/edges upserts) representing the current document
  state. MUST be deterministic and idempotent for the same `{doc.id, meta.rev}`.

  **Returns:** `{:ok, kuzu_changes}` | `{:skip, reason}` | `{:error, code, ctx}`.
  """
  @spec to_kuzu(map()) :: {:ok, kuzu_changes()} | {:skip, term()} | {:error, atom(), map()}
  def to_kuzu(doc)

  @doc """
  Produce a **Meilisearch delete** mapping sufficient for exact deletion without payload access
  (typically `index` + primary key).

  **Returns:** `{:ok, %{index, id}}` | `{:skip, reason}` | `{:error, code, ctx}`.
  """
  @spec to_meili_delete(map()) ::
          {:ok, %{index: meili_index(), id: meili_pk()}}
          | {:skip, term()}
          | {:error, atom(), map()}
  def to_meili_delete(doc)

  @doc """
  Produce a **Kuzu delete** change set for removing graph artifacts that were previously created
  for this document.

  **Returns:** `{:ok, kuzu_changes}` | `{:skip, reason}` | `{:error, code, ctx}`.
  """
  @spec to_kuzu_delete(map()) :: {:ok, kuzu_changes()} | {:skip, term()} | {:error, atom(), map()}
  def to_kuzu_delete(doc)
end
