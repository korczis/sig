defmodule Sig.Telemetry.BroadwayProducer do
  @moduledoc """
  Broadway producer for processing telemetry events at scale.

  This module implements a Broadway pipeline for handling high-volume telemetry
  events, providing real-time analytics, alerting, and data export capabilities
  for the Sig/Prismatic multi-agent system.

  ## Features

  - Real-time telemetry event processing
  - Batched metrics aggregation and export
  - Alert generation based on configurable thresholds
  - Performance analytics and trend detection
  - Error tracking and anomaly detection

  ## Configuration

  The producer can be configured with different batch sizes, concurrency levels,
  and processing strategies based on environment requirements:

      config :sig, Sig.Telemetry.BroadwayProducer,
        batch_size: 100,
        batch_timeout: 5_000,
        concurrency: System.schedulers_online() * 2
  """

  use Broadway

  alias Broadway.Message
  alias Sig.Telemetry.{MetricsAggregator, AlertManager, DataExporter}

  @doc """
  Start the Broadway pipeline for telemetry processing.
  """
  def start_link(_opts) do
    Broadway.start_link(__MODULE__,
      name: __MODULE__,
      producer: [
        module: {Sig.Telemetry.TelemetryProducer, []},
        concurrency: get_producer_concurrency()
      ],
      processors: [
        default: [
          concurrency: get_processor_concurrency(),
          max_demand: 50
        ]
      ],
      batchers: [
        metrics: [
          batch_size: get_batch_size(),
          batch_timeout: get_batch_timeout(),
          concurrency: get_batcher_concurrency()
        ],
        alerts: [
          batch_size: 10,
          batch_timeout: 1_000,
          concurrency: 2
        ],
        exports: [
          batch_size: 500,
          batch_timeout: 10_000,
          concurrency: 1
        ]
      ]
    )
  end

  @impl true
  def handle_message(:default, message, _context) do
    %{data: telemetry_event} = message

    case process_telemetry_event(telemetry_event) do
      {:metrics, processed_event} ->
        message
        |> Message.update_data(fn _ -> processed_event end)
        |> Message.put_batcher(:metrics)

      {:alert, alert_event} ->
        message
        |> Message.update_data(fn _ -> alert_event end)
        |> Message.put_batcher(:alerts)

      {:export, export_event} ->
        message
        |> Message.update_data(fn _ -> export_event end)
        |> Message.put_batcher(:exports)

      :ignore ->
        message
    end
  end

  @impl true
  def handle_batch(:metrics, messages, _batch_info, _context) do
    events = Enum.map(messages, & &1.data)

    case MetricsAggregator.aggregate_metrics(events) do
      :ok ->
        emit_telemetry(:metrics_batch_processed, %{count: length(events)})
        messages

      {:error, reason} ->
        emit_telemetry(:metrics_batch_failed, %{count: length(events), reason: reason})
        messages
    end
  end

  @impl true
  def handle_batch(:alerts, messages, _batch_info, _context) do
    events = Enum.map(messages, & &1.data)

    case AlertManager.process_alerts(events) do
      :ok ->
        emit_telemetry(:alerts_processed, %{count: length(events)})
        messages

      {:error, reason} ->
        emit_telemetry(:alerts_failed, %{count: length(events), reason: reason})
        messages
    end
  end

  @impl true
  def handle_batch(:exports, messages, _batch_info, _context) do
    events = Enum.map(messages, & &1.data)

    case DataExporter.export_metrics(events) do
      :ok ->
        emit_telemetry(:exports_processed, %{count: length(events)})
        messages

      {:error, reason} ->
        emit_telemetry(:exports_failed, %{count: length(events), reason: reason})
        messages
    end
  end

  # Private functions

  defp process_telemetry_event(telemetry_event) do
    case telemetry_event do
      %{event_name: event_name, measurements: measurements, metadata: metadata} ->
        cond do
          should_aggregate?(event_name) ->
            {:metrics, %{event: event_name, measurements: measurements, metadata: metadata}}

          should_alert?(event_name, measurements, metadata) ->
            {:alert,
             %{
               type: :threshold_exceeded,
               event: event_name,
               measurements: measurements,
               metadata: metadata,
               timestamp: System.system_time(:millisecond)
             }}

          should_export?(event_name) ->
            {:export, %{event: event_name, measurements: measurements, metadata: metadata}}

          true ->
            :ignore
        end

      _ ->
        :ignore
    end
  end

  defp should_aggregate?(event_name) do
    event_name in [
      [:sig, :agent, :interaction],
      [:sig, :llm_client, :request],
      [:sig, :blackboard, :operation],
      [:sig, :documentation, :access],
      [:phoenix, :endpoint, :stop],
      [:phoenix, :router_dispatch, :stop]
    ]
  end

  defp should_alert?(event_name, measurements, metadata) do
    case {event_name, measurements, metadata} do
      {[:sig, :agent, :interaction], %{duration: duration}, _} when duration > 5_000_000_000 ->
        true

      {[:sig, :llm_client, :request], %{duration: duration}, _} when duration > 10_000_000_000 ->
        true

      {[:sig, :system, :health_check], _, %{status: :error}} ->
        true

      {_, %{duration: duration}, _} when duration > 30_000_000_000 ->
        true

      _ ->
        false
    end
  end

  defp should_export?(event_name) do
    event_name in [
      [:sig, :agent, :interaction],
      [:sig, :llm_client, :request],
      [:sig, :blackboard, :operation]
    ]
  end

  defp emit_telemetry(event_name, measurements) do
    :telemetry.execute([:sig, :telemetry, :broadway, event_name], measurements, %{})
  end

  defp get_producer_concurrency do
    Application.get_env(:sig, __MODULE__)[:producer_concurrency] || 1
  end

  defp get_processor_concurrency do
    Application.get_env(:sig, __MODULE__)[:processor_concurrency] || System.schedulers_online()
  end

  defp get_batcher_concurrency do
    Application.get_env(:sig, __MODULE__)[:batcher_concurrency] || 2
  end

  defp get_batch_size do
    Application.get_env(:sig, __MODULE__)[:batch_size] || 100
  end

  defp get_batch_timeout do
    Application.get_env(:sig, __MODULE__)[:batch_timeout] || 5_000
  end
end
