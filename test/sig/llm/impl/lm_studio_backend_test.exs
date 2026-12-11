defmodule Sig.LLM.Impl.LMStudioBackendTest do
  @moduledoc """
  The LM Studio backend against a stand-in LM Studio server (`Sig.LLMStub`, its
  OpenAI-compatible API): configuration, the chat completion it sends, the response it
  reads, models, health, errors and the local compute cost.
  """

  use ExUnit.Case, async: true

  alias Sig.LLM.Impl.LMStudioBackend
  alias Sig.LLMStub

  @moduletag :capture_log

  @config %{backend_type: :lm_studio, model: "qwen/qwen3-8b"}

  defp completion(overrides \\ %{}) do
    Map.merge(
      %{
        "id" => "chatcmpl-local-1",
        "object" => "chat.completion",
        "created" => 1_765_000_000,
        "model" => "qwen/qwen3-8b",
        "choices" => [
          %{
            "index" => 0,
            "message" => %{"role" => "assistant", "content" => "Prague."},
            "finish_reason" => "stop"
          }
        ],
        "usage" => %{"prompt_tokens" => 20, "completion_tokens" => 8, "total_tokens" => 28}
      },
      overrides
    )
  end

  describe "validate_config/1" do
    test "requires the backend type and a model" do
      assert {:error, {:missing_required_fields, [:backend_type, :model]}} =
               LMStudioBackend.validate_config(%{})

      assert {:error, {:invalid_model, ""}} =
               LMStudioBackend.validate_config(%{@config | model: ""})
    end

    test "refuses a base URL that is not http(s) and out-of-range limits" do
      for base_url <- ["localhost:1234", 1234] do
        assert {:error, {:invalid_base_url, _}} =
                 LMStudioBackend.validate_config(Map.put(@config, :base_url, base_url))
      end

      assert {:error, {:invalid_timeout, 0}} =
               LMStudioBackend.validate_config(Map.put(@config, :timeout, 0))

      assert {:error, {:invalid_temperature, -1}} =
               LMStudioBackend.validate_config(Map.put(@config, :temperature, -1))

      assert {:error, {:invalid_max_tokens, 1.5}} =
               LMStudioBackend.validate_config(Map.put(@config, :max_tokens, 1.5))
    end

    test "fills in the defaults, also for a nil base URL, and keeps a custom port" do
      assert {:ok, config} = LMStudioBackend.validate_config(Map.put(@config, :base_url, nil))
      assert config.base_url == "http://localhost:1234"
      # local inference is slow: two minutes
      assert config.timeout == 120_000
      assert config.max_tokens == 1000

      assert {:ok, %{base_url: "http://127.0.0.1:8080"}} =
               LMStudioBackend.validate_config(
                 Map.put(@config, :base_url, "http://127.0.0.1:8080")
               )
    end
  end

  describe "generate_response/3" do
    test "posts a chat completion, never streaming, and reads the answer" do
      LLMStub.respond(200, completion())

      assert {:ok, response} =
               LMStudioBackend.generate_response(@config, "Capital of Czechia?", %{stream: true})

      request = LLMStub.next_request()
      assert request.method == "POST"
      assert request.path == "/v1/chat/completions"
      refute Map.has_key?(request.headers, "authorization")

      assert request.body == %{
               "model" => "qwen/qwen3-8b",
               "messages" => [%{"role" => "user", "content" => "Capital of Czechia?"}],
               "max_tokens" => 1000,
               "temperature" => 0.7,
               "stream" => false
             }

      assert response.content == "Prague."
      assert response.backend == :lm_studio

      metadata = response.metadata
      assert metadata.tokens_used == 28
      assert metadata.input_tokens == 20
      assert metadata.output_tokens == 8
      assert metadata.finish_reason == :stop
      assert_in_delta metadata.estimated_cost_usd, 28 * 0.00001, 1.0e-12

      assert metadata.provider_metadata == %{
               lm_studio_response_id: "chatcmpl-local-1",
               lm_studio_model: "qwen/qwen3-8b",
               lm_studio_created: 1_765_000_000,
               lm_studio_finish_reason: "stop"
             }
    end

    test "sends a conversation and the OpenAI-compatible parameters" do
      LLMStub.respond(200, completion())

      config = Map.merge(@config, %{base_url: "http://gpu-box:1234", max_tokens: 64})

      messages = [
        %{role: :system, content: "Be brief."},
        %{"role" => "user", "content" => "Hi"},
        %{role: "assistant", content: "Hello."},
        "Bye?"
      ]

      context = %{
        temperature: 0.1,
        top_p: 0.8,
        frequency_penalty: 0.5,
        presence_penalty: 0.2,
        stop: ["###"]
      }

      assert {:ok, _response} = LMStudioBackend.generate_response(config, messages, context)

      body = LLMStub.next_request().body

      assert body["messages"] == [
               %{"role" => "system", "content" => "Be brief."},
               %{"role" => "user", "content" => "Hi"},
               %{"role" => "assistant", "content" => "Hello."},
               %{"role" => "user", "content" => "Bye?"}
             ]

      assert body["max_tokens"] == 64
      assert body["temperature"] == 0.1
      assert body["top_p"] == 0.8
      assert body["frequency_penalty"] == 0.5
      assert body["presence_penalty"] == 0.2
      assert body["stop"] == ["###"]
    end

    test "refuses an unknown role, an unreadable message and a prompt of another type" do
      assert {:error, {:invalid_role, "tool"}} =
               LMStudioBackend.generate_response(@config, [%{role: "tool", content: "x"}])

      assert {:error, {:invalid_role, nil}} =
               LMStudioBackend.generate_response(@config, [%{role: nil, content: "x"}])

      assert {:error, {:invalid_message, %{text: "x"}}} =
               LMStudioBackend.generate_response(@config, [%{text: "x"}])

      assert {:error, {:invalid_prompt, 99}} = LMStudioBackend.generate_response(@config, 99)

      LLMStub.refute_request()
    end

    test "maps finish reasons and keeps one it does not know" do
      for {raw, expected} <- [
            {"stop", :stop},
            {"length", :length},
            {"eos", :unknown},
            {nil, :unknown}
          ] do
        choice = %{"message" => %{"content" => "x"}, "finish_reason" => raw}
        LLMStub.respond(200, completion(%{"choices" => [choice]}))

        assert {:ok, response} = LMStudioBackend.generate_response(@config, "Hi")
        assert response.metadata.finish_reason == expected
        assert response.metadata.provider_metadata.lm_studio_finish_reason == raw
      end
    end

    test "reads an answer without content or usage as empty and free" do
      LLMStub.respond(200, %{"choices" => [%{"finish_reason" => "stop"}]})

      assert {:ok, response} = LMStudioBackend.generate_response(@config, "Hi")
      assert response.content == ""
      assert response.metadata.tokens_used == 0
      assert response.metadata.estimated_cost_usd == 0.0
    end

    test "refuses an answer without choices" do
      LLMStub.respond(200, %{"choices" => []})

      assert {:error, {:unexpected_response_format, %{"choices" => []}}} =
               LMStudioBackend.generate_response(@config, "Hi")
    end

    test "reports the request over telemetry" do
      LLMStub.respond(200, completion())
      ref = make_ref()
      test_pid = self()
      handler = "lm-studio-#{inspect(ref)}"

      :telemetry.attach(
        handler,
        [:sig, :llm, :lm_studio, :request_stop],
        fn _event, _measurements, metadata, _config ->
          if self() == test_pid, do: send(test_pid, {ref, metadata})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      assert {:ok, _response} = LMStudioBackend.generate_response(@config, "Hi")
      assert_received {^ref, %{result: :success, tokens_used: 28, backend_type: :lm_studio}}
    end
  end

  describe "errors" do
    test "are named by status and message, from an error object or string" do
      for {status, error, expected} <- [
            {404, %{"message" => "model 'qwen/qwen9' not found"}, :model_not_found},
            {404, "No model loaded", :model_not_found},
            {404, "Unexpected endpoint or method.", :not_found},
            {400, %{"message" => "'messages' field is required"}, :invalid_request},
            {500, "Model crashed", :service_unavailable},
            {503, %{"message" => "busy"}, :service_unavailable},
            {422, "unprocessable", {:unknown_api_error, 422}}
          ] do
        LLMStub.respond(status, %{"error" => error})

        assert {:error, ^expected} = LMStudioBackend.generate_response(@config, "Hi"),
               inspect(error)
      end
    end

    test "reports an API error over telemetry" do
      ref = make_ref()
      test_pid = self()
      handler = "lm-studio-api-error-#{inspect(ref)}"

      :telemetry.attach(
        handler,
        [:sig, :llm, :lm_studio, :api_error],
        fn _event, _measurements, metadata, _config ->
          if self() == test_pid, do: send(test_pid, {ref, metadata})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      LLMStub.respond(400, %{"error" => %{"message" => "bad"}})
      assert {:error, :invalid_request} = LMStudioBackend.generate_response(@config, "Hi")
      assert_received {^ref, %{status: 400, error_type: :invalid_request, error_message: "bad"}}
    end

    test "passes on a body without an error and names failed connections" do
      LLMStub.respond(500, "<html>500</html>")

      assert {:error, {:api_error, 500, "<html>500</html>"}} =
               LMStudioBackend.generate_response(@config, "Hi")

      LLMStub.transport_error(:econnrefused)
      assert {:error, :connection_refused} = LMStudioBackend.generate_response(@config, "Hi")

      LLMStub.transport_error(:timeout)

      assert {:error, {:network_error, :timeout}} =
               LMStudioBackend.generate_response(@config, "Hi")
    end
  end

  describe "list_models/1 and get_model_info/1" do
    setup do
      LLMStub.respond(200, %{
        "object" => "list",
        "data" => [
          %{"id" => "qwen/qwen3-8b", "object" => "model", "owned_by" => "organization_owner"},
          %{"id" => "llava-v1.5-7b", "object" => "model", "created" => 1},
          %{"id" => "codellama-13b-instruct"},
          %{"id" => "mistral-7b-instruct-v0.3"},
          %{"id" => "llama-3-70b-chat"},
          %{}
        ]
      })
    end

    test "list the loaded models" do
      assert {:ok, [qwen, llava, codellama, mistral, llama, unnamed]} =
               LMStudioBackend.list_models(@config)

      assert %{method: "GET", path: "/v1/models"} = LLMStub.next_request()

      assert qwen.name == "qwen/qwen3-8b"
      assert qwen.provider == :lm_studio
      assert qwen.cost_per_input_token == 0.0
      assert qwen.capabilities == [:text_generation, :conversation]
      assert qwen.provider_metadata.lm_studio_owned_by == "organization_owner"

      assert llava.supports_vision
      assert llava.capabilities == [:vision, :text_generation, :conversation]
      assert llava.version == "1.5"
      assert llava.context_window == 4096

      assert codellama.capabilities == [:code_generation, :text_generation, :conversation]
      # the name says llama before it says code
      assert codellama.context_window == 4096

      assert mistral.context_window == 8192
      assert mistral.version == "0.3"

      assert llama.context_window == 4096
      assert unnamed.name == "unknown"
    end

    test "describe the configured model" do
      assert {:ok, info} = LMStudioBackend.get_model_info(%{@config | model: "llava-v1.5-7b"})
      assert info.name == "llava-v1.5-7b"
      assert info.supports_vision
    end

    test "name a model that is not loaded" do
      assert {:error, :model_not_found} =
               LMStudioBackend.get_model_info(%{@config | model: "phi-4"})
    end
  end

  describe "models API failures" do
    test "are passed on" do
      LLMStub.respond(200, %{"object" => "list"})

      assert {:error, {:unexpected_response_format, %{"object" => "list"}}} =
               LMStudioBackend.list_models(@config)

      LLMStub.respond(500, %{"error" => "boom"})
      assert {:error, :service_unavailable} = LMStudioBackend.get_model_info(@config)

      LLMStub.transport_error(:econnrefused)
      assert {:error, :connection_refused} = LMStudioBackend.list_models(@config)

      assert {:error, {:invalid_model, nil}} =
               LMStudioBackend.list_models(%{@config | model: nil})

      assert {:error, {:missing_required_fields, [:model]}} =
               LMStudioBackend.get_model_info(Map.delete(@config, :model))
    end
  end

  describe "health_check/1" do
    test "is healthy when the server lists its models" do
      LLMStub.respond(200, %{"data" => []})
      assert :ok = LMStudioBackend.health_check(@config)
    end

    test "names a server that is not listening, failing or slow" do
      LLMStub.transport_error(:econnrefused)
      assert {:error, :lm_studio_not_accessible} = LMStudioBackend.health_check(@config)

      LLMStub.respond(502, %{"error" => "proxy"})
      assert {:error, :lm_studio_not_running} = LMStudioBackend.health_check(@config)

      LLMStub.transport_error(:timeout)
      assert {:error, {:network_error, :timeout}} = LMStudioBackend.health_check(@config)

      assert {:error, {:invalid_base_url, _}} =
               LMStudioBackend.health_check(Map.put(@config, :base_url, "lmstudio"))
    end
  end

  describe "estimate_cost/3" do
    test "estimates the local compute cost by model size" do
      # 400 characters: 100 input tokens, at most 50 output tokens
      prompt = String.duplicate("abcd", 100)

      for {model, cost, memory} <- [
            {"llama-3-70b-chat", 0.015, 40.0},
            {"wizard-33b", 0.0075, 20.0},
            {"llama-2-13b", 0.003, 8.0},
            {"mistral-7b", 0.003, 4.0},
            {"phi-4", 0.0015, 2.0}
          ] do
        assert {:ok, estimate} =
                 LMStudioBackend.estimate_cost(%{@config | model: model}, prompt, %{
                   max_tokens: 50
                 })

        assert estimate.estimated_input_tokens == 100
        assert estimate.estimated_output_tokens == 50
        assert estimate.estimated_cost_usd == cost, model
        assert estimate.cost_type == :local_compute
        assert estimate.hardware_utilization.estimated_memory_gb == memory
      end
    end

    test "estimates a conversation and prompts of other types" do
      messages = [%{content: "abcdabcd"}, %{"content" => "abcd"}, "abcd"]

      assert {:ok, %{estimated_input_tokens: 4}} =
               LMStudioBackend.estimate_cost(@config, messages, %{})

      assert {:ok, %{estimated_input_tokens: 1}} =
               LMStudioBackend.estimate_cost(@config, nil, %{})
    end
  end
end
