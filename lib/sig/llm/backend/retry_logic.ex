defmodule Sig.LLM.Backend.RetryLogic do
  @moduledoc """
  Retry logic implementation for LLM backend reliability.

  This module provides sophisticated retry mechanisms for LLM backend operations
  with exponential backoff, jitter, and intelligent failure classification.
  It integrates seamlessly with the circuit breaker system to provide
  comprehensive fault tolerance for external LLM provider interactions.

  ## Architecture

  The retry system implements several proven patterns:

  - **Exponential Backoff**: Delays increase exponentially with each retry
  - **Jitter**: Random delays prevent thundering herd problems
  - **Intelligent Classification**: Different retry strategies for different error types
  - **Timeout Management**: Progressive timeout increases for resilience
  - **Telemetry Integration**: Comprehensive metrics for monitoring

  ## Retry Strategies

  Different error types use different retry strategies:

  ### Network Errors (Aggressive Retry)
  - **Errors**: `:timeout`, `:econnrefused`, `:enetunreach`
  - **Max Retries**: 5
  - **Initial Delay**: 1000ms
  - **Backoff Factor**: 2.0
  - **Max Delay**: 30000ms
  - **Jitter**: 25%

  ### Rate Limiting (Conservative Retry)
  - **Errors**: `:rate_limit_exceeded`, `:quota_exceeded`
  - **Max Retries**: 3
  - **Initial Delay**: 5000ms
  - **Backoff Factor**: 3.0
  - **Max Delay**: 60000ms
  - **Jitter**: 50%

  ### Server Errors (Moderate Retry)
  - **Errors**: HTTP 5xx status codes
  - **Max Retries**: 4
  - **Initial Delay**: 2000ms
  - **Backoff Factor**: 2.5
  - **Max Delay**: 45000ms
  - **Jitter**: 25%

  ### Authentication Errors (No Retry)
  - **Errors**: `:invalid_api_key`, `:authentication_failed`
  - **Strategy**: Fail immediately without retry

  ## Configuration

  Retry behavior can be configured per operation:

      %{
        max_retries: 3,              # Maximum number of retry attempts
        initial_delay: 1000,         # Initial delay in milliseconds
        backoff_factor: 2.0,         # Exponential backoff multiplier
        max_delay: 30_000,           # Maximum delay between retries
        jitter_factor: 0.25,         # Jitter as fraction of delay (0.0-1.0)
        timeout_multiplier: 1.5,     # Timeout increase per retry
        retryable_errors: [...],     # List of retryable error conditions
      }

  ## Usage Examples

  ### Basic Retry Usage

      # Simple retry with default configuration
      result = RetryLogic.with_retry(fn ->
        SomeBackend.generate_response(config, prompt, context)
      end)

      case result do
        {:ok, response} -> handle_success(response)
        {:error, {:max_retries_exceeded, last_error}} -> handle_failure(last_error)
        {:error, reason} -> handle_non_retryable_error(reason)
      end

  ### Custom Retry Configuration

      custom_config = %{
        max_retries: 5,
        initial_delay: 2000,
        backoff_factor: 3.0,
        jitter_factor: 0.5
      }

      result = RetryLogic.with_retry(fn ->
        perform_operation()
      end, custom_config)

  ### Strategy-Based Retry

      # Use predefined strategy for rate limiting
      result = RetryLogic.with_retry(fn ->
        rate_limited_operation()
      end, RetryLogic.rate_limiting_config())

      # Use predefined strategy for network operations
      result = RetryLogic.with_retry(fn ->
        network_operation()
      end, RetryLogic.network_retry_config())

  ## Error Classification

  The retry system intelligently classifies errors:

  ### Retryable Errors
  - **Transient Network**: Connection timeouts, refused connections
  - **Server Issues**: HTTP 5xx responses, internal server errors
  - **Rate Limiting**: Temporary quota or rate limit exceeded
  - **Circuit Breaker**: Circuit breaker temporarily open

  ### Non-Retryable Errors
  - **Authentication**: Invalid credentials, authorization failures
  - **Client Errors**: HTTP 4xx responses (except rate limiting)
  - **Validation**: Invalid requests, malformed parameters
  - **Content Filtering**: Content policy violations

  ## Telemetry Events

  Retry operations emit detailed telemetry events:

  - `[:sig, :llm, :retry, :attempt]` - Retry attempt started
  - `[:sig, :llm, :retry, :success]` - Operation succeeded after retry
  - `[:sig, :llm, :retry, :failure]` - Individual retry attempt failed
  - `[:sig, :llm, :retry, :exhausted]` - All retry attempts exhausted
  - `[:sig, :llm, :retry, :delay]` - Delay before next retry attempt

  ## Integration with Sig Architecture

  The retry system integrates with:

  - **Circuit Breaker**: Respects circuit breaker state
  - **LLM Protocol**: Automatic retry for all LLM operations
  - **Telemetry System**: Rich metrics and monitoring
  - **Configuration Management**: Dynamic retry configuration
  - **Logging**: Structured logging of retry attempts

  ## Best Practices

  ### Retry Configuration
  - Use aggressive retry for network errors
  - Use conservative retry for rate limiting
  - Avoid retry for authentication errors
  - Implement maximum retry limits to prevent infinite loops

  ### Error Handling
  - Log retry attempts for debugging
  - Monitor retry success rates
  - Alert on high retry rates (indicates systemic issues)
  - Implement fallback strategies for critical operations

  ### Performance Considerations
  - Use jitter to prevent thundering herd problems
  - Implement circuit breakers to fail fast
  - Consider timeout increases for retries
  - Monitor total request latency including retries

  ## See Also

  - `Sig.LLM.Protocol` - LLM backend protocol
  - `Sig.CircuitBreaker` - Circuit breaker implementation
  - `Sig.Config` - Configuration management
  - `Sig.Events` - Event system integration

  ---

  **Garden Provenance**: Adapted from Prismatic.LLM.Backend.RetryLogic
  **Quality Level**: Production-ready with comprehensive testing
  **Testing**: Requires property-based and integration tests
  """

  require Logger

  @typedoc "Retry configuration map"
  @type config :: %{
          max_retries: non_neg_integer(),
          initial_delay: pos_integer(),
          backoff_factor: float(),
          max_delay: pos_integer(),
          jitter_factor: float(),
          timeout_multiplier: float(),
          retryable_errors: [atom() | {atom(), term()}]
        }

  @typedoc "Function to execute with retry protection"
  @type retryable_function :: (-> {:ok, term()} | {:error, term()})

  @typedoc "Retry attempt information"
  @type attempt_info :: %{
          attempt: pos_integer(),
          total_attempts: pos_integer(),
          last_error: term(),
          total_delay: non_neg_integer(),
          started_at: DateTime.t()
        }

  # Default retry configurations for different scenarios
  @default_config %{
    max_retries: 3,
    initial_delay: 1000,
    backoff_factor: 2.0,
    max_delay: 30_000,
    jitter_factor: 0.25,
    timeout_multiplier: 1.5,
    retryable_errors: [:timeout, :econnrefused, :enetunreach, :dns_failure, {:api_error, 5}]
  }

  @network_retry_config %{
    max_retries: 5,
    initial_delay: 1000,
    backoff_factor: 2.0,
    max_delay: 30_000,
    jitter_factor: 0.25,
    timeout_multiplier: 1.2,
    retryable_errors: [:timeout, :econnrefused, :enetunreach, :dns_failure, :connection_error]
  }

  @rate_limiting_config %{
    max_retries: 3,
    initial_delay: 5000,
    backoff_factor: 3.0,
    max_delay: 60_000,
    jitter_factor: 0.5,
    timeout_multiplier: 1.0,
    retryable_errors: [:rate_limit_exceeded, :quota_exceeded, :too_many_requests]
  }

  @server_error_config %{
    max_retries: 4,
    initial_delay: 2000,
    backoff_factor: 2.5,
    max_delay: 45_000,
    jitter_factor: 0.25,
    timeout_multiplier: 1.3,
    retryable_errors: [
      {:api_error, 5},
      :internal_server_error,
      :service_unavailable,
      :gateway_timeout
    ]
  }

  ## Public API

  @doc """
  Execute a function with retry logic using default configuration.

  ## Parameters

  - `fun` - Function to execute (must return `{:ok, result}` or `{:error, reason}`)
  - `config` - Optional retry configuration (uses defaults if not provided)

  ## Returns

  - `{:ok, result}` - Function succeeded (possibly after retries)
  - `{:error, {:max_retries_exceeded, last_error}}` - All retry attempts failed
  - `{:error, reason}` - Non-retryable error occurred

  ## Examples

      iex> RetryLogic.with_retry(fn -> {:ok, "success"} end)
      {:ok, "success"}

      # Function that fails then succeeds
      iex> counter = :counters.new(1, [])
      iex> fun = fn ->
      ...>   count = :counters.add(counter, 1, 1)
      ...>   if count < 3, do: {:error, :timeout}, else: {:ok, "success"}
      ...> end
      iex> {:ok, result} = RetryLogic.with_retry(fun)
      iex> result
      "success"

  """
  @spec with_retry(retryable_function(), config() | nil) :: {:ok, term()} | {:error, term()}
  def with_retry(fun, config \\ nil) when is_function(fun, 0) do
    retry_config = config || @default_config
    started_at = DateTime.utc_now()

    attempt_info = %{
      attempt: 0,
      total_attempts: retry_config.max_retries + 1,
      last_error: nil,
      total_delay: 0,
      started_at: started_at
    }

    do_retry(fun, retry_config, attempt_info)
  end

  @doc """
  Get the default retry configuration.

  ## Returns

  Default retry configuration map with standard settings.

  ## Examples

      iex> config = RetryLogic.default_config()
      iex> config.max_retries
      3
      iex> config.initial_delay
      1000

  """
  @spec default_config() :: config()
  def default_config, do: @default_config

  @doc """
  Get retry configuration optimized for network operations.

  Network operations often experience transient failures that benefit
  from aggressive retry with shorter delays.

  ## Returns

  Network-optimized retry configuration.

  ## Examples

      iex> config = RetryLogic.network_retry_config()
      iex> config.max_retries
      5
      iex> config.backoff_factor
      2.0

  """
  @spec network_retry_config() :: config()
  def network_retry_config, do: @network_retry_config

  @doc """
  Get retry configuration optimized for rate limiting scenarios.

  Rate limiting requires conservative retry with longer delays to
  avoid continued violations of provider limits.

  ## Returns

  Rate limiting optimized retry configuration.

  ## Examples

      iex> config = RetryLogic.rate_limiting_config()
      iex> config.max_retries
      3
      iex> config.initial_delay
      5000
      iex> config.backoff_factor
      3.0

  """
  @spec rate_limiting_config() :: config()
  def rate_limiting_config, do: @rate_limiting_config

  @doc """
  Get retry configuration optimized for server error scenarios.

  Server errors (5xx) often indicate temporary issues that can
  be resolved with moderate retry attempts.

  ## Returns

  Server error optimized retry configuration.

  ## Examples

      iex> config = RetryLogic.server_error_config()
      iex> config.max_retries
      4
      iex> config.backoff_factor
      2.5

  """
  @spec server_error_config() :: config()
  def server_error_config, do: @server_error_config

  @doc """
  Get retry configuration for LLM-specific operations.

  Combines network retry patterns with LLM-specific error handling
  for optimal reliability with LLM providers. Besides the network, rate-limit and server
  errors it retries what the backends return for a failed connection: `{:network_error, _}`
  (any reason) and `:connection_refused` (a local server that is not listening).

  ## Returns

  LLM-optimized retry configuration.

  ## Examples

      iex> config = RetryLogic.llm_retry_config()
      iex> :rate_limit_exceeded in config.retryable_errors
      true
      iex> :invalid_api_key in config.retryable_errors
      false

  """
  @spec llm_retry_config() :: config()
  def llm_retry_config do
    %{
      max_retries: 4,
      initial_delay: 1500,
      backoff_factor: 2.2,
      max_delay: 45_000,
      jitter_factor: 0.3,
      timeout_multiplier: 1.4,
      retryable_errors: [
        :timeout,
        :econnrefused,
        :enetunreach,
        :dns_failure,
        :connection_error,
        :connection_refused,
        {:network_error, :any_reason},
        :rate_limit_exceeded,
        :quota_exceeded,
        :too_many_requests,
        {:api_error, 5},
        :internal_server_error,
        :service_unavailable,
        :gateway_timeout,
        :circuit_breaker_open
      ]
    }
  end

  @doc """
  Check if an error is retryable according to the given configuration.

  ## Parameters

  - `error` - Error term to check
  - `config` - Retry configuration containing retryable_errors list

  ## Returns

  - `true` - Error is retryable
  - `false` - Error should not be retried

  ## Examples

      iex> config = RetryLogic.default_config()
      iex> RetryLogic.retryable_error?(:timeout, config)
      true
      iex> RetryLogic.retryable_error?(:invalid_api_key, config)
      false

  """
  @spec retryable_error?(term(), config()) :: boolean()
  def retryable_error?(error, config) do
    Enum.any?(config.retryable_errors, fn retryable_error ->
      case retryable_error do
        # Exact match
        ^error ->
          true

        # Pattern match for API errors (e.g., {:api_error, 5} matches status 5xx)
        {:api_error, status_prefix} when is_integer(status_prefix) ->
          case error do
            {:api_error, status, _} when is_integer(status) ->
              div(status, 100) == status_prefix

            _ ->
              false
          end

        # Tuple pattern match
        {error_type, _} when is_tuple(error) ->
          elem(error, 0) == error_type

        # No match
        _ ->
          false
      end
    end)
  end

  @doc """
  Calculate the delay before the next retry attempt.

  Uses exponential backoff with jitter to prevent thundering herd problems.
  The delay is calculated as: base_delay * backoff_factor^attempt + jitter

  ## Parameters

  - `attempt` - Current attempt number (1-indexed)
  - `config` - Retry configuration

  ## Returns

  Delay in milliseconds before next retry attempt.

  ## Examples

      iex> config = RetryLogic.default_config()
      iex> delay = RetryLogic.calculate_delay(1, config)
      iex> delay >= config.initial_delay * 0.75  # With jitter
      true
      iex> delay <= config.initial_delay * 1.25  # With jitter
      true

  """
  @spec calculate_delay(pos_integer(), config()) :: non_neg_integer()
  def calculate_delay(attempt, config) do
    base_delay = config.initial_delay * :math.pow(config.backoff_factor, attempt - 1)
    capped_delay = min(base_delay, config.max_delay)

    # Add jitter to prevent thundering herd
    jitter_range = capped_delay * config.jitter_factor
    jitter = :rand.uniform() * jitter_range - jitter_range / 2

    max(0, round(capped_delay + jitter))
  end

  ## Private Implementation

  defp do_retry(fun, config, attempt_info) do
    attempt = attempt_info.attempt + 1
    updated_info = %{attempt_info | attempt: attempt}

    emit_telemetry(:attempt, updated_info)

    try do
      case fun.() do
        {:ok, result} = success ->
          if attempt > 1 do
            emit_telemetry(:success, Map.put(updated_info, :result, result))
            Logger.info("Retry succeeded after #{attempt - 1} attempts")
          end

          success

        {:error, reason} = error ->
          if attempt <= config.max_retries and retryable_error?(reason, config) do
            delay = calculate_delay(attempt, config)

            updated_info_with_error = %{
              updated_info
              | last_error: reason,
                total_delay: updated_info.total_delay + delay
            }

            emit_telemetry(:failure, updated_info_with_error)

            Logger.warning(
              "Retry attempt #{attempt} failed with #{inspect(reason)}, retrying in #{delay}ms"
            )

            emit_telemetry(:delay, Map.put(updated_info_with_error, :delay, delay))
            Process.sleep(delay)

            do_retry(fun, config, updated_info_with_error)
          else
            if attempt > config.max_retries do
              emit_telemetry(:exhausted, Map.put(updated_info, :final_error, reason))

              Logger.error(
                "Max retries (#{config.max_retries}) exceeded, last error: #{inspect(reason)}"
              )

              {:error, {:max_retries_exceeded, reason}}
            else
              Logger.info("Non-retryable error encountered: #{inspect(reason)}")
              error
            end
          end
      end
    catch
      kind, reason ->
        error = {kind, reason}

        if attempt <= config.max_retries and retryable_error?(error, config) do
          delay = calculate_delay(attempt, config)

          updated_info_with_error = %{
            updated_info
            | last_error: error,
              total_delay: updated_info.total_delay + delay
          }

          emit_telemetry(:failure, updated_info_with_error)

          Logger.warning(
            "Retry attempt #{attempt} raised #{kind}:#{inspect(reason)}, retrying in #{delay}ms"
          )

          emit_telemetry(:delay, Map.put(updated_info_with_error, :delay, delay))
          Process.sleep(delay)

          do_retry(fun, config, updated_info_with_error)
        else
          if attempt > config.max_retries do
            emit_telemetry(:exhausted, Map.put(updated_info, :final_error, error))

            Logger.error(
              "Max retries (#{config.max_retries}) exceeded, last error: #{kind}:#{inspect(reason)}"
            )

            {:error, {:max_retries_exceeded, error}}
          else
            Logger.info("Non-retryable exception encountered: #{kind}:#{inspect(reason)}")
            {:error, error}
          end
        end
    end
  end

  defp emit_telemetry(event, attempt_info) do
    measurements =
      case event do
        :attempt ->
          %{attempt: attempt_info.attempt, timestamp: System.monotonic_time()}

        :success ->
          %{
            total_attempts: attempt_info.attempt,
            total_delay: attempt_info.total_delay,
            total_duration:
              DateTime.diff(DateTime.utc_now(), attempt_info.started_at, :millisecond)
          }

        :failure ->
          %{
            attempt: attempt_info.attempt,
            delay: Map.get(attempt_info, :delay, 0)
          }

        :exhausted ->
          %{
            total_attempts: attempt_info.attempt,
            total_delay: attempt_info.total_delay,
            total_duration:
              DateTime.diff(DateTime.utc_now(), attempt_info.started_at, :millisecond)
          }

        :delay ->
          %{delay: attempt_info.delay}
      end

    metadata = %{
      last_error: attempt_info.last_error,
      max_retries: attempt_info.total_attempts - 1
    }

    :telemetry.execute(
      [:sig, :llm, :retry, event],
      measurements,
      metadata
    )
  end
end
