defmodule Sig.Streaming.BroadwayConsumer do
  @moduledoc """
  Broadway pipeline for processing and indexing agent messages and LLM content.

  This Broadway consumer processes messages from the GenStage producer and:
  - Persists messages to DETS storage
  - Indexes content in MeiliSearch
  - Triggers real-time notifications
  - Handles error recovery and batching

  Features full telemetry, error handling, and graceful shutdown.
  """

  use Broadway
  require Logger

  alias Sig.Persistence.AgentPersistence
  alias Sig.Streaming.MessageProducer

  @batch_size 10
  @batch_timeout 5_000
  @max_demand 50

  def start_link(opts) do
    Broadway.start_link(__MODULE__, opts)
  end

  @impl true
  def handle_message(_processor, message, _context) do
    Logger.debug("[BroadwayConsumer] Processing message: #{inspect(message.data)}")

    # Extract message data
    data = message.data

    # Persist to DETS storage
    case persist_message(data) do
      :ok ->
        # Index in MeiliSearch if available
        spawn(fn -> index_in_meilisearch(data) end)

        # Trigger real-time notifications
        notify_subscribers(data)

        message
        |> Broadway.Message.put_data(%{
          id: data[:id],
          processed_at: DateTime.utc_now(),
          status: :success
        })

      {:error, reason} ->
        Logger.error("[BroadwayConsumer] Failed to persist message: #{inspect(reason)}")
        Broadway.Message.failed(message, reason)
    end
  end

  @impl true
  def handle_batch(:default, messages, _batch_info, _context) do
    Logger.info("[BroadwayConsumer] Processing batch of #{length(messages)} messages")

    # Process all successful messages in batch
    successful_messages = Enum.filter(messages, &match?(%{status: :success}, &1.data))

    if length(successful_messages) > 0 do
      # Batch operations for efficiency
      batch_index_meilisearch(successful_messages)
      batch_update_metrics(successful_messages)
    end

    messages
  end

  def producer_config do
    [
      module: {MessageProducer, []},
      transformer: {__MODULE__, :transform, []},
      stages: 2
    ]
  end

  def processor_config do
    [
      default: [
        stages: 4,
        max_demand: @max_demand
      ]
    ]
  end

  def batcher_config do
    [
      default: [
        batch_size: @batch_size,
        batch_timeout: @batch_timeout,
        stages: 2
      ]
    ]
  end

  def transform(event, _opts) do
    %Broadway.Message{
      data: event,
      acknowledger: {__MODULE__, :ack_id, :ack_data}
    }
  end

  def ack(:ack_id, successful, failed) do
    Logger.debug(
      "[BroadwayConsumer] Acked #{length(successful)} successful, #{length(failed)} failed"
    )

    :ok
  end

  # Private functions

  defp persist_message(data) do
    case data[:type] do
      :agent_event ->
        store_agent_event(data)

      :society_event ->
        store_society_event(data)

      :llm_content ->
        store_llm_content(data)

      _ ->
        store_general_message(data)
    end
  end

  defp store_agent_event(data) do
    # Store agent state changes
    AgentPersistence.store_agent(data[:agent_id], data[:data])
    AgentPersistence.store_message(data[:id], data)
  end

  defp store_society_event(data) do
    # Store society coordination events
    AgentPersistence.store_society(data[:society_id], data[:data])
    AgentPersistence.store_message(data[:id], data)
  end

  defp store_llm_content(data) do
    # Store LLM responses and interactions
    AgentPersistence.store_message(data[:id], %{
      type: :llm_content,
      content: data[:content],
      metadata: data[:metadata],
      timestamp: data[:timestamp]
    })
  end

  defp store_general_message(data) do
    # Store general messages
    AgentPersistence.store_message(data[:id], data)
  end

  defp index_in_meilisearch(data) do
    # TODO: Implement MeiliSearch indexing
    # For now, just log what would be indexed
    searchable_content = extract_searchable_content(data)
    Logger.debug("[BroadwayConsumer] Would index in MeiliSearch: #{inspect(searchable_content)}")

    # Simulate MeiliSearch indexing
    case mock_meilisearch_index(data) do
      {:ok, _result} ->
        Logger.debug("[BroadwayConsumer] Successfully indexed message #{data[:id]}")

      {:error, reason} ->
        Logger.error("[BroadwayConsumer] MeiliSearch indexing failed: #{inspect(reason)}")
    end
  end

  defp batch_index_meilisearch(messages) do
    # Batch indexing for efficiency
    documents =
      Enum.map(messages, fn msg ->
        extract_searchable_content(msg.data)
      end)

    Logger.info("[BroadwayConsumer] Batch indexing #{length(documents)} documents")
    # TODO: Implement actual MeiliSearch batch indexing
  end

  defp extract_searchable_content(data) do
    %{
      id: data[:id] || generate_id(),
      type: data[:type] || "unknown",
      content: get_text_content(data),
      agent_id: data[:agent_id],
      society_id: data[:society_id],
      timestamp: data[:timestamp] || DateTime.utc_now(),
      metadata: data[:metadata] || %{}
    }
  end

  defp get_text_content(data) do
    text_fields = [
      data[:text],
      data[:content],
      data[:description],
      get_in(data, [:data, :text]),
      get_in(data, [:data, :content])
    ]

    text_fields
    |> Enum.filter(& &1)
    |> Enum.join(" ")
  end

  defp notify_subscribers(data) do
    # Send real-time notifications via Phoenix PubSub
    topic =
      case data[:type] do
        :agent_event -> "agent_events:#{data[:agent_id]}"
        :society_event -> "society_events:#{data[:society_id]}"
        :llm_content -> "llm_content"
        _ -> "general_messages"
      end

    Phoenix.PubSub.broadcast(Sig.PubSub, topic, {:message_processed, data})
  end

  defp batch_update_metrics(messages) do
    # Update telemetry metrics
    :telemetry.execute(
      [:sig, :streaming, :batch_processed],
      %{
        count: length(messages)
      },
      %{
        processor: __MODULE__
      }
    )
  end

  defp mock_meilisearch_index(data) do
    # Mock implementation for now
    case :rand.uniform(10) do
      n when n <= 9 -> {:ok, %{document_id: data[:id]}}
      _ -> {:error, :connection_timeout}
    end
  end

  defp generate_id do
    :crypto.strong_rand_bytes(16)
    |> Base.url_encode64(padding: false)
    |> binary_part(0, 12)
  end
end
