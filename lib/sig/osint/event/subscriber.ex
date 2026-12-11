defmodule Sig.OSINT.Event.Subscriber do
  @moduledoc """
  Event subscriber for OSINT data changes.

  This module provides functionality for subscribing to events when OSINT data
  is modified, enabling a reactive architecture where different storage systems
  can maintain consistency. It complements the Publisher module by:

  1. Handling subscriptions to specific event topics
  2. Routing events to appropriate callback functions
  3. Managing subscription lifecycles

  Subscribers (typically specialized storage adapters like MeiliSearch or KuzuDB)
  can register handlers for specific event types, allowing them to react to
  changes in the primary storage system (PostgreSQL) and maintain eventual
  consistency across the distributed database architecture.
  """

  require Logger
  alias Phoenix.PubSub

  @pubsub_name Sig.PubSub

  @doc """
  Subscribes to entity stored events.

  ## Parameters

  - `handler`: Function to call when an entity is stored or updated

  ## Returns

  - `:ok` on success

  ## Examples

      # Sig.OSINT.Event.Subscriber.subscribe_entity_stored(fn event ->
      #   IO.puts("Entity stored: " <> event.entity_id)
      # end)
      :ok
  """
  def subscribe_entity_stored(handler) when is_function(handler, 1) do
    topic = "osint:entity:stored"

    subscribe(topic, fn
      {:entity_stored, event} ->
        handler.(event)
        # :ignore
    end)
  end

  @doc """
  Subscribes to entity deleted events.

  ## Parameters

  - `handler`: Function to call when an entity is deleted

  ## Returns

  - `:ok` on success

  ## Examples

      # Sig.OSINT.Event.Subscriber.subscribe_entity_deleted(fn event ->
      #   IO.puts("Entity deleted: " <> event.entity_id)
      # end)
      :ok
  """
  def subscribe_entity_deleted(handler) when is_function(handler, 1) do
    topic = "osint:entity:deleted"

    subscribe(topic, fn
      {:entity_deleted, event} ->
        handler.(event)
        # :ignore
    end)
  end

  @doc """
  Subscribes to relationship stored events.

  ## Parameters

  - `handler`: Function to call when a relationship is created or updated

  ## Returns

  - `:ok` on success

  ## Examples

      # Sig.OSINT.Event.Subscriber.subscribe_relationship_stored(fn event ->
      #   IO.puts("Relationship stored: " <> event.source_id <> " -> " <> event.target_id)
      # end)
      :ok
  """
  def subscribe_relationship_stored(handler) when is_function(handler, 1) do
    topic = "osint:relationship:stored"

    subscribe(topic, fn
      {:relationship_stored, event} ->
        handler.(event)
        # :ignore
    end)
  end

  @doc """
  Subscribes to relationship deleted events.

  ## Parameters

  - `handler`: Function to call when a relationship is deleted

  ## Returns

  - `:ok` on success

  ## Examples

      # Sig.OSINT.Event.Subscriber.subscribe_relationship_deleted(fn event ->
      #   IO.puts("Relationship between \#{event.source_id} and \#{event.target_id} was deleted")
      # end)
      :ok
  """
  def subscribe_relationship_deleted(handler) when is_function(handler, 1) do
    topic = "osint:relationship:deleted"

    subscribe(topic, fn
      {:relationship_deleted, event} ->
        handler.(event)
        # :ignore
    end)
  end

  @doc """
  Subscribes to document stored events.

  ## Parameters

  - `handler`: Function to call when a document is stored or updated

  ## Returns

  - `:ok` on success

  ## Examples

      # Sig.OSINT.Event.Subscriber.subscribe_document_stored(fn event ->
      #   IO.puts("Document for entity \#{event.entity_id} was stored")
      # end)
      :ok
  """
  def subscribe_document_stored(handler) when is_function(handler, 1) do
    topic = "osint:document:stored"

    subscribe(topic, fn
      {:document_stored, event} ->
        handler.(event)
        # :ignore
    end)
  end

  @doc """
  Subscribes to custom events on a specific topic.

  ## Parameters

  - `topic`: String topic to subscribe to
  - `event_type`: Atom representing the event type to filter for
  - `handler`: Function to call when the specified event type is received

  ## Returns

  - `:ok` on success

  ## Examples

      # Sig.OSINT.Event.Subscriber.subscribe_custom("osint:custom", :data_imported, fn event ->
      #   IO.puts("Data import completed: \#{event.count} records")
      # end)
      :ok
  """
  def subscribe_custom(topic, event_type, handler) when is_function(handler, 1) do
    # handle_info/2 finds the topic of a custom event type here
    Process.put({:osint_topic, event_type}, topic)

    subscribe(topic, fn
      {^event_type, event} ->
        handler.(event)
        # :ignore
    end)
  end

  @doc """
  Unsubscribes from a specific topic.

  ## Parameters

  - `topic`: String topic to unsubscribe from

  ## Returns

  - `:ok` on success

  ## Examples

      # Sig.OSINT.Event.Subscriber.unsubscribe("osint:entity:stored")
      :ok
  """
  def unsubscribe(topic) do
    PubSub.unsubscribe(@pubsub_name, topic)
  end

  @doc """
  Unsubscribes from all OSINT topics.

  ## Returns

  - `:ok` on success

  ## Examples

      # Sig.OSINT.Event.Subscriber.unsubscribe_all()
      :ok
  """
  def unsubscribe_all do
    topics = [
      "osint:entity:stored",
      "osint:entity:deleted",
      "osint:relationship:stored",
      "osint:relationship:deleted",
      "osint:document:stored"
    ]

    Enum.each(topics, &unsubscribe/1)
    :ok
  end

  @doc """
  Starts supervised subscribers for all storage adapters.

  This function is typically called during application startup to initialize
  all event subscribers that keep specialized databases in sync with the
  primary PostgreSQL database.

  ## Returns

  - `:ok` on success

  ## Examples

      # Sig.OSINT.Event.Subscriber.start_subscribers()
      :ok
  """
  def start_subscribers do
    Logger.info("Starting OSINT event subscribers")

    # MeiliSearch subscriber for full-text search
    if Code.ensure_loaded?(Sig.OSINT.Storage.MeiliSearch) do
      Logger.info("Starting MeiliSearch subscriber")
      subscribe_entity_stored(&Sig.OSINT.Storage.MeiliSearch.handle_entity_stored/1)
      subscribe_entity_deleted(&Sig.OSINT.Storage.MeiliSearch.handle_entity_deleted/1)
      subscribe_document_stored(&Sig.OSINT.Storage.MeiliSearch.handle_document_stored/1)
    end

    # KuzuDB subscriber for graph relationships
    if Code.ensure_loaded?(Sig.OSINT.Storage.KuzuDB) do
      Logger.info("Starting KuzuDB subscriber")
      subscribe_entity_stored(&Sig.OSINT.Storage.KuzuDB.handle_entity_stored/1)
      subscribe_entity_deleted(&Sig.OSINT.Storage.KuzuDB.handle_entity_deleted/1)
      subscribe_relationship_stored(&Sig.OSINT.Storage.KuzuDB.handle_relationship_stored/1)
      subscribe_relationship_deleted(&Sig.OSINT.Storage.KuzuDB.handle_relationship_deleted/1)
    end

    :ok
  end

  # Private functions

  defp subscribe(topic, handler) do
    Logger.debug("Subscribing to #{topic}")

    case PubSub.subscribe(@pubsub_name, topic) do
      :ok ->
        # Store the handler in the process dictionary for this topic
        Process.put({:osint_handler, topic}, handler)
        :ok

      error ->
        Logger.error("Failed to subscribe to #{topic}: #{inspect(error)}")
        error
    end
  end

  # This function is called by Phoenix.PubSub when an event is broadcast
  def handle_info(message, state) do
    {event_type, _event} = message
    topic = event_topic(event_type)

    if topic do
      case Process.get({:osint_handler, topic}) do
        handler when is_function(handler, 1) ->
          # Call the handler with the event
          try do
            handler.(message)
          rescue
            error ->
              Logger.error("Error handling event #{inspect(event_type)}: #{inspect(error)}")
          end

        nil ->
          Logger.warning("No handler registered for topic #{topic}")
      end
    end

    {:noreply, state}
  end

  defp event_topic(event_type) do
    case event_type do
      :entity_stored -> "osint:entity:stored"
      :entity_deleted -> "osint:entity:deleted"
      :relationship_stored -> "osint:relationship:stored"
      :relationship_deleted -> "osint:relationship:deleted"
      :document_stored -> "osint:document:stored"
      # A custom event type maps to the topic it was subscribed on, if any
      other -> Process.get({:osint_topic, other})
    end
  end
end
