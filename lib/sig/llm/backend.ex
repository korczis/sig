defmodule Sig.LLM.Backend do
  @moduledoc """
  LLM backend factory and unified interface for the Sig cognitive modeling system.

  This module provides a centralized factory for creating and managing different
  LLM backend implementations with comprehensive error handling, configuration
  validation, and provider abstraction. It serves as the primary entry point
  for all LLM operations within the Sig framework.

  ## Architecture

  The LLM Backend system follows a protocol-driven architecture:

  - **Provider Abstraction**: Unified interface across different LLM providers
  - **Factory Pattern**: Centralized backend creation and configuration
  - **Fault Tolerance**: Integrated circuit breaker and retry logic
  - **Health Monitoring**: Comprehensive health checks and status reporting
  - **Configuration Management**: Dynamic configuration with validation
  - **Telemetry Integration**: Rich metrics and observability

  ## Supported Backends

  - `:openai` - OpenAI GPT models (GPT-4, GPT-3.5-turbo, etc.)
  - `:anthropic` - Anthropic Claude models (Claude Opus, Sonnet and Haiku 5.5)
  - `:ollama` - Local Ollama models for privacy-focused deployments
  - `:lm_studio` - Local models served by LM Studio
  - `:test` - Test backend for development and testing

  ## Configuration Structure

  All backends use a standardized configuration format:

      %{
        backend_type: :openai | :anthropic | :ollama | :lm_studio | :test,
        api_key: String.t(),           # Provider API key (if required)
        model: String.t(),             # Model identifier
        base_url: String.t(),          # Custom API base URL (optional)
        timeout: pos_integer(),        # Request timeout in milliseconds
        max_retries: non_neg_integer(), # Maximum retry attempts
        circuit_breaker: %{            # Circuit breaker configuration
          failure_threshold: pos_integer(),
          recovery_timeout: pos_integer(),
          success_threshold: pos_integer()
        },
        rate_limiting: %{              # Rate limiting configuration
          requests_per_minute: pos_integer(),
          tokens_per_minute: pos_integer()
        }
      }

  ## Usage Examples

  ### Basic Usage

      # Create backend configuration
      {:ok, config} = Sig.LLM.Backend.create_config(:openai, %{
        api_key: System.get_env("OPENAI_API_KEY"),
        model: "gpt-4"
      })

      # Generate response
      {:ok, response} = Sig.LLM.Backend.generate_response(
        config,
        "Explain cognitive modeling in AI systems.",
        %{temperature: 0.7, max_tokens: 1000}
      )

  ### With Custom Configuration

      # Create backend with custom settings
      {:ok, config} = Sig.LLM.Backend.create_config(:anthropic, %{
        api_key: System.get_env("ANTHROPIC_API_KEY"),
        model: "claude-opus-5-5",
        timeout: 45_000,
        max_retries: 5
      })

  ## Retries and circuit breaking

  `generate_response/3` runs the backend under `Sig.CircuitBreaker` (one breaker per
  backend type, `:llm_circuit_breaker_<backend_type>`, shared with `Sig.LLM.Client`) and
  retries it with
  `Sig.LLM.Backend.RetryLogic.llm_retry_config/0`: `max_retries` comes from the config
  (`:max_retries`), the first delay from `:retry_delay` when the config sets it. A request
  that fails after its retries returns `{:error, {:max_retries_exceeded, last_error}}`.

  ### Health Monitoring

      # Check backend health
      case Sig.LLM.Backend.health_check(config) do
        :ok ->
          Logger.info("Backend is healthy")
        {:degraded, issues} ->
          Logger.warning("Backend is degraded")
        {:error, reason} ->
          Logger.error("Backend health check failed")
      end

      # Get model information
      {:ok, model_info} = Sig.LLM.Backend.get_model_info(config)
      Logger.info("Model info retrieved")

  ### Error Handling

      case Sig.LLM.Backend.generate_response(config, prompt, context) do
        {:ok, response} ->
          handle_success(response)
        {:error, :circuit_breaker_open} ->
          handle_circuit_breaker_open()
        {:error, :rate_limit_exceeded} ->
          handle_rate_limiting()
        {:error, {:max_retries_exceeded, last_error}} ->
          handle_max_retries(last_error)
        {:error, reason} ->
          handle_error(reason)
      end

  ## Error Handling

  The backend system provides comprehensive error classification:

  ### Network Errors
  - `:timeout` - Request exceeded configured timeout
  - `:econnrefused` - Connection refused by provider
  - `:enetunreach` - Network unreachable
  - `:dns_failure` - DNS resolution failed

  ### API Errors
  - `{:api_error, status_code, body}` - HTTP error from provider
  - `:invalid_api_key` - Authentication failed
  - `:authentication_failed` - Authorization rejected
  - `:insufficient_quota` - API quota exceeded

  ### Request Errors
  - `:invalid_request` - Malformed request parameters
  - `:invalid_model` - Unsupported or unknown model
  - `:token_limit_exceeded` - Request exceeds token limits

  ### System Errors
  - `:circuit_breaker_open` - Circuit breaker protecting system
  - `:rate_limit_exceeded` - Rate limit exceeded
  - `{:max_retries_exceeded, last_error}` - All retry attempts failed

  ## Telemetry Events

  Events are `[:sig, :llm, :backend, event]`:

  - `:request_start`, `:request_stop`, `:request_error` - a generation request
  - `:config_created`, `:config_validated` - configuration
  - `:health_check` - a health check, with its status

  ## Integration with Sig Architecture

  The LLM Backend integrates seamlessly with:

  - **Agent System**: Agents use backends for LLM-powered processing
  - **Event System**: All operations emit telemetry events
  - **Circuit Breaker**: Automatic fault tolerance for external APIs
  - **Retry Logic**: Intelligent retry mechanisms for reliability
  - **Configuration Management**: Dynamic configuration updates
  - **Health Monitoring**: Built-in health checks and status reporting

  ## See Also

  - `Sig.LLM.Protocol` - LLM backend behavior protocol
  - `Sig.CircuitBreaker` - Circuit breaker implementation
  - `Sig.LLM.Backend.RetryLogic` - Retry mechanism implementation
  - `Sig.Agents.Protocol` - Agent behavior protocol
  - `Sig.Config` - Configuration management

  ---

  **Garden Provenance**: Adapted from Prismatic.LLM.Backend factory patterns
  **Quality Level**: Production-ready with comprehensive testing
  **Testing**: Requires behavior validation and integration tests
  """

  alias Sig.CircuitBreaker
  alias Sig.LLM.Backend.RetryLogic

  @typedoc "Backend configuration map"
  @type config :: %{
          backend_type: backend_type(),
          api_key: String.t() | nil,
          model: String.t(),
          base_url: String.t() | nil,
          timeout: pos_integer(),
          max_retries: non_neg_integer(),
          circuit_breaker: map(),
          rate_limiting: map()
        }

  @typedoc "Supported backend types"
  @type backend_type :: :openai | :anthropic | :ollama | :lm_studio | :test

  @typedoc "Input prompt"
  @type prompt :: String.t() | map()

  @typedoc "Request context"
  @type context :: map()

  @typedoc "Generated response"
  @type response :: %{
          content: String.t(),
          metadata: map()
        }

  @typedoc "Model information"
  @type model_info :: %{
          name: String.t(),
          provider: backend_type(),
          max_tokens: pos_integer(),
          context_window: pos_integer(),
          supports_streaming: boolean(),
          supports_functions: boolean(),
          cost_per_input_token: float(),
          cost_per_output_token: float(),
          capabilities: [atom()],
          version: String.t(),
          last_updated: DateTime.t()
        }

  @typedoc "Health status"
  @type health_status :: :ok | {:degraded, [atom()]} | {:error, term()}

  @backend_modules %{
    openai: Sig.LLM.Impl.OpenAIBackend,
    anthropic: Sig.LLM.Impl.AnthropicBackend,
    ollama: Sig.LLM.Impl.OllamaBackend,
    lm_studio: Sig.LLM.Impl.LMStudioBackend,
    test: Sig.LLM.Impl.TestBackend
  }

  # The breakers `Sig.LLM.Client` uses, so both see one state per backend type
  @circuit_breakers %{
    openai: :llm_circuit_breaker_openai,
    anthropic: :llm_circuit_breaker_anthropic,
    ollama: :llm_circuit_breaker_ollama,
    lm_studio: :llm_circuit_breaker_lm_studio,
    test: :llm_circuit_breaker_test
  }

  # Default configuration values
  @default_config %{
    timeout: 30_000,
    max_retries: 3,
    circuit_breaker: %{
      failure_threshold: 5,
      recovery_timeout: 60_000,
      success_threshold: 3
    },
    rate_limiting: %{
      requests_per_minute: 60,
      tokens_per_minute: 100_000
    }
  }

  ## Public API

  @doc """
  Create a new backend configuration with validation.

  Creates and validates a backend configuration for the specified provider
  with the given options. Applies default values where not specified.

  ## Parameters

  - `backend_type` - Type of backend (`:openai`, `:anthropic`, etc.)
  - `options` - Backend-specific configuration options

  ## Returns

  - `{:ok, config}` - Valid configuration ready for use
  - `{:error, reason}` - Invalid configuration with detailed reason

  ## Examples

      iex> {:ok, config} = Sig.LLM.Backend.create_config(:test, %{model: "test-model"})
      iex> config.backend_type
      :test
      iex> config.model
      "test-model"
      iex> is_integer(config.timeout)
      true

      iex> Sig.LLM.Backend.create_config(:invalid, %{})
      {:error, {:unsupported_backend, :invalid}}

  """
  @spec create_config(backend_type(), map()) :: {:ok, config()} | {:error, term()}
  def create_config(backend_type, options \\ %{}) do
    with :ok <- validate_backend_type(backend_type),
         base_config <- build_base_config(backend_type, options),
         :ok <- validate_config_fields(base_config) do
      emit_telemetry(:config_created, %{backend_type: backend_type})
      {:ok, base_config}
    else
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Generate a response using the configured backend.

  This is the primary method for LLM interactions. It handles routing to the
  appropriate backend implementation with full error handling, retry logic,
  and circuit breaker protection.

  ## Parameters

  - `config` - Backend configuration
  - `prompt` - Input prompt string or structured prompt
  - `context` - Request context and parameters

  ## Returns

  - `{:ok, response}` - Successfully generated response
  - `{:error, reason}` - Generation failed with detailed reason

  ## Examples

      iex> {:ok, config} = LLM.Backend.create_config(:test, %{model: "test"})
      iex> {:ok, response} = LLM.Backend.generate_response(config, "Hello", %{})
      iex> is_binary(response.content)
      true

  """
  @spec generate_response(config(), prompt(), context()) ::
          {:ok, response()} | {:error, term()}
  def generate_response(config, prompt, context \\ %{}) do
    with :ok <- validate_config(config),
         {:ok, backend_module} <- get_backend_module(config.backend_type) do
      # Emit start telemetry
      start_time = System.monotonic_time()
      emit_telemetry(:request_start, %{backend_type: config.backend_type})

      retry_config = retry_config(config)

      # Execute with circuit breaker protection, and retries inside it
      result =
        config.backend_type
        |> circuit_breaker()
        |> CircuitBreaker.call(
          fn ->
            RetryLogic.with_retry(
              fn -> backend_module.generate_response(config, prompt, context) end,
              retry_config
            )
          end,
          timeout: call_timeout(config, retry_config)
        )
        |> unwrap_circuit_breaker_result()

      # Emit completion telemetry
      duration = System.monotonic_time() - start_time

      case result do
        {:ok, response} ->
          emit_telemetry(:request_stop, %{
            backend_type: config.backend_type,
            duration: duration,
            success: true
          })

          {:ok, response}

        {:error, reason} = error ->
          emit_telemetry(:request_error, %{
            backend_type: config.backend_type,
            duration: duration,
            error: reason
          })

          error
      end
    end
  end

  @doc """
  Validate a backend configuration.

  ## Parameters

  - `config` - Configuration to validate

  ## Returns

  - `:ok` - Configuration is valid
  - `{:error, reason}` - Configuration is invalid

  ## Examples

      iex> {:ok, config} = Sig.LLM.Backend.create_config(:test, %{model: "test"})
      iex> Sig.LLM.Backend.validate_config(config)
      :ok

  """
  @spec validate_config(config()) :: :ok | {:error, term()}
  def validate_config(%{backend_type: backend_type} = config) do
    with {:ok, backend_module} <- get_backend_module(backend_type),
         :ok <- validate_limits(config),
         {:ok, _config} <- backend_module.validate_config(config) do
      emit_telemetry(:config_validated, %{backend_type: backend_type})
      :ok
    end
  end

  def validate_config(_config), do: {:error, {:missing_required_field, :backend_type}}

  @doc """
  Perform a health check on the backend.

  ## Parameters

  - `config` - Backend configuration

  ## Returns

  - `:ok` - Backend is healthy
  - `{:degraded, issues}` - Backend has performance issues
  - `{:error, reason}` - Backend is unavailable

  ## Examples

      iex> {:ok, config} = Sig.LLM.Backend.create_config(:test, %{model: "test"})
      iex> Sig.LLM.Backend.health_check(config)
      :ok

  """
  @spec health_check(config()) :: health_status()
  def health_check(config) do
    result =
      with :ok <- validate_config(config),
           {:ok, backend_module} <- get_backend_module(config.backend_type) do
        backend_module.health_check(config)
      end

    emit_telemetry(:health_check, %{
      backend_type: Map.get(config, :backend_type),
      result: health_result(result)
    })

    result
  end

  @doc """
  Get detailed information about the configured model.

  ## Parameters

  - `config` - Backend configuration

  ## Returns

  - `{:ok, model_info}` - Model information and capabilities
  - `{:error, reason}` - Failed to retrieve model info

  ## Examples

      iex> {:ok, config} = Sig.LLM.Backend.create_config(:test, %{model: "test"})
      iex> {:ok, info} = Sig.LLM.Backend.get_model_info(config)
      iex> info.name
      "test-model"

  """
  @spec get_model_info(config()) :: {:ok, model_info()} | {:error, term()}
  def get_model_info(config) do
    with :ok <- validate_config(config),
         {:ok, backend_module} <- get_backend_module(config.backend_type) do
      backend_module.get_model_info(config)
    end
  end

  @doc """
  List all available backend types.

  ## Returns

  List of supported backend atoms.

  ## Examples

      iex> backends = Sig.LLM.Backend.available_backends()
      iex> :test in backends
      true
      iex> :openai in backends
      true

  """
  @spec available_backends() :: [backend_type()]
  def available_backends, do: Map.keys(@backend_modules)

  ## Private Implementation

  defp validate_backend_type(backend_type) do
    with {:ok, _module} <- get_backend_module(backend_type), do: :ok
  end

  defp build_base_config(backend_type, options) do
    @default_config
    |> Map.put(:backend_type, backend_type)
    |> Map.merge(options)
    |> ensure_required_fields(backend_type)
  end

  defp ensure_required_fields(config, :test), do: Map.put_new(config, :model, "test-model")
  defp ensure_required_fields(config, _backend_type), do: config

  defp validate_config_fields(config) do
    with :ok <- validate_required_field(config, :model) do
      validate_limits(config)
    end
  end

  # A configuration built by hand may leave the timeout and the retries to the backend
  defp validate_limits(config) do
    with :ok <- validate_timeout(config) do
      validate_retries(config)
    end
  end

  defp validate_required_field(config, field) do
    case Map.get(config, field) do
      nil -> {:error, {:missing_required_field, field}}
      "" -> {:error, {:empty_required_field, field}}
      _value -> :ok
    end
  end

  defp validate_timeout(config) do
    case Map.fetch(config, :timeout) do
      :error -> :ok
      {:ok, timeout} when is_integer(timeout) and timeout > 0 -> :ok
      {:ok, timeout} -> {:error, {:invalid_timeout, timeout}}
    end
  end

  defp validate_retries(config) do
    case Map.fetch(config, :max_retries) do
      :error -> :ok
      {:ok, retries} when is_integer(retries) and retries >= 0 -> :ok
      {:ok, retries} -> {:error, {:invalid_max_retries, retries}}
    end
  end

  defp get_backend_module(backend_type) do
    case Map.fetch(@backend_modules, backend_type) do
      {:ok, module} -> {:ok, module}
      :error -> {:error, {:unsupported_backend, backend_type}}
    end
  end

  defp circuit_breaker(backend_type), do: Map.fetch!(@circuit_breakers, backend_type)

  defp retry_config(config) do
    llm_config = RetryLogic.llm_retry_config()

    %{
      llm_config
      | max_retries: Map.get(config, :max_retries, llm_config.max_retries),
        initial_delay: Map.get(config, :retry_delay, llm_config.initial_delay)
    }
  end

  # Room for every attempt and the longest delay before each retry
  defp call_timeout(config, retry_config) do
    attempts = retry_config.max_retries + 1

    Map.get(config, :timeout, @default_config.timeout) * attempts +
      retry_config.max_delay * retry_config.max_retries
  end

  # `Sig.CircuitBreaker.call/3` wraps whatever the function returned in `{:ok, _}`
  defp unwrap_circuit_breaker_result({:ok, result}), do: result
  defp unwrap_circuit_breaker_result({:error, _reason} = error), do: error

  defp health_result({status, _detail}), do: status
  defp health_result(status), do: status

  defp emit_telemetry(event, metadata) do
    :telemetry.execute(
      [:sig, :llm, :backend, event],
      %{timestamp: System.monotonic_time()},
      metadata
    )
  end
end
