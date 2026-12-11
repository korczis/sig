defmodule Sig.LLM.ClientIntegrationTest do
  @moduledoc """
  The LLM client end to end, from a request to the backend's answer: backend selection
  (with the documented fallback to `default_backend`), context overrides over the
  backend's configuration, streaming, cost, health, models, the circuit breaker's timeout
  and the interaction log on the blackboard.

  Not async: each test sets the client's configuration (`config :sig, Sig.LLM.Client`) and
  restores it afterwards. Provider backends answer from `Sig.LLMStub`.
  """

  use ExUnit.Case, async: false

  alias Sig.CircuitBreaker
  alias Sig.LLM.Client
  alias Sig.LLMStub

  @moduletag :capture_log

  @who_are_you "I am a test LLM backend designed for development and testing."

  @backends %{
    test: %{
      backend_type: :test,
      model: "test-model-v1",
      responses: %{"Who are you?" => @who_are_you, "hello" => "Hello there!"},
      default_response: "I don't understand that test input."
    },
    openai: %{
      backend_type: :openai,
      model: "gpt-4",
      api_key: "sk-test-0123456789abcdefghij",
      max_tokens: 64,
      timeout: 30_000
    },
    gemini: %{backend_type: :gemini, model: "gemini-pro"}
  }

  setup do
    original = Application.get_env(:sig, Client)

    Application.put_env(:sig, Client,
      default_backend: :test,
      backends: @backends,
      blackboard_integration: %{enabled: false}
    )

    on_exit(fn ->
      Application.put_env(:sig, Client, original)
      CircuitBreaker.reset(:llm_circuit_breaker_test)
    end)
  end

  defp configure(changes) do
    Application.put_env(:sig, Client, Keyword.merge(Application.get_env(:sig, Client), changes))
  end

  defp completion(content) do
    %{
      "choices" => [%{"message" => %{"content" => content}, "finish_reason" => "stop"}],
      "usage" => %{"prompt_tokens" => 10, "completion_tokens" => 5, "total_tokens" => 15}
    }
  end

  describe "generate/2" do
    test "answers 'Who are you?' from the configured test backend" do
      assert {:ok, response} = Client.generate("Who are you?", %{backend: :test})

      assert response.content == @who_are_you
      assert response.backend == :test
      assert response.model == "test-model-v1"
      # 12 bytes in, 61 bytes out, at one token per four bytes
      assert response.metadata.input_tokens == 3
      assert response.metadata.output_tokens == 15
      assert response.metadata.tokens_used == 18
      assert response.metadata.finish_reason == :stop
      assert response.metadata.estimated_cost_usd == 0.0
      assert response.metadata.client_metadata.client_version == "1.0.0"
      assert %DateTime{} = response.metadata.client_metadata.processed_at
    end

    test "falls back to the default backend when the context names none" do
      assert {:ok, %{content: "Hello there!", backend: :test}} = Client.generate("hello", %{})
      assert {:ok, %{content: "Hello there!"}} = Client.generate("hello")

      configure(default_backend: :openai)
      LLMStub.respond(200, completion("From the default backend."))

      assert {:ok, %{content: "From the default backend.", backend: :openai}} =
               Client.generate("Hi", %{model: "gpt-4"})

      assert %{path: "/v1/chat/completions"} = LLMStub.next_request()
    end

    test "refuses a backend it has no configuration or implementation for" do
      assert {:error, {:unknown_backend, :nonexistent}} =
               Client.generate("Who are you?", %{backend: :nonexistent})

      assert {:error, {:unsupported_backend, :gemini}} =
               Client.generate("Who are you?", %{backend: :gemini})
    end

    test "lets the context override the model, max_tokens and temperature" do
      LLMStub.respond(200, completion("ok"))

      assert {:ok, response} =
               Client.generate("Hi", %{
                 backend: :openai,
                 model: "gpt-3.5-turbo",
                 max_tokens: 300,
                 temperature: 0.1
               })

      assert response.model == "gpt-3.5-turbo"
      # 10 tokens at $0.0015 and 5 at $0.002 per 1K
      assert response.metadata.estimated_cost_usd == 0.000025

      body = LLMStub.next_request().body
      assert body["model"] == "gpt-3.5-turbo"
      assert body["max_tokens"] == 300
      assert body["temperature"] == 0.1
    end

    test "leaves what the context omits to the backend's configuration and defaults" do
      LLMStub.respond(200, completion("ok"))

      assert {:ok, _response} = Client.generate("Hi", %{backend: :openai})

      body = LLMStub.next_request().body
      # the configured max_tokens, the backend's default temperature
      assert body["max_tokens"] == 64
      assert body["temperature"] == 0.7
    end

    test "passes on what the backend refuses or fails with" do
      assert {:error, {:invalid_model, ""}} =
               Client.generate("Hi", %{backend: :openai, model: ""})

      LLMStub.refute_request()

      LLMStub.respond(429, %{"error" => %{"type" => "requests", "message" => "slow down"}})
      assert {:error, :rate_limit_exceeded} = Client.generate("Hi", %{backend: :openai})

      LLMStub.transport_error(:timeout)
      assert {:error, {:network_error, :timeout}} = Client.generate("Hi", %{backend: :openai})
    end

    test "gives a backend its own timeout plus five seconds before the breaker cuts it" do
      configure(
        backends:
          Map.put(@backends, :slow, %{
            backend_type: :test,
            model: "slow",
            simulate_latency: true,
            latency_range: {5_400, 5_400}
          })
      )

      started_at = System.monotonic_time(:millisecond)
      assert {:error, :timeout} = Client.generate("hello", %{backend: :slow, timeout: 100})
      elapsed = System.monotonic_time(:millisecond) - started_at

      # cut after the backend's 100 ms and the margin, before its answer at 5.4 s
      assert elapsed >= 5_100
    end

    test "reports the request over telemetry" do
      ref = make_ref()
      test_pid = self()
      handler = "llm-client-#{inspect(ref)}"

      :telemetry.attach_many(
        handler,
        [
          [:sig, :llm, :client, :request_start],
          [:sig, :llm, :client, :request_stop],
          [:sig, :llm, :client, :error]
        ],
        fn [_, _, _, event], _measurements, metadata, _config ->
          send(test_pid, {ref, event, metadata})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      assert {:ok, _response} = Client.generate("hello", %{backend: :test, agent_id: "agent_7"})
      assert_received {^ref, :request_start, %{prompt_length: 5, agent_id: "agent_7"}}
      assert_received {^ref, :request_stop, %{result: :success, tokens_used: 4, backend: :test}}

      assert {:error, _reason} = Client.generate("hello", %{backend: :nonexistent})
      assert_received {^ref, :request_stop, %{result: :error}}
      assert_received {^ref, :error, %{error: {:unknown_backend, :nonexistent}}}
    end
  end

  describe "the interaction log" do
    test "posts each interaction to the blackboard, indexed by agent" do
      configure(
        blackboard_integration: %{
          enabled: true,
          blackboard_id: "llm_interactions",
          log_requests: true,
          log_responses: true
        }
      )

      agent_id = "agent_#{System.unique_integer([:positive])}"

      assert {:ok, response} =
               Client.generate("Who are you?", %{backend: :test, agent_id: agent_id, api_key: "x"})

      assert [entry] =
               Blackboard.find_messages([
                 {:kind, "llm_interaction"},
                 {:index, :agent_id, agent_id}
               ])

      assert entry.ns == "llm"
      assert entry.value.request.prompt == "Who are you?"
      refute Map.has_key?(entry.value.request.context, :api_key)
      assert entry.value.response.content == @who_are_you
      assert entry.value.response.tokens_used == response.metadata.tokens_used
      assert entry.value.response.model == "test-model-v1"
      assert entry.value.cost.estimated_usd == 0.0
      assert entry.indexes.backend == :test
    end

    test "redacts the prompt and the answer when told to" do
      configure(
        blackboard_integration: %{
          enabled: true,
          blackboard_id: "llm_interactions",
          log_requests: false,
          log_responses: false
        }
      )

      agent_id = "agent_#{System.unique_integer([:positive])}"
      assert {:ok, _response} = Client.generate("hello", %{agent_id: agent_id})

      assert [entry] =
               Blackboard.find_messages([
                 {:kind, "llm_interaction"},
                 {:index, :agent_id, agent_id}
               ])

      assert entry.value.request.prompt == "[redacted]"
      assert entry.value.response.content == "[redacted]"
    end

    test "answers even when the blackboard refuses the entry, and says so in the log" do
      configure(blackboard_integration: %{enabled: true, blackboard_id: "llm_interactions"})
      with_blackboard_policy(__MODULE__.DenyWrites)

      agent_id = "agent_#{System.unique_integer([:positive])}"

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:ok, response} = Client.generate("hello", %{agent_id: agent_id})
          assert response.content == "Hello there!"
        end)

      assert log =~ "Failed to log LLM interaction to blackboard"

      assert [] =
               Blackboard.find_messages([
                 {:kind, "llm_interaction"},
                 {:index, :agent_id, agent_id}
               ])
    end
  end

  defmodule DenyWrites do
    @moduledoc false
    # A blackboard policy that refuses every write and lets every read through
    def authorize(:put, _subject, _resource, _ctx), do: {:error, :forbidden, %{}}
    def authorize(_action, _subject, _resource, _ctx), do: :ok
    def shape_filters(_subject, _resource, filters), do: {:ok, filters}
  end

  # The blackboard server's policy adapter, for one test (this module is not async)
  defp with_blackboard_policy(policy) do
    set_policy = fn policy ->
      :sys.replace_state(Blackboard.Server, fn state ->
        put_in(state.blackboard_state.adapters.policy, policy)
      end)
    end

    set_policy.(policy)
    on_exit(fn -> set_policy.(nil) end)
  end

  describe "configured_model/1" do
    test "names a backend's configured model, the default backend's without one" do
      assert Client.configured_model(:openai) == "gpt-4"
      assert Client.configured_model() == "test-model-v1"

      configure(default_backend: :openai)
      assert Client.configured_model() == "gpt-4"
    end

    test "is nil for a backend that is not configured" do
      assert Client.configured_model(:ollama) == nil
    end
  end

  describe "generate_stream/2" do
    test "streams the whole response as its one chunk" do
      assert {:ok, stream} = Client.generate_stream("Who are you?", %{backend: :test})
      assert [%{content: @who_are_you}] = Enum.to_list(stream)
    end

    test "passes on an error" do
      assert {:error, {:unknown_backend, :nope}} = Client.generate_stream("Hi", %{backend: :nope})
    end
  end

  describe "estimate_cost/2" do
    test "asks the backend, with the context's model" do
      prompt = String.duplicate("abcd", 100)

      assert {:ok, free} = Client.estimate_cost(prompt, %{backend: :test})
      assert free.estimated_cost_usd == 0.0
      assert free.estimated_input_tokens == 100

      assert {:ok, gpt4} = Client.estimate_cost(prompt, %{backend: :openai, max_tokens: 50})

      assert {:ok, gpt35} =
               Client.estimate_cost(prompt, %{
                 backend: :openai,
                 model: "gpt-3.5-turbo",
                 max_tokens: 50
               })

      # 100 input and 50 output tokens at each model's price per 1K
      assert gpt4.estimated_cost_usd == 0.006
      assert gpt35.estimated_cost_usd == 0.00025
    end

    test "refuses an unknown or unimplemented backend" do
      assert {:error, {:unknown_backend, :nope}} = Client.estimate_cost("Hi", %{backend: :nope})

      assert {:error, {:unsupported_backend, :gemini}} =
               Client.estimate_cost("Hi", %{backend: :gemini})
    end

    test "turns a backend that crashes into an error" do
      configure(backends: Map.put(@backends, :no_model, %{backend_type: :openai}))

      assert {:error, {:cost_estimation_failed, {:badkey, :model, _config}}} =
               Client.estimate_cost("Hi", %{backend: :no_model})
    end
  end

  describe "health_check/1" do
    test "asks the default or the named backend" do
      assert :ok = Client.health_check()
      assert :ok = Client.health_check(:test)

      LLMStub.respond(200, %{"data" => []})
      assert :ok = Client.health_check(:openai)
      assert %{path: "/v1/models"} = LLMStub.next_request()

      LLMStub.respond(401, %{"error" => %{"message" => "bad key"}})
      assert {:error, :authentication_failed} = Client.health_check(:openai)
    end

    test "refuses an unknown or unimplemented backend" do
      assert {:error, {:unknown_backend, :nope}} = Client.health_check(:nope)
      assert {:error, {:unsupported_backend, :gemini}} = Client.health_check(:gemini)
    end

    test "turns a backend that crashes into an error" do
      broken = %{backend_type: :test, model: "m", health_status: "not a status"}
      configure(backends: Map.put(@backends, :broken, broken))

      assert {:error, {:health_check_failed, {:case_clause, "not a status"}}} =
               Client.health_check(:broken)
    end
  end

  describe "list_models/1" do
    test "asks the default or the named backend" do
      assert {:ok, [%{name: "test-model-v1"}, %{name: "test-model-v2"}]} = Client.list_models()

      LLMStub.respond(200, %{"data" => [%{"id" => "gpt-4"}]})
      assert {:ok, [%{name: "gpt-4", provider: :openai}]} = Client.list_models(:openai)
    end

    test "names a backend that crashed on what the provider listed" do
      LLMStub.respond(200, %{"data" => ["not a model object"]})

      assert {:error, {:model_listing_failed, {:badmap, "not a model object"}}} =
               Client.list_models(:openai)
    end

    test "refuses an unknown or unimplemented backend" do
      assert {:error, {:unknown_backend, :nope}} = Client.list_models(:nope)
      assert {:error, {:unsupported_backend, :gemini}} = Client.list_models(:gemini)
    end

    test "turns a backend that crashes into an error" do
      ollama = %{backend_type: :ollama, model: "llama3.1:8b"}
      configure(backends: Map.put(@backends, :ollama, ollama))
      LLMStub.respond(200, %{"models" => [%{"name" => 42}]})

      assert {:error, {:model_listing_failed, :function_clause}} =
               Client.list_models(:ollama)
    end
  end

  describe "circuit_breaker_state/1" do
    test "is closed for a backend that answers" do
      assert {:ok, _response} = Client.generate("hello", %{backend: :test})
      assert Client.circuit_breaker_state(:test) == :closed
      assert Client.circuit_breaker_state() == :closed
    end
  end
end
