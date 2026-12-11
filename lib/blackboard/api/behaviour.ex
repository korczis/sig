defmodule Blackboard.Api.Behaviour do
  @moduledoc """
  Behaviour contract for Blackboard API service implementations.

  This behaviour defines the interface contract that all blackboard API
  service implementations must follow, enabling dependency inversion
  and testability through mocking and alternate implementations.

  ## Purpose

    * Define clear contracts for API service operations
    * Enable dependency inversion for better testability
    * Provide interface abstraction for different implementations
    * Ensure consistent error handling across implementations

  ## Implementation Requirements

  All implementations MUST:
    1. Return standardized result tuples `{:ok, result} | {:error, code, details}`
    2. Perform proper input validation and sanitization
    3. Integrate with telemetry system for operation tracking
    4. Handle exceptions gracefully with structured error responses
    5. Maintain audit logs for security and debugging

  ## Error Codes

  Standard error codes that implementations should use:
    * `:invalid_params`       — Invalid or missing parameters
    * `:emit_failed`          — Message emission failure
    * `:query_failed`         — Message query failure
    * `:subscription_failed`  — Subscription setup failure
    * `:health_check_failed`  — System health check failure
    * `:internal_error`       — Unexpected system error

  ## Layer Architecture

  This behaviour defines the service layer interface that sits between:
    * **Presentation Layer** (Controllers) — HTTP request/response handling
    * **Business Logic Layer** (This behaviour) — Domain operations
    * **Data Access Layer** (Core Blackboard) — Storage and persistence

  ## Usage

      defmodule MyBlackboardApiService do
        @behaviour Blackboard.Api.Behaviour

        @impl true
        def emit_message(params) do
          # ...
        end

        # ... other implementations
      end
  """

  ## ──────────────────────────────────────────────────────────────────────────
  ## Common Types
  ## ──────────────────────────────────────────────────────────────────────────

  @typedoc "ISO8601 timestamp"
  @type timestamp :: String.t()

  @typedoc "Standardized error code for API operations"
  @type error_code ::
          :invalid_params
          | :emit_failed
          | :query_failed
          | :subscription_failed
          | :health_check_failed
          | :internal_error

  @typedoc """
  Structured error details map.

  Keys are intentionally flexible but should prefer:
  - `:reason` (atom | String.t)
  - `:message` (String.t)
  - `:context` (map)
  - `:validation` (list | map) — for invalid params
  """
  @type error_details :: %{
          optional(:reason) => atom() | String.t(),
          optional(:message) => String.t(),
          optional(:context) => map(),
          optional(:validation) => list() | map()
        }

  @typedoc "API service operation result"
  @type result(data) :: {:ok, data} | {:error, error_code(), error_details()}

  ## ──────────────────────────────────────────────────────────────────────────
  ## Input Types
  ## ──────────────────────────────────────────────────────────────────────────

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

  ## ──────────────────────────────────────────────────────────────────────────
  ## Output Payload Types (success branches)
  ## ──────────────────────────────────────────────────────────────────────────

  @typedoc "Metadata returned after a successful emit"
  @type message_info :: %{
          required(:ns) => String.t(),
          required(:topic) => String.t(),
          required(:seq) => non_neg_integer(),
          required(:timestamp) => timestamp(),
          optional(:ttl_ms) => non_neg_integer(),
          optional(:metadata) => map()
        }

  @typedoc "Result of a query: messages plus simple pagination cursors"
  @type query_result :: %{
          required(:ns) => String.t(),
          required(:topic) => String.t(),
          required(:messages) => list(map()),
          optional(:next_since_seq) => non_neg_integer(),
          optional(:limit) => pos_integer(),
          required(:count) => non_neg_integer(),
          required(:timestamp) => timestamp()
        }

  @typedoc "Information needed to drive a real-time subscription (e.g., SSE/WebSocket)"
  @type subscription_context :: %{
          required(:ns) => String.t(),
          required(:topic) => String.t(),
          required(:subscription_ref) => term(),
          optional(:since_seq) => non_neg_integer(),
          optional(:client_id) => String.t(),
          required(:timestamp) => timestamp()
        }

  @typedoc "Health information structure"
  @type health_info :: %{
          # e.g. \"ok\" | \"degraded\" | \"down\"
          required(:status) => String.t(),
          required(:uptime_seconds) => non_neg_integer(),
          # backend-specific stats
          required(:storage) => map(),
          # components and their status
          required(:description) => map(),
          required(:timestamp) => timestamp()
        }

  @typedoc "Statistics information structure"
  @type stats_info :: %{
          required(:docs) => non_neg_integer(),
          required(:memory_bytes) => non_neg_integer(),
          # e.g. \"mnesia\", \"ets\", \"kuzudb\"
          required(:engine) => String.t(),
          # per-topic counters
          required(:topics) => map(),
          # e.g. latencies, throughput, histograms
          required(:performance) => map(),
          required(:timestamp) => timestamp()
        }

  ## ──────────────────────────────────────────────────────────────────────────
  ## Callbacks
  ## ──────────────────────────────────────────────────────────────────────────

  @doc """
  Emit a message to the blackboard.

  Validates input parameters, transforms data for the core system,
  executes the emit operation, and returns standardized results.

  ## Parameters
    * `params` — Emit parameters with namespace, topic, and payload

  ## Returns
    * `{:ok, message_info}` — Success with message metadata
    * `{:error, code, details}` — Failure with structured error information
  """
  @callback emit_message(emit_params()) :: result(message_info())

  @doc """
  Query messages from the blackboard.

  Validates query parameters, executes filtering and pagination,
  and returns formatted results with pagination metadata.

  ## Parameters
    * `params` — Query parameters including filters and pagination

  ## Returns
    * `{:ok, query_result}` — Success with messages and pagination info
    * `{:error, code, details}` — Failure with structured error information
  """
  @callback query_messages(query_params()) :: result(query_result())

  @doc """
  Prepare subscription context for real-time events.

  Validates subscription parameters, sets up PubSub subscriptions,
  and returns context needed for SSE/WebSocket connection management.

  ## Parameters
    * `params` — Subscription parameters with namespace and topic

  ## Returns
    * `{:ok, subscription_context}` — Success with subscription setup info
    * `{:error, code, details}` — Failure with structured error information
  """
  @callback prepare_subscription(subscription_params()) :: result(subscription_context())

  @doc """
  Get system health information.

  Retrieves and formats current system health status including
  uptime, storage statistics, and component health indicators.

  ## Returns
    * `{:ok, health_info}` — Success with health status data
    * `{:error, code, details}` — Failure with structured error information
  """
  @callback get_health_info() :: result(health_info())

  @doc """
  Get detailed system statistics.

  Retrieves comprehensive system metrics including performance
  data, resource usage, and operational statistics.

  ## Returns
    * `{:ok, stats_info}` — Success with statistics data
    * `{:error, code, details}` — Failure with structured error information
  """
  @callback get_statistics() :: result(stats_info())
end
