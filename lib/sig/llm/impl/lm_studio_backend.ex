defmodule Sig.LLM.Impl.LMStudioBackend do
  @moduledoc """
  LM Studio backend implementation for the Sig LLM client system.

  It talks to LM Studio's OpenAI-compatible server (`POST /v1/chat/completions`,
  `GET /v1/models`) through `Sig.LLM.HTTP`, and implements the `Sig.LLM.Protocol`.
  Inference is local: no API key, and nothing leaves the machine.

  ## Configuration

      %{
        backend_type: :lm_studio,
        model: "qwen/qwen3-8b",
        base_url: "http://localhost:1234",   # default
        timeout: 120_000                     # default, ms: local inference is slow
      }

  `validate_config/1` requires `:backend_type` and a non-empty `:model`, checks that a
  given `:base_url` is an `http://` or `https://` URL, and fills in the defaults.

  ## Requests

      {:ok, response} =
        LMStudioBackend.generate_response(
          config,
          [
            %{role: "system", content: "You are a helpful assistant."},
            %{role: "user", content: "What is the capital of France?"}
          ],
          %{max_tokens: 100, temperature: 0.3}
        )

  A prompt is a string (sent as one user message) or a list of messages with the roles
  `system`, `user` and `assistant`. The context may carry `:max_tokens`, `:temperature`,
  `:top_p`, `:frequency_penalty`, `:presence_penalty` and `:stop`.

  The response is read whole: the request asks for `stream: false`, and
  `Sig.LLM.Client.generate_stream/2` hands the response on as a single chunk. It carries
  the token usage LM Studio reports, the measured `processing_time_ms`, an estimate of the
  local compute cost of that usage (`estimated_cost_usd`) and the finish reason (`:stop`,
  `:length`, or `:unknown` with LM Studio's value in
  `provider_metadata.lm_studio_finish_reason`).

  ## Errors

  - a refused connection → `:connection_refused` (`health_check/1`:
    `{:error, :lm_studio_not_accessible}`)
  - `404` naming a model → `:model_not_found`; other `404` → `:not_found`
  - `400` → `:invalid_request`
  - `500`, `502`, `503` → `:service_unavailable` (`health_check/1`:
    `{:error, :lm_studio_not_running}`)
  - any other status → `{:unknown_api_error, status}`
  - a body without an `error` → `{:api_error, status, body}`
  - another failed connection → `{:network_error, reason}`

  ## Telemetry

  `[:sig, :llm, :lm_studio, event]` with `event` one of `:request_start`, `:request_stop`,
  `:api_error` and `:error`.
  """

  @behaviour Sig.LLM.Protocol

  alias Sig.LLM.HTTP

  require Logger

  # LM Studio API constants (OpenAI-compatible)
  @default_base_url "http://localhost:1234"
  @chat_completions_endpoint "/v1/chat/completions"
  @models_endpoint "/v1/models"

  # Local compute cost estimation (USD per hour of compute)
  @default_compute_costs %{
    # CPU-only inference
    "cpu" => 0.10,
    # GPU inference (average consumer GPU)
    "gpu" => 0.50,
    # Per GB of RAM used
    "memory" => 0.02
  }

  @finish_reasons %{"stop" => :stop, "length" => :length}
  @roles ["system", "user", "assistant"]

  # Default configuration
  @default_config %{
    base_url: @default_base_url,
    timeout: 120_000,
    max_retries: 3,
    retry_delay: 2000,
    temperature: 0.7,
    max_tokens: 1000
  }

  ## Protocol Implementation

  @impl true
  def generate_response(config, prompt, context \\ %{}) do
    started_at = System.monotonic_time(:millisecond)
    emit_telemetry(:request_start, config, %{prompt_length: estimate_tokens(prompt)})

    with {:ok, config} <- validate_config(config),
         {:ok, body} <- build_request_body(prompt, context, config),
         {:ok, status, response_body} <- request(config, :post, @chat_completions_endpoint, body),
         {:ok, response} <- handle_completion(status, response_body, config, started_at) do
      emit_telemetry(:request_stop, config, %{
        duration: response.metadata.processing_time_ms,
        result: :success,
        tokens_used: response.metadata.tokens_used
      })

      {:ok, response}
    else
      {:error, reason} = error ->
        emit_telemetry(:request_stop, config, %{result: :error})
        emit_telemetry(:error, config, %{error: reason})
        error
    end
  end

  @impl true
  def validate_config(config) do
    with :ok <- validate_required_fields(config),
         :ok <- validate_base_url(config),
         :ok <- validate_model(config),
         :ok <- validate_optional_fields(config) do
      {:ok, merge_default_config(config)}
    end
  end

  @impl true
  def health_check(config) do
    with {:ok, config} <- validate_config(config),
         {:ok, _models} <- fetch_models(config) do
      :ok
    else
      {:error, :service_unavailable} -> {:error, :lm_studio_not_running}
      {:error, :connection_refused} -> {:error, :lm_studio_not_accessible}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def get_model_info(config) do
    with {:ok, config} <- validate_config(config),
         {:ok, models} <- fetch_models(config) do
      case Enum.find(models, &(&1["id"] == config.model)) do
        nil -> {:error, :model_not_found}
        model_data -> {:ok, parse_model_info(model_data)}
      end
    end
  end

  @impl true
  def list_models(config) do
    with {:ok, config} <- validate_config(config),
         {:ok, models} <- fetch_models(config) do
      {:ok, Enum.map(models, &parse_model_info/1)}
    end
  end

  @impl true
  def estimate_cost(config, prompt, context) do
    input_tokens = estimate_tokens(prompt)
    max_tokens = Map.get(context, :max_tokens, @default_config.max_tokens)
    estimated_output_tokens = min(max_tokens, round(input_tokens * 1.2))
    total_tokens = input_tokens + estimated_output_tokens

    # Estimate local compute cost based on model size and hardware
    compute_cost = estimate_local_compute_cost(config.model, total_tokens)

    {:ok,
     %{
       estimated_input_tokens: input_tokens,
       estimated_output_tokens: estimated_output_tokens,
       estimated_cost_usd: Float.round(compute_cost, 6),
       confidence: :medium,
       cost_type: :local_compute,
       hardware_utilization: %{
         cpu_hours: compute_cost / Map.get(@default_compute_costs, "cpu"),
         estimated_memory_gb: estimate_memory_usage(config.model)
       }
     }}
  end

  ## Private Implementation

  defp validate_required_fields(config) do
    required_fields = [:backend_type, :model]
    missing_fields = Enum.filter(required_fields, &(not Map.has_key?(config, &1)))

    case missing_fields do
      [] -> :ok
      fields -> {:error, {:missing_required_fields, fields}}
    end
  end

  defp validate_base_url(%{base_url: url}) when is_binary(url) do
    if String.starts_with?(url, ["http://", "https://"]) do
      :ok
    else
      {:error, {:invalid_base_url, "Base URL must start with http:// or https://"}}
    end
  end

  defp validate_base_url(%{base_url: url}) when not is_nil(url),
    do: {:error, {:invalid_base_url, "Base URL must start with http:// or https://"}}

  defp validate_base_url(_config), do: :ok

  defp validate_model(%{model: model}) when is_binary(model) and byte_size(model) > 0, do: :ok
  defp validate_model(config), do: {:error, {:invalid_model, Map.get(config, :model)}}

  defp validate_optional_fields(config) do
    with :ok <- validate_timeout(config),
         :ok <- validate_temperature(config),
         :ok <- validate_max_tokens(config) do
      :ok
    end
  end

  defp validate_timeout(%{timeout: timeout}) when is_integer(timeout) and timeout > 0, do: :ok
  defp validate_timeout(%{timeout: timeout}), do: {:error, {:invalid_timeout, timeout}}
  defp validate_timeout(_config), do: :ok

  defp validate_temperature(%{temperature: temp}) when is_number(temp) and temp >= 0, do: :ok
  defp validate_temperature(%{temperature: temp}), do: {:error, {:invalid_temperature, temp}}
  defp validate_temperature(_config), do: :ok

  defp validate_max_tokens(%{max_tokens: tokens}) when is_integer(tokens) and tokens > 0, do: :ok
  defp validate_max_tokens(%{max_tokens: tokens}), do: {:error, {:invalid_max_tokens, tokens}}
  defp validate_max_tokens(_config), do: :ok

  defp merge_default_config(config) do
    @default_config
    |> Map.merge(config)
    |> Map.update!(:base_url, &(&1 || @default_base_url))
  end

  defp build_request_body(prompt, context, config) do
    with {:ok, messages} <- format_chat_messages(prompt) do
      body =
        %{
          model: config.model,
          messages: messages,
          max_tokens: Map.get(context, :max_tokens, config.max_tokens),
          temperature: Map.get(context, :temperature, config.temperature),
          stream: false
        }
        |> maybe_add_parameter(context, :top_p)
        |> maybe_add_parameter(context, :frequency_penalty)
        |> maybe_add_parameter(context, :presence_penalty)
        |> maybe_add_parameter(context, :stop)

      {:ok, body}
    end
  end

  defp format_chat_messages(prompt) when is_binary(prompt),
    do: {:ok, [%{role: "user", content: prompt}]}

  defp format_chat_messages(messages) when is_list(messages) do
    messages
    |> Enum.reduce_while({:ok, []}, fn message, {:ok, acc} ->
      case format_single_chat_message(message) do
        {:ok, formatted} -> {:cont, {:ok, [formatted | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, formatted} -> {:ok, Enum.reverse(formatted)}
      error -> error
    end
  end

  defp format_chat_messages(prompt), do: {:error, {:invalid_prompt, prompt}}

  defp format_single_chat_message(%{role: role, content: content}),
    do: format_role_message(role, content)

  defp format_single_chat_message(%{"role" => role, "content" => content}),
    do: format_role_message(role, content)

  defp format_single_chat_message(message) when is_binary(message),
    do: {:ok, %{role: "user", content: message}}

  defp format_single_chat_message(message), do: {:error, {:invalid_message, message}}

  defp format_role_message(role, content) when role in @roles,
    do: {:ok, %{role: role, content: content}}

  defp format_role_message(role, content) when is_atom(role) and not is_nil(role),
    do: format_role_message(Atom.to_string(role), content)

  defp format_role_message(role, _content), do: {:error, {:invalid_role, role}}

  defp maybe_add_parameter(body, context, key) do
    case Map.get(context, key) do
      nil -> body
      value -> Map.put(body, key, value)
    end
  end

  defp request(config, method, endpoint, body \\ nil) do
    options = [method: method, url: endpoint, headers: [{"user-agent", "Sig-LLM-Client/1.0"}]]
    options = if body, do: Keyword.put(options, :json, body), else: options

    case HTTP.request(config, options) do
      {:error, {:network_error, :econnrefused}} -> {:error, :connection_refused}
      result -> result
    end
  end

  defp handle_completion(200, %{"choices" => [choice | _]} = body, config, started_at) do
    usage = if is_map(body["usage"]), do: body["usage"], else: %{}
    input_tokens = integer(usage, "prompt_tokens")
    output_tokens = integer(usage, "completion_tokens")
    tokens_used = integer(usage, "total_tokens")
    raw_finish_reason = choice["finish_reason"]

    {:ok,
     %{
       content: message_content(choice),
       backend: :lm_studio,
       model: config.model,
       metadata: %{
         model: config.model,
         tokens_used: tokens_used,
         prompt_tokens: input_tokens,
         completion_tokens: output_tokens,
         input_tokens: input_tokens,
         output_tokens: output_tokens,
         processing_time_ms: System.monotonic_time(:millisecond) - started_at,
         finish_reason: Map.get(@finish_reasons, raw_finish_reason, :unknown),
         estimated_cost_usd: estimate_local_compute_cost(config.model, tokens_used),
         provider_metadata: %{
           lm_studio_response_id: body["id"],
           lm_studio_model: body["model"],
           lm_studio_created: body["created"],
           lm_studio_finish_reason: raw_finish_reason
         }
       }
     }}
  end

  defp handle_completion(200, body, _config, _started_at),
    do: {:error, {:unexpected_response_format, body}}

  defp handle_completion(status, body, config, _started_at), do: api_error(status, body, config)

  defp message_content(%{"message" => %{"content" => content}}) when is_binary(content),
    do: content

  defp message_content(_choice), do: ""

  defp integer(map, key) do
    case map[key] do
      value when is_integer(value) -> value
      _ -> 0
    end
  end

  defp api_error(status, %{"error" => error}, config) do
    message = if is_map(error), do: to_string(error["message"]), else: to_string(error)
    error_type = categorize_api_error(status, message)

    emit_telemetry(:api_error, config, %{
      status: status,
      error_type: error_type,
      error_message: message
    })

    {:error, error_type}
  end

  defp api_error(status, body, _config), do: {:error, {:api_error, status, body}}

  defp categorize_api_error(404, message) do
    if String.contains?(message, "model"), do: :model_not_found, else: :not_found
  end

  defp categorize_api_error(400, _message), do: :invalid_request

  defp categorize_api_error(status, _message) when status in [500, 502, 503],
    do: :service_unavailable

  defp categorize_api_error(status, _message), do: {:unknown_api_error, status}

  defp fetch_models(config) do
    case request(config, :get, @models_endpoint) do
      {:ok, 200, %{"data" => models}} when is_list(models) -> {:ok, models}
      {:ok, 200, body} -> {:error, {:unexpected_response_format, body}}
      {:ok, status, body} -> api_error(status, body, config)
      {:error, _reason} = error -> error
    end
  end

  defp parse_model_info(model_data) do
    model_id = Map.get(model_data, "id", "unknown")

    %{
      name: model_id,
      provider: :lm_studio,
      # LM Studio default
      max_tokens: 4096,
      context_window: estimate_context_window(model_id),
      supports_streaming: true,
      supports_functions: false,
      supports_vision: supports_vision?(model_id),
      # Local model - no per-token cost
      cost_per_input_token: 0.0,
      cost_per_output_token: 0.0,
      capabilities: get_model_capabilities(model_id),
      version: extract_model_version(model_id),
      last_updated: DateTime.utc_now(),
      provider_metadata: %{
        lm_studio_object: model_data["object"],
        lm_studio_owned_by: model_data["owned_by"],
        lm_studio_created: model_data["created"]
      }
    }
  end

  # Model capability helper functions
  defp estimate_context_window(model_name) do
    cond do
      String.contains?(model_name, "llama") -> 4096
      String.contains?(model_name, "mistral") -> 8192
      String.contains?(model_name, "code") -> 16_384
      String.contains?(model_name, "chat") -> 4096
      true -> 4096
    end
  end

  defp supports_vision?(model_name) do
    String.contains?(model_name, "vision") or
      String.contains?(model_name, "llava") or
      String.contains?(model_name, "multimodal")
  end

  defp get_model_capabilities(model_name) do
    base_capabilities = [:text_generation, :conversation]

    capabilities =
      if String.contains?(model_name, "code") do
        [:code_generation | base_capabilities]
      else
        base_capabilities
      end

    if supports_vision?(model_name) do
      [:vision | capabilities]
    else
      capabilities
    end
  end

  defp extract_model_version(model_name) do
    # Try to extract version from model name
    case Regex.run(~r/v(\d+\.\d+)/, model_name) do
      [_, version] -> version
      _ -> "latest"
    end
  end

  defp estimate_local_compute_cost(model_name, total_tokens) do
    # Estimate cost based on model characteristics and token count
    base_cost_per_token =
      cond do
        String.contains?(model_name, "70b") or String.contains?(model_name, "65b") -> 0.0001
        String.contains?(model_name, "30b") or String.contains?(model_name, "33b") -> 0.00005
        String.contains?(model_name, "13b") or String.contains?(model_name, "7b") -> 0.00002
        true -> 0.00001
      end

    total_tokens * base_cost_per_token
  end

  defp estimate_memory_usage(model_name) do
    cond do
      String.contains?(model_name, "70b") or String.contains?(model_name, "65b") -> 40.0
      String.contains?(model_name, "30b") or String.contains?(model_name, "33b") -> 20.0
      String.contains?(model_name, "13b") -> 8.0
      String.contains?(model_name, "7b") -> 4.0
      true -> 2.0
    end
  end

  defp estimate_tokens(prompt) when is_binary(prompt) do
    # Rough estimation: ~1 token per 4 characters for English text
    max(1, div(String.length(prompt), 4))
  end

  defp estimate_tokens(prompt) when is_list(prompt) do
    prompt
    |> Enum.map(&estimate_single_message_tokens/1)
    |> Enum.sum()
  end

  defp estimate_tokens(prompt), do: prompt |> inspect() |> estimate_tokens()

  defp estimate_single_message_tokens(%{content: content}), do: estimate_tokens(content)
  defp estimate_single_message_tokens(%{"content" => content}), do: estimate_tokens(content)
  defp estimate_single_message_tokens(message), do: estimate_tokens(message)

  defp emit_telemetry(event, config, metadata) do
    :telemetry.execute(
      [:sig, :llm, :lm_studio, event],
      %{timestamp: System.monotonic_time()},
      Map.merge(metadata, %{backend_type: :lm_studio, model: Map.get(config, :model, "unknown")})
    )
  end
end
