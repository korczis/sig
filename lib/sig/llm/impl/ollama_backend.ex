defmodule Sig.LLM.Impl.OllamaBackend do
  @moduledoc """
  Ollama backend implementation for the Sig LLM client system.

  It talks to a local Ollama server through `Sig.LLM.HTTP` and implements the
  `Sig.LLM.Protocol`: `POST /api/generate` for a string prompt, `POST /api/chat` for a list
  of messages, `GET /api/tags` for the installed models, `POST /api/show` for one model and
  `POST /api/pull` to install one. Inference is local: no API key, and nothing leaves the
  machine.

  ## Configuration

      %{
        backend_type: :ollama,
        model: "llama3.1:8b",
        base_url: "http://localhost:11434",   # default
        timeout: 120_000,                     # default, ms: local inference is slow
        auto_pull_models: true                # default: pull a model the server lacks
      }

  `validate_config/1` requires `:backend_type` and a non-empty `:model`, checks that a
  given `:base_url` is an `http://` or `https://` URL, and fills in the defaults.

  ## Requests

      {:ok, response} =
        OllamaBackend.generate_response(config, "Write a creative story", %{
          temperature: 0.9,
          top_p: 0.9,
          top_k: 40,
          repeat_penalty: 1.1,
          seed: 12_345,
          max_tokens: 500
        })

  Generation parameters go into Ollama's `options`: `:temperature`, `:top_p`, `:top_k`,
  `:repeat_penalty`, `:seed`, `:stop`, and `:num_predict` (or `:max_tokens`), each from the
  context or else from the config. A `:context` list (the token context a previous
  `/api/generate` answer returned in `provider_metadata.ollama_context`) continues that
  conversation.

  The response is read whole: the request asks for `stream: false`, and
  `Sig.LLM.Client.generate_stream/2` hands the response on as a single chunk. It carries the
  token counts Ollama reports (`prompt_eval_count`, `eval_count`), the measured
  `processing_time_ms`, an estimate of the local compute cost (`estimated_cost_usd`), the
  finish reason (`:stop`, `:length`, or `:unknown` with Ollama's `done_reason` in
  `provider_metadata`) and Ollama's timings.

  With `auto_pull_models`, a model the server does not have (`/api/show` answers `404`) is
  pulled before the request.

  ## Errors

  - a refused connection → `:connection_refused` (`health_check/1`:
    `{:error, :ollama_not_accessible}`)
  - `404` naming a model → `:model_not_found`; other `404` → `:not_found`
  - `400` → `:invalid_request`
  - `500`, `502`, `503` → `:service_unavailable` (`health_check/1`:
    `{:error, :ollama_not_running}`)
  - any other status → `{:unknown_api_error, status}`
  - a body without an `error` → `{:api_error, status, body}`
  - another failed connection → `{:network_error, reason}`

  ## Telemetry

  `[:sig, :llm, :ollama, event]` with `event` one of `:request_start`, `:request_stop`,
  `:model_pull_start`, `:model_pull_complete`, `:api_error` and `:error`.
  """

  @behaviour Sig.LLM.Protocol

  alias Sig.LLM.HTTP

  require Logger

  # Ollama API constants
  @default_base_url "http://localhost:11434"
  @generate_endpoint "/api/generate"
  @chat_endpoint "/api/chat"
  @tags_endpoint "/api/tags"
  @pull_endpoint "/api/pull"
  @show_endpoint "/api/show"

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

  # Context or config keys, and the Ollama option each one sets
  @generation_options [
    temperature: :temperature,
    top_p: :top_p,
    top_k: :top_k,
    repeat_penalty: :repeat_penalty,
    seed: :seed,
    stop: :stop,
    num_predict: :num_predict,
    max_tokens: :num_predict
  ]

  # Default configuration
  @default_config %{
    base_url: @default_base_url,
    timeout: 120_000,
    max_retries: 3,
    retry_delay: 2000,
    auto_pull_models: true,
    temperature: 0.7,
    max_tokens: 1000
  }

  ## Protocol Implementation

  @impl true
  def generate_response(config, prompt, context \\ %{}) do
    started_at = System.monotonic_time(:millisecond)
    emit_telemetry(:request_start, config, %{prompt_length: estimate_tokens(prompt)})

    with {:ok, config} <- validate_config(config),
         {:ok, endpoint, body} <- build_request_body(prompt, context, config),
         :ok <- ensure_model_available(config),
         {:ok, status, response_body} <- request(config, :post, endpoint, body),
         {:ok, response} <- handle_generation(status, response_body, config, started_at) do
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
      {:error, :service_unavailable} -> {:error, :ollama_not_running}
      {:error, :connection_refused} -> {:error, :ollama_not_accessible}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def get_model_info(config) do
    with {:ok, config} <- validate_config(config),
         {:ok, model_data} <- show_model(config, config.model) do
      {:ok, parse_model_info(model_data, config.model)}
    end
  end

  @impl true
  def list_models(config) do
    with {:ok, config} <- validate_config(config),
         {:ok, models} <- fetch_models(config) do
      {:ok, Enum.map(models, &parse_model_info_from_tags/1)}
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

  ## Public API Extensions (Ollama-specific)

  @doc """
  Pull a model from the Ollama registry and wait until it is installed.

  ## Returns

  - `{:ok, %{status: "success"}}` - the model is installed
  - `{:error, reason}` - the configuration is invalid or the pull failed
  """
  def pull_model(config, model_name) do
    with {:ok, config} <- validate_config(config) do
      emit_telemetry(:model_pull_start, config, %{model: model_name})

      # Pulling downloads gigabytes: wait at least 10 minutes
      pull_config = %{config | timeout: max(config.timeout * 5, 600_000)}
      body = %{model: model_name, stream: false}

      result =
        case request(pull_config, :post, @pull_endpoint, body) do
          {:ok, 200, %{"status" => status}} -> {:ok, %{status: status}}
          {:ok, status, response_body} -> api_error(status, response_body, config)
          {:error, _reason} = error -> error
        end

      emit_telemetry(:model_pull_complete, config, %{model: model_name, result: result})
      result
    end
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

  defp ensure_model_available(%{auto_pull_models: true} = config) do
    case show_model(config, config.model) do
      {:ok, _model_data} ->
        :ok

      {:error, :model_not_found} ->
        Logger.info("Model not found locally, attempting to pull", model: config.model)

        with {:ok, _pulled} <- pull_model(config, config.model), do: :ok

      {:error, _reason} = error ->
        error
    end
  end

  defp ensure_model_available(_config), do: :ok

  defp build_request_body(prompt, context, config) when is_binary(prompt) do
    body =
      %{model: config.model, prompt: prompt, stream: false}
      |> put_options(context, config)
      |> maybe_put_context(context)

    {:ok, @generate_endpoint, body}
  end

  defp build_request_body(messages, context, config) when is_list(messages) do
    with {:ok, formatted} <- format_chat_messages(messages) do
      body =
        put_options(%{model: config.model, messages: formatted, stream: false}, context, config)

      {:ok, @chat_endpoint, body}
    end
  end

  defp build_request_body(prompt, _context, _config), do: {:error, {:invalid_prompt, prompt}}

  defp format_chat_messages(messages) do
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

  defp format_single_chat_message(%{role: role, content: content}),
    do: {:ok, %{role: to_string(role), content: content}}

  defp format_single_chat_message(%{"role" => role, "content" => content}),
    do: {:ok, %{role: role, content: content}}

  defp format_single_chat_message(message) when is_binary(message),
    do: {:ok, %{role: "user", content: message}}

  defp format_single_chat_message(message), do: {:error, {:invalid_message, message}}

  # Each option comes from the context, else from the config; the first key that sets an
  # option wins (`:num_predict` before `:max_tokens`).
  defp put_options(body, context, config) do
    options =
      Enum.reduce(@generation_options, %{}, fn {key, option}, acc ->
        case Map.get(context, key, Map.get(config, key)) do
          nil -> acc
          value -> Map.put_new(acc, option, value)
        end
      end)

    Map.put(body, :options, options)
  end

  defp maybe_put_context(body, %{context: context}) when is_list(context),
    do: Map.put(body, :context, context)

  defp maybe_put_context(body, _context), do: body

  defp request(config, method, endpoint, body \\ nil) do
    options = [method: method, url: endpoint, headers: [{"user-agent", "Sig-LLM-Client/1.0"}]]
    options = if body, do: Keyword.put(options, :json, body), else: options

    case HTTP.request(config, options) do
      {:error, {:network_error, :econnrefused}} -> {:error, :connection_refused}
      result -> result
    end
  end

  defp handle_generation(200, %{} = data, config, started_at) do
    case data do
      %{"response" => content} when is_binary(content) ->
        {:ok, build_response(content, data, config, started_at)}

      %{"message" => %{"content" => content}} when is_binary(content) ->
        {:ok, build_response(content, data, config, started_at)}

      _other ->
        {:error, {:unexpected_response_format, data}}
    end
  end

  defp handle_generation(200, body, _config, _started_at),
    do: {:error, {:unexpected_response_format, body}}

  defp handle_generation(status, body, config, _started_at), do: api_error(status, body, config)

  defp build_response(content, data, config, started_at) do
    input_tokens = integer(data, "prompt_eval_count")
    output_tokens = integer(data, "eval_count")
    tokens_used = input_tokens + output_tokens

    %{
      content: content,
      backend: :ollama,
      model: config.model,
      metadata: %{
        model: config.model,
        tokens_used: tokens_used,
        prompt_tokens: input_tokens,
        completion_tokens: output_tokens,
        input_tokens: input_tokens,
        output_tokens: output_tokens,
        processing_time_ms: System.monotonic_time(:millisecond) - started_at,
        finish_reason: Map.get(@finish_reasons, data["done_reason"], :unknown),
        estimated_cost_usd: estimate_local_compute_cost(config.model, tokens_used),
        provider_metadata: %{
          ollama_model: data["model"],
          ollama_created_at: data["created_at"],
          ollama_done: data["done"],
          ollama_done_reason: data["done_reason"],
          ollama_context: data["context"],
          ollama_total_duration: data["total_duration"],
          ollama_load_duration: data["load_duration"],
          ollama_prompt_eval_duration: data["prompt_eval_duration"],
          ollama_eval_duration: data["eval_duration"]
        }
      }
    }
  end

  defp integer(map, key) do
    case map[key] do
      value when is_integer(value) -> value
      _ -> 0
    end
  end

  defp api_error(status, %{"error" => message}, config) do
    message = to_string(message)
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
    case request(config, :get, @tags_endpoint) do
      {:ok, 200, %{"models" => models}} when is_list(models) -> {:ok, models}
      {:ok, 200, body} -> {:error, {:unexpected_response_format, body}}
      {:ok, status, body} -> api_error(status, body, config)
      {:error, _reason} = error -> error
    end
  end

  defp show_model(config, model_name) do
    case request(config, :post, @show_endpoint, %{model: model_name}) do
      {:ok, 200, %{} = model_data} -> {:ok, model_data}
      {:ok, 200, body} -> {:error, {:unexpected_response_format, body}}
      {:ok, status, body} -> api_error(status, body, config)
      {:error, _reason} = error -> error
    end
  end

  defp parse_model_info_from_tags(model_data) do
    model_name = Map.get(model_data, "name", "unknown")
    size_bytes = Map.get(model_data, "size", 0)

    %{
      name: model_name,
      provider: :ollama,
      max_tokens: estimate_max_tokens_from_size(size_bytes),
      context_window: estimate_context_window(model_name),
      supports_streaming: true,
      supports_functions: false,
      supports_vision: supports_vision?(model_name),
      # Local model - no per-token cost
      cost_per_input_token: 0.0,
      cost_per_output_token: 0.0,
      capabilities: get_model_capabilities(model_name),
      version: extract_model_version(model_name),
      last_updated: parse_model_date(Map.get(model_data, "modified_at")),
      provider_metadata: %{
        ollama_size_bytes: size_bytes,
        ollama_digest: Map.get(model_data, "digest"),
        ollama_family: extract_model_family(model_name),
        ollama_parameter_size: extract_parameter_size(model_name)
      }
    }
  end

  defp parse_model_info(model_data, model_name) do
    %{
      name: model_name,
      provider: :ollama,
      max_tokens: 4096,
      context_window: get_context_window_from_info(model_data, model_name),
      supports_streaming: true,
      supports_functions: false,
      supports_vision: supports_vision?(model_name),
      cost_per_input_token: 0.0,
      cost_per_output_token: 0.0,
      capabilities: get_model_capabilities(model_name),
      version: extract_model_version(model_name),
      last_updated: parse_model_date(model_data["modified_at"]),
      provider_metadata: %{
        ollama_modelfile: model_data["modelfile"],
        ollama_parameters: model_data["parameters"],
        ollama_template: model_data["template"],
        ollama_details: Map.get(model_data, "details", %{})
      }
    }
  end

  # Model capability helper functions
  defp estimate_max_tokens_from_size(size_bytes) when size_bytes > 0 do
    # Rough estimation based on model size
    cond do
      # >50GB models
      size_bytes > 50_000_000_000 -> 8192
      # >25GB models
      size_bytes > 25_000_000_000 -> 4096
      # >10GB models
      size_bytes > 10_000_000_000 -> 2048
      # Smaller models
      true -> 1024
    end
  end

  defp estimate_max_tokens_from_size(_), do: 4096

  defp estimate_context_window(model_name) do
    cond do
      String.contains?(model_name, "codellama") -> 16_384
      String.contains?(model_name, "llama2") -> 4096
      String.contains?(model_name, "llama") -> 2048
      String.contains?(model_name, "mistral") -> 8192
      String.contains?(model_name, "vicuna") -> 2048
      String.contains?(model_name, "alpaca") -> 2048
      true -> 4096
    end
  end

  # `/api/show` reports the context length in `model_info` under "<architecture>.context_length"
  defp get_context_window_from_info(model_data, model_name) do
    model_info = if is_map(model_data["model_info"]), do: model_data["model_info"], else: %{}

    Enum.find_value(model_info, estimate_context_window(model_name), fn
      {key, value} when is_integer(value) ->
        if String.ends_with?(key, ".context_length"), do: value

      _entry ->
        nil
    end)
  end

  defp supports_vision?(model_name) do
    String.contains?(model_name, "vision") or String.contains?(model_name, "llava")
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
    case Regex.run(~r/:(.+)$/, model_name) do
      [_, version] -> version
      _ -> "latest"
    end
  end

  defp extract_model_family(model_name) do
    model_name
    |> String.split(":")
    |> List.first()
    |> String.split("-")
    |> List.first()
  end

  defp extract_parameter_size(model_name) do
    case Regex.run(~r/(\d+)b/, String.downcase(model_name)) do
      [_, size] -> "#{size}B"
      _ -> "unknown"
    end
  end

  defp parse_model_date(date_string) when is_binary(date_string) do
    case DateTime.from_iso8601(date_string) do
      {:ok, datetime, _} -> datetime
      {:error, _} -> nil
    end
  end

  defp parse_model_date(_), do: nil

  defp estimate_local_compute_cost(model_name, total_tokens) do
    # Estimate cost based on model size and token count
    base_cost_per_token =
      case extract_parameter_size(model_name) do
        size when size in ["70B", "65B"] -> 0.0001
        size when size in ["13B", "30B"] -> 0.00005
        size when size in ["7B", "8B"] -> 0.00002
        _ -> 0.00001
      end

    total_tokens * base_cost_per_token
  end

  defp estimate_memory_usage(model_name) do
    case extract_parameter_size(model_name) do
      size when size in ["70B", "65B"] -> 40.0
      size when size in ["13B", "30B"] -> 8.0
      size when size in ["7B", "8B"] -> 4.0
      _ -> 2.0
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

  # The event's own metadata wins: a pull names the model it pulls, not the configured one
  defp emit_telemetry(event, config, metadata) do
    :telemetry.execute(
      [:sig, :llm, :ollama, event],
      %{timestamp: System.monotonic_time()},
      Map.merge(%{backend_type: :ollama, model: Map.get(config, :model, "unknown")}, metadata)
    )
  end
end
