defmodule Sig.LLM.Impl.OpenAIBackendTest do
  @moduledoc """
  The OpenAI backend against a stand-in OpenAI API (`Sig.LLMStub`): configuration, the
  request it sends, the response it reads, models, health and cost.
  """

  use ExUnit.Case, async: true

  alias Sig.LLM.Impl.OpenAIBackend
  alias Sig.LLMStub

  @moduletag :capture_log

  @api_key "sk-test-0123456789abcdefghij"
  @config %{backend_type: :openai, model: "gpt-4", api_key: @api_key}

  defp completion(overrides \\ %{}) do
    Map.merge(
      %{
        "id" => "chatcmpl-123",
        "object" => "chat.completion",
        "created" => 1_700_000_000,
        "model" => "gpt-4-0613",
        "choices" => [
          %{
            "index" => 0,
            "message" => %{"role" => "assistant", "content" => "Paris is the capital."},
            "finish_reason" => "stop"
          }
        ],
        "usage" => %{"prompt_tokens" => 20, "completion_tokens" => 8, "total_tokens" => 28}
      },
      overrides
    )
  end

  describe "validate_config/1" do
    test "requires the backend type, the model and the API key" do
      assert {:error, {:missing_required_fields, [:backend_type, :model, :api_key]}} =
               OpenAIBackend.validate_config(%{})

      assert {:error, {:missing_required_fields, [:api_key]}} =
               OpenAIBackend.validate_config(Map.delete(@config, :api_key))
    end

    test "refuses an API key that is not a string or not an OpenAI key" do
      assert {:error, :missing_api_key} =
               OpenAIBackend.validate_config(%{@config | api_key: nil})

      assert {:error, {:invalid_api_key_format, message}} =
               OpenAIBackend.validate_config(%{@config | api_key: "pk-not-an-openai-key-at-all"})

      assert message =~ "sk-"

      assert {:error, {:invalid_api_key_format, _}} =
               OpenAIBackend.validate_config(%{@config | api_key: "sk-short"})
    end

    test "refuses an empty model and out-of-range limits" do
      assert {:error, {:invalid_model, ""}} =
               OpenAIBackend.validate_config(%{@config | model: ""})

      assert {:error, {:invalid_timeout, 0}} =
               OpenAIBackend.validate_config(Map.put(@config, :timeout, 0))

      assert {:error, {:invalid_temperature, 2.5}} =
               OpenAIBackend.validate_config(Map.put(@config, :temperature, 2.5))

      assert {:error, {:invalid_max_tokens, -1}} =
               OpenAIBackend.validate_config(Map.put(@config, :max_tokens, -1))
    end

    test "fills in the defaults and keeps what the config sets" do
      assert {:ok, config} = OpenAIBackend.validate_config(Map.put(@config, :timeout, 5_000))

      assert config.base_url == "https://api.openai.com/v1"
      assert config.timeout == 5_000
      assert config.max_tokens == 1000
      assert config.temperature == 0.7
      assert config.api_key == @api_key
    end

    test "accepts a model it has no price for" do
      assert {:ok, %{model: "gpt-5-mini"}} =
               OpenAIBackend.validate_config(%{@config | model: "gpt-5-mini"})
    end
  end

  describe "generate_response/3" do
    test "posts a chat completion and reads the answer, usage and cost" do
      LLMStub.respond(200, completion())

      assert {:ok, response} =
               OpenAIBackend.generate_response(@config, "What is the capital of France?", %{})

      request = LLMStub.next_request()
      assert request.method == "POST"
      assert request.path == "/v1/chat/completions"
      assert request.headers["authorization"] == "Bearer #{@api_key}"
      refute Map.has_key?(request.headers, "openai-organization")

      assert request.body == %{
               "model" => "gpt-4",
               "messages" => [%{"role" => "user", "content" => "What is the capital of France?"}],
               "max_tokens" => 1000,
               "temperature" => 0.7
             }

      assert response.content == "Paris is the capital."
      assert response.backend == :openai
      assert response.model == "gpt-4"

      metadata = response.metadata
      assert metadata.tokens_used == 28
      assert metadata.input_tokens == 20
      assert metadata.prompt_tokens == 20
      assert metadata.output_tokens == 8
      assert metadata.completion_tokens == 8
      assert metadata.finish_reason == :stop
      # 20 tokens at $0.03 and 8 at $0.06 per 1K
      assert metadata.estimated_cost_usd == 0.00108
      assert is_integer(metadata.processing_time_ms) and metadata.processing_time_ms >= 0

      assert metadata.provider_metadata == %{
               openai_response_id: "chatcmpl-123",
               openai_model: "gpt-4-0613",
               openai_created: 1_700_000_000,
               openai_finish_reason: "stop"
             }
    end

    test "sends the organization, a custom base URL and the context's parameters" do
      LLMStub.respond(200, completion())

      config =
        Map.merge(@config, %{
          organization: "org-sig",
          base_url: "https://llm-gateway.internal/v1",
          max_tokens: 64,
          temperature: 0.2
        })

      context = %{
        max_tokens: 300,
        temperature: 0.9,
        top_p: 0.5,
        stop: ["\n\n"],
        presence_penalty: 0.4,
        frequency_penalty: -0.3,
        functions: [%{name: "lookup", parameters: %{type: "object"}}],
        function_call: "auto"
      }

      assert {:ok, _response} = OpenAIBackend.generate_response(config, "Hi", context)

      request = LLMStub.next_request()
      assert request.path == "/v1/chat/completions"
      assert request.headers["openai-organization"] == "org-sig"
      assert request.body["max_tokens"] == 300
      assert request.body["temperature"] == 0.9
      assert request.body["top_p"] == 0.5
      assert request.body["stop"] == ["\n\n"]
      assert request.body["presence_penalty"] == 0.4
      assert request.body["frequency_penalty"] == -0.3

      assert request.body["functions"] == [
               %{"name" => "lookup", "parameters" => %{"type" => "object"}}
             ]

      assert request.body["function_call"] == "auto"
    end

    test "leaves out parameters outside OpenAI's ranges" do
      LLMStub.respond(200, completion())

      context = %{top_p: 1.5, presence_penalty: 3, frequency_penalty: -2.5, stop: 42}
      assert {:ok, _response} = OpenAIBackend.generate_response(@config, "Hi", context)

      body = LLMStub.next_request().body
      refute Map.has_key?(body, "top_p")
      refute Map.has_key?(body, "presence_penalty")
      refute Map.has_key?(body, "frequency_penalty")
      refute Map.has_key?(body, "stop")
    end

    test "uses the config's max_tokens and temperature when the context has none" do
      LLMStub.respond(200, completion())

      config = Map.merge(@config, %{max_tokens: 64, temperature: 0.2})
      assert {:ok, _response} = OpenAIBackend.generate_response(config, "Hi")

      body = LLMStub.next_request().body
      assert body["max_tokens"] == 64
      assert body["temperature"] == 0.2
    end

    test "sends nothing for an invalid config" do
      assert {:error, {:missing_required_fields, [:api_key]}} =
               OpenAIBackend.generate_response(Map.delete(@config, :api_key), "Hi", %{})

      LLMStub.refute_request()
    end

    test "reports the request over telemetry" do
      LLMStub.respond(200, completion())
      ref = make_ref()
      test_pid = self()
      handler = "openai-#{inspect(ref)}"

      :telemetry.attach_many(
        handler,
        [[:sig, :llm, :openai, :request_start], [:sig, :llm, :openai, :request_stop]],
        fn event, _measurements, metadata, _config ->
          if self() == test_pid, do: send(test_pid, {ref, event, metadata})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      assert {:ok, _response} = OpenAIBackend.generate_response(@config, "Hi there", %{})

      assert_received {^ref, [:sig, :llm, :openai, :request_start], start}
      assert start.backend_type == :openai
      assert start.model == "gpt-4"
      assert start.prompt_length == 2

      assert_received {^ref, [:sig, :llm, :openai, :request_stop], stop}
      assert stop.result == :success
      assert stop.tokens_used == 28
    end
  end

  describe "list_models/1" do
    test "reads the models the API key can use" do
      LLMStub.respond(200, %{
        "object" => "list",
        "data" => [
          %{"id" => "gpt-4", "object" => "model", "owned_by" => "openai", "created" => 1},
          %{"id" => "gpt-4-vision-preview", "owned_by" => "system", "created" => 2},
          %{"id" => "whisper-1", "owned_by" => "openai-internal", "created" => 3}
        ]
      })

      assert {:ok, [gpt4, vision, whisper]} = OpenAIBackend.list_models(@config)

      request = LLMStub.next_request()
      assert request.method == "GET"
      assert request.path == "/v1/models"
      assert request.headers["authorization"] == "Bearer #{@api_key}"

      assert gpt4.name == "gpt-4"
      assert gpt4.provider == :openai
      assert gpt4.context_window == 8192
      assert gpt4.supports_functions
      assert gpt4.cost_per_input_token == 0.03 / 1000
      assert gpt4.capabilities == [:function_calling, :text_generation, :conversation]
      assert gpt4.provider_metadata == %{openai_owned_by: "openai", openai_created: 1}

      assert vision.supports_vision
      assert vision.context_window == 8192
      assert :vision in vision.capabilities
      assert vision.version == "vision-preview"

      refute whisper.supports_functions
      assert whisper.cost_per_input_token == 0.0
      assert whisper.capabilities == [:text_generation, :conversation]
    end

    test "refuses a list without data" do
      LLMStub.respond(200, %{"object" => "list"})

      assert {:error, {:unexpected_response_format, %{"object" => "list"}}} =
               OpenAIBackend.list_models(@config)
    end

    test "passes on an API error" do
      LLMStub.respond(401, %{"error" => %{"message" => "Incorrect API key", "type" => "x"}})
      assert {:error, :invalid_api_key} = OpenAIBackend.list_models(@config)
    end

    test "refuses an invalid config" do
      assert {:error, {:invalid_model, nil}} =
               OpenAIBackend.list_models(%{@config | model: nil})
    end
  end

  describe "get_model_info/1" do
    test "describes the configured model from what is known about it" do
      assert {:ok, info} = OpenAIBackend.get_model_info(%{@config | model: "gpt-4-32k-0613"})

      assert info.name == "gpt-4-32k-0613"
      assert info.max_tokens == 32_768
      assert info.context_window == 32_768
      assert info.version == "32k-0613"
      # no price for this snapshot
      assert info.cost_per_output_token == 0.0
    end

    test "knows the model families' limits and versions" do
      for {model, max_tokens, context_window, version} <- [
            {"gpt-4-0613", 8192, 8192, "0613"},
            {"gpt-4-1106-preview", 8192, 128_000, "1106-preview"},
            {"gpt-4-0125-preview", 8192, 128_000, "0125-preview"},
            {"gpt-4-turbo-preview", 8192, 128_000, "latest"},
            {"gpt-3.5-turbo-16k-0613", 16_385, 16_385, "16k-0613"},
            {"gpt-3.5-turbo-0613", 4097, 4097, "0613"},
            {"o1", 4097, 4097, "latest"}
          ] do
        assert {:ok, info} = OpenAIBackend.get_model_info(%{@config | model: model})

        assert {info.max_tokens, info.context_window, info.version} ==
                 {max_tokens, context_window, version},
               model
      end
    end

    test "refuses an invalid config" do
      assert {:error, :missing_api_key} = OpenAIBackend.get_model_info(%{@config | api_key: 1})
    end
  end

  describe "health_check/1" do
    test "is healthy when the models list answers" do
      LLMStub.respond(200, %{"data" => []})
      assert :ok = OpenAIBackend.health_check(@config)
      assert LLMStub.next_request().path == "/v1/models"
    end

    test "names a rejected key, a rate limit and an outage" do
      LLMStub.respond(401, %{"error" => %{"message" => "bad key"}})
      assert {:error, :authentication_failed} = OpenAIBackend.health_check(@config)

      LLMStub.respond(429, %{"error" => %{"type" => "requests", "message" => "slow down"}})
      assert {:degraded, [:rate_limited]} = OpenAIBackend.health_check(@config)

      LLMStub.respond(503, %{"error" => %{"message" => "overloaded"}})
      assert {:degraded, [:service_unavailable]} = OpenAIBackend.health_check(@config)

      LLMStub.transport_error(:econnrefused)
      assert {:error, {:network_error, :econnrefused}} = OpenAIBackend.health_check(@config)
    end

    test "refuses an invalid config without a request" do
      assert {:error, {:missing_required_fields, [:model]}} =
               OpenAIBackend.health_check(Map.delete(@config, :model))

      LLMStub.refute_request()
    end
  end

  describe "estimate_cost/3" do
    test "prices the estimated tokens at the model's rate" do
      # 400 characters: 100 input tokens, at most 50 output tokens
      prompt = String.duplicate("abcd", 100)
      assert {:ok, estimate} = OpenAIBackend.estimate_cost(@config, prompt, %{max_tokens: 50})

      assert estimate.estimated_input_tokens == 100
      assert estimate.estimated_output_tokens == 50
      # 100 * 0.03 / 1000 + 50 * 0.06 / 1000
      assert estimate.estimated_cost_usd == 0.006
      assert estimate.confidence == :high
    end

    test "adds the function-calling overhead" do
      prompt = String.duplicate("abcd", 100)
      context = %{max_tokens: 50, functions: [%{name: "lookup"}]}
      assert {:ok, estimate} = OpenAIBackend.estimate_cost(@config, prompt, context)
      assert estimate.estimated_cost_usd == 0.0066
    end

    test "has low confidence and no cost for a model without a price" do
      config = %{@config | model: "gpt-5-mini"}
      assert {:ok, estimate} = OpenAIBackend.estimate_cost(config, "Hello there", %{})
      assert estimate.estimated_cost_usd == 0.0
      assert estimate.confidence == :low
    end
  end
end
