defprotocol Blackboard.Encodable do
  @moduledoc """
  Blackboard Payload Encoding Protocol (ADR‑0007)

  ## Purpose & Scope
  Protocol that standardizes **encoding/decoding** of document payloads (`Document.value`)
  into an **opaque binary** with a declared `codec` (e.g., `:json`, `:msgpack`, `:erlang`, `{:protobuf, mod}`),
  and provides **canonical bytes** for stable hashing (`content_hash`).

  This protocol is used by the API/WAL/storage layers to:
  * Persist or transmit a compact, deterministic representation of values.
  * Compute a **stable hash** of the canonical bytes for idempotency and deduplication.
  * Support heterogeneous payload types while keeping call‑sites DRY and predictable.

  ## Contracts & Invariants (MUST)
  * **Round‑trip:** `decode(encode(v,c), c) == {:ok, v}` for supported `v`/`c` pairs.
  * **Determinism:** `canonical_bytes(v,c)` MUST be byte‑identical for semantically equal values.
  * **Purity:** All functions MUST be pure and side‑effect free.
  * **Erroring:** Unsupported values/codecs MUST yield `{:error, :invalid, ctx}`.

  ## Recommended Codecs
  * `:json` — canonical JSON (sorted keys, stable float rendering).
  * `:erlang` — term_to_binary/2 with deterministic options.
  * `:msgpack` — canonicalized options.
  * `{:protobuf, Mod}` — using `Mod.encode/1` with deterministic fields ordering.

  ## LLM Notes
  * Prefer `canonical_bytes/2` + a **single place** for hashing; avoid duplicating hashing logic.
  * Keep large binary blobs out of `indexes`; they belong in `value` only.
  * Encoding choice is per‑document or per‑schema; store the `codec` in `meta` when needed.
  """

  @typedoc "Codec identifier. Examples: `:json`, `:erlang`, `:msgpack`, `{:protobuf, MyMod}`."
  @type codec :: atom() | {atom(), module()}

  @typedoc "Opaque, canonical binary representation of a value for persistence and hashing."
  @type canonical :: binary()

  @typedoc "Hash algorithm for `content_hash`."
  @type hash_algo :: :blake2b | :sha256

  @doc """
  Encode a value using the specified `codec`.

  **Returns:** `{:ok, binary}` | `{:error, :invalid, ctx}`.
  """
  @spec encode(term(), codec()) :: {:ok, binary()} | {:error, :invalid, map()}
  def encode(value, codec)

  @doc """
  Decode a binary using the specified `codec`.

  **Returns:** `{:ok, value}` | `{:error, :invalid, ctx}`.
  """
  @spec decode(binary(), codec()) :: {:ok, term()} | {:error, :invalid, map()}
  def decode(binary, codec)

  @doc """
  Produce **canonical bytes** for a value with the given `codec`. Canonicalization MUST ensure
  that semantically equivalent values yield **byte‑identical** output — e.g., sorted object keys
  for JSON, deterministic field ordering for protobuf, stable float formatting, etc.

  **Returns:** `{:ok, canonical_bytes}` | `{:error, :invalid, ctx}`.
  """
  @spec canonical_bytes(term(), codec()) :: {:ok, canonical()} | {:error, :invalid, map()}
  def canonical_bytes(value, codec)

  @doc """
  Compute a **content hash** over `canonical_bytes(value, codec)` using the specified algorithm.
  This hash is used as the `meta.content_hash` for idempotent WAL appends and sink projections.

  **Returns:** `{:ok, hash_binary}` | `{:error, :invalid, ctx}`.
  """
  @spec content_hash(term(), codec(), hash_algo()) :: {:ok, binary()} | {:error, :invalid, map()}
  def content_hash(value, codec, algo)
end
