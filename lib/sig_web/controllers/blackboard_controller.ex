defmodule SigWeb.BlackboardController do
  @moduledoc """
  REST API controller for Blackboard system operations.

  This controller provides HTTP endpoints for interacting with the blackboard
  system, including message posting, querying, and real-time subscriptions
  via Server-Sent Events. It integrates with the existing blackboard architecture
  and provides OpenAPI documentation for all endpoints.

  ## API Endpoints

  - `POST /api/blackboard/emit` - Post a message to the blackboard
  - `GET /api/blackboard/messages` - Query messages with filtering
  - `GET /api/blackboard/subscribe` - Subscribe to real-time events via SSE
  - `GET /api/blackboard/health` - Get system health status
  - `GET /api/blackboard/stats` - Get detailed system statistics

  ## Features

  - Full OpenAPI documentation with schemas
  - Comprehensive telemetry integration
  - SSE support for real-time subscriptions
  - Error handling with structured responses
  - Integration with existing blackboard system
  - Rate limiting and authentication support

  ## Usage Examples

  ### Emit a Message
      curl -X POST http://localhost:4000/api/blackboard/emit \\
        -H "Content-Type: application/json" \\
        -d '{
          "ns": "agents",
          "topic": "coordination", 
          "payload": {"text": "Hello world", "sender": "api_client"}
        }'

  ### Query Messages
      curl "http://localhost:4000/api/blackboard/messages?ns=agents&topic=coordination&limit=10"

  ### Subscribe to Events
      curl -N "http://localhost:4000/api/blackboard/subscribe?ns=agents&topic=coordination"

  ## Integration

  This controller integrates with:
  - `Blackboard` - Core blackboard API
  - `Blackboard.Telemetry` - Performance monitoring
  - `SigWeb.SSE` - Server-Sent Events support
  - `SigWeb.Schemas.Blackboard` - OpenAPI documentation
  """

  use SigWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias Blackboard.Telemetry
  alias SigWeb.SSE

  alias SigWeb.Schemas.Blackboard.{
    EmitRequest,
    EmitResponse,
    MessagesResponse,
    ErrorResponse,
    HealthResponse,
    StatsResponse
  }

  require Logger

  # The service layer (BLACKBOARD_API_IMPLEMENTATION.md): validation, shaping, telemetry
  @api_service Blackboard.ApiService

  # OpenAPI operation definitions

  operation(:emit,
    summary: "Emit message to blackboard",
    description: "Post a new message to the specified blackboard topic",
    tags: ["blackboard"],
    request_body: {"Emit request", "application/json", EmitRequest},
    responses: [
      ok: {"Message posted successfully", "application/json", EmitResponse},
      bad_request: {"Invalid request", "application/json", ErrorResponse},
      internal_server_error: {"Server error", "application/json", ErrorResponse}
    ]
  )

  operation(:messages,
    summary: "Query blackboard messages",
    description: "Retrieve messages from the blackboard with optional filtering",
    tags: ["blackboard"],
    parameters: [
      ns: [
        in: :query,
        description: "Namespace filter",
        type: :string,
        required: true,
        example: "agents"
      ],
      topic: [
        in: :query,
        description: "Topic/blackboard identifier",
        type: :string,
        required: true,
        example: "coordination"
      ],
      since_seq: [
        in: :query,
        description: "Start from this sequence number",
        type: :integer,
        required: false,
        example: 100
      ],
      limit: [
        in: :query,
        description: "Maximum number of messages to return (max 500)",
        type: :integer,
        required: false,
        example: 100
      ]
    ],
    responses: [
      ok: {"Messages retrieved successfully", "application/json", MessagesResponse},
      bad_request: {"Invalid request", "application/json", ErrorResponse},
      internal_server_error: {"Server error", "application/json", ErrorResponse}
    ]
  )

  operation(:subscribe,
    summary: "Subscribe to blackboard events",
    description: "Establish a Server-Sent Events stream for real-time blackboard updates",
    tags: ["blackboard"],
    parameters: [
      ns: [
        in: :query,
        description: "Namespace to subscribe to",
        type: :string,
        required: true,
        example: "agents"
      ],
      topic: [
        in: :query,
        description: "Topic/blackboard to subscribe to",
        type: :string,
        required: true,
        example: "coordination"
      ],
      since_seq: [
        in: :query,
        description: "Start from this sequence number (for historical replay)",
        type: :integer,
        required: false,
        example: 100
      ]
    ],
    responses: [
      ok: {"Event stream established", "text/event-stream", %OpenApiSpex.Schema{type: :string}},
      bad_request: {"Invalid request", "application/json", ErrorResponse},
      internal_server_error: {"Server error", "application/json", ErrorResponse}
    ]
  )

  operation(:health,
    summary: "Get blackboard system health",
    description: "Retrieve system health status and basic statistics",
    tags: ["blackboard"],
    responses: [
      ok: {"Health information", "application/json", HealthResponse},
      internal_server_error: {"Server error", "application/json", ErrorResponse}
    ]
  )

  operation(:stats,
    summary: "Get detailed blackboard statistics",
    description: "Retrieve comprehensive system statistics and performance metrics",
    tags: ["blackboard"],
    responses: [
      ok: {"Statistics retrieved", "application/json", StatsResponse},
      internal_server_error: {"Server error", "application/json", ErrorResponse}
    ]
  )

  operation(:entries,
    summary: "Get blackboard entries",
    description: "Simple listing of blackboard entries with optional pagination",
    tags: ["blackboard"],
    parameters: [
      limit: [
        in: :query,
        description: "Maximum number of entries to return",
        type: :integer,
        required: false,
        example: 10
      ],
      cursor: [
        in: :query,
        description: "Cursor for pagination",
        type: :string,
        required: false,
        example: "eyJ0cyI6MTY0MjI0NzQwMDAwMH0="
      ]
    ],
    responses: [
      ok: {"Entries retrieved successfully", "application/json", MessagesResponse},
      bad_request: {"Invalid request", "application/json", ErrorResponse},
      internal_server_error: {"Server error", "application/json", ErrorResponse}
    ]
  )

  # Request content type restrictions
  plug :accepts, ["json"] when action in [:emit]
  plug :accepts, ["json", "event-stream"] when action in [:subscribe]
  plug :accepts, ["json"] when action in [:messages, :health, :stats]

  # API Actions

  @doc """
  Emit a message to the blackboard.

  Accepts a JSON payload with namespace, topic, and message content,
  then posts it to the blackboard system with proper telemetry tracking.
  """
  @spec emit(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def emit(conn, %{"ns" => ns, "topic" => topic, "payload" => payload} = params) do
    emit_params = %{
      ns: ns,
      topic: topic,
      payload: payload,
      ttl_ms: parse_integer(Map.get(params, "ttl_ms")) || 0,
      metadata: Map.get(params, "meta") || %{}
    }

    case @api_service.emit_message(emit_params) do
      {:ok, message_info} ->
        conn
        |> put_status(:accepted)
        |> json(message_info)

      {:error, code, details} ->
        error_response(conn, code, "Failed to post message", details)
    end
  end

  def emit(conn, _params) do
    conn
    |> put_status(:bad_request)
    |> json(%{
      error: %{
        code: "invalid_request",
        message: "Missing required fields: ns, topic, payload",
        details: %{required_fields: ["ns", "topic", "payload"]}
      }
    })
  end

  @doc """
  Query messages from the blackboard.

  Retrieves messages matching the specified namespace and topic,
  with optional filtering by sequence number and result limits.
  """
  @spec messages(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def messages(conn, %{"ns" => ns, "topic" => topic} = params) do
    query_params = %{
      ns: ns,
      topic: topic,
      since_seq: parse_integer(Map.get(params, "since_seq")),
      limit: parse_integer(Map.get(params, "limit")) || 100
    }

    case @api_service.query_messages(query_params) do
      {:ok, result} ->
        json(conn, page_response(result))

      {:error, code, details} ->
        error_response(conn, code, "Query operation failed", details)
    end
  end

  def messages(conn, _params) do
    conn
    |> put_status(:bad_request)
    |> json(%{
      error: %{
        code: "invalid_request",
        message: "Missing required parameters: ns, topic",
        details: %{required_params: ["ns", "topic"]}
      }
    })
  end

  @doc """
  Subscribe to blackboard events via Server-Sent Events.

  Establishes an SSE stream for real-time updates from the specified
  blackboard topic, with optional historical replay from a sequence number.
  """
  @spec subscribe(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def subscribe(conn, %{"ns" => ns, "topic" => topic} = params) do
    since_seq = parse_integer(Map.get(params, "since_seq"))
    client_id = generate_client_id()

    # Start SSE stream
    conn = SSE.start_stream(conn)

    # Subscribe to blackboard events
    :ok = Blackboard.subscribe(topic)

    # Log subscription start
    Telemetry.subscribe_open(%{
      client_id: client_id,
      ns: ns,
      topic: topic,
      since_seq: since_seq
    })

    try do
      # Send bootstrap data if requested
      if since_seq do
        send_bootstrap_messages(conn, ns, topic, since_seq)
      else
        {:ok, _conn} =
          SSE.send_event(conn, "bootstrap", %{
            status: "connected",
            client_id: client_id,
            topic: "blackboard:#{topic}"
          })
      end

      # Enter the event loop
      SSE.event_loop(
        conn,
        %{conn: conn, client_id: client_id, ns: ns, topic: topic},
        &handle_subscription_message/2
      )
    rescue
      error ->
        Logger.error("Subscription error: #{inspect(error)}")

        Telemetry.subscribe_exception(%{duration: 0}, %{
          client_id: client_id,
          error: Exception.message(error)
        })

        conn
        |> put_status(:internal_server_error)
        |> json(%{
          error: %{
            code: "subscription_failed",
            message: "Failed to establish subscription",
            details: %{exception: Exception.message(error)}
          }
        })
    after
      # Cleanup subscription
      Phoenix.PubSub.unsubscribe(Sig.PubSub, "blackboard:#{topic}")
      Telemetry.subscribe_close(%{client_id: client_id, reason: :closed})
    end
  end

  def subscribe(conn, _params) do
    conn
    |> put_status(:bad_request)
    |> json(%{
      error: %{
        code: "invalid_request",
        message: "Missing required parameters: ns, topic",
        details: %{required_params: ["ns", "topic"]}
      }
    })
  end

  @doc """
  Get blackboard system health information.

  Returns basic system status and statistics for monitoring
  and health check purposes.
  """
  @spec health(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def health(conn, _params) do
    case @api_service.get_health_info() do
      {:ok, health_info} -> json(conn, health_info)
      {:error, code, details} -> error_response(conn, code, "Health check failed", details)
    end
  end

  @doc """
  Get detailed blackboard system statistics.

  Returns comprehensive performance metrics and usage statistics
  for monitoring and debugging purposes.
  """
  @spec stats(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def stats(conn, _params) do
    case @api_service.get_statistics() do
      {:ok, stats_info} ->
        json(conn, stats_info)

      {:error, code, details} ->
        error_response(conn, code, "Statistics retrieval failed", details)
    end
  end

  @doc """
  Get blackboard entries.

  Simple endpoint to list blackboard entries with pagination support.
  Provides a simplified view compared to the full messages endpoint.
  """
  @spec entries(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def entries(conn, params) do
    # At most 100 entries
    limit = min(parse_integer(Map.get(params, "limit")) || 10, 100)

    case @api_service.list_entries(%{limit: limit}) do
      {:ok, result} ->
        json(conn, page_response(result))

      {:error, code, details} ->
        error_response(conn, code, "Failed to retrieve entries", details)
    end
  end

  # Documents may hold terms JSON cannot carry (PIDs, tuples, ...); SigWeb.JSONSafe projects them
  defp page_response(%{items: items, pagination: pagination}) do
    %{
      items: SigWeb.JSONSafe.convert(items),
      next_seq: pagination.next_seq,
      total_count: pagination.total_count,
      has_more: pagination.has_more
    }
  end

  # Invalid input is the client's error (400); anything else is the server's (500)
  defp error_response(conn, code, message, details) do
    status =
      if code in [:invalid_params, :invalid], do: :bad_request, else: :internal_server_error

    conn
    |> put_status(status)
    |> json(%{error: %{code: to_string(code), message: message, details: details}})
  end

  # Private helper functions

  defp handle_subscription_message({:blackboard_event, event}, state) do
    start_time = System.monotonic_time()

    try do
      case SSE.send_event(state.conn, "message", event) do
        {:ok, conn} ->
          Telemetry.deliver_stop(
            %{duration: System.monotonic_time() - start_time, count: 1},
            %{client_id: state.client_id, status: :ok}
          )

          {:ok, %{state | conn: conn}}

        {:error, reason} ->
          Logger.warning("Failed to deliver SSE event: #{inspect(reason)}")
          {:stop, {:delivery_failed, reason}}
      end
    rescue
      error ->
        Telemetry.deliver_exception(
          %{duration: System.monotonic_time() - start_time},
          %{client_id: state.client_id, error: Exception.message(error)}
        )

        {:stop, {:delivery_exception, error}}
    end
  end

  defp handle_subscription_message({:tcp_closed, _}, _state) do
    {:stop, :connection_closed}
  end

  defp handle_subscription_message(message, state) do
    Logger.debug("Unhandled subscription message: #{inspect(message)}")
    {:ok, state}
  end

  defp send_bootstrap_messages(conn, ns, topic, since_seq) do
    # Historical messages after since_seq, then live events
    case @api_service.query_messages(%{ns: ns, topic: topic, since_seq: since_seq, limit: 500}) do
      {:ok, %{items: items}} ->
        SSE.send_event(conn, "bootstrap", %{
          items: items,
          count: length(items),
          since_seq: since_seq
        })

      {:error, code, details} ->
        Logger.error("Bootstrap failed: #{inspect({code, details})}")
        SSE.send_error(conn, "bootstrap_failed", to_string(code))
    end
  end

  defp parse_integer(nil), do: nil
  defp parse_integer(""), do: nil
  defp parse_integer(value) when is_integer(value), do: value

  defp parse_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, _} -> int
      :error -> nil
    end
  end

  defp parse_integer(_), do: nil

  defp generate_client_id do
    :crypto.strong_rand_bytes(8)
    |> Base.url_encode64(padding: false)
    |> binary_part(0, 8)
  end
end
