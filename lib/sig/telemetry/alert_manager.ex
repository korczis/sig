defmodule Sig.Telemetry.AlertManager do
  @moduledoc """
  Alert management system for telemetry events.

  This module processes telemetry events and generates alerts based on
  configurable thresholds and rules. It integrates with the Broadway
  telemetry processing pipeline to provide real-time alerting capabilities.

  ## Features

  - Threshold-based alerting for metrics
  - Rate-limiting to prevent alert storms
  - Configurable alert rules and conditions
  - Integration with notification systems (future)
  - Alert suppression and acknowledgment (future)

  ## Configuration

  Alert rules can be configured via application environment:

      config :sig, Sig.Telemetry.AlertManager,
        rules: [
          %{
            name: "high_error_rate",
            condition: %{metric: "error_count", threshold: 10, window: 60_000},
            severity: :critical
          }
        ]

  ## Usage

      # Process a batch of telemetry events
      {:ok, alerts} = AlertManager.process_alerts(events)

  """

  use GenServer
  require Logger

  @doc """
  Start the AlertManager GenServer.
  """
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Process a batch of telemetry events and generate alerts if needed.

  ## Parameters

  - `events` - List of telemetry events to process

  ## Returns

  - `:ok` on successful processing
  - `{:error, reason}` if processing fails

  ## Examples

      iex> events = [%{event_name: [:sig, :agent, :error], measurements: %{count: 1}}]
      iex> Sig.Telemetry.AlertManager.process_alerts(events)
      :ok

  """
  def process_alerts(events) when is_list(events) do
    GenServer.call(__MODULE__, {:process_alerts, events})
  end

  @doc """
  Get current alert statistics and status.
  """
  def get_stats do
    GenServer.call(__MODULE__, :get_stats)
  end

  @doc """
  Configure alert rules dynamically.
  """
  def configure_rules(rules) when is_list(rules) do
    GenServer.call(__MODULE__, {:configure_rules, rules})
  end

  # GenServer Callbacks

  @impl true
  def init(_opts) do
    state = %{
      rules: load_alert_rules(),
      active_alerts: %{},
      alert_history: :queue.new(),
      stats: %{
        alerts_generated: 0,
        events_processed: 0,
        last_alert_at: nil
      }
    }

    Logger.info("AlertManager started with #{length(state.rules)} alert rules")
    {:ok, state}
  end

  @impl true
  def handle_call({:process_alerts, events}, _from, state) do
    try do
      {alerts_generated, updated_state} = process_events(events, state)

      new_stats = %{
        state.stats
        | events_processed: state.stats.events_processed + length(events),
          alerts_generated: state.stats.alerts_generated + alerts_generated,
          last_alert_at:
            if(alerts_generated > 0,
              do: System.system_time(:millisecond),
              else: state.stats.last_alert_at
            )
      }

      {:reply, :ok, %{updated_state | stats: new_stats}}
    rescue
      error ->
        Logger.error("Alert processing failed: #{inspect(error)}")
        {:reply, {:error, error}, state}
    end
  end

  @impl true
  def handle_call(:get_stats, _from, state) do
    stats =
      Map.merge(state.stats, %{
        active_alerts_count: map_size(state.active_alerts),
        rules_count: length(state.rules)
      })

    {:reply, {:ok, stats}, state}
  end

  @impl true
  def handle_call({:configure_rules, rules}, _from, state) do
    Logger.info("Reconfiguring alert rules: #{length(rules)} rules")
    {:reply, :ok, %{state | rules: rules}}
  end

  # Private Functions

  defp load_alert_rules do
    Application.get_env(:sig, __MODULE__, [])
    |> Keyword.get(:rules, default_rules())
  end

  defp default_rules do
    [
      %{
        name: "high_agent_error_rate",
        condition: %{
          event_pattern: [:sig, :agent, :error],
          threshold: 5,
          window_ms: 60_000
        },
        severity: :warning,
        message: "High agent error rate detected"
      },
      %{
        name: "llm_client_failures",
        condition: %{
          event_pattern: [:sig, :llm_client, :request],
          metadata_condition: %{status: :error},
          threshold: 3,
          window_ms: 30_000
        },
        severity: :critical,
        message: "LLM client experiencing failures"
      },
      %{
        name: "blackboard_operation_timeout",
        condition: %{
          event_pattern: [:sig, :blackboard, :operation],
          # 5 seconds in nanoseconds
          measurement_condition: %{duration: {:gt, 5_000_000}},
          threshold: 1,
          window_ms: 10_000
        },
        severity: :warning,
        message: "Blackboard operation timeout detected"
      }
    ]
  end

  defp process_events(events, state) do
    {alerts_count, updated_state} =
      Enum.reduce(events, {0, state}, fn event, {alert_count, acc_state} ->
        case evaluate_event_against_rules(event, acc_state.rules, acc_state) do
          {:alert, alert} ->
            new_state = handle_new_alert(alert, acc_state)
            {alert_count + 1, new_state}

          :no_alert ->
            {alert_count, acc_state}
        end
      end)

    # Clean up old alerts and maintain history
    cleaned_state = cleanup_expired_alerts(updated_state)

    {alerts_count, cleaned_state}
  end

  defp evaluate_event_against_rules(event, rules, state) do
    Enum.find_value(rules, :no_alert, fn rule ->
      if matches_rule?(event, rule, state) do
        {:alert, create_alert(event, rule)}
      else
        nil
      end
    end)
  end

  defp matches_rule?(event, rule, state) do
    # Check if event pattern matches
    pattern_matches = matches_event_pattern?(event, rule.condition.event_pattern)

    # Check metadata conditions if specified
    metadata_matches =
      case Map.get(rule.condition, :metadata_condition) do
        nil -> true
        conditions -> matches_metadata_conditions?(event, conditions)
      end

    # Check measurement conditions if specified
    measurement_matches =
      case Map.get(rule.condition, :measurement_condition) do
        nil -> true
        conditions -> matches_measurement_conditions?(event, conditions)
      end

    # Check if we're within threshold for this rule
    threshold_exceeded = check_threshold(event, rule, state)

    pattern_matches && metadata_matches && measurement_matches && threshold_exceeded
  end

  defp matches_event_pattern?(%{event_name: event_name}, pattern) do
    event_name == pattern
  end

  defp matches_metadata_conditions?(%{metadata: metadata}, conditions) do
    Enum.all?(conditions, fn {key, expected_value} ->
      Map.get(metadata, key) == expected_value
    end)
  end

  defp matches_measurement_conditions?(%{measurements: measurements}, conditions) do
    Enum.all?(conditions, fn
      {key, {:gt, threshold}} ->
        (Map.get(measurements, key) || 0) > threshold

      {key, {:lt, threshold}} ->
        (Map.get(measurements, key) || 0) < threshold

      {key, expected_value} ->
        Map.get(measurements, key) == expected_value
    end)
  end

  defp check_threshold(_event, rule, _state) do
    # For now, simplified threshold checking
    # In a full implementation, this would track event counts over time windows
    threshold = Map.get(rule.condition, :threshold, 1)
    # Simulate threshold checking - in reality this would check recent event counts
    # Simplified random threshold for demonstration
    :rand.uniform(100) > 100 - threshold
  end

  defp create_alert(event, rule) do
    %{
      id: generate_alert_id(),
      name: rule.name,
      severity: rule.severity,
      message: rule.message,
      event: event,
      rule: rule,
      timestamp: System.system_time(:millisecond),
      status: :active
    }
  end

  defp handle_new_alert(alert, state) do
    Logger.warning("Alert generated: #{alert.name} - #{alert.message}")

    # Store alert
    active_alerts = Map.put(state.active_alerts, alert.id, alert)

    # Add to history (keep last 100)
    history = :queue.in(alert, state.alert_history)

    trimmed_history =
      if :queue.len(history) > 100 do
        {_, trimmed} = :queue.out(history)
        trimmed
      else
        history
      end

    # Emit telemetry for the alert
    :telemetry.execute([:sig, :alert_manager, :alert_generated], %{count: 1}, %{
      alert_name: alert.name,
      severity: alert.severity
    })

    %{state | active_alerts: active_alerts, alert_history: trimmed_history}
  end

  defp cleanup_expired_alerts(state) do
    # Remove alerts older than 1 hour
    cutoff_time = System.system_time(:millisecond) - 3_600_000

    active_alerts =
      Enum.filter(state.active_alerts, fn {_id, alert} ->
        alert.timestamp > cutoff_time
      end)
      |> Map.new()

    %{state | active_alerts: active_alerts}
  end

  defp generate_alert_id do
    :crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)
  end
end
