defprotocol Blackboard.Identifiable do
  @moduledoc """
  Blackboard ID Normalization Protocol (ADR‑0007)

  ## Purpose & Scope
  Protocol for **normalizing and interrogating identifiers** across blackboard domain
  entities (documents, boards, and ID strings). It provides a uniform way for call sites
  to obtain canonical IDs and determine whether an identifier is a **surrogate** (opaque)
  vs. **hierarchical/slug** form.

  Implementations are expected for:
  * **Documents** (the envelope map/struct) — extract `doc_id` and `bb_id`.
  * **Board descriptors** (structs or maps with `:bb_id`).
  * **ID strings/binaries** — pass‑through with normalization logic.

  ## Contracts & Invariants
  * `to_id/1` MUST return a **canonical ID** (internal hierarchical form) for the input
    term. If the input represents a board (not a document), returning the board ID is
    acceptable. Callers that require a specific flavor should use `bb_id/1` or domain‑specific
    helpers.
  * `bb_id/1` MUST return the canonical **board ID** for the input term or raise a
    `Protocol.UndefinedError` if the concept does not apply.
  * `surrogate?/1` MUST return true if the input corresponds to an **opaque surrogate** form
    (e.g., `bb_ulid_*` or `msg_ulid_*`), false otherwise.
  * Implementations MUST be **lossless** and **reversible** with the ID helpers defined in the
    codebase (slug ↔ hierarchical ↔ surrogate), and MUST NOT mutate or invent identifiers.

  ## LLM Notes
  * Prefer `bb_id/1` when the board scope is explicitly needed; use `to_id/1` for generic
    normalization.
  * Avoid ad‑hoc string operations for ID parsing outside of the central ID helpers.

  ## Examples (shape only)
      iex> Blackboard.Identifiable.to_id("msg~bb~acme~chat~01J5Z8...")
      "msg:bb:acme:chat:01J5Z8..."

      iex> Blackboard.Identifiable.bb_id(%{bb_id: "bb~acme~chat"})
      "bb:acme:chat"

      iex> Blackboard.Identifiable.surrogate?("msg_ulid_01J5Z8...")
      true
  """

  @doc """
  Return the **canonical ID** (internal hierarchical form) for the given term.
  If the term represents a board, returns the canonical board ID; if it represents a
  document, returns the canonical document ID.

  **Must:** be lossless and reversible; MUST NOT invent identifiers.
  """
  @spec to_id(term()) :: String.t()
  def to_id(term)

  @doc """
  Return the **canonical board ID** (internal hierarchical form) for the given term.
  Implementations MUST raise `Protocol.UndefinedError` if the concept does not apply
  to the given term (e.g., a bare document ID string with no board context).
  """
  @spec bb_id(term()) :: String.t()
  def bb_id(term)

  @doc """
  Whether the term denotes a **surrogate** (opaque ULID‑based) identifier.
  Returns `true` for forms like `bb_ulid_*` and `msg_ulid_*`, `false` otherwise.
  """
  @spec surrogate?(term()) :: boolean()
  def surrogate?(term)
end
