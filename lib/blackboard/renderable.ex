defprotocol Blackboard.Renderable do
  @moduledoc """
  Blackboard UI Presentation Protocol (ADR‑0007)

  ## Purpose & Scope
  Protocol that produces **stable, UI‑ready shapes** for rendering Blackboard documents in
  list rows, cards, and inspector views. This keeps LiveView components decoupled from
  domain specifics and enables LLM‑friendly summaries without leaking raw payloads.

  ## Contracts & Invariants (MUST)
  * **Deterministic:** Same `{doc.id, meta.rev}` → identical shapes.
  * **Pure:** No I/O; derived from the document only.
  * **Bounded:** Avoid huge strings; prefer short titles/subtitles; badges are compact.
  * **Redaction‑aware:** Respect schema PII/redaction rules (do not surface sensitive values).
  * **Version‑stable:** Adding optional fields is allowed; renaming existing keys is a breaking change.

  ## Typical Usage
  * `summary/1` drives stream rows (`MessageItem`) and quick previews.
  * `details/1` powers the right‑pane inspector (sections of key/values and metadata).

  ## LLM Notes
  * Prefer human‑readable titles (first line of text, `name`, etc.) and meaningful badges
    (e.g., `rev`, `kind`, `tags`).
  * Keep `details` grouped into sections with stable titles for predictable layouts.
  """

  @typedoc "Badge descriptor used in summaries."
  @type badge :: %{
          required(:label) => String.t(),
          optional(:variant) => String.t(),
          optional(:title) => String.t()
        }

  @typedoc "One line summary for list rows/cards."
  @type summary_map :: %{
          required(:title) => String.t(),
          optional(:subtitle) => String.t(),
          optional(:badges) => [badge()],
          optional(:meta) => %{
            optional(:rev) => non_neg_integer(),
            optional(:kind) => String.t(),
            optional(:updated_at) => DateTime.t()
          }
        }

  @typedoc "Inspector section with a title and key/value pairs."
  @type section :: %{
          required(:title) => String.t(),
          required(:kv) => %{optional(String.t() | atom()) => String.t()}
        }

  @typedoc "Inspector details payload."
  @type details_map :: %{required(:sections) => [section()], optional(:actions) => [String.t()]}

  @doc """
  Return a concise **summary** suitable for list rows/cards. Keep strings reasonably short
  (UI can truncate). Recommended badges include rev/kind/tags.

  **Returns:** `%{title, subtitle?, badges?, meta?}`.
  """
  @spec summary(map()) :: summary_map()
  def summary(doc)

  @doc """
  Return **details** for the inspector drawer as an ordered list of sections with key/value
  maps. Include envelope metadata (ids, rev, timestamps), canonical indexes, and a terse
  representation of `value` (e.g., first lines or selected fields), honoring redaction.

  **Returns:** `%{sections: [%{title, kv}], actions?: [string]}`.
  """
  @spec details(map()) :: details_map()
  def details(doc)
end
