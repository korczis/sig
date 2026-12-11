defmodule Sig.LLM.Impl.AnthropicBackend do
  @moduledoc """
  Anthropic backend implementation for the Sig LLM client system.

  It talks to the Claude API through `Sig.LLM.HTTP` with the `anthropic-version: 2023-06-01`
  header, and implements the `Sig.LLM.Protocol`: `POST /v1/messages` for responses and
  `GET /v1/models` for the models the API key can use.

  ## Configuration

      %{
        backend_type: :anthropic,
        model: "claude-sonnet-5-5",
        api_key: System.get_env("ANTHROPIC_API_KEY"),
        base_url: "https://api.anthropic.com",   # default
        timeout: 60_000                          # default, ms
      }

  `validate_config/1` requires `:backend_type`, `:model` and an `:api_key` that starts with
  `sk-ant-`, and fills in the defaults.

  ## Models

  The current models, with their prices per million tokens:

  | Model               | Input  | Output | Context | Max output |
  |---------------------|--------|--------|---------|------------|
  | `claude-opus-5-5`   | $4.00  | $20.00 | 1M      | 128K       |
  | `claude-sonnet-5-5` | $2.00  | $10.00 | 1M      | 128K       |
  | `claude-haiku-5-5`  | $0.10  | $0.50  | 1M      | 128K       |

  Claude Haiku 5.5 costs $0.50 / $2.50 for a prompt above 100K tokens. `list_models/1` and
  `get_model_info/1` read the models API, so they also show models outside this table;
  those carry no price (`nil`).

  ## Requests

      {:ok, response} =
        AnthropicBackend.generate_response(config, "Explain quantum computing", %{
          max_tokens: 500
        })

  A prompt is a string or a list of messages: `user` and `assistant` messages are sent as
  the conversation, a `system` message as the system prompt (string or atom keys; an
  `%{type: "image", image_url: url}` part becomes an image block). The context may carry
  `:max_tokens`, `:tools` and `:stop` (or `:stop_sequences`).

  `temperature`, `top_p` and `top_k` are never sent: Claude Opus 5.5 rejects them, and
  Claude Sonnet 5.5 and Claude Haiku 5.5 reject any value other than the default.

  The response joins the text blocks of the answer and carries the token usage the API
  reports, the measured `processing_time_ms`, the cost of that usage at the model's price
  (`estimated_cost_usd`, `nil` for a model without a known price) and the finish reason:
  `end_turn` and `stop_sequence` → `:stop`, `max_tokens` → `:length`, `refusal` →
  `:content_filter`, `tool_use` → `:tool_calls`, anything else `:unknown`. The API's own
  stop reason and the content blocks are in `provider_metadata`.

  ## Errors

  By the API's error type: `invalid_request_error` → `:invalid_request`,
  `authentication_error` → `:invalid_api_key`, `billing_error` → `:insufficient_quota`,
  `permission_error` → `:permission_denied`, `not_found_error` → `:model_not_found`,
  `request_too_large` → `:request_too_large`, `rate_limit_error` → `:rate_limit_exceeded`,
  `api_error`, `timeout_error` and `overloaded_error` → `:service_unavailable`; any other
  type → `{:unknown_api_error, status}`. A body without an `error` object →
  `{:api_error, status, body}`; a failed connection → `{:network_error, reason}`.

  ## Telemetry

  `[:sig, :llm, :anthropic, event]` with `event` one of `:request_start`, `:request_stop`,
  `:api_error` and `:error`.
  """

  @behaviour Sig.LLM.Protocol

  alias Sig.LLM.HTTP

  require Logger

  # Anthropic API constants
  @base_url "https://api.anthropic.com"
  @messages_endpoint "/v1/messages"
  @models_endpoint "/v1/models"
  @api_version "2023-06-01"

  # Prices in USD per million tokens, with the higher price of a long prompt where the
  # model has one
  @model_pricing %{
    "claude-opus-5-5" => %{input: 4.0, output: 20.0},
    "claude-sonnet-5-5" => %{input: 2.0, output: 10.0},
    "claude-haiku-5-5" => %{
      input: 0.10,
      output: 0.50,
      long_prompt: %{above: 100_000, input: 0.50, output: 2.50}
    }
  }

  @context_window 1_000_000
  @max_output_tokens 128_000

  @stop_reasons %{
    "end_turn" => :stop,
    "stop_sequence" => :stop,
    "max_tokens" => :length,
    "refusal" => :content_filter,
    "tool_use" => :tool_calls
  }

  @error_types %{
    "invalid_request_error" => :invalid_request,
    "authentication_error" => :invalid_api_key,
    "billing_error" => :insufficient_quota,
    "permission_error" => :permission_denied,
    "not_found_error" => :model_not_found,
    "request_too_large" => :request_too_large,
    "rate_limit_error" => :rate_limit_exceeded,
    "api_error" => :service_unavailable,
    "timeout_error" => :service_unavailable,
    "overloaded_error" => :service_unavailable
  }

  # Default configuration
  @default_config %{
    base_url: @base_url,
    timeout: 60_000,
    max_retries: 3,
    retry_delay: 1000,
    max_tokens: 1000
  }

  ## Protocol Implementation

  @impl true
  def generate_response(config, prompt, context \\ %{}) do
    started_at = System.monotonic_time(:millisecond)
    emit_telemetry(:request_start, config, %{prompt_length: estimate_tokens(prompt)})

    with {:ok, config} <- validate_config(config),
         {:ok, body} <- build_request_body(prompt, context, config),
         {:ok, status, response_body} <- request(config, :post, @messages_endpoint, json: body),
         {:ok, response} <- handle_message(status, response_body, config, started_at) do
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
    with {:ok, config} <- validate_config(config),
         {:ok, model_data} <- fetch_model(config, config.model) do
      {:ok, build_model_info(model_data)}
    end
  end

  @impl true
  def list_models(config) do
    with {:ok, config} <- validate_config(config),
         {:ok, models} <- fetch_models(config) do
      {:ok, Enum.map(models, &build_model_info/1)}
    end
  end

  @impl true
  def estimate_cost(config, prompt, context) do
    input_tokens = estimate_tokens(prompt)
    max_tokens = Map.get(context, :max_tokens, @default_config.max_tokens)
    estimated_output_tokens = min(max_tokens, round(input_tokens * 1.2))

    # Add tool use overhead if applicable
    overhead = if Map.has_key?(context, :tools), do: 1.1, else: 1.0

    estimated_cost =
      case usage_cost(config.model, input_tokens, estimated_output_tokens) do
        nil -> 0.0
        cost -> Float.round(cost * overhead, 6)
      end

    {:ok,
     %{
       estimated_input_tokens: input_tokens,
       estimated_output_tokens: estimated_output_tokens,
       estimated_cost_usd: estimated_cost,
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
    if String.starts_with?(api_key, "sk-ant-") and String.length(api_key) > 20 do
      :ok
    else
      {:error,
       {:invalid_api_key_format,
        "API key should start with 'sk-ant-' and be longer than 20 characters"}}
    end
  end

  defp validate_api_key(_config), do: {:error, :missing_api_key}

  defp validate_model(%{model: model}) when is_binary(model) and model != "" do
    unless Map.has_key?(@model_pricing, model) do
      Logger.warning("Unknown Anthropic model, proceeding anyway", model: model)
    end

    :ok
  end

  defp validate_model(config), do: {:error, {:invalid_model, Map.get(config, :model)}}

  defp validate_optional_fields(config) do
    with :ok <- validate_timeout(config) do
      validate_max_tokens(config)
    end
  end

  defp validate_timeout(%{timeout: timeout}) when is_integer(timeout) and timeout > 0, do: :ok
  defp validate_timeout(%{timeout: timeout}), do: {:error, {:invalid_timeout, timeout}}
  defp validate_timeout(_config), do: :ok

  defp validate_max_tokens(%{max_tokens: tokens})
       when is_integer(tokens) and tokens > 0 and tokens <= @max_output_tokens,
       do: :ok

  defp validate_max_tokens(%{max_tokens: tokens}), do: {:error, {:invalid_max_tokens, tokens}}
  defp validate_max_tokens(_config), do: :ok

  defp merge_default_config(config) do
    Map.merge(@default_config, config)
  end

  defp build_request_body(prompt, context, config) do
    with {:ok, system, messages} <- format_messages(prompt) do
      body =
        %{
          model: config.model,
          max_tokens: Map.get(context, :max_tokens, config.max_tokens),
          messages: messages
        }
        |> maybe_put(:system, system)
        |> maybe_put(:tools, list_or_nil(context[:tools]))
        |> maybe_put(:stop_sequences, list_or_nil(context[:stop] || context[:stop_sequences]))

      {:ok, body}
    end
  end

  defp maybe_put(body, _key, nil), do: body
  defp maybe_put(body, key, value), do: Map.put(body, key, value)

  defp list_or_nil(value) when is_list(value), do: value
  defp list_or_nil(_value), do: nil

  defp format_messages(prompt) when is_binary(prompt),
    do: {:ok, nil, [%{role: "user", content: prompt}]}

  defp format_messages(messages) when is_list(messages) do
    {system_messages, conversation} = Enum.split_with(messages, &(role(&1) == "system"))

    system =
      case Enum.map(system_messages, &content/1) do
        [] -> nil
        contents -> Enum.join(contents, "\n\n")
      end

    conversation
    |> Enum.reduce_while({:ok, []}, fn message, {:ok, acc} ->
      case format_single_message(message) do
        {:ok, formatted} -> {:cont, {:ok, [formatted | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, formatted} -> {:ok, system, Enum.reverse(formatted)}
      error -> error
    end
  end

  defp format_messages(prompt), do: {:error, {:invalid_prompt, prompt}}

  defp role(%{role: role}), do: to_string(role)
  defp role(%{"role" => role}), do: role
  defp role(_message), do: nil

  defp content(%{content: content}), do: content
  defp content(%{"content" => content}), do: content
  defp content(_message), do: nil

  defp format_single_message(%{type: "image", image_url: image_url}) do
    {:ok, %{role: "user", content: [%{type: "image", source: parse_image_source(image_url)}]}}
  end

  defp format_single_message(%{type: "text", text: text}),
    do: {:ok, %{role: "user", content: text}}

  defp format_single_message(message) when is_binary(message),
    do: {:ok, %{role: "user", content: message}}

  defp format_single_message(message) when is_map(message) do
    case {role(message), content(message)} do
      {role, content} when role in ["user", "assistant"] and not is_nil(content) ->
        {:ok, %{role: role, content: content}}

      _invalid ->
        {:error, {:invalid_message, message}}
    end
  end

  defp format_single_message(message), do: {:error, {:invalid_message, message}}

  # A base64 data URL (data:<media type>;base64,<data>) is sent as base64 data, any other
  # URL as a URL for the API to fetch
  defp parse_image_source("data:" <> data_url = url) do
    case String.split(data_url, ";base64,", parts: 2) do
      [media_type, data] -> %{type: "base64", media_type: media_type, data: data}
      [_not_base64] -> %{type: "url", url: url}
    end
  end

  defp parse_image_source(%{url: url}), do: parse_image_source(url)
  defp parse_image_source(url) when is_binary(url), do: %{type: "url", url: url}

  defp request(config, method, endpoint, options \\ []) do
    headers = [
      {"x-api-key", config.api_key},
      {"anthropic-version", @api_version},
      {"user-agent", "Sig-LLM-Client/1.0"}
    ]

    HTTP.request(config, [method: method, url: endpoint, headers: headers] ++ options)
  end

  defp handle_message(200, %{"content" => blocks} = body, config, started_at)
       when is_list(blocks) do
    usage = if is_map(body["usage"]), do: body["usage"], else: %{}
    input_tokens = integer(usage, "input_tokens")
    output_tokens = integer(usage, "output_tokens")

    text =
      blocks
      |> Enum.filter(&(&1["type"] == "text"))
      |> Enum.map_join("\n", & &1["text"])

    {:ok,
     %{
       content: text,
       backend: :anthropic,
       model: config.model,
       metadata: %{
         model: config.model,
         tokens_used: input_tokens + output_tokens,
         prompt_tokens: input_tokens,
         completion_tokens: output_tokens,
         input_tokens: input_tokens,
         output_tokens: output_tokens,
         processing_time_ms: System.monotonic_time(:millisecond) - started_at,
         finish_reason: Map.get(@stop_reasons, body["stop_reason"], :unknown),
         estimated_cost_usd: usage_cost(config.model, input_tokens, output_tokens),
         provider_metadata: %{
           anthropic_response_id: body["id"],
           anthropic_model: body["model"],
           anthropic_stop_reason: body["stop_reason"],
           anthropic_content_blocks: blocks,
           anthropic_usage: usage
         }
       }
     }}
  end

  defp handle_message(200, body, _config, _started_at),
    do: {:error, {:unexpected_response_format, body}}

  defp handle_message(status, body, config, _started_at), do: api_error(status, body, config)

  defp integer(map, key) do
    case map[key] do
      value when is_integer(value) -> value
      _ -> 0
    end
  end

  defp usage_cost(model, input_tokens, output_tokens) do
    case Map.fetch(@model_pricing, model) do
      {:ok, pricing} ->
        price = price_for_prompt(pricing, input_tokens)
        Float.round((input_tokens * price.input + output_tokens * price.output) / 1_000_000, 8)

      :error ->
        nil
    end
  end

  defp price_for_prompt(%{long_prompt: %{above: above} = long_prompt}, input_tokens)
       when input_tokens > above,
       do: long_prompt

  defp price_for_prompt(pricing, _input_tokens), do: pricing

  defp api_error(status, %{"error" => %{} = error_info} = body, config) do
    error_type = Map.get(@error_types, error_info["type"], {:unknown_api_error, status})

    Logger.warning("Anthropic API error",
      status: status,
      error_type: inspect(error_type),
      message: error_info["message"]
    )

    emit_telemetry(:api_error, config, %{
      status: status,
      error_type: error_type,
      error_message: error_info["message"],
      request_id: body["request_id"]
    })

    {:error, error_type}
  end

  defp api_error(status, body, _config), do: {:error, {:api_error, status, body}}

  defp fetch_models(config) do
    case request(config, :get, @models_endpoint, params: [limit: 1000]) do
      {:ok, 200, %{"data" => models}} when is_list(models) -> {:ok, models}
      {:ok, 200, body} -> {:error, {:unexpected_response_format, body}}
      {:ok, status, body} -> api_error(status, body, config)
      {:error, _reason} = error -> error
    end
  end

  defp fetch_model(config, model) do
    case request(config, :get, "#{@models_endpoint}/#{URI.encode(model)}") do
      {:ok, 200, %{"id" => _id} = model_data} -> {:ok, model_data}
      {:ok, 200, body} -> {:error, {:unexpected_response_format, body}}
      {:ok, status, body} -> api_error(status, body, config)
      {:error, _reason} = error -> error
    end
  end

  defp build_model_info(model_data) do
    model_id = model_data["id"]
    pricing = Map.get(@model_pricing, model_id)
    vision? = get_in(model_data, ["capabilities", "image_input", "supported"]) == true

    %{
      name: model_id,
      display_name: model_data["display_name"],
      provider: :anthropic,
      max_tokens: model_data["max_tokens"] || @max_output_tokens,
      context_window: model_data["max_input_tokens"] || @context_window,
      supports_streaming: true,
      supports_functions: true,
      supports_vision: vision?,
      cost_per_input_token: pricing && pricing.input / 1_000_000,
      cost_per_output_token: pricing && pricing.output / 1_000_000,
      capabilities:
        if(vision?, do: [:vision], else: []) ++ [:tool_use, :text_generation, :conversation],
      version: model_data["created_at"],
      last_updated: parse_created_at(model_data["created_at"])
    }
  end

  defp parse_created_at(created_at) when is_binary(created_at) do
    case DateTime.from_iso8601(created_at) do
      {:ok, datetime, _offset} -> datetime
      {:error, _reason} -> nil
    end
  end

  defp parse_created_at(_created_at), do: nil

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
      [:sig, :llm, :anthropic, event],
      %{timestamp: System.monotonic_time()},
      Map.merge(metadata, %{backend_type: :anthropic, model: Map.get(config, :model, "unknown")})
    )
  end
end
