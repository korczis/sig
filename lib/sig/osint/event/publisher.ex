defmodule Sig.OSINT.Event.Publisher do
  @moduledoc """
  Event publisher for OSINT data changes.

  This module provides functionality for publishing events when OSINT data
  is modified, enabling a reactive architecture where different storage systems
  can maintain consistency. The publisher follows a simple pub/sub pattern:

  1. The primary storage system (PostgreSQL) publishes events on data changes
  2. Secondary storage systems (MeiliSearch, KuzuDB) subscribe to these events
  3. Subscribers react to events by updating their own data stores

  This approach ensures eventual consistency across the distributed database
  architecture while allowing each specialized database to maintain its own
  optimized data structures.
  """

  require Logger
  alias Phoenix.PubSub

  @pubsub_name Sig.PubSub

  @doc """
  Publishes an event when an entity is stored or updated.

  ## Parameters

  - `provider_id`: String identifier of the OSINT provider
  - `entity_id`: Unique identifier of the entity
  - `entity`: Map containing the entity data

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Event.Publisher.publish_entity_stored("justice.cz", "12345678", %{
      ...>   ico: "12345678",
      ...>   name: "Test Company s.r.o."
      ...> })
      :ok
  """
  def publish_entity_stored(provider_id, entity_id, entity) do
    topic = "osint:entity:stored"

    event = %{
      provider_id: provider_id,
      entity_id: entity_id,
      entity: entity,
      timestamp: DateTime.utc_now()
    }

    Logger.debug("Publishing entity stored event for #{entity_id} from #{provider_id}")

    PubSub.broadcast(@pubsub_name, topic, {:entity_stored, event})
  end

  @doc """
  Publishes an event when an entity is deleted.

  ## Parameters

  - `provider_id`: String identifier of the OSINT provider
  - `entity_id`: Unique identifier of the entity

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Event.Publisher.publish_entity_deleted("justice.cz", "12345678")
      :ok
  """
  def publish_entity_deleted(provider_id, entity_id) do
    topic = "osint:entity:deleted"

    event = %{
      provider_id: provider_id,
      entity_id: entity_id,
      timestamp: DateTime.utc_now()
    }

    Logger.debug("Publishing entity deleted event for #{entity_id} from #{provider_id}")

    PubSub.broadcast(@pubsub_name, topic, {:entity_deleted, event})
  end

  @doc """
  Publishes an event when a relationship is created or updated.

  ## Parameters

  - `provider_id`: String identifier of the OSINT provider
  - `source_id`: Identifier of the source entity
  - `target_id`: Identifier of the target entity
  - `relationship`: Map containing the relationship data

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Event.Publisher.publish_relationship_stored("justice.cz", "12345678", "87654321", %{
      ...>   type: :ownership,
      ...>   percentage: 100
      ...> })
      :ok
  """
  def publish_relationship_stored(provider_id, source_id, target_id, relationship) do
    topic = "osint:relationship:stored"

    event = %{
      provider_id: provider_id,
      source_id: source_id,
      target_id: target_id,
      relationship: relationship,
      timestamp: DateTime.utc_now()
    }

    Logger.debug("Publishing relationship stored event from #{source_id} to #{target_id}")

    PubSub.broadcast(@pubsub_name, topic, {:relationship_stored, event})
  end

  @doc """
  Publishes an event when a relationship is deleted.

  ## Parameters

  - `provider_id`: String identifier of the OSINT provider
  - `source_id`: Identifier of the source entity
  - `target_id`: Identifier of the target entity
  - `relationship_type`: Type of the relationship

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Event.Publisher.publish_relationship_deleted("justice.cz", "12345678", "87654321", :ownership)
      :ok
  """
  def publish_relationship_deleted(provider_id, source_id, target_id, relationship_type) do
    topic = "osint:relationship:deleted"

    event = %{
      provider_id: provider_id,
      source_id: source_id,
      target_id: target_id,
      relationship_type: relationship_type,
      timestamp: DateTime.utc_now()
    }

    Logger.debug("Publishing relationship deleted event from #{source_id} to #{target_id}")

    PubSub.broadcast(@pubsub_name, topic, {:relationship_deleted, event})
  end

  @doc """
  Publishes an event when a document is stored or updated.

  ## Parameters

  - `provider_id`: String identifier of the OSINT provider
  - `entity_id`: Identifier of the entity the document belongs to
  - `document`: Map containing the document data

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Event.Publisher.publish_document_stored("justice.cz", "12345678", %{
      ...>   title: "Annual Report 2025",
      ...>   content: "Financial data..."
      ...> })
      :ok
  """
  def publish_document_stored(provider_id, entity_id, document) do
    topic = "osint:document:stored"

    event = %{
      provider_id: provider_id,
      entity_id: entity_id,
      document: document,
      timestamp: DateTime.utc_now()
    }

    Logger.debug("Publishing document stored event for entity #{entity_id}")

    PubSub.broadcast(@pubsub_name, topic, {:document_stored, event})
  end

  @doc """
  Publishes a raw event with custom data.

  This is useful for publishing specialized events that don't fit the standard categories.

  ## Parameters

  - `topic`: String topic for the event
  - `event_type`: Atom representing the event type
  - `data`: Map containing the event data

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Event.Publisher.publish_raw("osint:custom", :data_imported, %{
      ...>   provider_id: "justice.cz",
      ...>   count: 157
      ...> })
      :ok
  """
  def publish_raw(topic, event_type, data) do
    event = Map.put(data, :timestamp, DateTime.utc_now())

    Logger.debug("Publishing raw event #{event_type} to topic #{topic}")

    PubSub.broadcast(@pubsub_name, topic, {event_type, event})
  end
end
