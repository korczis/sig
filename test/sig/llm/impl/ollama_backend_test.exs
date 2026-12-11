defmodule Sig.LLM.Impl.OllamaBackendTest do
  @moduledoc """
  The Ollama backend against a stand-in Ollama server (`Sig.LLMStub`): configuration, the
  generate and chat requests with their options, the token counts and timings Ollama
  reports, pulling a missing model, models, health and errors.
  """

  use ExUnit.Case, async: true

  alias Sig.LLM.Impl.OllamaBackend
  alias Sig.LLMStub

  @moduletag :capture_log

  @config %{backend_type: :ollama, model: "llama3.1:8b", auto_pull_models: false}

  defp generated(overrides \\ %{}) do
    Map.merge(
      %{
        "model" => "llama3.1:8b",
        "created_at" => "2026-12-01T10:00:00.000000Z",
        "response" => "The sky is blue because of Rayleigh scattering.",
        "done" => true,
        "done_reason" => "stop",
        "context" => [1, 2, 3],
        "total_duration" => 5_000_000_000,
        "load_duration" => 1_000_000,
        "prompt_eval_count" => 26,
        "prompt_eval_duration" => 130_000_000,
        "eval_count" => 290,
        "eval_duration" => 4_700_000_000
      },
      overrides
    )
  end

  defp show(overrides \\ %{}) do
    Map.merge(
      %{
        "modelfile" => "FROM llama3.1:8b",
        "parameters" => "stop \"<|eot_id|>\"",
        "template" => "{{ .Prompt }}",
        "details" => %{"family" => "llama", "parameter_size" => "8.0B"},
        "model_info" => %{"general.architecture" => "llama", "llama.context_length" => 131_072},
        "modified_at" => "2026-11-30T08:00:00Z"
      },
      overrides
    )
  end

  describe "validate_config/1" do
    test "requires the backend type and a model" do
      assert {:error, {:missing_required_fields, [:backend_type, :model]}} =
               OllamaBackend.validate_config(%{})

      assert {:error, {:invalid_model, ""}} =
               OllamaBackend.validate_config(%{@config | model: ""})

      assert {:error, {:invalid_model, 8}} = OllamaBackend.validate_config(%{@config | model: 8})
    end

    test "refuses a base URL that is not http(s) and out-of-range limits" do
      for base_url <- ["localhost:11434", "ftp://ollama", 11_434] do
        assert {:error, {:invalid_base_url, _message}} =
                 OllamaBackend.validate_config(Map.put(@config, :base_url, base_url))
      end

      assert {:error, {:invalid_timeout, "60s"}} =
               OllamaBackend.validate_config(Map.put(@config, :timeout, "60s"))

      assert {:error, {:invalid_temperature, -0.1}} =
               OllamaBackend.validate_config(Map.put(@config, :temperature, -0.1))

      assert {:error, {:invalid_max_tokens, 0}} =
               OllamaBackend.validate_config(Map.put(@config, :max_tokens, 0))
    end

    test "fills in the defaults, also for a nil base URL, and keeps a custom one" do
      assert {:ok, config} = OllamaBackend.validate_config(Map.put(@config, :base_url, nil))
      assert config.base_url == "http://localhost:11434"
      assert config.timeout == 120_000
      assert config.auto_pull_models == false
      assert config.temperature == 0.7

      assert {:ok, %{base_url: "https://gpu-box:11434"}} =
               OllamaBackend.validate_config(Map.put(@config, :base_url, "https://gpu-box:11434"))
    end
  end

  describe "generate_response/3" do
    test "generates from a prompt and reads Ollama's counts, finish reason and timings" do
      LLMStub.respond(200, generated())

      assert {:ok, response} = OllamaBackend.generate_response(@config, "Why is the sky blue?")

      request = LLMStub.next_request()
      assert request.method == "POST"
      assert request.path == "/api/generate"

      assert request.body == %{
               "model" => "llama3.1:8b",
               "prompt" => "Why is the sky blue?",
               "stream" => false,
               "options" => %{"temperature" => 0.7, "num_predict" => 1000}
             }

      assert response.content == "The sky is blue because of Rayleigh scattering."
      assert response.backend == :ollama

      metadata = response.metadata
      assert metadata.input_tokens == 26
      assert metadata.output_tokens == 290
      assert metadata.tokens_used == 316
      assert metadata.finish_reason == :stop
      # an 8B model: 316 tokens at $0.00002
      assert_in_delta metadata.estimated_cost_usd, 0.00632, 1.0e-12
      assert metadata.provider_metadata.ollama_context == [1, 2, 3]
      assert metadata.provider_metadata.ollama_eval_duration == 4_700_000_000
      assert metadata.provider_metadata.ollama_done_reason == "stop"
    end

    test "puts every generation parameter into options, from the context before the config" do
      LLMStub.respond(200, generated())

      config = Map.merge(@config, %{temperature: 0.1, top_k: 10, max_tokens: 64})

      context = %{
        temperature: 0.9,
        top_p: 0.9,
        repeat_penalty: 1.1,
        seed: 12_345,
        stop: ["\n"],
        max_tokens: 500,
        context: [7, 8, 9]
      }

      assert {:ok, _response} = OllamaBackend.generate_response(config, "Story", context)

      body = LLMStub.next_request().body
      assert body["context"] == [7, 8, 9]

      assert body["options"] == %{
               "temperature" => 0.9,
               "top_p" => 0.9,
               "top_k" => 10,
               "repeat_penalty" => 1.1,
               "seed" => 12_345,
               "stop" => ["\n"],
               "num_predict" => 500
             }
    end

    test "takes num_predict before max_tokens and ignores a context that is not a token list" do
      LLMStub.respond(200, generated())

      assert {:ok, _response} =
               OllamaBackend.generate_response(@config, "Hi", %{
                 num_predict: 42,
                 max_tokens: 500,
                 context: "earlier"
               })

      body = LLMStub.next_request().body
      assert body["options"]["num_predict"] == 42
      refute Map.has_key?(body, "context")
    end

    test "chats from a conversation" do
      LLMStub.respond(200, %{
        "model" => "llama3.1:8b",
        "message" => %{"role" => "assistant", "content" => "Hello! How can I help?"},
        "done" => true,
        "done_reason" => "length",
        "prompt_eval_count" => 12,
        "eval_count" => 6
      })

      messages = [
        %{role: :system, content: "Be kind."},
        %{"role" => "user", "content" => "Hi"},
        "And you?"
      ]

      assert {:ok, response} = OllamaBackend.generate_response(@config, messages, %{})

      request = LLMStub.next_request()
      assert request.path == "/api/chat"

      assert request.body["messages"] == [
               %{"role" => "system", "content" => "Be kind."},
               %{"role" => "user", "content" => "Hi"},
               %{"role" => "user", "content" => "And you?"}
             ]

      assert request.body["stream"] == false
      assert response.content == "Hello! How can I help?"
      assert response.metadata.finish_reason == :length
      assert response.metadata.tokens_used == 18
    end

    test "refuses an unreadable message and a prompt of another type without a request" do
      assert {:error, {:invalid_message, 3}} =
               OllamaBackend.generate_response(@config, ["Hi", 3], %{})

      assert {:error, {:invalid_prompt, {:prompt, "x"}}} =
               OllamaBackend.generate_response(@config, {:prompt, "x"}, %{})

      LLMStub.refute_request()
    end

    test "is :unknown for an unfinished answer and counts nothing it was not told" do
      LLMStub.respond(200, %{"response" => "partial", "done" => false})

      assert {:ok, response} = OllamaBackend.generate_response(@config, "Hi")
      assert response.metadata.finish_reason == :unknown
      assert response.metadata.tokens_used == 0
      assert response.metadata.estimated_cost_usd == 0.0
    end

    test "refuses an answer without a response or message, and a body that is not JSON" do
      LLMStub.respond(200, %{"done" => true})

      assert {:error, {:unexpected_response_format, %{"done" => true}}} =
               OllamaBackend.generate_response(@config, "Hi")

      # what Ollama sends when streaming: one JSON object per line
      ndjson = ~s({"response":"a","done":false}\n{"response":"b","done":true}\n)
      LLMStub.stub(fn _request -> {:raw, 200, "application/x-ndjson", ndjson} end)

      assert {:error, {:unexpected_response_format, ^ndjson}} =
               OllamaBackend.generate_response(@config, "Hi")
    end
  end

  describe "pulling a missing model" do
    test "pulls the model when the server does not have it, then generates" do
      LLMStub.stub(fn
        %{path: "/api/show"} -> {404, %{"error" => "model 'llama3.1:8b' not found"}}
        %{path: "/api/pull"} -> {200, %{"status" => "success"}}
        %{path: "/api/generate"} -> {200, generated()}
      end)

      config = %{@config | auto_pull_models: true}
      assert {:ok, response} = OllamaBackend.generate_response(config, "Hi")
      assert response.metadata.tokens_used == 316

      assert %{path: "/api/show", body: %{"model" => "llama3.1:8b"}} = LLMStub.next_request()

      assert %{path: "/api/pull", body: %{"model" => "llama3.1:8b", "stream" => false}} =
               LLMStub.next_request()

      assert %{path: "/api/generate"} = LLMStub.next_request()
    end

    test "generates at once when the server has the model" do
      LLMStub.stub(fn
        %{path: "/api/show"} -> {200, show()}
        %{path: "/api/generate"} -> {200, generated()}
      end)

      assert {:ok, _response} =
               OllamaBackend.generate_response(Map.delete(@config, :auto_pull_models), "Hi")

      assert %{path: "/api/show"} = LLMStub.next_request()
      assert %{path: "/api/generate"} = LLMStub.next_request()
      LLMStub.refute_request()
    end

    test "stops when the pull or the lookup fails" do
      LLMStub.stub(fn
        %{path: "/api/show"} -> {404, %{"error" => "model 'llama3.1:8b' not found"}}
        %{path: "/api/pull"} -> {500, %{"error" => "pull model manifest: file does not exist"}}
      end)

      config = %{@config | auto_pull_models: true}
      assert {:error, :service_unavailable} = OllamaBackend.generate_response(config, "Hi")

      LLMStub.transport_error(:econnrefused)
      assert {:error, :connection_refused} = OllamaBackend.generate_response(config, "Hi")
    end
  end

  describe "pull_model/2" do
    test "pulls a model, waits for it, and reports the pull over telemetry" do
      LLMStub.respond(200, %{"status" => "success"})
      ref = make_ref()
      test_pid = self()
      handler = "ollama-pull-#{inspect(ref)}"

      :telemetry.attach_many(
        handler,
        [[:sig, :llm, :ollama, :model_pull_start], [:sig, :llm, :ollama, :model_pull_complete]],
        fn event, _measurements, metadata, _config ->
          if self() == test_pid, do: send(test_pid, {ref, event, metadata})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      assert {:ok, %{status: "success"}} = OllamaBackend.pull_model(@config, "codellama:7b")

      assert %{path: "/api/pull", body: %{"model" => "codellama:7b", "stream" => false}} =
               LLMStub.next_request()

      assert_received {^ref, [:sig, :llm, :ollama, :model_pull_start], %{model: "codellama:7b"}}

      assert_received {^ref, [:sig, :llm, :ollama, :model_pull_complete],
                       %{result: {:ok, %{status: "success"}}}}
    end

    test "names a model the registry does not have and a refused connection" do
      LLMStub.respond(404, %{"error" => "pull model manifest: model not found"})
      assert {:error, :model_not_found} = OllamaBackend.pull_model(@config, "nope:1b")

      LLMStub.transport_error(:econnrefused)
      assert {:error, :connection_refused} = OllamaBackend.pull_model(@config, "nope:1b")
    end

    test "refuses an invalid config" do
      assert {:error, {:invalid_model, nil}} =
               OllamaBackend.pull_model(%{@config | model: nil}, "x")
    end
  end

  describe "errors" do
    test "are named by status and message" do
      for {status, message, expected} <- [
            {404, "model 'phi9' not found, try pulling it first", :model_not_found},
            {404, "page not found", :not_found},
            {400, "invalid options", :invalid_request},
            {500, "out of memory", :service_unavailable},
            {502, "bad gateway", :service_unavailable},
            {503, "busy", :service_unavailable},
            {507, "insufficient storage", {:unknown_api_error, 507}}
          ] do
        LLMStub.respond(status, %{"error" => message})
        assert {:error, ^expected} = OllamaBackend.generate_response(@config, "Hi"), message
      end
    end

    test "passes on a body without an error and names failed connections" do
      LLMStub.respond(500, "Internal Server Error")

      assert {:error, {:api_error, 500, "Internal Server Error"}} =
               OllamaBackend.generate_response(@config, "Hi")

      LLMStub.transport_error(:econnrefused)
      assert {:error, :connection_refused} = OllamaBackend.generate_response(@config, "Hi")

      LLMStub.transport_error(:timeout)
      assert {:error, {:network_error, :timeout}} = OllamaBackend.generate_response(@config, "Hi")
    end
  end

  describe "list_models/1" do
    test "reads the installed models" do
      LLMStub.respond(200, %{
        "models" => [
          %{
            "name" => "codellama:34b-instruct",
            "modified_at" => "2026-11-01T12:00:00Z",
            "size" => 19_000_000_000,
            "digest" => "sha256:abc"
          },
          %{"name" => "llava:13b", "size" => 8_000_000_000, "modified_at" => "yesterday"},
          %{"name" => "llama2-uncensored:70b", "size" => 39_000_000_000},
          %{"name" => "mixtral:8x22b", "size" => 80_000_000_000},
          %{"name" => "mistral"},
          %{"name" => "vicuna:7b"},
          %{"name" => "alpaca:7b"},
          %{"name" => "llama:7b"},
          %{"name" => "phi3"}
        ]
      })

      assert {:ok, models} = OllamaBackend.list_models(@config)
      assert %{path: "/api/tags", method: "GET"} = LLMStub.next_request()

      [codellama, llava, llama2, mixtral, mistral, vicuna, alpaca, llama, phi3] = models

      assert codellama.name == "codellama:34b-instruct"
      assert codellama.provider == :ollama
      assert codellama.context_window == 16_384
      assert codellama.max_tokens == 2048
      assert codellama.version == "34b-instruct"
      assert codellama.capabilities == [:code_generation, :text_generation, :conversation]
      assert codellama.last_updated == ~U[2026-11-01 12:00:00Z]

      assert codellama.provider_metadata == %{
               ollama_size_bytes: 19_000_000_000,
               ollama_digest: "sha256:abc",
               ollama_family: "codellama",
               ollama_parameter_size: "34B"
             }

      assert llava.supports_vision
      assert llava.capabilities == [:vision, :text_generation, :conversation]
      assert llava.max_tokens == 1024
      assert llava.last_updated == nil

      assert llama2.context_window == 4096
      assert llama2.max_tokens == 4096
      assert llama2.provider_metadata.ollama_family == "llama2"

      assert mixtral.max_tokens == 8192
      assert mixtral.context_window == 4096

      assert mistral.context_window == 8192
      assert mistral.version == "latest"
      assert mistral.max_tokens == 4096
      assert mistral.provider_metadata.ollama_parameter_size == "unknown"

      assert vicuna.context_window == 2048
      assert alpaca.context_window == 2048
      assert llama.context_window == 2048
      assert phi3.context_window == 4096
    end

    test "refuses an answer without models and names an unreachable server" do
      LLMStub.respond(200, %{"tags" => []})

      assert {:error, {:unexpected_response_format, %{"tags" => []}}} =
               OllamaBackend.list_models(@config)

      LLMStub.respond(500, %{"error" => "boom"})
      assert {:error, :service_unavailable} = OllamaBackend.list_models(@config)

      LLMStub.transport_error(:econnrefused)
      assert {:error, :connection_refused} = OllamaBackend.list_models(@config)

      assert {:error, {:invalid_model, nil}} = OllamaBackend.list_models(%{@config | model: nil})
    end
  end

  describe "get_model_info/1" do
    test "reads the model's details and the context length its architecture reports" do
      LLMStub.respond(200, show())

      assert {:ok, info} = OllamaBackend.get_model_info(@config)
      assert %{path: "/api/show", body: %{"model" => "llama3.1:8b"}} = LLMStub.next_request()

      assert info.name == "llama3.1:8b"
      assert info.context_window == 131_072
      assert info.version == "8b"
      assert info.last_updated == ~U[2026-11-30 08:00:00Z]
      assert info.provider_metadata.ollama_modelfile == "FROM llama3.1:8b"

      assert info.provider_metadata.ollama_details == %{
               "family" => "llama",
               "parameter_size" => "8.0B"
             }
    end

    test "estimates the context window from the name when the server reports none" do
      LLMStub.respond(200, show(%{"model_info" => %{"general.parameter_count" => 8_000_000_000}}))
      assert {:ok, %{context_window: 2048}} = OllamaBackend.get_model_info(@config)

      LLMStub.respond(200, show() |> Map.delete("model_info") |> Map.delete("details"))
      assert {:ok, info} = OllamaBackend.get_model_info(@config)
      assert info.context_window == 2048
      assert info.provider_metadata.ollama_details == %{}
    end

    test "names a model the server does not have and refuses other answers" do
      LLMStub.respond(404, %{"error" => "model 'llama3.1:8b' not found"})
      assert {:error, :model_not_found} = OllamaBackend.get_model_info(@config)

      LLMStub.respond(200, "not json")

      assert {:error, {:unexpected_response_format, "not json"}} =
               OllamaBackend.get_model_info(@config)

      assert {:error, {:missing_required_fields, [:model]}} =
               OllamaBackend.get_model_info(Map.delete(@config, :model))
    end
  end

  describe "health_check/1" do
    test "is healthy when the server lists its models" do
      LLMStub.respond(200, %{"models" => []})
      assert :ok = OllamaBackend.health_check(@config)
    end

    test "names a server that is down, failing or slow, and an invalid config" do
      LLMStub.transport_error(:econnrefused)
      assert {:error, :ollama_not_accessible} = OllamaBackend.health_check(@config)

      LLMStub.respond(503, %{"error" => "loading"})
      assert {:error, :ollama_not_running} = OllamaBackend.health_check(@config)

      LLMStub.transport_error(:timeout)
      assert {:error, {:network_error, :timeout}} = OllamaBackend.health_check(@config)

      assert {:error, {:invalid_base_url, _}} =
               OllamaBackend.health_check(Map.put(@config, :base_url, "ollama"))
    end
  end

  describe "estimate_cost/3" do
    test "estimates the local compute cost by model size" do
      # 400 characters: 100 input tokens, at most 50 output tokens
      prompt = String.duplicate("abcd", 100)

      for {model, cost, memory} <- [
            {"llama3:70b", 0.015, 40.0},
            {"llama2:13b", 0.0075, 8.0},
            {"llama3.1:8b", 0.003, 4.0},
            {"phi3:mini", 0.0015, 2.0}
          ] do
        assert {:ok, estimate} =
                 OllamaBackend.estimate_cost(%{@config | model: model}, prompt, %{max_tokens: 50})

        assert estimate.estimated_input_tokens == 100
        assert estimate.estimated_output_tokens == 50
        assert estimate.estimated_cost_usd == cost, model
        assert estimate.cost_type == :local_compute
        assert estimate.hardware_utilization.estimated_memory_gb == memory
        assert_in_delta estimate.hardware_utilization.cpu_hours, cost / 0.10, 1.0e-9
      end
    end

    test "estimates a conversation and prompts of other types" do
      messages = [%{content: "abcdabcd"}, %{"content" => "abcd"}, "abcd"]

      assert {:ok, %{estimated_input_tokens: 4}} =
               OllamaBackend.estimate_cost(@config, messages, %{})

      assert {:ok, %{estimated_input_tokens: 1}} =
               OllamaBackend.estimate_cost(@config, :hello, %{})
    end
  end
end
