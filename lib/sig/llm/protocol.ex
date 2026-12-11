defmodule Sig.LLM.Protocol do
  @moduledoc """
  LLM backend protocol for the Sig cognitive modeling system.

  This protocol defines the behavior that all LLM backend implementations must
  support within the Sig framework. It provides a unified interface for
  interacting with different LLM providers (OpenAI, Anthropic, local models, etc.)
  with comprehensive error handling, health monitoring, and configuration management.

  ## Architecture

  The LLM Protocol follows Sig's resilient architecture patterns:

  - **Provider Abstraction**: Seamless switching between different LLM providers
  - **Fault Tolerance**: Built-in circuit breakers and retry mechanisms
  - **Health Monitoring**: Comprehensive health checks and status reporting
  - **Configuration Management**: Dynamic configuration with validation
  - **Telemetry Integration**: Rich metrics and observability support
  - **Type Safety**: Comprehensive type specifications for all operations

  ## Supported Backend Types

  - `:openai` - OpenAI GPT models (GPT-4, GPT-3.5-turbo, etc.)
  - `:anthropic` - Anthropic Claude models (Claude Opus, Sonnet and Haiku 5.5)
  - `:ollama` - Local Ollama models for privacy-focused deployments
  - `:lm_studio` - Local models served by LM Studio's OpenAI-compatible API
  - `:test` - Test backend for development and testing environments

  ## Configuration Structure

  All LLM backends use a standardized configuration structure:

      %{
        backend_type: :openai | :anthropic | :ollama | :lm_studio | :test,
        api_key: String.t(),           # Provider API key (if required)
        model: String.t(),             # Model identifier (e.g., "gpt-4", "claude-opus-5-5")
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

  ### Basic LLM Interaction

      # Create and configure an LLM backend
      config = %{
        backend_type: :openai,
        api_key: System.get_env("OPENAI_API_KEY"),
        model: "gpt-4",
        timeout: 30_000,
        max_retries: 3
      }

      # Generate a response
      {:ok, response} = MyLLMBackend.generate_response(
        config,
        "Explain the concept of cognitive modeling in AI systems.",
        %{
          temperature: 0.7,
          max_tokens: 1000,
          system_message: "You are an AI expert specializing in cognitive modeling."
        }
      )

  ### Health Monitoring

      # Check if the LLM backend is healthy
      case MyLLMBackend.health_check(config) do
        :ok ->
          Logger.info("LLM backend is operational")
        {:error, _reason} ->
          Logger.error("LLM backend health check failed")
      end

      # Get model capabilities and information
      {:ok, _model_info} = MyLLMBackend.get_model_info(config)
      Logger.info("Model information retrieved")

  ### Streaming Responses

      # For real-time applications with streaming support
      stream_callback = fn _chunk ->
        :ok
      end

      {:ok, _final_response} = MyLLMBackend.generate_response(
        config,
        "prompt",
        %{stream: true, stream_callback: stream_callback}
      )

  ## Error Handling

  All LLM operations return structured errors with detailed information:

  ### Network and Connectivity Errors
  - `:timeout` - Request exceeded configured timeout
  - `:econnrefused` - Connection refused by provider
  - `:enetunreach` - Network unreachable
  - `:dns_failure` - DNS resolution failed

  ### API and Authentication Errors
  - `{:api_error, status_code, body}` - HTTP error from provider
  - `:invalid_api_key` - Authentication failed
  - `:authentication_failed` - Authorization rejected
  - `:insufficient_quota` - API quota exceeded

  ### Request and Validation Errors
  - `:invalid_request` - Malformed request parameters
  - `:invalid_model` - Unsupported or unknown model
  - `:invalid_prompt` - Prompt validation failed
  - `:token_limit_exceeded` - Request exceeds token limits

  ### Circuit Breaker and Rate Limiting
  - `:circuit_breaker_open` - Circuit breaker is open, rejecting requests
  - `:rate_limit_exceeded` - Rate limit exceeded, request throttled

  ## Type Definitions

  The protocol uses comprehensive type definitions for all operations:

  - `config()` - Backend configuration map
  - `prompt()` - Input prompt string or structured prompt
  - `context()` - Request context with parameters and metadata
  - `response()` - Generated response from the LLM
  - `model_info()` - Information about the model capabilities
  - `health_status()` - Health check result with detailed status

  ## Telemetry Events

  Each layer emits its own events; the event names are the last element:

  - `[:sig, :llm, :client, event]` - `:request_start`, `:request_stop`, `:error`,
    `:blackboard_logged` (`Sig.LLM.Client`)
  - `[:sig, :llm, :backend, event]` - `:request_start`, `:request_stop`, `:request_error`,
    `:config_created`, `:config_validated`, `:health_check` (`Sig.LLM.Backend`)
  - `[:sig, :llm, :retry, event]` - `:attempt`, `:success`, `:failure`, `:delay`,
    `:exhausted` (`Sig.LLM.Backend.RetryLogic`)
  - `[:sig, :llm, <provider>, event]` with provider `:openai`, `:anthropic`, `:ollama` or
    `:lm_studio` - `:request_start`, `:request_stop`, `:api_error`, `:error` (Ollama also
    `:model_pull_start`, `:model_pull_complete`)
  - `[:sig, :llm, :impl, :test_backend, event]` - `:request_start`, `:request_success`,
    `:request_error`

  Circuit breaker state changes are `Sig.CircuitBreaker`'s, not this protocol's.

  ## Integration with Sig Architecture

  This protocol integrates seamlessly with:

  - **Agent System**: Agents can use LLM backends for processing
  - **Event System**: All operations emit telemetry events
  - **Configuration Management**: Dynamic configuration updates
  - **Health Monitoring**: Built-in health checks and status reporting
  - **Circuit Breaker**: Fault tolerance for external API calls

  ## Implementation Requirements

  When implementing this protocol, backends MUST:

  - Handle all specified error conditions gracefully
  - Implement proper rate limiting and circuit breaker patterns
  - Emit telemetry events for all operations
  - Validate configuration parameters thoroughly
  - Support both synchronous and streaming operations
  - Maintain thread safety for concurrent requests

  ## See Also

  - `Sig.Agents.Protocol` - Agent behavior protocol
  - `Sig.CircuitBreaker` - Circuit breaker implementation
  - `Sig.LLM.Backend.RetryLogic` - Retry mechanism implementation
  - `Sig.LLM.HTTP` - The HTTP path of the provider backends
  - `Sig.Config` - Configuration management
  - `Sig.Events` - Event system integration

  ---

  **Garden Provenance**: Adapted from Prismatic.LLM.Backend
  **Quality Level**: Production-ready with comprehensive error handling
  **Testing**: Requires comprehensive behavior validation and integration tests
  """

  @typedoc """
  Backend configuration map containing all necessary settings.

  Configuration includes provider-specific settings, authentication credentials,
  performance parameters, and fault tolerance settings. All implementations
  should validate configuration parameters thoroughly.
  """
  @type config :: %{
          backend_type: backend_type(),
          api_key: String.t() | nil,
          model: String.t(),
          base_url: String.t() | nil,
          timeout: pos_integer(),
          max_retries: non_neg_integer()
        }

  @typedoc """
  Supported LLM backend types.

  Each backend type corresponds to a different LLM provider or deployment model:
  - `:openai` - OpenAI's GPT models via their API
  - `:anthropic` - Anthropic's Claude models via their API
  - `:ollama` - Local models served via Ollama
  - `:lm_studio` - Local models served by LM Studio
  - `:test` - Test backend for development and testing
  """
  @type backend_type :: :openai | :anthropic | :ollama | :lm_studio | :test

  @typedoc """
  Input prompt for the LLM.

  Can be a simple string or a structured prompt with additional metadata.
  Structured prompts allow for more sophisticated prompt engineering and
  context management.
  """
  @type prompt ::
          String.t()
          | %{
              content: String.t(),
              role: :user | :assistant | :system,
              metadata: map()
            }

  @typedoc """
  Request context containing parameters and metadata.

  Context provides additional information that affects how the LLM processes
  the prompt, including generation parameters, conversation history, and
  system-level metadata.
  """
  @type context :: %{
          optional(:temperature) => float(),
          optional(:max_tokens) => pos_integer(),
          optional(:top_p) => float(),
          optional(:top_k) => pos_integer(),
          optional(:system_message) => String.t(),
          optional(:conversation_history) => [prompt()],
          optional(:stream) => boolean(),
          optional(:stream_callback) => function(),
          optional(:user_id) => String.t(),
          optional(:session_id) => String.t(),
          optional(:trace_id) => String.t(),
          optional(atom()) => term()
        }

  @typedoc """
  Generated response from the LLM.

  The response includes the generated content along with metadata about
  the generation process, including token usage, timing information,
  and provider-specific details.
  """
  @type response :: %{
          content: String.t(),
          metadata: %{
            model: String.t(),
            tokens_used: pos_integer(),
            processing_time_ms: pos_integer(),
            finish_reason: :stop | :length | :content_filter | :tool_calls | :unknown,
            provider_metadata: map()
          }
        }

  @typedoc """
  Model information and capabilities.

  Provides detailed information about the model's capabilities, limitations,
  and characteristics to help with model selection and request optimization.
  """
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

  @typedoc """
  Health check result with status and details.

  Health status provides information about the backend's operational status,
  including connectivity, authentication, and any issues that might affect
  performance or availability.
  """
  @type health_status :: :ok | {:degraded, [atom()]} | {:error, term()}

  @doc """
  Generate a response from the LLM given a prompt and context.

  This is the primary method for interacting with LLM backends. It takes
  a prompt and context, processes them through the configured LLM provider,
  and returns the generated response with metadata.

  ## Parameters

  - `config` - Backend configuration with provider and model settings
  - `prompt` - Input prompt string or structured prompt object
  - `context` - Additional parameters and metadata for the request

  ## Returns

  - `{:ok, response}` - Successfully generated response with metadata
  - `{:error, reason}` - Generation failed with detailed error reason

  ## Implementation Requirements

  Implementations MUST:
  - Validate configuration and prompt parameters
  - Handle network timeouts and connection errors
  - Implement circuit breaker protection
  - Apply rate limiting as configured
  - Emit telemetry events for monitoring
  - Support both streaming and non-streaming modes

  ## Examples

      iex> config = %{backend_type: :test, model: "test-model"}
      iex> {:ok, response} = TestBackend.generate_response(config, "Hello", %{})
      iex> is_binary(response.content)
      true
      iex> is_map(response.metadata)
      true

  """
  @callback generate_response(config(), prompt(), context()) ::
              {:ok, response()} | {:error, term()}

  @doc """
  Validate the backend configuration.

  Checks that the configuration contains all required fields with valid values.
  This method should be called before using any other backend operations to
  ensure proper setup and catch configuration errors early.

  ## Parameters

  - `config` - Configuration map to validate

  ## Returns

  - `{:ok, config}` - Configuration is valid; `config` carries the backend's defaults
  - `{:error, reason}` - Configuration is invalid with detailed reason

  ## Validation Checks

  Implementations MUST validate:
  - Required fields are present (backend_type, model)
  - Backend type is supported
  - API credentials are valid (if required)
  - Timeout and retry values are reasonable
  - Model is supported by the provider
  - Base URL is valid (if specified)

  ## Examples

      iex> config = %{backend_type: :test, model: "test-model", timeout: 30_000}
      iex> TestBackend.validate_config(config)
      {:ok, %{backend_type: :test, model: "test-model", timeout: 30_000}}

      iex> invalid_config = %{backend_type: :invalid}
      iex> TestBackend.validate_config(invalid_config)
      {:error, {:invalid_backend_type, :invalid}}

  """
  @callback validate_config(config()) :: {:ok, config()} | {:error, term()}

  @doc """
  Perform a health check on the backend.

  Verifies that the backend is operational and can successfully communicate
  with the LLM provider. This is typically a lightweight operation that
  checks connectivity and authentication without consuming significant
  API quota.

  ## Parameters

  - `config` - Backend configuration to health check

  ## Returns

  - `:ok` - Backend is healthy and operational
  - `{:degraded, issues}` - Backend is operational but has performance issues
  - `{:error, reason}` - Backend is unavailable or misconfigured

  ## Health Check Types

  Implementations should check:
  - Network connectivity to the provider
  - API key authentication (if applicable)
  - Model availability and access
  - Rate limiting status
  - Circuit breaker state

  ## Examples

      iex> config = %{backend_type: :test, model: "test-model"}
      iex> TestBackend.health_check(config)
      :ok

      iex> bad_config = %{backend_type: :test, health_status: {:error, :authentication_failed}}
      iex> TestBackend.health_check(bad_config)
      {:error, :authentication_failed}

  """
  @callback health_check(config()) :: health_status()

  @doc """
  Get detailed information about the configured model.

  Returns comprehensive information about the model's capabilities, limitations,
  and characteristics. This information can be used for request optimization,
  cost estimation, and feature availability checking.

  ## Parameters

  - `config` - Backend configuration with model specification

  ## Returns

  - `{:ok, model_info}` - Detailed model information and capabilities
  - `{:error, reason}` - Failed to retrieve model information

  ## Model Information

  The returned information includes:
  - Model name and version
  - Token limits and context window size
  - Supported features (streaming, functions, etc.)
  - Cost information per token
  - Provider-specific capabilities

  ## Examples

      iex> config = %{backend_type: :test, model: "test-model"}
      iex> {:ok, info} = TestBackend.get_model_info(config)
      iex> info.name
      "test-model"
      iex> info.provider
      :test
      iex> is_integer(info.max_tokens)
      true

  """
  @callback get_model_info(config()) :: {:ok, model_info()} | {:error, term()}

  @doc """
  List all available models for the backend type.

  Returns a list of all models that are available for the specified backend.
  This can be used for model selection, capability discovery, and dynamic
  configuration of LLM backends.

  ## Parameters

  - `config` - Backend configuration (backend_type and credentials)

  ## Returns

  - `{:ok, [model_info]}` - List of available models with their information
  - `{:error, reason}` - Failed to retrieve model list

  ## Examples

      iex> config = %{backend_type: :test, api_key: "test"}
      iex> {:ok, models} = TestBackend.list_models(config)
      iex> is_list(models)
      true
      iex> Enum.all?(models, &is_map/1)
      true

  """
  @callback list_models(config()) :: {:ok, [model_info()]} | {:error, term()}

  @doc """
  Calculate the estimated cost for a request.

  Estimates the cost of processing a prompt with the given context based on
  the model's pricing structure. This helps with cost management and budget
  planning for LLM usage.

  ## Parameters

  - `config` - Backend configuration with model and pricing information
  - `prompt` - Input prompt to estimate cost for
  - `context` - Request context affecting token usage

  ## Returns

  - `{:ok, cost_estimate}` - Estimated cost information
  - `{:error, reason}` - Cost estimation failed

  ## Cost Estimate Structure

      %{
        estimated_input_tokens: pos_integer(),
        estimated_output_tokens: pos_integer(),
        estimated_cost_usd: float(),
        confidence: :low | :medium | :high
      }

  ## Examples

      iex> config = %{backend_type: :test, model: "test-model"}
      iex> {:ok, estimate} = TestBackend.estimate_cost(config, "Hello", %{max_tokens: 100})
      iex> is_float(estimate.estimated_cost_usd)
      true

  """
  @callback estimate_cost(config(), prompt(), context()) ::
              {:ok, map()} | {:error, term()}
end
