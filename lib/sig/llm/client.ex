defmodule Sig.LLM.Client do
  @moduledoc """
  Comprehensive LLM client implementation for the Sig multi-agent framework.

  This client provides a unified interface for LLM interactions that integrates
  seamlessly with the blackboard communication system and agent architecture
  established in ADR-0010 and ADR-0005.

  ## Architecture

  The LLM client follows a layered architecture:

  - **Client Facade**: This module providing unified API
  - **Backend Adapters**: Pluggable LLM providers (OpenAI, Anthropic, Test, etc.)
  - **Request Pipeline**: Preprocessing, validation, and postprocessing
  - **Blackboard Integration**: Automatic logging and coordination
  - **Circuit Breaker**: Fault tolerance and degradation handling
  - **Telemetry System**: Comprehensive observability

  ## Features

  - **Multi-Provider Support**: OpenAI, Anthropic, local models, test backends
  - **Blackboard Integration**: Automatic logging of interactions for agent coordination
  - **Circuit Breaker Pattern**: Fault tolerance with graceful degradation
  - **Request/Response Pipeline**: Extensible preprocessing and postprocessing
  - **Cost Tracking**: Token usage and cost estimation across providers
  - **Streaming Support**: Real-time response streaming for interactive scenarios
  - **Agent Context**: Integration with agent state and memory systems
  - **Comprehensive Telemetry**: Full observability and monitoring

  ## Configuration

      config :sig, Sig.LLM.Client,
        default_backend: :openai,
        backends: %{
          openai: %{
            backend_type: :openai,
            model: "gpt-4",
            api_key: System.get_env("OPENAI_API_KEY"),
            timeout: 30_000,
            max_retries: 3
          },
          anthropic: %{
            backend_type: :anthropic,
            model: "claude-sonnet-5-5",
            api_key: System.get_env("ANTHROPIC_API_KEY"),
            timeout: 30_000,
            max_retries: 3
          },
          test: %{
            backend_type: :test,
            model: "test-model",
            responses: %{
              "hello" => "Hello there!",
              "analyze" => "Analysis complete: positive sentiment detected."
            }
          }
        },
        blackboard_integration: %{
          enabled: true,
          blackboard_id: "llm_interactions",
          log_requests: true,
          log_responses: true
        }

  A request without `:backend` in its context goes to `default_backend`. The context may
  override the backend's `:model`, `:timeout`, `:max_retries`, `:temperature` and
  `:max_tokens`; what it leaves out comes from the backend's configuration, then from the
  backend's own defaults.

  ## Usage Examples

  ### Basic LLM Interaction

      # Simple request
      {:ok, response} = Sig.LLM.Client.generate("Explain quantum computing", %{})

      # With specific backend
      {:ok, response} = Sig.LLM.Client.generate(
        "Analyze this text for sentiment",
        %{backend: :anthropic, max_tokens: 500}
      )

  ### Agent Integration

      # From within an agent
      defmodule MyAnalysisAgent do
        def analyze_content(agent, content) do
          context = %{
            agent_id: agent.id,
            blackboard_id: agent.blackboard_id,
            operation: :sentiment_analysis
          }

          case Sig.LLM.Client.generate("Analyze: " <> content, context) do
            {:ok, response} ->
              # Response automatically logged to blackboard
              {:ok, response.content, agent}

            {:error, reason} ->
              {:error, {:llm_failed, reason}}
          end
        end
      end

  ### Streaming Responses

  The backends read a response whole, so the stream holds one chunk: the response.

      {:ok, stream} = Sig.LLM.Client.generate_stream(
        "Write a long story about space exploration",
        %{max_tokens: 2000}
      )

      stream
      |> Stream.each(&IO.write(&1.content))
      |> Stream.run()

  ### Cost Estimation

      # Estimate costs before making requests
      {:ok, estimate} = Sig.LLM.Client.estimate_cost(
        "This is a long prompt that we want to estimate costs for...",
        %{max_tokens: 1000, backend: :openai}
      )

      IO.puts("Estimated cost: $\#{estimate.estimated_cost_usd}")

  ## Blackboard Integration

  When enabled, the client automatically:

  - Logs all requests and responses to the specified blackboard
  - Includes agent context in blackboard entries
  - Provides searchable history for agent coordination
  - Tracks token usage and costs per agent

  Each interaction is posted with `Blackboard.post_message/3` (namespace `"llm"`, kind
  `"llm_interaction"`) and indexed by request, agent, backend and model:

      entries =
        Blackboard.find_messages([{:kind, "llm_interaction"}, {:index, :agent_id, "agent_001"}])

      # an entry's value
      %{
        request_id: "...",
        request: %{prompt: "...", context: %{...}},
        response: %{content: "...", tokens_used: 150, model: "gpt-4"},
        timing: %{duration_ms: 1250, timestamp: ~U[...]},
        cost: %{estimated_usd: 0.003}
      }

  ## Circuit Breaker Protection

  Every request runs under `Sig.CircuitBreaker`, one breaker per backend type
  (`:llm_circuit_breaker_<backend_type>`, shared with `Sig.LLM.Backend`), with a call
  timeout five seconds longer than the backend's own request timeout. The client protects
  against:

  - Repeated API failures
  - Network connectivity issues
  - Rate limiting scenarios
  - Service degradation

  States:
  - **Closed**: Normal operation
  - **Open**: Failing fast to prevent cascade failures
  - **Half-Open**: Testing service recovery

  ## Error Handling

  Comprehensive error handling with context:

  - **Network Errors**: Timeout, connection refused, network unreachable
  - **Authentication**: Invalid API keys, expired tokens
  - **Rate Limiting**: Request quota exceeded, rate limits hit
  - **Validation**: Invalid request format, unsupported models
  - **Service**: API errors, service unavailable

  ## Telemetry Events

  Events are `[:sig, :llm, :client, event]`:

  - `:request_start`, `:request_stop` - a request through the client
  - `:error` - a request that failed
  - `:blackboard_logged` - an interaction posted to the blackboard

  ## Performance Considerations

  - Connection pooling for HTTP backends
  - Request batching where supported
  - Response caching for repeated queries
  - Token usage optimization
  - Concurrent request limiting

  ## Integration with Sig Architecture

  This client integrates with:

  - **Blackboard System**: Automatic interaction logging and agent coordination
  - **Agent Protocol**: Agent-aware context and state management
  - **Telemetry System**: Comprehensive observability and monitoring
  - **Configuration System**: Dynamic configuration and backend switching
  - **Error System**: Consistent error handling and recovery patterns

  ---

  **Garden Provenance**: Adapted from Prismatic.LLM.Client with Sig architecture integration
  **Quality Level**: Production-ready with comprehensive error handling and observability
  **Testing**: Full test coverage with mock backends and integration tests
  """

  # alias Sig.LLM.{Protocol, Backend} # Backends are implemented but not used directly here
  alias Sig.CircuitBreaker

  require Logger

  # `Sig.CircuitBreaker`'s own default, for a backend configuration without a timeout
  @default_call_timeout 30_000
  @call_timeout_margin 5_000

  @typedoc "LLM client request context"
  @type context :: %{
          optional(:backend) => atom(),
          optional(:agent_id) => String.t(),
          optional(:blackboard_id) => String.t(),
          optional(:operation) => atom(),
          optional(:max_tokens) => pos_integer(),
          optional(:temperature) => float(),
          optional(:stream) => boolean(),
          optional(:timeout) => pos_integer(),
          optional(atom()) => term()
        }

  @typedoc "LLM response with metadata"
  @type response :: %{
          content: String.t(),
          metadata: %{
            model: String.t(),
            tokens_used: non_neg_integer(),
            input_tokens: non_neg_integer(),
            output_tokens: non_neg_integer(),
            processing_time_ms: non_neg_integer(),
            finish_reason: atom(),
            provider_metadata: map()
          }
        }

  @typedoc "Cost estimation result"
  @type cost_estimate :: %{
          estimated_input_tokens: non_neg_integer(),
          estimated_output_tokens: non_neg_integer(),
          estimated_cost_usd: float(),
          confidence: :high | :medium | :low
        }

  ## Public API

  @doc """
  Generate a response using the configured LLM backend.

  ## Parameters

  - `prompt` - The prompt to send to the LLM
  - `context` - Request context including backend selection and agent info

  ## Returns

  - `{:ok, response}` - Successful response with content and metadata
  - `{:error, reason}` - Error with descriptive reason

  ## Examples

      iex> {:ok, response} = Sig.LLM.Client.generate("Hello!", %{})
      iex> is_binary(response.content)
      true

      iex> {:ok, response} = Sig.LLM.Client.generate(
      ...>   "Analyze sentiment",
      ...>   %{backend: :openai, agent_id: "agent_001"}
      ...> )
      iex> response.metadata.model
      "gpt-4"

  """
  @spec generate(String.t(), context()) :: {:ok, response()} | {:error, term()}
  def generate(prompt, context \\ %{}) do
    request_id = generate_request_id()
    start_time = System.monotonic_time(:millisecond)

    emit_telemetry(:request_start, %{
      request_id: request_id,
      prompt_length: byte_size(prompt),
      backend: Map.get(context, :backend),
      agent_id: Map.get(context, :agent_id)
    })

    try do
      with {:ok, backend_config} <- get_backend_config(context),
           {:ok, processed_context} <- preprocess_context(context),
           {:ok, response} <-
             call_with_circuit_breaker(backend_config, prompt, processed_context),
           {:ok, final_response} <- postprocess_response(response, processed_context),
           :ok <- maybe_log_to_blackboard(request_id, prompt, final_response, processed_context) do
        duration = System.monotonic_time(:millisecond) - start_time

        emit_telemetry(:request_stop, %{
          request_id: request_id,
          duration: duration,
          result: :success,
          tokens_used: final_response.metadata.tokens_used,
          backend: backend_config.backend_type
        })

        {:ok, final_response}
      else
        {:error, reason} = error ->
          duration = System.monotonic_time(:millisecond) - start_time

          emit_telemetry(:request_stop, %{
            request_id: request_id,
            duration: duration,
            result: :error,
            error: reason
          })

          emit_telemetry(:error, %{
            request_id: request_id,
            error: reason,
            prompt_length: byte_size(prompt),
            backend: Map.get(context, :backend)
          })

          Logger.warning("LLM request failed",
            request_id: request_id,
            reason: inspect(reason),
            backend: Map.get(context, :backend),
            agent_id: Map.get(context, :agent_id)
          )

          error
      end
    catch
      kind, reason ->
        duration = System.monotonic_time(:millisecond) - start_time
        stacktrace = __STACKTRACE__

        emit_telemetry(:request_stop, %{
          request_id: request_id,
          duration: duration,
          result: :crash,
          error: {kind, reason}
        })

        emit_telemetry(:error, %{
          request_id: request_id,
          error: {kind, reason},
          kind: kind
        })

        Logger.error("LLM request crashed",
          request_id: request_id,
          kind: kind,
          reason: inspect(reason),
          stacktrace: Exception.format_stacktrace(stacktrace)
        )

        {:error, {:internal_error, reason}}
    end
  end

  @doc """
  Generate a streaming response for real-time interaction.

  ## Parameters

  - `prompt` - The prompt to send to the LLM
  - `context` - Request context including streaming options

  ## Returns

  - `{:ok, stream}` - Enumerable stream of response chunks
  - `{:error, reason}` - Error with descriptive reason

  ## Examples

      {:ok, stream} = Sig.LLM.Client.generate_stream("Tell me a story", %{})

      stream
      |> Stream.each(fn chunk ->
        IO.write(chunk.content)
      end)
      |> Stream.run()

  """
  @spec generate_stream(String.t(), context()) :: {:ok, Enumerable.t()} | {:error, term()}
  def generate_stream(prompt, context \\ %{}) do
    with {:ok, response} <- generate(prompt, Map.put(context, :stream, true)) do
      # The backends read a response whole: it is the stream's only chunk
      {:ok, [response]}
    end
  end

  @doc """
  Estimate the cost of an LLM request before making it.

  ## Parameters

  - `prompt` - The prompt to estimate costs for
  - `context` - Request context including expected output length

  ## Returns

  - `{:ok, cost_estimate}` - Cost estimation with confidence level
  - `{:error, reason}` - Error with descriptive reason

  ## Examples

      {:ok, estimate} = Sig.LLM.Client.estimate_cost(
        "Long analysis prompt...",
        %{max_tokens: 1000, backend: :openai}
      )

      IO.puts "Estimated cost: $\#{estimate.estimated_cost_usd}"

  """
  @spec estimate_cost(String.t(), context()) :: {:ok, cost_estimate()} | {:error, term()}
  def estimate_cost(prompt, context \\ %{}) do
    with {:ok, backend_config} <- get_backend_config(context),
         {:ok, processed_context} <- preprocess_context(context),
         {:ok, backend_module} <- get_backend_module(backend_config.backend_type) do
      backend_config
      |> merge_context_overrides(processed_context)
      |> backend_module.estimate_cost(prompt, processed_context)
    end
  catch
    kind, reason ->
      Logger.error("Cost estimation failed",
        kind: kind,
        reason: inspect(reason),
        backend: Map.get(context, :backend)
      )

      {:error, {:cost_estimation_failed, reason}}
  end

  @doc """
  Check the health of the specified LLM backend.

  ## Parameters

  - `backend` - Backend atom to check (uses default if not specified)

  ## Returns

  - `:ok` - Backend is healthy
  - `{:degraded, issues}` - Backend has issues but is functional
  - `{:error, reason}` - Backend is unavailable

  ## Examples

      case Sig.LLM.Client.health_check(:openai) do
        :ok -> IO.puts("OpenAI backend is healthy")
        {:degraded, issues} -> IO.puts("Issues: \#{inspect(issues)}")
        {:error, reason} -> IO.puts("Backend unavailable: \#{inspect(reason)}")
      end

  """
  @spec health_check(atom() | nil) :: :ok | {:degraded, [term()]} | {:error, term()}
  def health_check(backend \\ nil) do
    with {:ok, backend_config} <- get_backend_config(%{backend: backend}),
         {:ok, backend_module} <- get_backend_module(backend_config.backend_type) do
      backend_module.health_check(backend_config)
    end
  catch
    kind, reason ->
      Logger.error("Health check failed",
        backend: backend,
        kind: kind,
        reason: inspect(reason)
      )

      {:error, {:health_check_failed, reason}}
  end

  @doc """
  Get information about available models for a backend.

  ## Parameters

  - `backend` - Backend atom to query (uses default if not specified)

  ## Returns

  - `{:ok, models}` - List of available models with capabilities
  - `{:error, reason}` - Error retrieving model information

  ## Examples

      {:ok, models} = Sig.LLM.Client.list_models(:openai)

      Enum.each(models, fn model ->
        IO.puts("\#{model.name}: \#{model.max_tokens} tokens")
      end)

  """
  @spec list_models(atom() | nil) :: {:ok, [map()]} | {:error, term()}
  def list_models(backend \\ nil) do
    with {:ok, backend_config} <- get_backend_config(%{backend: backend}),
         {:ok, backend_module} <- get_backend_module(backend_config.backend_type) do
      backend_module.list_models(backend_config)
    end
  catch
    kind, reason ->
      Logger.error("Model listing failed",
        backend: backend,
        kind: kind,
        reason: inspect(reason)
      )

      {:error, {:model_listing_failed, reason}}
  end

  @doc """
  Get the current circuit breaker state for a backend.

  ## Parameters

  - `backend` - Backend atom to check (uses default if not specified)

  ## Returns

  - `:closed` - Normal operation
  - `:open` - Failing fast due to repeated failures
  - `:half_open` - Testing service recovery

  """
  @spec circuit_breaker_state(atom() | nil) :: :closed | :open | :half_open
  def circuit_breaker_state(backend \\ nil) do
    backend = backend || get_default_backend()
    CircuitBreaker.state(circuit_breaker_name(backend))
  end

  @doc """
  The model a backend is configured with (`config :sig, Sig.LLM.Client, backends: ...`):
  the model a request to that backend uses unless its context names another.

  Without a backend, the default backend's model. `nil` for a backend that is not
  configured or has no model.

      Sig.LLM.Client.configured_model(:anthropic)
      #=> "claude-sonnet-5-5"
  """
  @spec configured_model(atom() | nil) :: String.t() | nil
  def configured_model(backend \\ nil) do
    backend = backend || get_default_backend()

    get_backend_configs()
    |> Map.get(backend, %{})
    |> Map.get(:model)
  end

  ## Private Implementation

  defp get_backend_config(%{backend: backend}) when not is_nil(backend) do
    case get_backend_configs()[backend] do
      nil -> {:error, {:unknown_backend, backend}}
      config -> {:ok, config}
    end
  end

  defp get_backend_config(_context) do
    default_backend = get_default_backend()
    get_backend_config(%{backend: default_backend})
  end

  defp get_backend_configs do
    Application.get_env(:sig, __MODULE__, [])
    |> Enum.into(%{})
    |> Map.get(:backends, %{})
  end

  defp get_default_backend do
    Application.get_env(:sig, __MODULE__, [])
    |> Enum.into(%{})
    |> Map.get(:default_backend, :test)
  end

  defp get_backend_module(:openai), do: {:ok, Sig.LLM.Impl.OpenAIBackend}
  defp get_backend_module(:anthropic), do: {:ok, Sig.LLM.Impl.AnthropicBackend}
  defp get_backend_module(:ollama), do: {:ok, Sig.LLM.Impl.OllamaBackend}
  defp get_backend_module(:lm_studio), do: {:ok, Sig.LLM.Impl.LMStudioBackend}
  defp get_backend_module(:test), do: {:ok, Sig.LLM.Impl.TestBackend}
  defp get_backend_module(backend_type), do: {:error, {:unsupported_backend, backend_type}}

  # The context carries no defaults of its own: what it leaves out comes from the backend's
  # configuration and the backend's defaults
  defp preprocess_context(context), do: {:ok, Map.put_new(context, :stream, false)}

  # The cost is the backend's: what the provider charges for the usage it reported
  defp postprocess_response(response, _context), do: {:ok, add_client_metadata(response)}

  defp add_client_metadata(response) do
    client_meta = %{
      client_version: "1.0.0",
      processed_at: DateTime.utc_now()
    }

    updated_metadata = Map.put(response.metadata, :client_metadata, client_meta)
    %{response | metadata: updated_metadata}
  end

  defp call_with_circuit_breaker(backend_config, prompt, context) do
    # Merge context overrides into backend config, then the backend's defaults
    with {:ok, backend_module} <- get_backend_module(backend_config.backend_type),
         {:ok, config} <-
           backend_module.validate_config(merge_context_overrides(backend_config, context)) do
      # The backend's own timeout fires first and names what timed out
      call_timeout = Map.get(config, :timeout, @default_call_timeout) + @call_timeout_margin

      backend_config.backend_type
      |> circuit_breaker_name()
      |> CircuitBreaker.call(
        fn -> backend_module.generate_response(config, prompt, context) end,
        timeout: call_timeout
      )
      |> case do
        # Circuit breaker success - unwrap the backend result
        {:ok, backend_result} -> backend_result
        # Circuit breaker failure
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp merge_context_overrides(backend_config, context) do
    # Allow context to override model, timeout, and other backend-specific options
    overrides = Map.take(context, [:model, :timeout, :max_retries, :temperature, :max_tokens])
    Map.merge(backend_config, overrides)
  end

  defp circuit_breaker_name(backend_type) do
    :"llm_circuit_breaker_#{backend_type}"
  end

  defp maybe_log_to_blackboard(request_id, prompt, response, context) do
    config = get_blackboard_config()

    if config.enabled do
      log_to_blackboard(request_id, prompt, response, context, config)
    else
      :ok
    end
  end

  defp log_to_blackboard(request_id, prompt, response, context, config) do
    entry = %{
      request_id: request_id,
      request: %{
        prompt: if(config.log_requests, do: prompt, else: "[redacted]"),
        context: sanitize_context_for_logging(context)
      },
      response: %{
        content: if(config.log_responses, do: response.content, else: "[redacted]"),
        tokens_used: response.metadata.tokens_used,
        model: response.metadata.model
      },
      timing: %{
        duration_ms: response.metadata.processing_time_ms,
        timestamp: DateTime.utc_now()
      },
      cost: %{
        estimated_usd: Map.get(response.metadata, :estimated_cost_usd, 0.0)
      }
    }

    # Indexed, so `{:index, :agent_id, id}` finds an agent's interactions
    indexes = %{
      request_id: request_id,
      agent_id: Map.get(context, :agent_id),
      backend: Map.get(context, :backend),
      model: response.metadata.model
    }

    case Blackboard.post_message(config.blackboard_id, entry,
           namespace: "llm",
           kind: "llm_interaction",
           actor: to_string(Map.get(context, :agent_id) || "llm_client"),
           indexes: indexes
         ) do
      {:ok, _doc} ->
        emit_telemetry(:blackboard_logged, %{
          request_id: request_id,
          blackboard_id: config.blackboard_id
        })

        :ok

      error ->
        Logger.warning("Failed to log LLM interaction to blackboard",
          request_id: request_id,
          reason: inspect(error)
        )

        # Don't fail the main request due to logging failure
        :ok
    end
  end

  defp get_blackboard_config do
    defaults = %{
      enabled: false,
      blackboard_id: "llm_interactions",
      log_requests: true,
      log_responses: true
    }

    Application.get_env(:sig, __MODULE__, [])
    |> Enum.into(%{})
    |> Map.get(:blackboard_integration, %{})
    |> then(&Map.merge(defaults, &1))
  end

  defp sanitize_context_for_logging(context) do
    # Remove sensitive information from context before logging
    context
    |> Map.drop([:api_key, :token, :secret])
    |> Map.update(:timeout, nil, fn timeout ->
      if is_integer(timeout) and timeout < 1_000_000, do: timeout, else: "[large_timeout]"
    end)
  end

  defp generate_request_id do
    timestamp = System.system_time(:millisecond)
    randomness = :crypto.strong_rand_bytes(4) |> Base.encode32(case: :lower, padding: false)
    "#{timestamp}_#{randomness}"
  end

  defp emit_telemetry(event, metadata) do
    :telemetry.execute(
      [:sig, :llm, :client, event],
      %{timestamp: System.monotonic_time()},
      metadata
    )
  end
end
