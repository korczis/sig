defmodule SigWeb.SSE do
  @moduledoc """
  Server-Sent Events (SSE) support for real-time blackboard subscriptions.

  This module provides utilities for streaming real-time events to clients
  using the Server-Sent Events protocol. It integrates with the blackboard
  system to provide live updates for message posting, task coordination,
  and agent status changes.

  ## Features

  - Clean SSE connection management
  - Event formatting and serialization
  - Connection lifecycle handling
  - Heartbeat support for connection health
  - Error handling and graceful degradation

  ## Usage

  This module is typically used by controllers to establish SSE streams:

      def subscribe(conn, params) do
        conn = SigWeb.SSE.start_stream(conn)
        
        # Send initial bootstrap data
        {:ok, conn} = SigWeb.SSE.send_event(conn, "bootstrap", %{status: "connected"})
        
        # Enter event loop
        stream_loop(conn, params)
      end

  ## Event Types

  - `message` - New blackboard messages
  - `bootstrap` - Initial connection data
  - `ping` - Heartbeat events
  - `error` - Error notifications
  - `close` - Connection closure notifications

  ## Integration

  This module integrates with:
  - `Blackboard.Telemetry` for performance monitoring
  - `Phoenix.PubSub` for real-time event distribution
  - `SigWeb.BlackboardController` for API endpoints
  """

  import Plug.Conn

  @doc """
  Initialize an SSE stream connection.

  Sets the appropriate headers for Server-Sent Events and starts
  the chunked response for streaming data to the client.

  ## Parameters
  - `conn` - The Plug connection

  ## Returns
  - Modified connection ready for SSE streaming

  ## Examples

      conn = SigWeb.SSE.start_stream(conn)
  """
  @spec start_stream(Plug.Conn.t()) :: Plug.Conn.t()
  def start_stream(conn) do
    conn
    |> put_resp_header("content-type", "text/event-stream")
    |> put_resp_header("cache-control", "no-cache")
    |> put_resp_header("connection", "keep-alive")
    |> put_resp_header("access-control-allow-origin", "*")
    |> put_resp_header("access-control-allow-headers", "Cache-Control")
    |> send_chunked(200)
  end

  @doc """
  Send an SSE event to the connected client.

  Formats and sends an event according to the SSE protocol specification,
  including proper event naming and JSON serialization of data.

  ## Parameters
  - `conn` - The SSE connection
  - `event_name` - Name of the event type
  - `data` - Event payload (will be JSON encoded)
  - `opts` - Optional parameters (:id, :retry)

  ## Returns
  - `{:ok, conn}` on success
  - `{:error, reason}` on failure

  ## Examples

      {:ok, conn} = SigWeb.SSE.send_event(conn, "message", %{
        id: "msg_123",
        content: "Hello world"
      })

      {:ok, conn} = SigWeb.SSE.send_event(conn, "ping", %{}, id: "ping_001")
  """
  @spec send_event(Plug.Conn.t(), String.t(), any(), keyword()) ::
          {:ok, Plug.Conn.t()} | {:error, term()}
  def send_event(conn, event_name, data, opts \\ []) do
    try do
      # Format the SSE event; the data may hold terms JSON cannot carry (PIDs, tuples, ...)
      event_data = data |> SigWeb.JSONSafe.convert() |> Jason.encode!()

      # Build SSE formatted message
      sse_message = build_sse_message(event_name, event_data, opts)

      case chunk(conn, sse_message) do
        {:ok, conn} -> {:ok, conn}
        {:error, reason} -> {:error, reason}
      end
    rescue
      e in Jason.EncodeError ->
        {:error, {:json_encode_error, Exception.message(e)}}

      error ->
        {:error, {:send_error, Exception.message(error)}}
    end
  end

  @doc """
  Send a heartbeat ping event to maintain connection health.

  Heartbeat events help detect connection failures and keep
  the connection alive through firewalls and proxies.

  ## Parameters
  - `conn` - The SSE connection
  - `opts` - Optional parameters

  ## Returns
  - `{:ok, conn}` on success
  - `{:error, reason}` on failure
  """
  @spec send_ping(Plug.Conn.t(), keyword()) :: {:ok, Plug.Conn.t()} | {:error, term()}
  def send_ping(conn, opts \\ []) do
    ping_data = %{
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      server: "sig_blackboard"
    }

    send_event(conn, "ping", ping_data, opts)
  end

  @doc """
  Send a connection close notification and terminate the stream.

  Provides a clean way to notify the client that the connection
  is being closed, along with the reason for closure.

  ## Parameters
  - `conn` - The SSE connection
  - `reason` - Reason for closing the connection
  - `opts` - Optional parameters

  ## Returns
  - `{:ok, conn}` on success
  - `{:error, reason}` on failure
  """
  @spec send_close(Plug.Conn.t(), String.t(), keyword()) ::
          {:ok, Plug.Conn.t()} | {:error, term()}
  def send_close(conn, reason \\ "server_shutdown", opts \\ []) do
    close_data = %{
      reason: reason,
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
    }

    send_event(conn, "close", close_data, opts)
  end

  @doc """
  Send an error event to the client.

  Provides a standardized way to communicate errors to SSE clients
  while maintaining the connection for potential recovery.

  ## Parameters
  - `conn` - The SSE connection
  - `error_code` - Error code identifier
  - `error_message` - Human-readable error description
  - `error_details` - Additional error context
  - `opts` - Optional parameters

  ## Returns
  - `{:ok, conn}` on success
  - `{:error, reason}` on failure
  """
  @spec send_error(Plug.Conn.t(), String.t(), String.t(), map(), keyword()) ::
          {:ok, Plug.Conn.t()} | {:error, term()}
  def send_error(conn, error_code, error_message, error_details \\ %{}, opts \\ []) do
    error_data = %{
      error: %{
        code: error_code,
        message: error_message,
        details: error_details,
        timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
      }
    }

    send_event(conn, "error", error_data, opts)
  end

  @doc """
  Create a standardized event loop for SSE connections.

  Provides a convenient way to handle the common pattern of SSE event loops
  with automatic heartbeat, error handling, and connection cleanup.

  ## Parameters
  - `conn` - The SSE connection
  - `state` - Initial loop state
  - `handler` - Function to handle received messages `(message, state) -> {:ok, new_state} | {:stop, reason}`
  - `opts` - `:heartbeat_interval` (ms between pings, default 30 000) and `:timeout` (ms
    without a message after which the stream ends, default `:infinity`); the defaults come
    from `config :sig, SigWeb.SSE`

  ## Returns
  - Final connection state

  ## Examples

      SigWeb.SSE.event_loop(conn, %{topic: "agents"}, fn
        {:blackboard_event, event}, state ->
          {:ok, conn} = SigWeb.SSE.send_event(conn, "message", event)
          {:ok, state}
        {:timeout, _}, state ->
          {:ok, conn} = SigWeb.SSE.send_ping(conn)
          {:ok, state}
      end)
  """
  @spec event_loop(Plug.Conn.t(), any(), function(), keyword()) :: Plug.Conn.t()
  def event_loop(conn, initial_state, handler, opts \\ []) do
    opts = Keyword.merge(Application.get_env(:sig, __MODULE__, []), opts)
    heartbeat_interval = Keyword.get(opts, :heartbeat_interval, 30_000)
    timeout = Keyword.get(opts, :timeout, :infinity)

    loop(conn, initial_state, handler, heartbeat_interval, deadline(timeout))
  end

  defp deadline(:infinity), do: {:infinity, :infinity}
  defp deadline(timeout), do: {timeout, System.monotonic_time(:millisecond) + timeout}

  defp expired?({:infinity, _}), do: false
  defp expired?({_timeout, at}), do: System.monotonic_time(:millisecond) >= at

  # Private functions

  defp build_sse_message(event_name, event_data, opts) do
    lines = []

    # Add event ID if provided
    lines =
      case Keyword.get(opts, :id) do
        nil -> lines
        id -> ["id: #{id}" | lines]
      end

    # Add retry interval if provided
    lines =
      case Keyword.get(opts, :retry) do
        nil -> lines
        retry -> ["retry: #{retry}" | lines]
      end

    # Add event name and data
    lines = ["event: #{event_name}" | lines]
    lines = ["data: #{event_data}" | lines]

    # Reverse to get correct order and add final newline
    (Enum.reverse(lines) ++ [""]) |> Enum.join("\n") |> Kernel.<>("\n")
  end

  # `deadline` ends the stream when no message arrived for its timeout; pings do not count
  defp loop(conn, state, handler, heartbeat_interval, {timeout, _at} = deadline) do
    receive do
      message ->
        case handler.(message, state) do
          {:ok, new_state} ->
            loop(conn, new_state, handler, heartbeat_interval, deadline(timeout))

          {:stop, _reason} ->
            conn

          {:error, error} ->
            _ =
              send_error(conn, "handler_error", "Message handler failed", %{error: inspect(error)})

            conn
        end
    after
      heartbeat_interval ->
        with false <- expired?(deadline),
             {:ok, conn} <- send_ping(conn) do
          loop(conn, state, handler, heartbeat_interval, deadline)
        else
          # Idle past the timeout, or the connection was lost
          _ -> conn
        end
    end
  rescue
    # Handle connection errors gracefully
    error ->
      require Logger
      Logger.warning("SSE connection error: #{inspect(error)}")
      conn
  end
end
