defmodule Sig.LLM.Impl.TestBackend do
  @moduledoc """
  Test LLM backend implementation for development and testing.

  This backend provides predictable, configurable responses for testing
  LLM-dependent functionality without requiring external API calls. It
  implements the full `Sig.LLM.Protocol` interface with comprehensive
  testing utilities and simulation capabilities.

  ## Features

  - **Predictable Responses**: Configurable response patterns for testing
  - **Error Simulation**: Simulate various failure conditions
  - **Latency Simulation**: Configurable response delays
  - **Token Usage Tracking**: Realistic token usage simulation
  - **Health Check Testing**: Configurable health status responses
  - **Model Information**: Realistic model capability simulation

  ## Configuration

  The test backend supports additional configuration options:

      %{
        backend_type: :test,
        model: "test-model-v1",
        responses: %{                    # Custom response map
          "hello" => "Hello there!",
          "error" => {:error, :test_error}
        },
        default_response: "Test response", # Default for unmatched prompts
        simulate_latency: false,           # Whether to add artificial delay
        latency_range: {100, 500},        # Latency range in ms
        error_rate: 0.0,                  # Probability of random errors (0.0-1.0)
        health_status: :ok                # What health_check/1 answers
      }

  A prompt is looked up in `responses` as it is; a conversation (a list of messages) by the
  content of its last message. Token counts are estimated at one token per four bytes. A
  response longer than the request's `:max_tokens` (the context's, else the config's) is
  cut to that many tokens and finishes with `:length`, as a provider's would. Responses
  cost nothing (`estimated_cost_usd: 0.0`). `validate_config/1` refuses a `:timeout` or
  `:max_tokens` that is not a positive integer and a negative or non-numeric
  `:temperature`, as the provider backends do.

  ## Usage Examples

  ### Basic Testing

      # Simple test backend
      {:ok, config} = LLM.Backend.create_config(:test, %{
        model: "test-model"
      })

      {:ok, response} = TestBackend.generate_response(config, "hello", %{})
      # Returns predictable test response

  ### Custom Response Mapping

      # Configure specific responses for testing
      {:ok, config} = LLM.Backend.create_config(:test, %{
        model: "test-model",
        responses: %{
          "greeting" => "Hello, how can I help you?",
          "farewell" => "Goodbye!",
          "error_test" => {:error, :simulated_failure}
        },
        default_response: "I don't understand that test input."
      })

  ### Error Simulation

      # Test error handling
      {:ok, config} = LLM.Backend.create_config(:test, %{
        model: "error-model",
        error_rate: 0.3,  # 30% chance of random errors
        responses: %{
          "timeout" => {:error, :timeout},
          "auth_fail" => {:error, :invalid_api_key}
        }
      })

  ### Performance Testing

      # Simulate network latency for performance testing
      {:ok, config} = LLM.Backend.create_config(:test, %{
        model: "slow-model",
        simulate_latency: true,
        latency_range: {200, 1000}  # 200ms to 1s delay
      })

  ## Testing Utilities

  The backend provides utilities for comprehensive testing:

  - **Response Pattern Matching**: Test with specific prompt/response pairs
  - **Error Condition Testing**: Simulate various failure scenarios
  - **Performance Testing**: Test with realistic latency patterns
  - **Token Usage Validation**: Verify token counting and cost estimation
  - **Health Check Simulation**: Test health monitoring workflows

  ## Integration with Sig Testing

  This backend integrates seamlessly with Sig's testing framework:

      # In test files
      defmodule MyAgentTest do
        use ExUnit.Case

        setup do
          {:ok, config} = LLM.Backend.create_config(:test, %{
            model: "test-model",
            responses: %{
              "analyze this" => "Analysis complete: positive sentiment",
              "summarize" => "Summary: key points identified"
            }
          })

          %{llm_config: config}
        end

        test "agent processes LLM responses", %{llm_config: config} do
          {:ok, response} = LLM.Backend.generate_response(
            config,
            "analyze this",
            %{}
          )

          assert response.content == "Analysis complete: positive sentiment"
          assert response.metadata.model == "test-model"
        end
      end

  ## Error Types

  The test backend can simulate all standard LLM errors:

  - **Network Errors**: `:timeout`, `:econnrefused`, `:enetunreach`
  - **Authentication**: `:invalid_api_key`, `:authentication_failed`
  - **Rate Limiting**: `:rate_limit_exceeded`, `:quota_exceeded`
  - **API Errors**: `{:api_error, status, body}` with custom status codes
  - **Validation**: `:invalid_request`, `:invalid_model`

  ---

  **Garden Provenance**: Adapted from Prismatic.LLM.Impl.TestBackend
  **Quality Level**: Production-ready testing utilities
  **Testing**: Self-validating with comprehensive test coverage
  """

  @behaviour Sig.LLM.Protocol

  require Logger

  # Default configuration for test backend
  @default_test_config %{
    responses: %{
      "hello" => "Hi there!",
      "hi" => "Hello!",
      "test" => "Test response",
      "Who are you?" =>
        "I am a test LLM backend designed for development and testing. I provide consistent, predictable responses to help developers test their applications without requiring external API calls.",
      "who are you?" =>
        "I am a test LLM backend designed for development and testing. I provide consistent, predictable responses to help developers test their applications without requiring external API calls.",
      "Who are you" =>
        "I am a test LLM backend designed for development and testing. I provide consistent, predictable responses to help developers test their applications without requiring external API calls."
    },
    default_response: "Quick test response!",
    simulate_latency: false,
    latency_range: {5, 10},
    error_rate: 0.0,
    health_status: :ok,
    model_info: %{
      name: "test-model-v1",
      provider: :test,
      max_tokens: 4096,
      context_window: 8192,
      supports_streaming: true,
      supports_functions: false,
      cost_per_input_token: 0.0,
      cost_per_output_token: 0.0,
      capabilities: [:text_generation, :conversation],
      version: "1.0.0",
      last_updated: DateTime.utc_now()
    }
  }

  ## Protocol Implementation

  @impl true
  def generate_response(config, prompt, context) do
    # Emit start telemetry
    start_time = System.monotonic_time(:millisecond)
    emit_telemetry(:request_start, config, %{prompt_length: byte_size(prompt_text(prompt))})

    try do
      with {:ok, _config} <- validate_config(config),
           :ok <- maybe_simulate_latency(config),
           :ok <- maybe_simulate_random_error(config),
           {:ok, full_content} <- get_response_for_prompt(config, prompt) do
        max_tokens = Map.get(context, :max_tokens) || Map.get(config, :max_tokens)
        {response_content, finish_reason} = limit_to_max_tokens(full_content, max_tokens)

        # Calculate realistic token usage
        input_tokens = estimate_tokens(prompt)
        output_tokens = estimate_tokens(response_content)
        total_tokens = input_tokens + output_tokens

        # Build response with metadata
        response = %{
          content: response_content,
          backend: Map.get(config, :backend_type, :test),
          model: config.model,
          metadata: %{
            model: config.model,
            tokens_used: total_tokens,
            prompt_tokens: input_tokens,
            completion_tokens: output_tokens,
            input_tokens: input_tokens,
            output_tokens: output_tokens,
            processing_time_ms: System.monotonic_time(:millisecond) - start_time,
            response_time: System.monotonic_time(:millisecond) - start_time,
            finish_reason: finish_reason,
            estimated_cost_usd: 0.0,
            provider_metadata: %{
              test_backend: true,
              simulation_config: Map.take(config, [:simulate_latency, :error_rate])
            }
          }
        }

        # Emit success telemetry
        emit_telemetry(:request_success, config, %{
          tokens_used: total_tokens,
          duration: response.metadata.processing_time_ms
        })

        {:ok, response}
      else
        {:error, reason} = error ->
          # Emit error telemetry
          emit_telemetry(:request_error, config, %{
            error: reason,
            duration: System.monotonic_time(:millisecond) - start_time
          })

          error
      end
    catch
      kind, reason ->
        error = {kind, reason}

        emit_telemetry(:request_error, config, %{
          error: error,
          duration: System.monotonic_time(:millisecond) - start_time
        })

        {:error, error}
    end
  end

  @impl true
  def validate_config(config) do
    with :ok <- validate_backend_type(config),
         :ok <- validate_model(config),
         :ok <- validate_test_specific_config(config) do
      {:ok, config}
    end
  end

  @impl true
  def health_check(config) do
    test_config = get_test_config(config)

    case test_config.health_status do
      :ok ->
        :ok

      {:degraded, issues} ->
        {:degraded, issues}

      {:error, reason} ->
        {:error, reason}

      # Custom health status for testing
      status when is_atom(status) ->
        status
    end
  end

  @impl true
  def get_model_info(config) do
    test_config = get_test_config(config)
    model_info = Map.put(test_config.model_info, :name, config.model)
    {:ok, model_info}
  end

  @impl true
  def list_models(_config) do
    # Return a list of test models for testing
    models = [
      %{
        name: "test-model-v1",
        provider: :test,
        max_tokens: 4096,
        context_window: 8192,
        supports_streaming: true,
        supports_functions: false,
        cost_per_input_token: 0.0,
        cost_per_output_token: 0.0,
        capabilities: [:text_generation, :conversation],
        version: "1.0.0",
        last_updated: DateTime.utc_now()
      },
      %{
        name: "test-model-v2",
        provider: :test,
        max_tokens: 8192,
        context_window: 16_384,
        supports_streaming: true,
        supports_functions: true,
        cost_per_input_token: 0.0,
        cost_per_output_token: 0.0,
        capabilities: [:text_generation, :conversation, :function_calling],
        version: "2.0.0",
        last_updated: DateTime.utc_now()
      }
    ]

    {:ok, models}
  end

  @impl true
  def estimate_cost(_config, prompt, context) do
    # Calculate realistic cost estimation for testing
    input_tokens = estimate_tokens(prompt)
    max_tokens = Map.get(context, :max_tokens, 1000)

    # Estimate output tokens (simplified)
    estimated_output_tokens = min(max_tokens, round(input_tokens * 1.2))

    # Use zero cost for test backend
    cost_estimate = %{
      estimated_input_tokens: input_tokens,
      estimated_output_tokens: estimated_output_tokens,
      estimated_cost_usd: 0.0,
      confidence: :high
    }

    {:ok, cost_estimate}
  end

  ## Public Testing Utilities

  @doc """
  Create a test configuration with custom responses.

  ## Parameters

  - `responses` - Map of prompt patterns to responses
  - `options` - Additional configuration options

  ## Examples

      iex> config = TestBackend.test_config(%{
      ...>   "hello" => "Hi there!",
      ...>   "error" => {:error, :test_error}
      ...> })
      iex> config.responses["hello"]
      "Hi there!"

  """
  def test_config(responses, options \\ %{}) when is_map(responses) do
    base_config = %{
      backend_type: :test,
      model: "test-model",
      responses: responses,
      timeout: 30_000,
      max_retries: 3
    }

    Map.merge(base_config, options)
  end

  @doc """
  Create a test configuration that simulates errors.

  ## Parameters

  - `error_rate` - Probability of random errors (0.0-1.0)
  - `specific_errors` - Map of prompts to specific errors

  ## Examples

      iex> config = TestBackend.error_config(0.2, %{
      ...>   "timeout_test" => {:error, :timeout}
      ...> })
      iex> config.error_rate
      0.2

  """
  def error_config(error_rate, specific_errors \\ %{}) do
    test_config(specific_errors, %{
      error_rate: error_rate,
      default_response: "Error simulation response"
    })
  end

  @doc """
  Create a test configuration with latency simulation.

  ## Parameters

  - `latency_range` - Tuple of {min_ms, max_ms} for delay simulation
  - `options` - Additional configuration options

  ## Examples

      iex> config = TestBackend.latency_config({100, 500})
      iex> config.simulate_latency
      true
      iex> config.latency_range
      {100, 500}

  """
  def latency_config(latency_range, options \\ %{}) do
    test_config(
      %{},
      Map.merge(
        %{
          simulate_latency: true,
          latency_range: latency_range
        },
        options
      )
    )
  end

  ## Private Implementation

  defp validate_backend_type(%{backend_type: :test}), do: :ok

  defp validate_backend_type(config),
    do: {:error, {:invalid_backend_type, Map.get(config, :backend_type)}}

  defp validate_model(%{model: model}) when is_binary(model) and byte_size(model) > 0, do: :ok
  defp validate_model(config), do: {:error, {:invalid_model, Map.get(config, :model)}}

  defp validate_test_specific_config(config) do
    test_config = get_test_config(config)

    with :ok <- validate_error_rate(test_config.error_rate),
         :ok <- validate_latency_config(test_config),
         :ok <- validate_limits(config) do
      :ok
    end
  end

  # The limits a provider backend refuses, refused here too, so a test meets the error
  # production would
  defp validate_limits(config) do
    case config do
      %{timeout: timeout} when not (is_integer(timeout) and timeout > 0) ->
        {:error, {:invalid_timeout, timeout}}

      %{max_tokens: tokens} when not (is_integer(tokens) and tokens > 0) ->
        {:error, {:invalid_max_tokens, tokens}}

      %{temperature: temp} when not (is_number(temp) and temp >= 0) ->
        {:error, {:invalid_temperature, temp}}

      _valid ->
        :ok
    end
  end

  defp validate_error_rate(error_rate)
       when is_number(error_rate) and error_rate >= 0.0 and error_rate <= 1.0,
       do: :ok

  defp validate_error_rate(error_rate), do: {:error, {:invalid_error_rate, error_rate}}

  defp validate_latency_config(%{simulate_latency: true, latency_range: {min, max}})
       when is_integer(min) and is_integer(max) and min >= 0 and max >= min,
       do: :ok

  defp validate_latency_config(%{simulate_latency: false}), do: :ok
  defp validate_latency_config(config), do: {:error, {:invalid_latency_config, config}}

  defp get_test_config(config) do
    Map.merge(
      @default_test_config,
      Map.take(config, [
        :responses,
        :default_response,
        :simulate_latency,
        :latency_range,
        :error_rate,
        :health_status,
        :model_info
      ])
    )
  end

  defp maybe_simulate_latency(%{simulate_latency: true, latency_range: {min, max}}) do
    delay = :rand.uniform(max - min + 1) + min - 1
    Process.sleep(delay)
    :ok
  end

  defp maybe_simulate_latency(_config), do: :ok

  defp maybe_simulate_random_error(%{error_rate: error_rate}) when error_rate > 0.0 do
    if :rand.uniform() < error_rate do
      # Simulate a random error
      errors = [
        :timeout,
        :econnrefused,
        :rate_limit_exceeded,
        {:api_error, 500, "Simulated error"}
      ]

      {:error, Enum.random(errors)}
    else
      :ok
    end
  end

  defp maybe_simulate_random_error(_config), do: :ok

  defp get_response_for_prompt(config, prompt) do
    test_config = get_test_config(config)

    case Map.get(test_config.responses, prompt_text(prompt)) do
      nil ->
        # No specific response configured, use default
        {:ok, test_config.default_response}

      {:error, reason} ->
        # Configured to return an error for this prompt
        {:error, reason}

      response when is_binary(response) ->
        # Configured response string
        {:ok, response}

      response ->
        # Other configured response (should be string, but handle gracefully)
        {:ok, to_string(response)}
    end
  end

  # A response longer than `max_tokens` is cut to that many tokens (four bytes each, on a
  # character boundary) and finishes with `:length`
  defp limit_to_max_tokens(content, max_tokens)
       when is_integer(max_tokens) and byte_size(content) > max_tokens * 4 do
    {truncate_bytes(content, max_tokens * 4), :length}
  end

  defp limit_to_max_tokens(content, _max_tokens), do: {content, :stop}

  defp truncate_bytes(content, limit) do
    prefix = binary_part(content, 0, limit)
    if String.valid?(prefix), do: prefix, else: truncate_bytes(content, limit - 1)
  end

  defp estimate_tokens(prompt) do
    # Simple token estimation: roughly 1 token per 4 bytes
    max(1, div(byte_size(prompt_text(prompt)), 4))
  end

  # The text a prompt is answered for: the prompt itself, or the content of the last
  # message of a conversation
  defp prompt_text(prompt) when is_binary(prompt), do: prompt

  defp prompt_text(messages) when is_list(messages) and messages != [] do
    case List.last(messages) do
      %{content: content} when is_binary(content) -> content
      %{"content" => content} when is_binary(content) -> content
      message -> prompt_text(message)
    end
  end

  defp prompt_text(prompt), do: inspect(prompt)

  defp emit_telemetry(event, config, metadata) do
    :telemetry.execute(
      [:sig, :llm, :impl, :test_backend, event],
      %{timestamp: System.monotonic_time()},
      Map.merge(metadata, %{
        backend_type: :test,
        model: Map.get(config, :model)
      })
    )
  end
end
