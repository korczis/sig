defmodule Blackboard.Behaviour do
  @moduledoc """
  Behaviour contract for the Blackboard system.

  The Blackboard provides a **shared communication and knowledge space**
  for multi-agent coordination. It supports predictable IDs, hierarchical
  addressing, meta-aware entries, and extensible storage backends.

  Implementations MUST:
  - Ensure deterministic ID handling (`/blackboards/{id}/messages/{id}`)
  - Wrap values in `Blackboard.Envelope`
  - Broadcast write/update/delete events over PubSub
  - Support persistence through chosen backend (Mnesia, ETS, Nebulex, etc.)
  - Enforce DRY, composable, macro-friendly design

  This behaviour forms the contract for:
  - In-memory ephemeral blackboards
  - Persistent/distributed blackboards
  - External sync layers (Meilisearch, KuzuDB, etc.)
  """

  alias Blackboard.Envelope

  @typedoc "Unique identifier for a blackboard instance"
  @type blackboard_id :: String.t()

  @typedoc "Unique identifier for an entry/message within a blackboard"
  @type message_id :: String.t()

  @typedoc "Envelope wrapping the stored value + metadata"
  @type envelope :: Envelope.t()

  @typedoc "Return type for Blackboard operations"
  @type result :: {:ok, envelope} | {:error, term()}

  @doc """
  Initialize a new blackboard with given `blackboard_id`.

  Must be idempotent — calling with same ID should not break.
  """
  @callback create_blackboard(blackboard_id) :: :ok | {:error, term()}

  @doc """
  Delete a blackboard and all contained messages.
  """
  @callback delete_blackboard(blackboard_id) :: :ok | {:error, term()}

  @doc """
  Insert a new message into the blackboard.

  `envelope` MUST contain:
  - `:id` (message_id)
  - `:blackboard_id`
  - `:meta` (schema, version, revision, etc.)
  - `:value` (payload)

  Must broadcast insertion event via PubSub.
  """
  @callback put_message(blackboard_id, envelope) :: result

  @doc """
  Retrieve a message by its ID.
  """
  @callback get_message(blackboard_id, message_id) :: result

  @doc """
  Update an existing message, incrementing its revision.
  Must broadcast update event.
  """
  @callback update_message(blackboard_id, message_id, envelope) :: result

  @doc """
  Delete a message by its ID.
  Must broadcast deletion event.
  """
  @callback delete_message(blackboard_id, message_id) :: :ok | {:error, term()}

  @doc """
  List all messages, optionally filtered by query pattern.
  Backend decides query semantics (pattern match, search, etc.).
  """
  @callback list_messages(blackboard_id, opts :: keyword()) ::
              {:ok, [envelope]} | {:error, term()}

  @doc """
  Subscribe to changes (insert/update/delete) on a given blackboard.
  """
  @callback subscribe(blackboard_id) :: :ok | {:error, term()}

  @doc """
  Unsubscribe from changes on a given blackboard.
  """
  @callback unsubscribe(blackboard_id) :: :ok | {:error, term()}
end
