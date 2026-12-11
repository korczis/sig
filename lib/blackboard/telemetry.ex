defmodule Blackboard.Telemetry do
  @moduledoc """
  Telemetry helpers for Blackboard system operations.

  This module provides standardized telemetry events for blackboard operations
  including emit, fetch, subscribe, and garbage collection events. It follows
  the telemetry patterns established in ADR-0010 and integrates with the
  existing TelemetryUI system.

  ## Event Structure

  All events follow the pattern `[:blackboard, :operation, :phase]` where:
  - `operation` is the blackboard operation (emit, fetch, subscribe, etc.)
  - `phase` is typically `:start`, `:stop`, `:exception`

  ## Usage Examples

      # Emit operation telemetry
      start_time = System.monotonic_time()
      # ... perform emit operation ...
      Blackboard.Telemetry.emit_stop(
        %{duration: System.monotonic_time() - start_time, payload_size: 1024},
        %{ns: "agents", topic: "coordination", seq: 123, status: :ok}
      )

      # Subscribe operation telemetry
      Blackboard.Telemetry.subscribe_open(%{
        client_id: "client_123",
        ns: "agents", 
        topic: "coordination"
      })

  ## Integration with TelemetryUI

  These events are automatically captured by the TelemetryUI dashboard
  configured in the application supervision tree, providing real-time
  monitoring of blackboard performance and health.
  """

  # Telemetry event definitions
  @emit_start [:blackboard, :emit, :start]
  @emit_stop [:blackboard, :emit, :stop]
  @emit_exception [:blackboard, :emit, :exception]

  @fetch_start [:blackboard, :fetch, :start]
  @fetch_stop [:blackboard, :fetch, :stop]
  @fetch_exception [:blackboard, :fetch, :exception]

  @subscribe_open [:blackboard, :subscribe, :open]
  @subscribe_close [:blackboard, :subscribe, :close]
  @subscribe_exception [:blackboard, :subscribe, :exception]

  @deliver_start [:blackboard, :deliver, :start]
  @deliver_stop [:blackboard, :deliver, :stop]
  @deliver_exception [:blackboard, :deliver, :exception]

  @gc_start [:blackboard, :gc, :start]
  @gc_stop [:blackboard, :gc, :stop]
  @gc_exception [:blackboard, :gc, :exception]

  @operation_start [:blackboard, :operation, :start]
  @operation_stop [:blackboard, :operation, :stop]
  @operation_exception [:blackboard, :operation, :exception]

  # Public API

  @doc """
  Emit telemetry for the start of an emit operation.

  ## Parameters
  - `metadata` - Operation context including ns, topic, etc.
  """
  @spec emit_start(map()) :: :ok
  def emit_start(metadata) do
    :telemetry.execute(@emit_start, %{system_time: System.system_time()}, metadata)
  end

  @doc """
  Emit telemetry for the completion of an emit operation.

  ## Parameters
  - `measurements` - Performance measurements (duration, payload_size, etc.)
  - `metadata` - Operation context including ns, topic, seq, status, etc.
  """
  @spec emit_stop(map(), map()) :: :ok
  def emit_stop(measurements, metadata) do
    :telemetry.execute(@emit_stop, measurements, metadata)
  end

  @doc """
  Emit telemetry for emit operation exceptions.

  ## Parameters
  - `measurements` - Performance measurements up to the point of failure
  - `metadata` - Operation context including error information
  """
  @spec emit_exception(map(), map()) :: :ok
  def emit_exception(measurements, metadata) do
    :telemetry.execute(@emit_exception, measurements, metadata)
  end

  @doc """
  Emit telemetry for the start of a fetch operation.

  ## Parameters
  - `metadata` - Operation context including ns, topic, filters, etc.
  """
  @spec fetch_start(map()) :: :ok
  def fetch_start(metadata) do
    :telemetry.execute(@fetch_start, %{system_time: System.system_time()}, metadata)
  end

  @doc """
  Emit telemetry for the completion of a fetch operation.

  ## Parameters
  - `measurements` - Performance measurements (duration, count, from_cache, etc.)
  - `metadata` - Operation context including ns, topic, since_seq, limit, status
  """
  @spec fetch_stop(map(), map()) :: :ok
  def fetch_stop(measurements, metadata) do
    :telemetry.execute(@fetch_stop, measurements, metadata)
  end

  @doc """
  Emit telemetry for fetch operation exceptions.

  ## Parameters
  - `measurements` - Performance measurements up to the point of failure
  - `metadata` - Operation context including error information
  """
  @spec fetch_exception(map(), map()) :: :ok
  def fetch_exception(measurements, metadata) do
    :telemetry.execute(@fetch_exception, measurements, metadata)
  end

  @doc """
  Emit telemetry for opening a subscription.

  ## Parameters
  - `metadata` - Subscription context (client_id, ns, topic, pattern, etc.)
  """
  @spec subscribe_open(map()) :: :ok
  def subscribe_open(metadata) do
    :telemetry.execute(@subscribe_open, %{system_time: System.system_time()}, metadata)
  end

  @doc """
  Emit telemetry for closing a subscription.

  ## Parameters
  - `metadata` - Subscription context including closure reason
  """
  @spec subscribe_close(map()) :: :ok
  def subscribe_close(metadata) do
    :telemetry.execute(@subscribe_close, %{system_time: System.system_time()}, metadata)
  end

  @doc """
  Emit telemetry for subscription exceptions.

  ## Parameters
  - `measurements` - Performance measurements up to the point of failure
  - `metadata` - Subscription context including error information
  """
  @spec subscribe_exception(map(), map()) :: :ok
  def subscribe_exception(measurements, metadata) do
    :telemetry.execute(@subscribe_exception, measurements, metadata)
  end

  @doc """
  Emit telemetry for the start of message delivery.

  ## Parameters
  - `metadata` - Delivery context (client_id, message_count, etc.)
  """
  @spec deliver_start(map()) :: :ok
  def deliver_start(metadata) do
    :telemetry.execute(@deliver_start, %{system_time: System.system_time()}, metadata)
  end

  @doc """
  Emit telemetry for the completion of message delivery.

  ## Parameters
  - `measurements` - Performance measurements (duration, count, etc.)
  - `metadata` - Delivery context including client_id and delivery status
  """
  @spec deliver_stop(map(), map()) :: :ok
  def deliver_stop(measurements, metadata) do
    :telemetry.execute(@deliver_stop, measurements, metadata)
  end

  @doc """
  Emit telemetry for message delivery exceptions.

  ## Parameters
  - `measurements` - Performance measurements up to the point of failure
  - `metadata` - Delivery context including error information
  """
  @spec deliver_exception(map(), map()) :: :ok
  def deliver_exception(measurements, metadata) do
    :telemetry.execute(@deliver_exception, measurements, metadata)
  end

  @doc """
  Emit telemetry for the start of garbage collection.

  ## Parameters
  - `metadata` - GC context (target_table, criteria, etc.)
  """
  @spec gc_start(map()) :: :ok
  def gc_start(metadata) do
    :telemetry.execute(@gc_start, %{system_time: System.system_time()}, metadata)
  end

  @doc """
  Emit telemetry for the completion of garbage collection.

  ## Parameters
  - `measurements` - Performance measurements (duration, deleted_count, etc.)
  - `metadata` - GC context including table and criteria information
  """
  @spec gc_stop(map(), map()) :: :ok
  def gc_stop(measurements, metadata) do
    :telemetry.execute(@gc_stop, measurements, metadata)
  end

  @doc """
  Emit telemetry for garbage collection exceptions.

  ## Parameters
  - `measurements` - Performance measurements up to the point of failure
  - `metadata` - GC context including error information
  """
  @spec gc_exception(map(), map()) :: :ok
  def gc_exception(measurements, metadata) do
    :telemetry.execute(@gc_exception, measurements, metadata)
  end

  @doc """
  Emit telemetry for the start of a general blackboard operation.

  ## Parameters
  - `metadata` - Operation context including operation type and parameters
  """
  @spec operation_start(map()) :: :ok
  def operation_start(metadata) do
    :telemetry.execute(@operation_start, %{system_time: System.system_time()}, metadata)
  end

  @doc """
  Emit telemetry for the completion of a general blackboard operation.

  ## Parameters
  - `measurements` - Performance measurements (duration, etc.)
  - `metadata` - Operation context including type, status, and results
  """
  @spec operation_stop(map(), map()) :: :ok
  def operation_stop(measurements, metadata) do
    :telemetry.execute(@operation_stop, measurements, metadata)
  end

  @doc """
  Emit telemetry for general blackboard operation exceptions.

  ## Parameters
  - `measurements` - Performance measurements up to the point of failure
  - `metadata` - Operation context including error information
  """
  @spec operation_exception(map(), map()) :: :ok
  def operation_exception(measurements, metadata) do
    :telemetry.execute(@operation_exception, measurements, metadata)
  end

  @doc """
  Get a list of all telemetry events emitted by the blackboard system.

  This is useful for configuring telemetry handlers and monitoring systems.
  """
  @spec event_names() :: [list()]
  def event_names do
    [
      @emit_start,
      @emit_stop,
      @emit_exception,
      @fetch_start,
      @fetch_stop,
      @fetch_exception,
      @subscribe_open,
      @subscribe_close,
      @subscribe_exception,
      @deliver_start,
      @deliver_stop,
      @deliver_exception,
      @gc_start,
      @gc_stop,
      @gc_exception,
      @operation_start,
      @operation_stop,
      @operation_exception
    ]
  end

  @doc """
  Convenience function to wrap an operation with start/stop telemetry.

  ## Parameters
  - `operation_type` - The type of operation (e.g., :emit, :fetch, :subscribe)
  - `metadata` - Operation context
  - `fun` - Function to execute between start and stop events

  ## Examples

      result = Blackboard.Telemetry.span(:emit, %{ns: "test", topic: "messages"}, fn ->
        # Perform emit operation
        {:ok, message}
      end)
  """
  @spec span(atom(), map(), (-> any())) :: any()
  def span(operation_type, metadata, fun) when is_function(fun, 0) do
    start_time = System.monotonic_time()

    # Emit start event
    case operation_type do
      :emit -> emit_start(metadata)
      :fetch -> fetch_start(metadata)
      :gc -> gc_start(metadata)
      :operation -> operation_start(metadata)
      _ -> operation_start(Map.put(metadata, :operation_type, operation_type))
    end

    try do
      result = fun.()

      # Emit successful completion
      measurements = %{
        duration: System.monotonic_time() - start_time,
        system_time: System.system_time()
      }

      success_metadata = Map.put(metadata, :status, :ok)

      case operation_type do
        :emit ->
          emit_stop(measurements, success_metadata)

        :fetch ->
          fetch_stop(measurements, success_metadata)

        :gc ->
          gc_stop(measurements, success_metadata)

        :operation ->
          operation_stop(measurements, success_metadata)

        _ ->
          operation_stop(measurements, Map.put(success_metadata, :operation_type, operation_type))
      end

      result
    rescue
      exception ->
        # Emit exception event
        measurements = %{
          duration: System.monotonic_time() - start_time,
          system_time: System.system_time()
        }

        error_metadata =
          Map.merge(metadata, %{
            status: :error,
            error_type: exception.__struct__,
            error_message: Exception.message(exception)
          })

        case operation_type do
          :emit ->
            emit_exception(measurements, error_metadata)

          :fetch ->
            fetch_exception(measurements, error_metadata)

          :subscribe ->
            subscribe_exception(measurements, error_metadata)

          :deliver ->
            deliver_exception(measurements, error_metadata)

          :gc ->
            gc_exception(measurements, error_metadata)

          :operation ->
            operation_exception(measurements, error_metadata)

          _ ->
            operation_exception(
              measurements,
              Map.put(error_metadata, :operation_type, operation_type)
            )
        end

        # Re-raise the exception
        reraise exception, __STACKTRACE__
    end
  end
end
