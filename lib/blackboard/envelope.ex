defmodule Blackboard.Envelope do
  @moduledoc """
  Message envelope structure for blackboard communication.

  The Envelope wraps all blackboard messages with consistent metadata,
  routing information, and version tracking according to ADR-0010.

  ## Structure

  Every blackboard message is wrapped in an envelope containing:

  - `id` - Unique message identifier within the blackboard
  - `blackboard_id` - Identifier for the blackboard instance
  - `meta` - Metadata including schema, version, and tracking information
  - `value` - The actual message payload

  ## Usage

      envelope = %Blackboard.Envelope{
        id: "msg_001",
        blackboard_id: "agent_coordination",
        meta: %{
          schema: "agent_state",
          version: "1.0",
          revision: 1,
          created_at: DateTime.utc_now(),
          updated_at: DateTime.utc_now()
        },
        value: %{status: :active, task: "coordination"}
      }

  ## Metadata Schema

  The `meta` field supports the following standard keys:

  - `:schema` - Schema identifier for the message content
  - `:version` - Schema version for evolution support
  - `:revision` - Monotonic revision counter for CAS operations
  - `:created_at` - Timestamp when the message was first created
  - `:updated_at` - Timestamp of the last modification
  - `:ttl` - Time-to-live in seconds (optional)
  - `:tags` - List of tags for classification and filtering
  - `:content_type` - MIME type or content type identifier
  - `:encoding` - Content encoding (e.g., "gzip", "json")

  Custom metadata can be added as needed by specific use cases.

  ## Protocol Implementations

  The Envelope implements several protocols for system integration:

  - `Blackboard.Identifiable` - Provides predictable ID handling
  - `Blackboard.Encodable` - Supports JSON/binary serialization
  - `Blackboard.Projectable` - Enables GraphQL/REST projections
  - `Jason.Encoder` - Direct JSON encoding support
  - `Inspect` - Pretty printing for debugging

  ## Validation

  Envelopes are validated to ensure:

  - Both `id` and `blackboard_id` are non-empty strings
  - `meta` is a map with valid metadata structure
  - `value` can be any term that supports the required protocols

  ## Examples

      # Create a simple message envelope
      envelope = %Blackboard.Envelope{
        id: "greeting_001",
        blackboard_id: "chat_room",
        meta: %{schema: "text_message", version: "1.0"},
        value: %{text: "Hello, world!", sender: "agent_1"}
      }

      # Access envelope components
      message_id = envelope.id
      content = envelope.value
      schema = envelope.meta.schema

      # Update envelope value while preserving metadata
      updated_envelope = %{envelope | value: %{envelope.value | status: :processed}}

  ## Thread Safety

  Envelope structs are immutable and thread-safe. All modifications
  create new envelope instances, making them safe for concurrent access
  across multiple processes and nodes.

  ## Serialization

  Envelopes support multiple serialization formats:

      # JSON serialization
      json = Jason.encode!(envelope)
      decoded = Jason.decode!(json, keys: :atoms)

      # Binary serialization
      binary = :erlang.term_to_binary(envelope)
      restored = :erlang.binary_to_term(binary)

  ## Integration with Storage

  Storage backends use envelopes as the standard unit of persistence:

      # Store envelope
      {:ok, stored_envelope} = storage.put_message(blackboard_id, envelope)

      # Retrieve envelope
      {:ok, envelope} = storage.get_message(blackboard_id, message_id)

  The envelope structure ensures consistent handling across all storage
  backends and maintains compatibility with distributed scenarios.
  """

  @typedoc """
  Message envelope containing metadata and payload.

  The envelope wraps all blackboard messages with consistent structure:
  - `id`: Unique identifier for the message within the blackboard
  - `blackboard_id`: Identifier for the blackboard instance
  - `meta`: Map containing metadata like schema, version, timestamps
  - `value`: The actual message payload (can be any term)
  """
  @type t :: %__MODULE__{
          id: String.t(),
          blackboard_id: String.t(),
          meta: meta(),
          value: term()
        }

  @typedoc """
  Metadata map with standard and custom fields.

  Standard metadata fields:
  - `:schema` - Content schema identifier
  - `:version` - Schema version string
  - `:revision` - Monotonic revision counter
  - `:created_at` - Creation timestamp
  - `:updated_at` - Last modification timestamp
  - `:ttl` - Time-to-live in seconds
  - `:tags` - List of classification tags
  - `:content_type` - Content type identifier
  - `:encoding` - Content encoding specification
  """
  @type meta :: %{
          optional(:schema) => String.t(),
          optional(:version) => String.t(),
          optional(:revision) => pos_integer(),
          optional(:created_at) => DateTime.t(),
          optional(:updated_at) => DateTime.t(),
          optional(:ttl) => pos_integer(),
          optional(:tags) => [String.t()],
          optional(:content_type) => String.t(),
          optional(:encoding) => String.t(),
          optional(atom()) => term()
        }

  @enforce_keys [:id, :blackboard_id, :meta, :value]
  defstruct [:id, :blackboard_id, :meta, :value]

  @doc """
  Create a new envelope with the given components.

  ## Examples

      iex> envelope = Blackboard.Envelope.new("msg_1", "board_1", %{schema: "test"}, %{data: "value"})
      iex> envelope.id
      "msg_1"
      iex> envelope.blackboard_id
      "board_1"
      iex> envelope.value
      %{data: "value"}

  """
  @spec new(String.t(), String.t(), meta(), term()) :: t()
  def new(id, blackboard_id, meta, value) do
    %__MODULE__{
      id: id,
      blackboard_id: blackboard_id,
      meta: meta,
      value: value
    }
  end

  @doc """
  Create a new envelope with automatic metadata generation.

  Automatically adds creation timestamp and default revision.

  ## Examples

      iex> envelope = Blackboard.Envelope.create("msg_1", "board_1", %{data: "value"})
      iex> envelope.meta.revision
      1
      iex> is_struct(envelope.meta.created_at, DateTime)
      true

  """
  @spec create(String.t(), String.t(), term(), keyword()) :: t()
  def create(id, blackboard_id, value, opts \\ []) do
    now = DateTime.utc_now()

    base_meta = %{
      revision: 1,
      created_at: now,
      updated_at: now
    }

    custom_meta = Keyword.get(opts, :meta, %{})
    meta = Map.merge(base_meta, custom_meta)

    %__MODULE__{
      id: id,
      blackboard_id: blackboard_id,
      meta: meta,
      value: value
    }
  end

  @doc """
  Update the envelope value while preserving metadata structure.

  Updates the value and increments the revision counter.

  ## Examples

      iex> envelope = Blackboard.Envelope.create("msg_1", "board_1", %{count: 1})
      iex> updated = Blackboard.Envelope.update_value(envelope, %{count: 2})
      iex> updated.value.count
      2
      iex> updated.meta.revision
      2

  """
  @spec update_value(t(), term()) :: t()
  def update_value(%__MODULE__{} = envelope, new_value) do
    updated_meta =
      envelope.meta
      |> Map.update(:revision, 1, &(&1 + 1))
      |> Map.put(:updated_at, DateTime.utc_now())

    %{envelope | value: new_value, meta: updated_meta}
  end

  @doc """
  Update the envelope metadata.

  Merges new metadata with existing metadata, preserving standard fields.

  ## Examples

      iex> envelope = Blackboard.Envelope.create("msg_1", "board_1", %{data: "value"})
      iex> updated = Blackboard.Envelope.update_meta(envelope, %{schema: "new_schema"})
      iex> updated.meta.schema
      "new_schema"
      iex> updated.meta.revision
      1

  """
  @spec update_meta(t(), meta()) :: t()
  def update_meta(%__MODULE__{} = envelope, new_meta) do
    merged_meta = Map.merge(envelope.meta, new_meta)
    %{envelope | meta: merged_meta}
  end

  @doc """
  Check if the envelope has expired based on TTL.

  ## Examples

      iex> past_time = DateTime.add(DateTime.utc_now(), -3600, :second)
      iex> envelope = Blackboard.Envelope.create("msg_1", "board_1", %{data: "value"},
      ...>   meta: %{ttl: 1800, created_at: past_time})
      iex> Blackboard.Envelope.expired?(envelope)
      true

  """
  @spec expired?(t()) :: boolean()
  def expired?(%__MODULE__{meta: %{ttl: ttl, created_at: created_at}}) when is_integer(ttl) do
    expiry_time = DateTime.add(created_at, ttl, :second)
    DateTime.before?(expiry_time, DateTime.utc_now())
  end

  def expired?(%__MODULE__{}), do: false

  @doc """
  Get the hierarchical address for this envelope.

  Returns the full address in the format "/blackboards/{blackboard_id}/messages/{id}".

  ## Examples

      iex> envelope = Blackboard.Envelope.create("msg_1", "board_1", %{data: "value"})
      iex> Blackboard.Envelope.address(envelope)
      "/blackboards/board_1/messages/msg_1"

  """
  @spec address(t()) :: String.t()
  def address(%__MODULE__{id: id, blackboard_id: blackboard_id}) do
    "/blackboards/#{blackboard_id}/messages/#{id}"
  end

  @doc """
  Extract tags from the envelope metadata.

  ## Examples

      iex> envelope = Blackboard.Envelope.create("msg_1", "board_1", %{data: "value"},
      ...>   meta: %{tags: ["urgent", "agent"]})
      iex> Blackboard.Envelope.tags(envelope)
      ["urgent", "agent"]

  """
  @spec tags(t()) :: [String.t()]
  def tags(%__MODULE__{meta: %{tags: tags}}) when is_list(tags), do: tags
  def tags(%__MODULE__{}), do: []

  @doc """
  Add tags to the envelope metadata.

  ## Examples

      iex> envelope = Blackboard.Envelope.create("msg_1", "board_1", %{data: "value"})
      iex> tagged = Blackboard.Envelope.add_tags(envelope, ["urgent", "priority"])
      iex> Blackboard.Envelope.tags(tagged)
      ["urgent", "priority"]

  """
  @spec add_tags(t(), [String.t()]) :: t()
  def add_tags(%__MODULE__{} = envelope, new_tags) when is_list(new_tags) do
    current_tags = tags(envelope)
    combined_tags = Enum.uniq(current_tags ++ new_tags)
    update_meta(envelope, %{tags: combined_tags})
  end

  @doc """
  Validate envelope structure and content.

  Returns `:ok` if valid, `{:error, reason}` otherwise.

  ## Examples

      iex> envelope = Blackboard.Envelope.create("msg_1", "board_1", %{data: "value"})
      iex> Blackboard.Envelope.validate(envelope)
      :ok

      iex> invalid = %Blackboard.Envelope{id: "", blackboard_id: "board", meta: %{}, value: nil}
      iex> Blackboard.Envelope.validate(invalid)
      {:error, :empty_id}

  """
  @spec validate(t()) :: :ok | {:error, atom()}
  def validate(%__MODULE__{} = envelope) do
    with :ok <- validate_id(envelope.id),
         :ok <- validate_blackboard_id(envelope.blackboard_id),
         :ok <- validate_meta(envelope.meta) do
      :ok
    end
  end

  def validate(_), do: {:error, :invalid_envelope}

  # Private validation functions

  defp validate_id(id) when is_binary(id) and byte_size(id) > 0, do: :ok
  defp validate_id(""), do: {:error, :empty_id}
  defp validate_id(nil), do: {:error, :missing_id}
  defp validate_id(_), do: {:error, :invalid_id}

  defp validate_blackboard_id(id) when is_binary(id) and byte_size(id) > 0, do: :ok
  defp validate_blackboard_id(""), do: {:error, :empty_blackboard_id}
  defp validate_blackboard_id(nil), do: {:error, :missing_blackboard_id}
  defp validate_blackboard_id(_), do: {:error, :invalid_blackboard_id}

  defp validate_meta(meta) when is_map(meta), do: :ok
  defp validate_meta(_), do: {:error, :invalid_meta}

  # Protocol implementations

  defimpl Jason.Encoder do
    def encode(envelope, opts) do
      envelope
      |> Map.from_struct()
      |> Jason.Encode.map(opts)
    end
  end

  defimpl Inspect do
    def inspect(envelope, opts) do
      %{
        id: envelope.id,
        blackboard_id: envelope.blackboard_id,
        meta: envelope.meta,
        value: envelope.value
      }
      |> Kernel.inspect(opts)
    end
  end
end
