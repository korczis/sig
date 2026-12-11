defmodule Sig.LLM.Impl.AnthropicBackendTest do
  @moduledoc """
  The Anthropic backend against a stand-in Claude API (`Sig.LLMStub`): configuration, the
  Messages API request it sends, the response it reads, the models API, health, errors
  and cost at the current models' prices.
  """

  use ExUnit.Case, async: true

  alias Sig.LLM.Impl.AnthropicBackend
  alias Sig.LLMStub

  @moduletag :capture_log

  @api_key "sk-ant-api03-test-0123456789"
  @config %{backend_type: :anthropic, model: "claude-sonnet-5-5", api_key: @api_key}

  defp message(overrides \\ %{}) do
    Map.merge(
      %{
        "id" => "msg_01",
        "type" => "message",
        "role" => "assistant",
        "model" => "claude-sonnet-5-5",
        "content" => [%{"type" => "text", "text" => "Paris is the capital of France."}],
        "stop_reason" => "end_turn",
        "usage" => %{"input_tokens" => 1000, "output_tokens" => 500}
      },
      overrides
    )
  end

  defp model_entry(id, overrides \\ %{}) do
    Map.merge(
      %{
        "type" => "model",
        "id" => id,
        "display_name" => id,
        "created_at" => "2026-09-30T00:00:00Z",
        "max_input_tokens" => 1_000_000,
        "max_tokens" => 128_000,
        "capabilities" => %{"image_input" => %{"supported" => true}}
      },
      overrides
    )
  end

  describe "validate_config/1" do
    test "requires the backend type, the model and an Anthropic API key" do
      assert {:error, {:missing_required_fields, [:backend_type, :model, :api_key]}} =
               AnthropicBackend.validate_config(%{})

      assert {:error, :missing_api_key} =
               AnthropicBackend.validate_config(%{@config | api_key: nil})

      assert {:error, {:invalid_api_key_format, message}} =
               AnthropicBackend.validate_config(%{
                 @config
                 | api_key: "sk-openai-0123456789abcdef"
               })

      assert message =~ "sk-ant-"

      assert {:error, {:invalid_api_key_format, _}} =
               AnthropicBackend.validate_config(%{@config | api_key: "sk-ant-short"})
    end

    test "refuses an empty model, a bad timeout and max_tokens beyond 128K" do
      assert {:error, {:invalid_model, ""}} =
               AnthropicBackend.validate_config(%{@config | model: ""})

      assert {:error, {:invalid_timeout, -5}} =
               AnthropicBackend.validate_config(Map.put(@config, :timeout, -5))

      assert {:error, {:invalid_max_tokens, 200_000}} =
               AnthropicBackend.validate_config(Map.put(@config, :max_tokens, 200_000))

      assert {:error, {:invalid_max_tokens, 0}} =
               AnthropicBackend.validate_config(Map.put(@config, :max_tokens, 0))
    end

    test "fills in the defaults and accepts every current model and others" do
      assert {:ok, config} = AnthropicBackend.validate_config(@config)
      assert config.base_url == "https://api.anthropic.com"
      assert config.timeout == 60_000
      assert config.max_tokens == 1000

      for model <- ["claude-opus-5-5", "claude-haiku-5-5", "claude-haiku-4-5"] do
        assert {:ok, %{model: ^model}} =
                 AnthropicBackend.validate_config(%{@config | model: model})
      end
    end
  end

  describe "generate_response/3" do
    test "posts to the Messages API and reads the text, usage, stop reason and cost" do
      LLMStub.respond(200, message())

      assert {:ok, response} =
               AnthropicBackend.generate_response(@config, "What is the capital of France?")

      request = LLMStub.next_request()
      assert request.method == "POST"
      assert request.path == "/v1/messages"
      assert request.headers["x-api-key"] == @api_key
      assert request.headers["anthropic-version"] == "2023-06-01"

      assert request.body == %{
               "model" => "claude-sonnet-5-5",
               "max_tokens" => 1000,
               "messages" => [%{"role" => "user", "content" => "What is the capital of France?"}]
             }

      assert response.content == "Paris is the capital of France."
      assert response.backend == :anthropic
      assert response.model == "claude-sonnet-5-5"

      metadata = response.metadata
      assert metadata.input_tokens == 1000
      assert metadata.prompt_tokens == 1000
      assert metadata.output_tokens == 500
      assert metadata.completion_tokens == 500
      assert metadata.tokens_used == 1500
      assert metadata.finish_reason == :stop
      # 1000 input tokens at $2 and 500 output tokens at $10 per million
      assert metadata.estimated_cost_usd == 0.007
      assert metadata.provider_metadata.anthropic_response_id == "msg_01"
      assert metadata.provider_metadata.anthropic_stop_reason == "end_turn"

      assert metadata.provider_metadata.anthropic_usage == %{
               "input_tokens" => 1000,
               "output_tokens" => 500
             }
    end

    test "never sends sampling parameters, which the current models reject" do
      LLMStub.respond(200, message())

      context = %{temperature: 0.2, top_p: 0.9, top_k: 40, max_tokens: 50}
      assert {:ok, _response} = AnthropicBackend.generate_response(@config, "Hi", context)

      body = LLMStub.next_request().body
      assert body["max_tokens"] == 50
      refute Map.has_key?(body, "temperature")
      refute Map.has_key?(body, "top_p")
      refute Map.has_key?(body, "top_k")
    end

    test "sends the system prompt apart, the conversation, tools and stop sequences" do
      LLMStub.respond(200, message())

      messages = [
        %{role: "system", content: "You are terse."},
        %{"role" => "system", "content" => "Answer in English."},
        %{role: :user, content: "Hello"},
        %{"role" => "assistant", "content" => "Hi."},
        "What is 2 + 2?",
        %{type: "text", text: "Look at this:"}
      ]

      tools = [%{name: "calculator", description: "adds", input_schema: %{type: "object"}}]
      context = %{tools: tools, stop: ["\n\nHuman:"]}

      assert {:ok, _response} = AnthropicBackend.generate_response(@config, messages, context)

      body = LLMStub.next_request().body
      assert body["system"] == "You are terse.\n\nAnswer in English."

      assert body["messages"] == [
               %{"role" => "user", "content" => "Hello"},
               %{"role" => "assistant", "content" => "Hi."},
               %{"role" => "user", "content" => "What is 2 + 2?"},
               %{"role" => "user", "content" => "Look at this:"}
             ]

      assert body["tools"] == [
               %{
                 "name" => "calculator",
                 "description" => "adds",
                 "input_schema" => %{"type" => "object"}
               }
             ]

      assert body["stop_sequences"] == ["\n\nHuman:"]
    end

    test "takes stop sequences under either name and leaves out what is not a list" do
      LLMStub.respond(200, message())

      assert {:ok, _} =
               AnthropicBackend.generate_response(@config, "Hi", %{stop_sequences: ["END"]})

      assert LLMStub.next_request().body["stop_sequences"] == ["END"]

      assert {:ok, _} =
               AnthropicBackend.generate_response(@config, "Hi", %{stop: "END", tools: :none})

      body = LLMStub.next_request().body
      refute Map.has_key?(body, "stop_sequences")
      refute Map.has_key?(body, "tools")
    end

    test "sends images as base64 data or as a URL" do
      LLMStub.respond(200, message())

      messages = [
        %{type: "image", image_url: "data:image/png;base64,iVBORw0KGgo="},
        %{type: "image", image_url: "https://example.org/cat.jpg"},
        %{type: "image", image_url: %{url: "https://example.org/dog.webp"}},
        %{type: "image", image_url: "data:text/plain,hello"}
      ]

      assert {:ok, _response} = AnthropicBackend.generate_response(@config, messages)

      sources = Enum.map(LLMStub.next_request().body["messages"], &hd(&1["content"])["source"])

      assert sources == [
               %{"type" => "base64", "media_type" => "image/png", "data" => "iVBORw0KGgo="},
               %{"type" => "url", "url" => "https://example.org/cat.jpg"},
               %{"type" => "url", "url" => "https://example.org/dog.webp"},
               %{"type" => "url", "url" => "data:text/plain,hello"}
             ]
    end

    test "refuses a message it cannot send and a prompt of another type" do
      assert {:error, {:invalid_message, %{role: "tool", content: "x"}}} =
               AnthropicBackend.generate_response(@config, [%{role: "tool", content: "x"}])

      assert {:error, {:invalid_message, %{"role" => "user"}}} =
               AnthropicBackend.generate_response(@config, [%{"role" => "user"}])

      assert {:error, {:invalid_message, 7}} =
               AnthropicBackend.generate_response(@config, ["Hi", 7])

      assert {:error, {:invalid_prompt, %{text: "x"}}} =
               AnthropicBackend.generate_response(@config, %{text: "x"})

      LLMStub.refute_request()
    end

    test "joins the text blocks and keeps the tool calls in the provider metadata" do
      blocks = [
        %{"type" => "text", "text" => "Let me compute that."},
        %{"type" => "tool_use", "id" => "toolu_1", "name" => "calculator", "input" => %{}},
        %{"type" => "text", "text" => "Calling the calculator."}
      ]

      LLMStub.respond(200, message(%{"content" => blocks, "stop_reason" => "tool_use"}))

      assert {:ok, response} = AnthropicBackend.generate_response(@config, "2 + 2?")
      assert response.content == "Let me compute that.\nCalling the calculator."
      assert response.metadata.finish_reason == :tool_calls
      assert response.metadata.provider_metadata.anthropic_content_blocks == blocks
    end

    test "maps every stop reason" do
      for {raw, expected} <- [
            {"end_turn", :stop},
            {"stop_sequence", :stop},
            {"max_tokens", :length},
            {"refusal", :content_filter},
            {"tool_use", :tool_calls},
            {"pause_turn", :unknown},
            {nil, :unknown}
          ] do
        LLMStub.respond(200, message(%{"stop_reason" => raw}))
        assert {:ok, response} = AnthropicBackend.generate_response(@config, "Hi")
        assert response.metadata.finish_reason == expected, inspect(raw)
      end
    end

    test "prices usage at each current model's rate" do
      for {model, usage, cost} <- [
            {"claude-opus-5-5", {1000, 1000}, 0.024},
            {"claude-haiku-5-5", {100_000, 1000}, 0.0105},
            # above 100K prompt tokens Claude Haiku 5.5 costs $0.50 / $2.50
            {"claude-haiku-5-5", {200_000, 1000}, 0.1025},
            {"claude-haiku-4-5", {1000, 1000}, nil}
          ] do
        {input, output} = usage

        LLMStub.respond(
          200,
          message(%{
            "model" => model,
            "usage" => %{"input_tokens" => input, "output_tokens" => output}
          })
        )

        assert {:ok, response} =
                 AnthropicBackend.generate_response(%{@config | model: model}, "Hi")

        assert response.metadata.estimated_cost_usd == cost, model
      end
    end

    test "counts zero tokens when the usage is missing" do
      LLMStub.respond(200, Map.delete(message(), "usage"))

      assert {:ok, response} = AnthropicBackend.generate_response(@config, "Hi")
      assert response.metadata.tokens_used == 0
      assert response.metadata.estimated_cost_usd == 0.0
    end

    test "refuses a body that is not a message" do
      LLMStub.respond(200, %{"type" => "message"})

      assert {:error, {:unexpected_response_format, %{"type" => "message"}}} =
               AnthropicBackend.generate_response(@config, "Hi")
    end
  end

  describe "errors" do
    test "are named by the API's error type" do
      for {status, type, expected} <- [
            {400, "invalid_request_error", :invalid_request},
            {401, "authentication_error", :invalid_api_key},
            {402, "billing_error", :insufficient_quota},
            {403, "permission_error", :permission_denied},
            {404, "not_found_error", :model_not_found},
            {413, "request_too_large", :request_too_large},
            {429, "rate_limit_error", :rate_limit_exceeded},
            {500, "api_error", :service_unavailable},
            {504, "timeout_error", :service_unavailable},
            {529, "overloaded_error", :service_unavailable},
            {409, "conflict_error", {:unknown_api_error, 409}}
          ] do
        LLMStub.respond(status, %{
          "type" => "error",
          "error" => %{"type" => type, "message" => "#{type} happened"},
          "request_id" => "req_011"
        })

        assert {:error, ^expected} = AnthropicBackend.generate_response(@config, "Hi"), type
      end
    end

    test "reports the error's details over telemetry" do
      ref = make_ref()
      test_pid = self()
      handler = "anthropic-api-error-#{inspect(ref)}"

      :telemetry.attach(
        handler,
        [:sig, :llm, :anthropic, :api_error],
        fn _event, _measurements, metadata, _config ->
          if self() == test_pid, do: send(test_pid, {ref, metadata})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      LLMStub.respond(529, %{
        "type" => "error",
        "error" => %{"type" => "overloaded_error", "message" => "Overloaded"},
        "request_id" => "req_011"
      })

      assert {:error, :service_unavailable} = AnthropicBackend.generate_response(@config, "Hi")

      assert_received {^ref, metadata}
      assert metadata.status == 529
      assert metadata.error_type == :service_unavailable
      assert metadata.error_message == "Overloaded"
      assert metadata.request_id == "req_011"
    end

    test "passes on a body it cannot read and names a failed connection" do
      LLMStub.respond(502, "Bad Gateway")

      assert {:error, {:api_error, 502, "Bad Gateway"}} =
               AnthropicBackend.generate_response(@config, "Hi")

      LLMStub.transport_error(:timeout)

      assert {:error, {:network_error, :timeout}} =
               AnthropicBackend.generate_response(@config, "Hi")
    end

    test "sends nothing for an invalid config" do
      assert {:error, :missing_api_key} =
               AnthropicBackend.generate_response(%{@config | api_key: 42}, "Hi")

      LLMStub.refute_request()
    end
  end

  describe "list_models/1" do
    test "reads the models API" do
      LLMStub.respond(200, %{
        "data" => [
          model_entry("claude-opus-5-5", %{"display_name" => "Claude Opus 5.5"}),
          model_entry("claude-haiku-4-5", %{
            "display_name" => "Claude Haiku 4.5",
            "max_input_tokens" => 200_000,
            "max_tokens" => 64_000,
            "created_at" => "not a date",
            "capabilities" => %{"image_input" => %{"supported" => false}}
          }),
          %{"id" => "claude-sonnet-5-5"}
        ],
        "has_more" => false
      })

      assert {:ok, [opus, haiku, sonnet]} = AnthropicBackend.list_models(@config)

      request = LLMStub.next_request()
      assert request.method == "GET"
      assert request.path == "/v1/models"
      assert request.query == %{"limit" => "1000"}
      assert request.headers["x-api-key"] == @api_key

      assert opus.name == "claude-opus-5-5"
      assert opus.display_name == "Claude Opus 5.5"
      assert opus.provider == :anthropic
      assert opus.context_window == 1_000_000
      assert opus.max_tokens == 128_000
      assert opus.supports_vision
      assert opus.capabilities == [:vision, :tool_use, :text_generation, :conversation]
      assert opus.cost_per_input_token == 4.0 / 1_000_000
      assert opus.cost_per_output_token == 20.0 / 1_000_000
      assert opus.last_updated == ~U[2026-09-30 00:00:00Z]

      assert haiku.context_window == 200_000
      assert haiku.max_tokens == 64_000
      refute haiku.supports_vision
      assert haiku.capabilities == [:tool_use, :text_generation, :conversation]
      assert haiku.cost_per_input_token == nil
      assert haiku.last_updated == nil

      # a model entry without limits gets the current models' limits
      assert sonnet.context_window == 1_000_000
      assert sonnet.max_tokens == 128_000
      assert sonnet.cost_per_input_token == 2.0 / 1_000_000
      assert sonnet.last_updated == nil
    end

    test "refuses a list without data and passes on errors" do
      LLMStub.respond(200, %{"models" => []})

      assert {:error, {:unexpected_response_format, %{"models" => []}}} =
               AnthropicBackend.list_models(@config)

      LLMStub.respond(401, %{"error" => %{"type" => "authentication_error"}})
      assert {:error, :invalid_api_key} = AnthropicBackend.list_models(@config)

      LLMStub.transport_error(:econnrefused)
      assert {:error, {:network_error, :econnrefused}} = AnthropicBackend.list_models(@config)

      assert {:error, {:invalid_model, nil}} =
               AnthropicBackend.list_models(%{@config | model: nil})
    end
  end

  describe "get_model_info/1" do
    test "reads the configured model from the models API" do
      LLMStub.respond(
        200,
        model_entry("claude-sonnet-5-5", %{"display_name" => "Claude Sonnet 5.5"})
      )

      assert {:ok, info} = AnthropicBackend.get_model_info(@config)
      assert LLMStub.next_request().path == "/v1/models/claude-sonnet-5-5"

      assert info.name == "claude-sonnet-5-5"
      assert info.display_name == "Claude Sonnet 5.5"
      assert info.cost_per_output_token == 10.0 / 1_000_000
    end

    test "names a model the API does not know and refuses other answers" do
      LLMStub.respond(404, %{
        "type" => "error",
        "error" => %{"type" => "not_found_error", "message" => "model: claude-3-opus-20240229"}
      })

      assert {:error, :model_not_found} =
               AnthropicBackend.get_model_info(%{@config | model: "claude-3-opus-20240229"})

      LLMStub.respond(200, %{"data" => []})

      assert {:error, {:unexpected_response_format, %{"data" => []}}} =
               AnthropicBackend.get_model_info(@config)

      LLMStub.transport_error(:closed)
      assert {:error, {:network_error, :closed}} = AnthropicBackend.get_model_info(@config)

      assert {:error, :missing_api_key} =
               AnthropicBackend.get_model_info(%{@config | api_key: nil})
    end
  end

  describe "health_check/1" do
    test "asks the models API, which costs no tokens" do
      LLMStub.respond(200, %{"data" => [model_entry("claude-sonnet-5-5")]})
      assert :ok = AnthropicBackend.health_check(@config)

      request = LLMStub.next_request()
      assert request.method == "GET"
      assert request.path == "/v1/models"
    end

    test "names a rejected key, a rate limit, an overload and an unreachable API" do
      LLMStub.respond(401, %{"error" => %{"type" => "authentication_error"}})
      assert {:error, :authentication_failed} = AnthropicBackend.health_check(@config)

      LLMStub.respond(429, %{"error" => %{"type" => "rate_limit_error"}})
      assert {:degraded, [:rate_limited]} = AnthropicBackend.health_check(@config)

      LLMStub.respond(529, %{"error" => %{"type" => "overloaded_error"}})
      assert {:degraded, [:service_unavailable]} = AnthropicBackend.health_check(@config)

      LLMStub.transport_error(:econnrefused)
      assert {:error, {:network_error, :econnrefused}} = AnthropicBackend.health_check(@config)

      assert {:error, {:missing_required_fields, [:api_key]}} =
               AnthropicBackend.health_check(Map.delete(@config, :api_key))
    end
  end

  describe "estimate_cost/3" do
    test "prices the estimated tokens at the model's rate" do
      # 4,000 characters: 1,000 input tokens, at most 500 output tokens
      prompt = String.duplicate("abcd", 1000)
      context = %{max_tokens: 500}

      assert {:ok, sonnet} = AnthropicBackend.estimate_cost(@config, prompt, context)
      assert sonnet.estimated_input_tokens == 1000
      assert sonnet.estimated_output_tokens == 500
      assert sonnet.estimated_cost_usd == 0.007
      assert sonnet.confidence == :high

      assert {:ok, opus} =
               AnthropicBackend.estimate_cost(
                 %{@config | model: "claude-opus-5-5"},
                 prompt,
                 context
               )

      assert {:ok, haiku} =
               AnthropicBackend.estimate_cost(
                 %{@config | model: "claude-haiku-5-5"},
                 prompt,
                 context
               )

      assert opus.estimated_cost_usd > sonnet.estimated_cost_usd
      assert sonnet.estimated_cost_usd > haiku.estimated_cost_usd
    end

    test "adds the tool-use overhead and estimates conversations" do
      messages = [%{role: "user", content: String.duplicate("abcd", 1000)}, %{text: "and"}, "x"]
      context = %{max_tokens: 500, tools: [%{name: "calculator"}]}

      assert {:ok, estimate} = AnthropicBackend.estimate_cost(@config, messages, context)
      assert estimate.estimated_input_tokens == 1002

      assert estimate.estimated_cost_usd ==
               Float.round((1002 * 2.0 + 500 * 10.0) / 1_000_000 * 1.1, 6)
    end

    test "has low confidence and no cost for a model without a price" do
      config = %{@config | model: "claude-haiku-4-5"}
      assert {:ok, estimate} = AnthropicBackend.estimate_cost(config, 12_345, %{})
      assert estimate.estimated_cost_usd == 0.0
      assert estimate.confidence == :low
    end
  end
end
