defmodule Sig.Telemetry.TelemetryProducer do
  @moduledoc """
  GenStage producer for telemetry events in the Broadway pipeline.

  This module captures telemetry events and feeds them into the Broadway
  pipeline for real-time processing, aggregation, and alerting.
  """

  use GenStage

  def start_link(opts \\ []) do
    GenStage.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    # Attach telemetry handlers for all Sig events
    :telemetry.attach_many(
      "sig-telemetry-producer",
      [
        [:sig, :agent, :interaction],
        [:sig, :llm_client, :request],
        [:sig, :blackboard, :operation],
        [:sig, :documentation, :access],
        [:sig, :system, :health_check],
        [:phoenix, :endpoint, :stop],
        [:phoenix, :router_dispatch, :stop],
        [:phoenix, :live_view, :mount],
        [:phoenix, :live_view, :handle_event]
      ],
      &handle_telemetry_event/4,
      %{}
    )

    {:producer, %{demand: 0, events: :queue.new()}}
  end

  @impl true
  def handle_demand(demand, %{demand: pending_demand, events: events} = _state) do
    total_demand = demand + pending_demand
    {events_to_send, remaining_events} = take_events(events, total_demand)

    new_state = %{
      demand: total_demand - length(events_to_send),
      events: remaining_events
    }

    {:noreply, events_to_send, new_state}
  end

  @impl true
  def handle_info({:telemetry_event, event}, %{demand: demand, events: events} = state) do
    events = :queue.in(event, events)

    if demand > 0 do
      {events_to_send, remaining_events} = take_events(events, demand)
      new_state = %{demand: demand - length(events_to_send), events: remaining_events}
      {:noreply, events_to_send, new_state}
    else
      {:noreply, [], %{state | events: events}}
    end
  end

  # Private functions

  defp handle_telemetry_event(event_name, measurements, metadata, _config) do
    telemetry_event = %{
      event_name: event_name,
      measurements: measurements,
      metadata: metadata,
      timestamp: System.system_time(:millisecond)
    }

    send(__MODULE__, {:telemetry_event, telemetry_event})
  end

  defp take_events(events, demand) do
    take_events(events, demand, [])
  end

  defp take_events(events, 0, acc) do
    {Enum.reverse(acc), events}
  end

  defp take_events(events, demand, acc) do
    case :queue.out(events) do
      {{:value, event}, remaining_events} ->
        take_events(remaining_events, demand - 1, [event | acc])

      {:empty, events} ->
        {Enum.reverse(acc), events}
    end
  end
end
