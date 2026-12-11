defmodule Sig.Streaming.MessageProducer do
  @moduledoc """
  GenStage producer for streaming agent messages and LLM content.

  This producer feeds the Broadway pipeline with messages from:
  - Agent communications
  - LLM responses
  - Society interactions
  - Channel activities

  All messages are automatically streamed for indexing and persistence.
  """

  use GenStage
  require Logger

  defmodule State do
    defstruct [
      :queue,
      :pending_demand,
      :buffer_size
    ]
  end

  def start_link(opts \\ []) do
    GenStage.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Queue a message for streaming and indexing"
  def queue_message(message) do
    GenStage.cast(__MODULE__, {:queue_message, message})
  end

  @doc "Queue multiple messages at once"
  def queue_messages(messages) when is_list(messages) do
    GenStage.cast(__MODULE__, {:queue_messages, messages})
  end

  @doc "Queue LLM content for automatic streaming"
  def queue_llm_content(content) do
    enriched_content = %{
      type: :llm_content,
      content: content,
      timestamp: DateTime.utc_now(),
      source: :llm,
      metadata: %{
        streamed_at: System.monotonic_time(),
        processing_required: [:indexing, :persistence, :analysis]
      }
    }

    queue_message(enriched_content)
  end

  @doc "Queue agent state change"
  def queue_agent_event(agent_id, event_type, data) do
    event = %{
      type: :agent_event,
      agent_id: agent_id,
      event_type: event_type,
      data: data,
      timestamp: DateTime.utc_now(),
      metadata: %{
        requires_persistence: true,
        indexable: true
      }
    }

    queue_message(event)
  end

  @doc "Queue society activity"
  def queue_society_event(society_id, event_data) do
    event = %{
      type: :society_event,
      society_id: society_id,
      data: event_data,
      timestamp: DateTime.utc_now(),
      metadata: %{
        requires_coordination: true,
        broadcast_to_members: true
      }
    }

    queue_message(event)
  end

  # GenStage callbacks

  @impl true
  def init(_opts) do
    Logger.info("[MessageProducer] Starting streaming producer")

    state = %State{
      queue: :queue.new(),
      pending_demand: 0,
      buffer_size: 0
    }

    {:producer, state}
  end

  @impl true
  def handle_demand(demand, state) do
    {events, new_state} = take_events(demand + state.pending_demand, state)

    Logger.debug("[MessageProducer] Delivering #{length(events)} events, demand: #{demand}")

    {:noreply, events, new_state}
  end

  @impl true
  def handle_cast({:queue_message, message}, state) do
    enriched_message = enrich_message(message)
    new_queue = :queue.in(enriched_message, state.queue)
    new_state = %{state | queue: new_queue, buffer_size: state.buffer_size + 1}

    Logger.debug("[MessageProducer] Queued message: #{inspect(enriched_message[:type])}")

    {events, final_state} = take_events(state.pending_demand, new_state)
    {:noreply, events, final_state}
  end

  @impl true
  def handle_cast({:queue_messages, messages}, state) do
    enriched_messages = Enum.map(messages, &enrich_message/1)

    new_queue =
      Enum.reduce(enriched_messages, state.queue, fn msg, queue ->
        :queue.in(msg, queue)
      end)

    new_state = %{state | queue: new_queue, buffer_size: state.buffer_size + length(messages)}

    Logger.info("[MessageProducer] Queued #{length(messages)} messages")

    {events, final_state} = take_events(state.pending_demand, new_state)
    {:noreply, events, final_state}
  end

  @impl true
  def handle_info({:periodic_stats}, state) do
    Logger.info(
      "[MessageProducer] Stats - Queue: #{state.buffer_size}, Pending: #{state.pending_demand}"
    )

    # Schedule next stats report
    Process.send_after(self(), {:periodic_stats}, 30_000)

    {:noreply, [], state}
  end

  @impl true
  def handle_info(msg, state) do
    Logger.debug("[MessageProducer] Unhandled info: #{inspect(msg)}")
    {:noreply, [], state}
  end

  # Private helpers

  defp take_events(0, state), do: {[], state}

  defp take_events(demand, %State{buffer_size: 0} = state) do
    {[], %{state | pending_demand: demand}}
  end

  defp take_events(demand, state) when demand > 0 do
    {events, new_queue, taken} = take_from_queue(state.queue, demand, [])

    new_state = %{
      state
      | queue: new_queue,
        buffer_size: state.buffer_size - taken,
        pending_demand: max(0, demand - taken)
    }

    {events, new_state}
  end

  defp take_from_queue(queue, 0, acc), do: {Enum.reverse(acc), queue, length(acc)}

  defp take_from_queue(queue, demand, acc) do
    case :queue.out(queue) do
      {{:value, event}, new_queue} ->
        take_from_queue(new_queue, demand - 1, [event | acc])

      {:empty, queue} ->
        {Enum.reverse(acc), queue, length(acc)}
    end
  end

  defp enrich_message(message) do
    base_enrichment = %{
      id: generate_message_id(),
      queued_at: DateTime.utc_now(),
      stream_metadata: %{
        producer: __MODULE__,
        version: "1.0",
        requires_processing: true
      }
    }

    # Deep merge with original message
    Map.merge(base_enrichment, message)
  end

  defp generate_message_id do
    :crypto.strong_rand_bytes(16)
    |> Base.url_encode64(padding: false)
    |> binary_part(0, 12)
  end
end
