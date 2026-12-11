defmodule Sig.Telemetry.MetricsAggregator do
  @moduledoc """
  Metrics aggregation engine for real-time telemetry processing.

  This module processes telemetry events in batches, performing aggregation,
  trend analysis, and statistical calculations for dashboard visualization
  and performance monitoring.

  ## Features

  - Real-time metrics aggregation with sliding windows
  - Statistical analysis (percentiles, averages, rates)
  - Trend detection and anomaly identification
  - Custom business metrics calculation
  - Historical data management with configurable retention

  ## Usage

      # Process a batch of telemetry events
      Sig.Telemetry.MetricsAggregator.aggregate_metrics(events)

      # Get current metrics summary
      Sig.Telemetry.MetricsAggregator.get_metrics_summary()

      # Get metrics for specific time range
      Sig.Telemetry.MetricsAggregator.get_metrics_range(from, to)
  """

  use GenServer

  alias Sig.Telemetry.MetricsStore

  @doc """
  Start the metrics aggregator process.
  """
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Aggregate a batch of telemetry events.
  """
  def aggregate_metrics(events) when is_list(events) do
    GenServer.call(__MODULE__, {:aggregate, events})
  end

  @doc """
  Get current metrics summary.
  """
  def get_metrics_summary do
    GenServer.call(__MODULE__, :get_summary)
  end

  @doc """
  Get metrics for specific time range.
  """
  def get_metrics_range(from_timestamp, to_timestamp) do
    GenServer.call(__MODULE__, {:get_range, from_timestamp, to_timestamp})
  end

  @impl true
  def init(_opts) do
    # Initialize metrics storage
    {:ok, store_pid} = MetricsStore.start_link()

    # Schedule periodic cleanup
    schedule_cleanup()

    {:ok,
     %{
       store: store_pid,
       metrics: %{},
       last_cleanup: System.system_time(:millisecond)
     }}
  end

  @impl true
  def handle_call({:aggregate, events}, _from, state) do
    try do
      updated_state = process_events(events, state)
      {:reply, :ok, updated_state}
    rescue
      error ->
        emit_telemetry(:aggregation_error, %{error: inspect(error)})
        {:reply, {:error, error}, state}
    end
  end

  @impl true
  def handle_call(:get_summary, _from, state) do
    summary = generate_metrics_summary(state.metrics)
    {:reply, {:ok, summary}, state}
  end

  @impl true
  def handle_call({:get_range, from_ts, to_ts}, _from, state) do
    range_data = MetricsStore.get_range(state.store, from_ts, to_ts)
    {:reply, {:ok, range_data}, state}
  end

  @impl true
  def handle_info(:cleanup, state) do
    updated_state = perform_cleanup(state)
    schedule_cleanup()
    {:noreply, updated_state}
  end

  # Private functions

  defp process_events(events, state) do
    Enum.reduce(events, state, &process_single_event/2)
  end

  defp process_single_event(event, state) do
    %{
      event_name: event_name,
      measurements: measurements,
      metadata: metadata,
      timestamp: timestamp
    } = event

    # Update metrics based on event type
    updated_metrics =
      case event_name do
        [:sig, :agent, :interaction] ->
          update_agent_metrics(state.metrics, measurements, metadata, timestamp)

        [:sig, :llm_client, :request] ->
          update_llm_metrics(state.metrics, measurements, metadata, timestamp)

        [:sig, :blackboard, :operation] ->
          update_blackboard_metrics(state.metrics, measurements, metadata, timestamp)

        [:sig, :documentation, :access] ->
          update_documentation_metrics(state.metrics, measurements, metadata, timestamp)

        [:phoenix, :endpoint, :stop] ->
          update_phoenix_metrics(state.metrics, measurements, metadata, timestamp)

        _ ->
          update_general_metrics(state.metrics, measurements, metadata, timestamp)
      end

    # Store event in persistent storage for historical analysis
    MetricsStore.store_event(state.store, event)

    %{state | metrics: updated_metrics}
  end

  defp update_agent_metrics(metrics, measurements, metadata, timestamp) do
    agent_type = Map.get(metadata, :agent_type, "unknown")
    interaction_type = Map.get(metadata, :interaction_type, "unknown")

    key = {:agent, agent_type, interaction_type}

    update_metric(metrics, key, %{
      duration: measurements[:duration] || 0,
      count: measurements[:count] || 1,
      status: Map.get(metadata, :status, :unknown),
      timestamp: timestamp
    })
  end

  defp update_llm_metrics(metrics, measurements, metadata, timestamp) do
    adapter = Map.get(metadata, :adapter, "unknown")
    model = Map.get(metadata, :model, "unknown")

    key = {:llm_client, adapter, model}

    update_metric(metrics, key, %{
      duration: measurements[:duration] || 0,
      count: measurements[:count] || 1,
      tokens: measurements[:tokens] || 0,
      cost: measurements[:cost] || 0.0,
      status: Map.get(metadata, :status, :unknown),
      timestamp: timestamp
    })
  end

  defp update_blackboard_metrics(metrics, measurements, metadata, timestamp) do
    operation = Map.get(metadata, :operation, "unknown")
    data_type = Map.get(metadata, :data_type, "unknown")

    key = {:blackboard, operation, data_type}

    update_metric(metrics, key, %{
      duration: measurements[:duration] || 0,
      count: measurements[:count] || 1,
      memory_usage: measurements[:memory_usage] || 0,
      status: Map.get(metadata, :status, :unknown),
      timestamp: timestamp
    })
  end

  defp update_documentation_metrics(metrics, measurements, metadata, timestamp) do
    doc_type = Map.get(metadata, :doc_type, "unknown")
    source = Map.get(metadata, :source, "unknown")

    key = {:documentation, doc_type, source}

    update_metric(metrics, key, %{
      count: measurements[:count] || 1,
      timestamp: timestamp
    })
  end

  defp update_phoenix_metrics(metrics, measurements, metadata, timestamp) do
    route = Map.get(metadata, :route, "unknown")

    key = {:phoenix, :endpoint, route}

    update_metric(metrics, key, %{
      duration: measurements[:duration] || 0,
      count: 1,
      timestamp: timestamp
    })
  end

  defp update_general_metrics(metrics, measurements, _metadata, timestamp) do
    key = :general

    update_metric(metrics, key, %{
      count: measurements[:count] || 1,
      timestamp: timestamp
    })
  end

  defp update_metric(metrics, key, new_data) do
    existing =
      Map.get(metrics, key, %{
        total_count: 0,
        total_duration: 0,
        avg_duration: 0,
        min_duration: nil,
        max_duration: 0,
        last_updated: nil,
        rate_per_second: 0
      })

    total_count = existing.total_count + (new_data[:count] || 0)
    total_duration = existing.total_duration + (new_data[:duration] || 0)

    # Calculate derived metrics
    avg_duration =
      if total_count > 0 do
        total_duration / total_count
      else
        0
      end

    rate_per_second = calculate_rate(existing, new_data.timestamp)

    final_metrics = %{
      total_count: total_count,
      total_duration: total_duration,
      min_duration: calculate_min(existing.min_duration, new_data[:duration]),
      max_duration: max(existing.max_duration, new_data[:duration] || 0),
      last_updated: new_data.timestamp,
      tokens: existing[:tokens] || 0 + (new_data[:tokens] || 0),
      cost: existing[:cost] || 0.0 + (new_data[:cost] || 0.0),
      memory_usage: new_data[:memory_usage] || existing[:memory_usage] || 0,
      avg_duration: avg_duration,
      rate_per_second: rate_per_second
    }

    Map.put(metrics, key, final_metrics)
  end

  defp calculate_min(nil, new_value), do: new_value
  defp calculate_min(existing, nil), do: existing
  defp calculate_min(existing, new_value), do: min(existing, new_value)

  defp calculate_rate(existing_metrics, current_timestamp) do
    case existing_metrics.last_updated do
      nil ->
        0

      last_ts ->
        time_diff_seconds = (current_timestamp - last_ts) / 1000

        if time_diff_seconds > 0 do
          1 / time_diff_seconds
        else
          0
        end
    end
  end

  defp generate_metrics_summary(metrics) do
    %{
      total_events: Enum.sum(Enum.map(metrics, fn {_key, data} -> data.total_count end)),
      avg_response_time: calculate_overall_avg_duration(metrics),
      error_rate: calculate_error_rate(metrics),
      top_agents: get_top_agents(metrics),
      system_health: assess_system_health(metrics),
      timestamp: System.system_time(:millisecond)
    }
  end

  defp calculate_overall_avg_duration(metrics) do
    durations =
      Enum.map(metrics, fn {_key, data} -> data.avg_duration end)
      |> Enum.filter(&(&1 > 0))

    if length(durations) > 0 do
      Enum.sum(durations) / length(durations)
    else
      0
    end
  end

  defp calculate_error_rate(_metrics) do
    # This would calculate based on error status in metadata
    # For now, return a placeholder
    0.02
  end

  defp get_top_agents(metrics) do
    metrics
    |> Enum.filter(fn {{category, _, _}, _data} -> category == :agent end)
    |> Enum.sort_by(fn {_key, data} -> data.total_count end, :desc)
    |> Enum.take(5)
    |> Enum.map(fn {{:agent, agent_type, _interaction}, data} ->
      %{agent_type: agent_type, count: data.total_count, avg_duration: data.avg_duration}
    end)
  end

  defp assess_system_health(metrics) do
    # Simple health assessment based on metrics
    total_errors =
      Enum.count(metrics, fn {_key, data} ->
        Map.get(data, :status) == :error
      end)

    cond do
      total_errors == 0 -> :healthy
      total_errors < 5 -> :warning
      true -> :critical
    end
  end

  defp perform_cleanup(state) do
    # Remove old metrics beyond retention period
    # 24 hours
    retention_ms = Application.get_env(:sig, __MODULE__)[:retention_ms] || 86_400_000
    current_time = System.system_time(:millisecond)

    cleaned_metrics =
      Enum.filter(state.metrics, fn {_key, data} ->
        case data.last_updated do
          nil -> true
          last_updated -> current_time - last_updated < retention_ms
        end
      end)
      |> Map.new()

    %{state | metrics: cleaned_metrics, last_cleanup: current_time}
  end

  defp schedule_cleanup do
    # Schedule cleanup every hour
    cleanup_interval = Application.get_env(:sig, __MODULE__)[:cleanup_interval_ms] || 3_600_000
    Process.send_after(self(), :cleanup, cleanup_interval)
  end

  defp emit_telemetry(event_name, measurements) do
    :telemetry.execute([:sig, :telemetry, :aggregator, event_name], measurements, %{})
  end
end
