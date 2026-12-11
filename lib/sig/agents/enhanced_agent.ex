defmodule Sig.Agents.EnhancedAgent do
  @moduledoc """
  Enhanced agent with automatic streaming and persistence integration.

  This agent automatically streams all its activities, state changes, and LLM
  interactions through the GenStage + Broadway pipeline for indexing and
  persistence. It provides the foundation for production-grade multi-agent
  systems with full observability and recoverability.

  Features:
  - Automatic state persistence via DETS
  - LLM content streaming to MeiliSearch
  - Real-time coordination via blackboard
  - Comprehensive telemetry and monitoring
  - Fault tolerance and graceful recovery
  """

  use GenServer
  require Logger

  alias Sig.LLM.Client
  alias Sig.Persistence.AgentPersistence
  alias Sig.Streaming.MessageProducer

  defstruct [
    :agent_id,
    :agent_type,
    :state,
    :capabilities,
    :subscriptions,
    :last_activity,
    :start_time,
    :task_count,
    :streaming_enabled,
    :persistence_enabled
  ]

  def start_link(opts \\ []) do
    agent_id = Keyword.get(opts, :id, generate_agent_id())
    agent_type = Keyword.get(opts, :type, :generic)

    GenServer.start_link(
      __MODULE__,
      [
        agent_id: agent_id,
        agent_type: agent_type,
        opts: opts
      ],
      name: via_tuple(agent_id)
    )
  end

  defp via_tuple(agent_id) do
    {:via, Registry, {Sig.AgentRegistry, agent_id}}
  end

  # Public API

  @doc "Send a message to the agent"
  def send_message(agent_id, message) do
    GenServer.cast(via_tuple(agent_id), {:message, message})
  end

  @doc "Get agent current state"
  def get_state(agent_id) do
    GenServer.call(via_tuple(agent_id), :get_state)
  end

  @doc "Update agent capabilities"
  def update_capabilities(agent_id, capabilities) do
    GenServer.call(via_tuple(agent_id), {:update_capabilities, capabilities})
  end

  @doc """
  Execute LLM interaction with automatic streaming. The model defaults to the default LLM
  backend's configured model (`Sig.LLM.Client.configured_model/1`).
  """
  def llm_interaction(agent_id, prompt, model \\ Client.configured_model()) do
    GenServer.call(via_tuple(agent_id), {:llm_interaction, prompt, model})
  end

  @doc "Subscribe to blackboard topics"
  def subscribe_to_topics(agent_id, topics) do
    GenServer.call(via_tuple(agent_id), {:subscribe_topics, topics})
  end

  @doc "Get agent statistics"
  def get_stats(agent_id) do
    GenServer.call(via_tuple(agent_id), :get_stats)
  end

  # GenServer callbacks

  @impl true
  def init(agent_id: agent_id, agent_type: agent_type, opts: opts) do
    Logger.info("[EnhancedAgent] Starting #{agent_type} agent: #{agent_id}")

    # Initialize agent state
    state = %__MODULE__{
      agent_id: agent_id,
      agent_type: agent_type,
      state: %{},
      capabilities: Keyword.get(opts, :capabilities, []),
      subscriptions: [],
      last_activity: DateTime.utc_now(),
      start_time: DateTime.utc_now(),
      task_count: 0,
      streaming_enabled: Keyword.get(opts, :streaming, true),
      persistence_enabled: Keyword.get(opts, :persistence, true)
    }

    # Subscribe to default blackboard topics
    default_topics = ["coordination", "system", agent_id]

    Enum.each(default_topics, fn topic ->
      :ok = Blackboard.subscribe(topic)
    end)

    # Stream agent startup event
    stream_agent_event(state, :startup, %{
      agent_type: agent_type,
      capabilities: state.capabilities,
      subscriptions: default_topics
    })

    # Persist initial state
    persist_agent_state(state)

    # Schedule periodic health check
    schedule_health_check()

    {:ok, state}
  end

  @impl true
  def handle_call(:get_state, _from, state) do
    {:reply, state.state, state}
  end

  @impl true
  def handle_call({:update_capabilities, capabilities}, _from, state) do
    new_state = %{state | capabilities: capabilities, last_activity: DateTime.utc_now()}

    # Stream capability update
    stream_agent_event(new_state, :capability_update, %{
      old_capabilities: state.capabilities,
      new_capabilities: capabilities
    })

    # Persist updated state
    persist_agent_state(new_state)

    {:reply, :ok, new_state}
  end

  @impl true
  def handle_call({:llm_interaction, prompt, model}, _from, state) do
    start_time = System.monotonic_time(:millisecond)

    Logger.info("[EnhancedAgent] #{state.agent_id} executing LLM interaction with #{model}")

    # Simulate LLM interaction
    result = simulate_llm_interaction(prompt, model)
    execution_time = System.monotonic_time(:millisecond) - start_time

    # Stream LLM content for automatic indexing
    stream_llm_content(state, %{
      prompt: prompt,
      response: result.response,
      model: model,
      tokens: result.tokens,
      execution_time: execution_time,
      timestamp: DateTime.utc_now()
    })

    # Update agent state
    new_state = %{state | last_activity: DateTime.utc_now(), task_count: state.task_count + 1}

    # Persist state change
    persist_agent_state(new_state)

    {:reply, {:ok, result}, new_state}
  end

  @impl true
  def handle_call({:subscribe_topics, topics}, _from, state) do
    # Subscribe to new topics
    Enum.each(topics, fn topic ->
      :ok = Blackboard.subscribe(topic)
    end)

    new_subscriptions = Enum.uniq(state.subscriptions ++ topics)
    new_state = %{state | subscriptions: new_subscriptions, last_activity: DateTime.utc_now()}

    # Stream subscription update
    stream_agent_event(new_state, :subscription_update, %{
      added_topics: topics,
      all_subscriptions: new_subscriptions
    })

    {:reply, :ok, new_state}
  end

  @impl true
  def handle_call(:get_stats, _from, state) do
    uptime = DateTime.diff(DateTime.utc_now(), state.start_time, :second)

    stats = %{
      agent_id: state.agent_id,
      agent_type: state.agent_type,
      uptime_seconds: uptime,
      task_count: state.task_count,
      capabilities: state.capabilities,
      subscriptions: state.subscriptions,
      last_activity: state.last_activity,
      streaming_enabled: state.streaming_enabled,
      persistence_enabled: state.persistence_enabled
    }

    {:reply, stats, state}
  end

  @impl true
  def handle_cast({:message, message}, state) do
    Logger.debug("[EnhancedAgent] #{state.agent_id} received message: #{inspect(message)}")

    # Process the message
    response = process_message(state, message)

    # Stream message processing event
    stream_agent_event(state, :message_processed, %{
      message: message,
      response: response,
      processing_time: System.monotonic_time(:millisecond)
    })

    new_state = %{state | last_activity: DateTime.utc_now()}
    {:noreply, new_state}
  end

  @impl true
  def handle_info({:blackboard_event, %{doc: doc}}, state) do
    Logger.debug(
      "[EnhancedAgent] #{state.agent_id} received blackboard event: #{inspect(doc.value)}"
    )

    # Process blackboard event
    process_blackboard_event(state, doc)

    new_state = %{state | last_activity: DateTime.utc_now()}
    {:noreply, new_state}
  end

  @impl true
  def handle_info(:health_check, state) do
    # Perform health check
    health_status = perform_health_check(state)

    # Stream health status
    stream_agent_event(state, :health_check, health_status)

    # Schedule next health check
    schedule_health_check()

    {:noreply, state}
  end

  @impl true
  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(reason, state) do
    Logger.info("[EnhancedAgent] #{state.agent_id} terminating: #{inspect(reason)}")

    # Stream shutdown event
    stream_agent_event(state, :shutdown, %{
      reason: reason,
      uptime: DateTime.diff(DateTime.utc_now(), state.start_time, :second),
      final_task_count: state.task_count
    })

    # Final state persistence
    persist_agent_state(state)

    :ok
  end

  # Private functions

  defp stream_agent_event(state, event_type, data) do
    if state.streaming_enabled do
      MessageProducer.queue_agent_event(state.agent_id, event_type, data)
    end
  end

  defp stream_llm_content(state, content) do
    if state.streaming_enabled do
      enriched_content =
        Map.merge(content, %{
          agent_id: state.agent_id,
          agent_type: state.agent_type
        })

      MessageProducer.queue_llm_content(enriched_content)
    end
  end

  defp persist_agent_state(state) do
    if state.persistence_enabled do
      agent_data = %{
        state: state.state,
        capabilities: state.capabilities,
        subscriptions: state.subscriptions,
        last_activity: state.last_activity,
        task_count: state.task_count,
        agent_type: state.agent_type
      }

      AgentPersistence.store_agent(state.agent_id, agent_data)
    end
  end

  defp simulate_llm_interaction(prompt, model) do
    # Simulate LLM processing time
    processing_time = :rand.uniform(1000) + 200
    Process.sleep(processing_time)

    response =
      case String.contains?(String.downcase(prompt), "fibonacci") do
        true ->
          n = :rand.uniform(20) + 10
          result = calculate_fibonacci(n)

          "I calculated fibonacci(#{n}) = #{result}. This sequence demonstrates exponential growth patterns."

        false ->
          responses = [
            "I understand your request and will process it accordingly.",
            "That's an interesting question. Let me analyze the available data.",
            "Based on the context, I recommend the following approach...",
            "I've processed your input and generated a comprehensive response."
          ]

          Enum.random(responses)
      end

    %{
      response: response,
      tokens: String.length(prompt) + String.length(response),
      model: model,
      processing_time: processing_time
    }
  end

  defp calculate_fibonacci(n) when n >= 0 do
    fibonacci_sequence(n, 0, 1)
  end

  defp fibonacci_sequence(0, a, _b), do: a
  defp fibonacci_sequence(n, a, b), do: fibonacci_sequence(n - 1, b, a + b)

  defp process_message(state, message) do
    # Basic message processing
    case message do
      %{type: "task", data: task_data} ->
        execute_task(state, task_data)

      %{type: "query", data: query} ->
        answer_query(state, query)

      _ ->
        "Message processed by #{state.agent_id}"
    end
  end

  defp execute_task(state, task_data) do
    Logger.info("[EnhancedAgent] #{state.agent_id} executing task: #{inspect(task_data)}")
    "Task completed: #{inspect(task_data)}"
  end

  defp answer_query(state, query) do
    Logger.info("[EnhancedAgent] #{state.agent_id} answering query: #{inspect(query)}")
    "Query response from #{state.agent_id}: #{inspect(query)}"
  end

  defp process_blackboard_event(state, doc) do
    # Process different types of blackboard events
    case doc.value do
      %{type: "coordination_request"} ->
        respond_to_coordination(state, doc.value)

      %{type: "agent_announcement"} ->
        acknowledge_announcement(state, doc.value)

      _ ->
        Logger.debug("[EnhancedAgent] #{state.agent_id} ignoring blackboard event")
    end
  end

  defp respond_to_coordination(state, request) do
    Logger.info("[EnhancedAgent] #{state.agent_id} responding to coordination request")

    response = %{
      type: "coordination_response",
      agent_id: state.agent_id,
      response_to: request[:request_id],
      capabilities: state.capabilities,
      availability: "available",
      timestamp: DateTime.utc_now()
    }

    {:ok, _doc} =
      Blackboard.post_message("coordination", response,
        namespace: "agents",
        kind: "coordination_response"
      )

    :ok
  end

  defp acknowledge_announcement(state, announcement) do
    Logger.debug("[EnhancedAgent] #{state.agent_id} acknowledged: #{announcement[:message]}")
  end

  defp perform_health_check(state) do
    uptime = DateTime.diff(DateTime.utc_now(), state.start_time, :second)

    %{
      status: "healthy",
      uptime_seconds: uptime,
      memory_usage: :erlang.memory(:total),
      message_queue_length: Process.info(self(), :message_queue_len) |> elem(1),
      last_activity: state.last_activity,
      task_count: state.task_count
    }
  end

  defp schedule_health_check do
    # Health check every 30 seconds
    Process.send_after(self(), :health_check, 30_000)
  end

  defp generate_agent_id do
    "agent_#{:crypto.strong_rand_bytes(8) |> Base.url_encode64(padding: false)}"
  end
end
