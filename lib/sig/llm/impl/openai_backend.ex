defmodule Sig.LLM.Impl.OpenAIBackend do
  @moduledoc """
  OpenAI backend implementation for the Sig LLM client system.

  It talks to OpenAI's Chat Completions API (`POST /chat/completions`) and models list
  (`GET /models`) through `Sig.LLM.HTTP`, and implements the `Sig.LLM.Protocol`.

  ## Configuration

      %{
        backend_type: :openai,
        model: "gpt-4",
        api_key: System.get_env("OPENAI_API_KEY"),
        organization: System.get_env("OPENAI_ORG_ID"),   # optional
        base_url: "https://api.openai.com/v1",           # default
        timeout: 60_000                                  # default, ms
      }

  `validate_config/1` requires `:backend_type`, `:model` and an `:api_key` that starts
  with `sk-`, and fills in the defaults.

  ## Requests

      {:ok, response} =
        OpenAIBackend.generate_response(config, "Explain quantum computing", %{
          max_tokens: 500,
          temperature: 0.7
        })

  A prompt is a string or a list of messages (`%{role: "system" | "user" | "assistant" |
  "function", content: ...}`, string or atom keys). The context may carry `:max_tokens`,
  `:temperature`, `:top_p`, `:stop`, `:presence_penalty`, `:frequency_penalty`,
  `:functions` and `:function_call`; values outside OpenAI's ranges are left out.

  The response carries the content of the first choice, the token usage OpenAI reports, the
  measured `processing_time_ms`, the cost of that usage at the model's price
  (`estimated_cost_usd`, `nil` for a model without a known price) and the finish reason
  (`:stop`, `:length`, `:content_filter`, `:tool_calls`, `:function_call`, or `:unknown`
  with OpenAI's own value in `provider_metadata.openai_finish_reason`).

  ## Errors

  - `401` → `:invalid_api_key`
  - `403` → `:insufficient_quota`
  - `429` → `:quota_exceeded` (type or code `insufficient_quota`), else
    `:rate_limit_exceeded`
  - code `model_not_found` → `:model_not_found`; other `400` → `:invalid_request`
  - `500`, `502`, `503` → `:service_unavailable`
  - any other status → `{:unknown_api_error, status}`
  - a body without an `error` object → `{:api_error, status, body}`
  - a failed connection → `{:network_error, reason}`

  ## Telemetry

  `[:sig, :llm, :openai, event]` with `event` one of `:request_start`, `:request_stop`,
  `:api_error` and `:error`.
  """

  @behaviour Sig.LLM.Protocol

  alias Sig.LLM.HTTP

  require Logger

  # OpenAI API constants
  @base_url "https://api.openai.com/v1"
  @chat_completions_endpoint "/chat/completions"
  @models_endpoint "/models"

  # Model pricing (per 1K tokens) - Updated as of December 2024
  @model_pricing %{
    "gpt-4" => %{input: 0.03, output: 0.06},
    "gpt-4-0613" => %{input: 0.03, output: 0.06},
    "gpt-4-32k" => %{input: 0.06, output: 0.12},
    "gpt-4-turbo-preview" => %{input: 0.01, output: 0.03},
    "gpt-4-vision-preview" => %{input: 0.01, output: 0.03},
    "gpt-3.5-turbo" => %{input: 0.0015, output: 0.002},
    "gpt-3.5-turbo-16k" => %{input: 0.003, output: 0.004}
  }

  @finish_reasons %{
    "stop" => :stop,
    "length" => :length,
    "content_filter" => :content_filter,
    "tool_calls" => :tool_calls,
    "function_call" => :function_call
  }

  @roles ["system", "user", "assistant", "function"]

  # Default configuration
  @default_config %{
    base_url: @base_url,
    timeout: 60_000,
    max_retries: 3,
    retry_delay: 1000,
    max_tokens: 1000,
    temperature: 0.7
  }

  ## Protocol Implementation

  @impl true
  def generate_response(config, prompt, context \\ %{}) do
    started_at = System.monotonic_time(:millisecond)
    emit_telemetry(:request_start, config, %{prompt_length: estimate_tokens(prompt)})

    with {:ok, config} <- validate_config(config),
         {:ok, body} <- build_request_body(prompt, context, config),
         {:ok, status, response_body} <- post(config, @chat_completions_endpoint, body),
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
         :ok <- validate_api_key(config),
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
      {:error, :invalid_api_key} -> {:error, :authentication_failed}
      {:error, :rate_limit_exceeded} -> {:degraded, [:rate_limited]}
      {:error, :service_unavailable} -> {:degraded, [:service_unavailable]}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def get_model_info(config) do
    with {:ok, config} <- validate_config(config) do
      {:ok, build_model_info(config.model)}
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

    pricing = Map.get(@model_pricing, config.model, %{input: 0, output: 0})

    input_cost = input_tokens / 1000 * pricing.input
    output_cost = estimated_output_tokens / 1000 * pricing.output
    total_cost = input_cost + output_cost

    # Add function calling overhead if applicable
    total_cost =
      if Map.has_key?(context, :functions) do
        # 10% overhead for function calling
        total_cost * 1.1
      else
        total_cost
      end

    {:ok,
     %{
       estimated_input_tokens: input_tokens,
       estimated_output_tokens: estimated_output_tokens,
       estimated_cost_usd: Float.round(total_cost, 6),
       confidence: if(Map.has_key?(@model_pricing, config.model), do: :high, else: :low)
     }}
  end

  ## Private Implementation

  defp validate_required_fields(config) do
    required_fields = [:backend_type, :model, :api_key]
    missing_fields = Enum.filter(required_fields, &(not Map.has_key?(config, &1)))

    case missing_fields do
      [] -> :ok
      fields -> {:error, {:missing_required_fields, fields}}
    end
  end

  defp validate_api_key(%{api_key: api_key}) when is_binary(api_key) do
    if String.starts_with?(api_key, "sk-") and String.length(api_key) > 20 do
      :ok
    else
      {:error,
       {:invalid_api_key_format,
        "API key should start with 'sk-' and be longer than 20 characters"}}
    end
  end

  defp validate_api_key(_config), do: {:error, :missing_api_key}

  defp validate_model(%{model: model}) when is_binary(model) and model != "" do
    unless Map.has_key?(@model_pricing, model) do
      Logger.warning("Unknown OpenAI model, proceeding anyway", model: model)
    end

    :ok
  end

  defp validate_model(config), do: {:error, {:invalid_model, Map.get(config, :model)}}

  defp validate_optional_fields(config) do
    with :ok <- validate_timeout(config),
         :ok <- validate_temperature(config) do
      validate_max_tokens(config)
    end
  end

  defp validate_timeout(%{timeout: timeout}) when is_integer(timeout) and timeout > 0, do: :ok
  defp validate_timeout(%{timeout: timeout}), do: {:error, {:invalid_timeout, timeout}}
  defp validate_timeout(_config), do: :ok

  defp validate_temperature(%{temperature: temp})
       when is_number(temp) and temp >= 0 and temp <= 2,
       do: :ok

  defp validate_temperature(%{temperature: temp}), do: {:error, {:invalid_temperature, temp}}
  defp validate_temperature(_config), do: :ok

  defp validate_max_tokens(%{max_tokens: tokens}) when is_integer(tokens) and tokens > 0, do: :ok
  defp validate_max_tokens(%{max_tokens: tokens}), do: {:error, {:invalid_max_tokens, tokens}}
  defp validate_max_tokens(_config), do: :ok

  defp merge_default_config(config) do
    Map.merge(@default_config, config)
  end

  defp build_request_body(prompt, context, config) do
    with {:ok, messages} <- format_messages(prompt) do
      body =
        %{
          model: config.model,
          messages: messages,
          max_tokens: Map.get(context, :max_tokens, config.max_tokens),
          temperature: Map.get(context, :temperature, config.temperature)
        }
        |> maybe_add_functions(context)
        |> maybe_add_function_call(context)
        |> maybe_add_presence_penalty(context)
        |> maybe_add_frequency_penalty(context)
        |> maybe_add_top_p(context)
        |> maybe_add_stop(context)

      {:ok, body}
    end
  end

  defp format_messages(prompt) when is_binary(prompt), do: {:ok, [user_message(prompt)]}

  defp format_messages(messages) when is_list(messages) do
    messages
    |> Enum.reduce_while({:ok, []}, fn message, {:ok, acc} ->
      case format_single_message(message) do
        {:ok, formatted} -> {:cont, {:ok, [formatted | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, formatted} -> {:ok, Enum.reverse(formatted)}
      error -> error
    end
  end

  defp format_messages(prompt), do: {:error, {:invalid_prompt, prompt}}

  defp format_single_message(%{role: role, content: content}),
    do: format_role_message(role, content)

  defp format_single_message(%{"role" => role, "content" => content}),
    do: format_role_message(role, content)

  defp format_single_message(%{type: "text", text: text}), do: {:ok, user_message(text)}

  defp format_single_message(%{type: "image_url", image_url: image_url}) do
    {:ok, %{role: "user", content: [%{type: "image_url", image_url: image_url}]}}
  end

  defp format_single_message(message) when is_binary(message), do: {:ok, user_message(message)}
  defp format_single_message(message), do: {:error, {:invalid_message, message}}

  defp format_role_message(role, content) when role in @roles,
    do: {:ok, %{role: role, content: content}}

  defp format_role_message(role, content) when is_atom(role) and not is_nil(role),
    do: format_role_message(Atom.to_string(role), content)

  defp format_role_message(role, _content), do: {:error, {:invalid_role, role}}

  defp user_message(content), do: %{role: "user", content: content}

  defp maybe_add_functions(body, %{functions: functions}) when is_list(functions) do
    Map.put(body, :functions, functions)
  end

  defp maybe_add_functions(body, _context), do: body

  defp maybe_add_function_call(body, %{function_call: function_call}) do
    Map.put(body, :function_call, function_call)
  end

  defp maybe_add_function_call(body, _context), do: body

  defp maybe_add_presence_penalty(body, %{presence_penalty: penalty})
       when is_number(penalty) and penalty >= -2 and penalty <= 2 do
    Map.put(body, :presence_penalty, penalty)
  end

  defp maybe_add_presence_penalty(body, _context), do: body

  defp maybe_add_frequency_penalty(body, %{frequency_penalty: penalty})
       when is_number(penalty) and penalty >= -2 and penalty <= 2 do
    Map.put(body, :frequency_penalty, penalty)
  end

  defp maybe_add_frequency_penalty(body, _context), do: body

  defp maybe_add_top_p(body, %{top_p: top_p})
       when is_number(top_p) and top_p > 0 and top_p <= 1 do
    Map.put(body, :top_p, top_p)
  end

  defp maybe_add_top_p(body, _context), do: body

  defp maybe_add_stop(body, %{stop: stop}) when is_list(stop) or is_binary(stop) do
    Map.put(body, :stop, stop)
  end

  defp maybe_add_stop(body, _context), do: body

  defp post(config, endpoint, body) do
    HTTP.request(config, method: :post, url: endpoint, json: body, headers: headers(config))
  end

  defp headers(config) do
    base_headers = [
      {"authorization", "Bearer #{config.api_key}"},
      {"user-agent", "Sig-LLM-Client/1.0"}
    ]

    case Map.get(config, :organization) do
      organization when is_binary(organization) ->
        [{"openai-organization", organization} | base_headers]

      _none ->
        base_headers
    end
  end

  defp handle_completion(200, %{"choices" => [choice | _]} = body, config, started_at) do
    usage = if is_map(body["usage"]), do: body["usage"], else: %{}
    prompt_tokens = integer(usage, "prompt_tokens")
    completion_tokens = integer(usage, "completion_tokens")
    raw_finish_reason = choice["finish_reason"]

    {:ok,
     %{
       content: message_content(choice),
       backend: :openai,
       model: config.model,
       metadata: %{
         model: config.model,
         tokens_used: integer(usage, "total_tokens"),
         prompt_tokens: prompt_tokens,
         completion_tokens: completion_tokens,
         input_tokens: prompt_tokens,
         output_tokens: completion_tokens,
         processing_time_ms: System.monotonic_time(:millisecond) - started_at,
         finish_reason: Map.get(@finish_reasons, raw_finish_reason, :unknown),
         estimated_cost_usd: usage_cost(config.model, prompt_tokens, completion_tokens),
         provider_metadata: %{
           openai_response_id: body["id"],
           openai_model: body["model"],
           openai_created: body["created"],
           openai_finish_reason: raw_finish_reason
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

  defp usage_cost(model, prompt_tokens, completion_tokens) do
    case Map.fetch(@model_pricing, model) do
      {:ok, pricing} ->
        Float.round(
          (prompt_tokens * pricing.input + completion_tokens * pricing.output) / 1000,
          8
        )

      :error ->
        nil
    end
  end

  defp api_error(status, %{"error" => %{} = error_info} = body, config) do
    error_type = categorize_api_error(status, error_info)

    Logger.warning("OpenAI API error",
      status: status,
      error_type: inspect(error_type),
      message: error_info["message"]
    )

    emit_telemetry(:api_error, config, %{
      status: status,
      error_type: error_type,
      error_code: error_info["code"],
      error_message: error_info["message"],
      request_id: error_info["request_id"] || body["request_id"]
    })

    {:error, error_type}
  end

  defp api_error(status, body, _config), do: {:error, {:api_error, status, body}}

  defp categorize_api_error(_status, %{"code" => "model_not_found"}), do: :model_not_found
  defp categorize_api_error(401, _error_info), do: :invalid_api_key
  defp categorize_api_error(403, _error_info), do: :insufficient_quota

  defp categorize_api_error(429, error_info) do
    if "insufficient_quota" in [error_info["type"], error_info["code"]],
      do: :quota_exceeded,
      else: :rate_limit_exceeded
  end

  defp categorize_api_error(400, _error_info), do: :invalid_request

  defp categorize_api_error(status, _error_info) when status in [500, 502, 503],
    do: :service_unavailable

  defp categorize_api_error(status, _error_info), do: {:unknown_api_error, status}

  defp fetch_models(config) do
    case HTTP.request(config, method: :get, url: @models_endpoint, headers: headers(config)) do
      {:ok, 200, %{"data" => models}} when is_list(models) -> {:ok, models}
      {:ok, 200, body} -> {:error, {:unexpected_response_format, body}}
      {:ok, status, body} -> api_error(status, body, config)
      {:error, _reason} = error -> error
    end
  end

  defp parse_model_info(model_data) do
    model_data
    |> Map.get("id", "unknown")
    |> build_model_info()
    |> Map.put(:provider_metadata, %{
      openai_owned_by: model_data["owned_by"],
      openai_created: model_data["created"]
    })
  end

  defp build_model_info(model_id) do
    pricing = Map.get(@model_pricing, model_id, %{input: 0, output: 0})

    %{
      name: model_id,
      provider: :openai,
      max_tokens: get_max_tokens_for_model(model_id),
      context_window: get_context_window_for_model(model_id),
      supports_streaming: true,
      supports_functions: supports_functions?(model_id),
      supports_vision: supports_vision?(model_id),
      cost_per_input_token: pricing.input / 1000,
      cost_per_output_token: pricing.output / 1000,
      capabilities: get_model_capabilities(model_id),
      version: get_model_version(model_id),
      last_updated: DateTime.utc_now()
    }
  end

  # Model capability helper functions
  defp get_max_tokens_for_model("gpt-4-32k" <> _), do: 32_768
  defp get_max_tokens_for_model("gpt-4" <> _), do: 8192
  defp get_max_tokens_for_model("gpt-3.5-turbo-16k" <> _), do: 16_385
  defp get_max_tokens_for_model("gpt-3.5-turbo" <> _), do: 4097
  defp get_max_tokens_for_model(_model), do: 4097

  defp get_context_window_for_model("gpt-4-32k" <> _), do: 32_768
  defp get_context_window_for_model("gpt-4-1106-preview"), do: 128_000
  defp get_context_window_for_model("gpt-4-0125-preview"), do: 128_000
  defp get_context_window_for_model("gpt-4-turbo-preview"), do: 128_000
  defp get_context_window_for_model("gpt-4" <> _), do: 8192
  defp get_context_window_for_model("gpt-3.5-turbo-16k" <> _), do: 16_385
  defp get_context_window_for_model("gpt-3.5-turbo" <> _), do: 4097
  defp get_context_window_for_model(_model), do: 4097

  defp supports_functions?("gpt-4" <> _), do: true
  defp supports_functions?("gpt-3.5-turbo" <> _), do: true
  defp supports_functions?(_model), do: false

  defp supports_vision?("gpt-4-vision-preview"), do: true
  defp supports_vision?(_model), do: false

  defp get_model_capabilities(model) do
    base_capabilities = [:text_generation, :conversation]

    capabilities =
      if supports_functions?(model) do
        [:function_calling | base_capabilities]
      else
        base_capabilities
      end

    if supports_vision?(model) do
      [:vision | capabilities]
    else
      capabilities
    end
  end

  defp get_model_version(model) do
    case model do
      "gpt-4-0613" -> "0613"
      "gpt-4-32k-0613" -> "32k-0613"
      "gpt-4-1106-preview" -> "1106-preview"
      "gpt-4-0125-preview" -> "0125-preview"
      "gpt-4-vision-preview" -> "vision-preview"
      "gpt-3.5-turbo-0613" -> "0613"
      "gpt-3.5-turbo-16k-0613" -> "16k-0613"
      _ -> "latest"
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
  defp estimate_single_message_tokens(%{text: text}), do: estimate_tokens(text)
  defp estimate_single_message_tokens(message), do: estimate_tokens(message)

  defp emit_telemetry(event, config, metadata) do
    :telemetry.execute(
      [:sig, :llm, :openai, event],
      %{timestamp: System.monotonic_time()},
      Map.merge(metadata, %{backend_type: :openai, model: Map.get(config, :model, "unknown")})
    )
  end
end
