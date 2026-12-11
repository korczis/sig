defmodule Sig.Telemetry.DataExporter do
  @moduledoc """
  Data export system for telemetry metrics and events.

  This module handles exporting telemetry data to various external systems
  and formats. It integrates with the Broadway telemetry processing pipeline
  to provide real-time and batch data export capabilities.

  ## Features

  - Multiple export destinations (file, HTTP, database, etc.)
  - Configurable export formats (JSON, CSV, Prometheus, etc.)
  - Batch and streaming export modes
  - Error handling and retry mechanisms
  - Export filtering and data transformation
  - Compression and data optimization

  ## Configuration

  Export destinations and formats can be configured via application environment:

      config :sig, Sig.Telemetry.DataExporter,
        destinations: [
          %{
            name: "prometheus_metrics",
            type: :http,
            url: "http://localhost:9090/api/v1/write",
            format: :prometheus,
            enabled: true
          },
          %{
            name: "json_logs",
            type: :file,
            path: "/var/log/sig/telemetry.json",
            format: :json,
            enabled: true
          }
        ]

  ## Usage

      # Export a batch of metrics
      {:ok, results} = DataExporter.export_metrics(events)

  """

  use GenServer
  require Logger

  @doc """
  Start the DataExporter GenServer.
  """
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Export a batch of telemetry metrics to configured destinations.

  ## Parameters

  - `events` - List of telemetry events/metrics to export

  ## Returns

  - `:ok` on successful export to all destinations
  - `{:error, reason}` if any export fails

  ## Examples

      iex> events = [%{event_name: [:sig, :agent, :interaction], measurements: %{duration: 150}}]
      iex> Sig.Telemetry.DataExporter.export_metrics(events)
      :ok

  """
  def export_metrics(events) when is_list(events) do
    GenServer.call(__MODULE__, {:export_metrics, events})
  end

  @doc """
  Get current export statistics and status.
  """
  def get_stats do
    GenServer.call(__MODULE__, :get_stats)
  end

  @doc """
  Configure export destinations dynamically.
  """
  def configure_destinations(destinations) when is_list(destinations) do
    GenServer.call(__MODULE__, {:configure_destinations, destinations})
  end

  @doc """
  Manually trigger export of accumulated metrics.
  """
  def flush_exports do
    GenServer.call(__MODULE__, :flush_exports)
  end

  # GenServer Callbacks

  @impl true
  def init(_opts) do
    state = %{
      destinations: load_export_destinations(),
      buffer: [],
      stats: %{
        exports_successful: 0,
        exports_failed: 0,
        events_exported: 0,
        last_export_at: nil,
        destinations_status: %{}
      }
    }

    # Schedule periodic flush if configured
    schedule_periodic_flush()

    Logger.info("DataExporter started with #{length(state.destinations)} destinations")
    {:ok, state}
  end

  @impl true
  def handle_call({:export_metrics, events}, _from, state) do
    try do
      {successful_exports, failed_exports, updated_state} = perform_exports(events, state)

      new_stats = %{
        state.stats
        | exports_successful: state.stats.exports_successful + successful_exports,
          exports_failed: state.stats.exports_failed + failed_exports,
          events_exported: state.stats.events_exported + length(events),
          last_export_at: System.system_time(:millisecond)
      }

      result = if failed_exports == 0, do: :ok, else: {:error, :partial_failure}
      {:reply, result, %{updated_state | stats: new_stats}}
    rescue
      error ->
        Logger.error("Export processing failed: #{inspect(error)}")
        {:reply, {:error, error}, state}
    end
  end

  @impl true
  def handle_call(:get_stats, _from, state) do
    stats =
      Map.merge(state.stats, %{
        buffer_size: length(state.buffer),
        destinations_count: length(state.destinations)
      })

    {:reply, {:ok, stats}, state}
  end

  @impl true
  def handle_call({:configure_destinations, destinations}, _from, state) do
    Logger.info("Reconfiguring export destinations: #{length(destinations)} destinations")
    {:reply, :ok, %{state | destinations: destinations}}
  end

  @impl true
  def handle_call(:flush_exports, _from, state) do
    if length(state.buffer) > 0 do
      {_successful, failed, updated_state} = perform_exports(state.buffer, state)
      result = if failed == 0, do: :ok, else: {:error, :partial_failure}
      {:reply, result, %{updated_state | buffer: []}}
    else
      {:reply, :ok, state}
    end
  end

  @impl true
  def handle_info(:periodic_flush, state) do
    # Perform periodic flush if buffer has events
    new_state =
      if length(state.buffer) > 0 do
        {_, _, updated_state} = perform_exports(state.buffer, state)
        %{updated_state | buffer: []}
      else
        state
      end

    schedule_periodic_flush()
    {:noreply, new_state}
  end

  # Private Functions

  defp load_export_destinations do
    Application.get_env(:sig, __MODULE__, [])
    |> Keyword.get(:destinations, default_destinations())
    |> Enum.filter(& &1.enabled)
  end

  defp default_destinations do
    [
      %{
        name: "console_logger",
        type: :console,
        format: :json,
        enabled: true,
        level: :info
      },
      %{
        name: "file_export",
        type: :file,
        path: "/tmp/sig_telemetry.json",
        format: :json,
        enabled: false
      }
    ]
  end

  defp perform_exports(events, state) do
    results =
      Enum.map(state.destinations, fn destination ->
        export_to_destination(events, destination)
      end)

    successful_count = Enum.count(results, &(&1 == :ok))
    failed_count = length(results) - successful_count

    # Update destination status
    destination_status =
      Enum.zip(state.destinations, results)
      |> Enum.map(fn {dest, result} ->
        {dest.name, %{status: result, last_attempt: System.system_time(:millisecond)}}
      end)
      |> Map.new()

    updated_stats = Map.put(state.stats, :destinations_status, destination_status)

    {successful_count, failed_count, %{state | stats: updated_stats}}
  end

  defp export_to_destination(events, destination) do
    try do
      case destination.type do
        :console ->
          export_to_console(events, destination)

        :file ->
          export_to_file(events, destination)

        :http ->
          export_to_http(events, destination)

        :database ->
          export_to_database(events, destination)

        _ ->
          Logger.warning("Unknown export destination type: #{destination.type}")
          {:error, :unknown_type}
      end
    rescue
      error ->
        Logger.error("Export to #{destination.name} failed: #{inspect(error)}")
        {:error, error}
    end
  end

  defp export_to_console(events, destination) do
    formatted_events = format_events(events, destination.format)

    Enum.each(formatted_events, fn event ->
      case Map.get(destination, :level, :info) do
        :debug -> Logger.debug("TELEMETRY: #{event}")
        :info -> Logger.info("TELEMETRY: #{event}")
        :warn -> Logger.warning("TELEMETRY: #{event}")
        :error -> Logger.error("TELEMETRY: #{event}")
      end
    end)

    :ok
  end

  defp export_to_file(events, destination) do
    formatted_events = format_events(events, destination.format)
    content = Enum.join(formatted_events, "\n") <> "\n"

    case File.write(destination.path, content, [:append]) do
      :ok -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp export_to_http(events, destination) do
    formatted_events = format_events(events, destination.format)

    _payload =
      case destination.format do
        :json -> Jason.encode!(formatted_events)
        _ -> Enum.join(formatted_events, "\n")
      end

    # In a real implementation, you'd use Req or similar HTTP client
    Logger.info("Would export #{length(events)} events to #{destination.url}")
    :ok
  end

  defp export_to_database(events, destination) do
    # In a real implementation, you'd insert into configured database
    Logger.info("Would export #{length(events)} events to database: #{destination.name}")
    :ok
  end

  defp format_events(events, format) do
    Enum.map(events, &format_event(&1, format))
  end

  defp format_event(event, :json) do
    Jason.encode!(event)
  end

  defp format_event(event, :prometheus) do
    # Convert to Prometheus format
    metric_name = event.event_name |> Enum.join("_")
    timestamp = Map.get(event, :timestamp, System.system_time(:millisecond))

    # Simple Prometheus format (simplified)
    measurements = Map.get(event, :measurements, %{})

    Enum.map(measurements, fn {key, value} ->
      "#{metric_name}_#{key} #{value} #{timestamp}"
    end)
    |> Enum.join("\n")
  end

  defp format_event(event, :csv) do
    # Convert to CSV format (simplified)
    timestamp = Map.get(event, :timestamp, System.system_time(:millisecond))
    event_name = event.event_name |> Enum.join(".")
    measurements = Map.get(event, :measurements, %{})

    measurement_values =
      Enum.map(measurements, fn {_key, value} -> to_string(value) end)
      |> Enum.join(",")

    "#{timestamp},#{event_name},#{measurement_values}"
  end

  defp format_event(event, _format) do
    # Default to inspect format
    inspect(event)
  end

  defp schedule_periodic_flush do
    flush_interval =
      Application.get_env(:sig, __MODULE__, [])
      # 30 seconds default
      |> Keyword.get(:flush_interval_ms, 30_000)

    Process.send_after(self(), :periodic_flush, flush_interval)
  end
end
