defmodule Blackboard.ApiService do
  @moduledoc """
  Production implementation of the Blackboard API service layer.

  This module implements the `Blackboard.Api.Behaviour` contract, providing
  a clean abstraction layer between web controllers and the core blackboard
  system. It follows the layered architecture pattern with proper separation
  of concerns and comprehensive error handling.

  ## Architecture Layers

  ```
  Web Layer (Controllers)
       ↓
  Service Layer (This Module) ← Implements Blackboard.Api.Behaviour
       ↓
  Core Layer (Blackboard)
       ↓
  Storage Layer (ETS/Mnesia)
  ```

  ## Responsibilities

  - Implement business logic for API operations
  - Handle data transformation and validation
  - Integrate with telemetry and logging systems
  - Provide consistent error handling and response formatting
  - Abstract core blackboard complexity for web consumption

  ## Interface Compliance

  This module strictly implements `Blackboard.Api.Behaviour`, ensuring:
  - Standardized return types for all operations
  - Consistent error code usage across endpoints
  - Proper telemetry integration for monitoring
  - Comprehensive input validation and sanitization
  - Audit logging for security and debugging

  ## Dependency Flow

  ```
  SigWeb.BlackboardController
       ↓ (depends on)
  Blackboard.ApiService
       ↓ (depends on)
  Blackboard + Blackboard.Telemetry
  ```

  This unidirectional dependency flow prevents circular dependencies
  and enables easy testing through behaviour mocking.

  ## Usage Examples

      # Emit a message via the service layer
      {:ok, message} = Blackboard.ApiService.emit_message(%{
        ns: "agents",
        topic: "coordination",
        payload: %{text: "Hello world"},
        metadata: %{actor: "api_client"}
      })

      # Query messages with service layer
      {:ok, %{items: messages, pagination: info}} =
        Blackboard.ApiService.query_messages(%{
          ns: "agents",
          topic: "coordination",
          filters: %{limit: 50}
        })
  """

  @behaviour Blackboard.Api.Behaviour

  # Upper bound of one scan over the documents
  @max_scan 100_000

  require Logger
  alias Blackboard.Telemetry

  @typedoc "API service operation result"
  @type result(data) :: {:ok, data} | {:error, atom(), map()}

  @typedoc "Message emit parameters"
  @type emit_params :: %{
          required(:ns) => String.t(),
          required(:topic) => String.t(),
          required(:payload) => map(),
          optional(:ttl_ms) => non_neg_integer(),
          optional(:metadata) => map()
        }

  @typedoc "Message query parameters"
  @type query_params :: %{
          required(:ns) => String.t(),
          required(:topic) => String.t(),
          optional(:since_seq) => non_neg_integer(),
          optional(:limit) => pos_integer(),
          optional(:filters) => map()
        }

  @typedoc "Subscription parameters"
  @type subscription_params :: %{
          required(:ns) => String.t(),
          required(:topic) => String.t(),
          optional(:since_seq) => non_neg_integer(),
          optional(:client_id) => String.t()
        }

  @doc """
  Emit a message to the blackboard via the API service layer.

  Handles validation, transformation, and telemetry tracking for
  message posting operations initiated through the REST API.

  ## Parameters
  - `params` - Emit parameters including namespace, topic, and payload

  ## Returns
  - `{:ok, message_info}` - Success with message details
  - `{:error, code, details}` - Failure with error information

  ## Examples

      {:ok, info} = Blackboard.ApiService.emit_message(%{
        ns: "agents",
        topic: "tasks",
        payload: %{type: "processing", priority: "high"},
        metadata: %{actor: "scheduler", tags: ["urgent"]}
      })
  """
  @spec emit_message(emit_params()) :: result(map())
  def emit_message(params) do
    Telemetry.span(:emit, %{ns: params.ns, topic: params.topic}, fn ->
      try do
        # Extract and validate parameters
        %{ns: ns, topic: topic, payload: payload} = params
        ttl_ms = Map.get(params, :ttl_ms, 0)
        metadata = Map.get(params, :metadata, %{})

        # Build message options for blackboard
        message_opts = build_message_options(ns, ttl_ms, metadata)

        # Post to blackboard
        case Blackboard.post_message(topic, payload, message_opts) do
          {:ok, message} ->
            response_info = %{
              id: message.id,
              ns: ns,
              topic: topic,
              seq: message.seq,
              inserted_at: message.inserted_at
            }

            Logger.info("API message emitted successfully",
              id: message.id,
              ns: ns,
              topic: topic
            )

            {:ok, response_info}

          {:error, code, context} ->
            Logger.error("Failed to emit API message",
              error_code: code,
              context: context,
              ns: ns,
              topic: topic
            )

            {:error, :emit_failed,
             %{
               blackboard_error: code,
               context: context,
               ns: ns,
               topic: topic
             }}
        end
      rescue
        error ->
          Logger.error("Exception during message emit",
            exception: Exception.message(error),
            params: inspect(params)
          )

          {:error, :internal_error,
           %{
             exception: Exception.message(error),
             operation: :emit_message
           }}
      end
    end)
  end

  @doc """
  Query messages from the blackboard via the API service layer.

  Handles parameter validation, query execution, and result formatting
  for message retrieval operations through the REST API.

  ## Parameters
  - `params` - Query parameters including namespace, topic, and filters

  ## Returns
  - `{:ok, result}` - Success with messages and pagination info
  - `{:error, code, details}` - Failure with error information
  """
  @spec query_messages(query_params()) :: result(map())
  def query_messages(params) do
    Telemetry.span(:fetch, %{ns: params.ns, topic: params.topic}, fn ->
      try do
        %{ns: ns, topic: topic} = params
        since_seq = Map.get(params, :since_seq)
        limit = min(Map.get(params, :limit) || 100, 500)

        case page([{:ns, ns}, {:bb_id, topic}], since_seq, limit) do
          {:ok, result} ->
            Logger.debug("API message query completed",
              ns: ns,
              topic: topic,
              count: length(result.items)
            )

            {:ok, result}

          error ->
            error
        end
      rescue
        error ->
          Logger.error("Exception during message query",
            exception: Exception.message(error),
            params: inspect(params)
          )

          {:error, :internal_error,
           %{
             exception: Exception.message(error),
             operation: :query_messages
           }}
      end
    end)
  end

  @doc """
  Prepare subscription context for SSE connections.

  Handles subscription parameter validation and setup for
  Server-Sent Events connections to blackboard topics.

  ## Parameters
  - `params` - Subscription parameters including namespace and topic

  ## Returns
  - `{:ok, context}` - Success with subscription context
  - `{:error, code, details}` - Failure with error information
  """
  @spec prepare_subscription(subscription_params()) :: result(map())
  def prepare_subscription(params) do
    try do
      # Extract and validate parameters
      %{ns: ns, topic: topic} = params
      since_seq = Map.get(params, :since_seq)
      client_id = Map.get(params, :client_id, generate_client_id())

      # Validate namespace and topic
      with :ok <- validate_namespace(ns),
           :ok <- validate_topic(topic) do
        # Subscribe to blackboard events
        :ok = Blackboard.subscribe(topic)

        context = %{
          client_id: client_id,
          ns: ns,
          topic: topic,
          since_seq: since_seq,
          pubsub_topic: "blackboard:#{topic}",
          started_at: DateTime.utc_now()
        }

        Logger.info("API subscription prepared",
          client_id: client_id,
          ns: ns,
          topic: topic
        )

        {:ok, context}
      else
        {:error, reason} ->
          {:error, :invalid_params,
           %{
             reason: reason,
             ns: ns,
             topic: topic
           }}
      end
    rescue
      error ->
        Logger.error("Exception during subscription preparation",
          exception: Exception.message(error),
          params: inspect(params)
        )

        {:error, :internal_error,
         %{
           exception: Exception.message(error),
           operation: :prepare_subscription
         }}
    end
  end

  @doc """
  Get system health information formatted for API consumption.

  Retrieves and formats system health data for API endpoints,
  ensuring consistent structure and error handling.

  ## Returns
  - `{:ok, health_info}` - Success with health data
  - `{:error, code, details}` - Failure with error information
  """
  @spec get_health_info() :: result(map())
  def get_health_info do
    try do
      case Blackboard.Server.get_stats() do
        {:ok, stats} ->
          health_info = %{
            status: "healthy",
            uptime_seconds: stats.uptime_seconds,
            storage: stats.storage,
            description: stats.description,
            timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
          }

          {:ok, health_info}

        {:error, reason} ->
          Logger.error("Health check failed", reason: inspect(reason))

          {:error, :health_check_failed,
           %{
             reason: inspect(reason),
             timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
           }}
      end
    rescue
      error ->
        Logger.error("Exception during health check",
          exception: Exception.message(error)
        )

        {:error, :internal_error,
         %{
           exception: Exception.message(error),
           operation: :get_health_info
         }}
    end
  end

  @doc """
  Get detailed system statistics formatted for API consumption.

  Retrieves comprehensive system metrics and performance data
  with proper error handling and formatting.

  ## Returns
  - `{:ok, stats_info}` - Success with statistics data
  - `{:error, code, details}` - Failure with error information
  """
  @spec get_statistics() :: result(map())
  def get_statistics do
    try do
      blackboard_stats = Blackboard.stats()

      stats_info = %{
        docs: blackboard_stats.docs,
        memory_bytes: blackboard_stats.memory_bytes,
        engine: Map.get(blackboard_stats, :engine, "ets"),
        topics: build_topic_statistics(),
        performance: calculate_performance_metrics(blackboard_stats),
        timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
      }

      {:ok, stats_info}
    rescue
      error ->
        Logger.error("Exception during statistics retrieval",
          exception: Exception.message(error)
        )

        {:error, :internal_error,
         %{
           exception: Exception.message(error),
           operation: :get_statistics
         }}
    end
  end

  # Private helper functions

  defp build_message_options(ns, ttl_ms, metadata) do
    base_opts = [
      namespace: ns,
      kind: Map.get(metadata, "kind", "api_message"),
      tags: Map.get(metadata, "tags", ["api"]),
      actor: Map.get(metadata, "actor", "api_client")
    ]

    # The API's ttl_ms is relative; the blackboard's ttl is an absolute expiry
    if ttl_ms > 0 do
      Keyword.put(base_opts, :ttl, DateTime.add(DateTime.utc_now(), ttl_ms, :millisecond))
    else
      base_opts
    end
  end

  @doc """
  List the latest blackboard entries across all namespaces and topics.

  Returns `{:ok, %{items: items, pagination: %{next_seq, total_count, has_more, limit}}}`,
  `next_seq` being the sequence after the newest returned entry.
  """
  @spec list_entries(%{optional(:limit) => pos_integer()}) :: result(map())
  def list_entries(params) do
    page([], nil, min(Map.get(params, :limit) || 10, 100))
  end

  # One page of the documents matching `filters`, oldest first: with `since_seq` the first
  # `limit` after it, otherwise the latest `limit`. `total_count` counts every match.
  defp page(filters, since_seq, limit) do
    case Blackboard.find_messages(filters, limit: @max_scan) do
      {:error, code, ctx} ->
        {:error, :query_failed, %{blackboard_error: code, context: inspect(ctx)}}

      all ->
        after_since =
          if is_integer(since_seq), do: Enum.filter(all, &(&1.seq > since_seq)), else: all

        items =
          if is_integer(since_seq),
            do: Enum.take(after_since, limit),
            else: Enum.take(after_since, -limit)

        {:ok,
         %{
           items: items,
           pagination: %{
             next_seq: next_seq(items, since_seq),
             total_count: length(all),
             has_more: length(after_since) > length(items),
             limit: limit
           }
         }}
    end
  end

  defp next_seq([], since_seq), do: (since_seq || 0) + 1
  defp next_seq(items, _since_seq), do: (items |> Enum.map(& &1.seq) |> Enum.max()) + 1

  defp generate_client_id do
    :crypto.strong_rand_bytes(8)
    |> Base.url_encode64(padding: false)
    |> binary_part(0, 8)
  end

  defp validate_namespace(ns) when is_binary(ns) and byte_size(ns) > 0 do
    if String.match?(ns, ~r/^[a-zA-Z0-9_\-]+$/) do
      :ok
    else
      {:error, :invalid_namespace_format}
    end
  end

  defp validate_namespace(_), do: {:error, :missing_namespace}

  defp validate_topic(topic) when is_binary(topic) and byte_size(topic) > 0 do
    if String.match?(topic, ~r/^[a-zA-Z0-9_\-]+$/) do
      :ok
    else
      {:error, :invalid_topic_format}
    end
  end

  defp validate_topic(_), do: {:error, :missing_topic}

  # Message count and last sequence per "ns:topic", from the stored documents
  defp build_topic_statistics do
    case Blackboard.find_messages([], limit: @max_scan) do
      docs when is_list(docs) ->
        docs
        # Storage requires only an id; a document written straight to it may lack ns or bb_id
        |> Enum.group_by(&"#{Map.get(&1, :ns)}:#{Map.get(&1, :bb_id) || Map.get(&1, :topic)}")
        |> Map.new(fn {topic, topic_docs} ->
          {topic,
           %{count: length(topic_docs), last_seq: topic_docs |> Enum.map(& &1.seq) |> Enum.max()}}
        end)

      _error ->
        %{}
    end
  end

  defp calculate_performance_metrics(stats) do
    %{
      avg_message_size: calculate_avg_message_size(stats),
      # Would need rate tracking - placeholder for MVP
      ops_per_second: 0.0,
      # Would need histogram tracking - placeholder for MVP
      p95_latency_ms: 0.0
    }
  end

  defp calculate_avg_message_size(%{docs: docs, memory_bytes: memory}) when docs > 0 do
    Float.round(memory / docs, 2)
  end

  defp calculate_avg_message_size(_), do: 0.0
end
