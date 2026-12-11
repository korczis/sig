defmodule Sig.LLM.BackendTest do
  @moduledoc """
  The backend factory: configurations and their validation, responses through the circuit
  breaker with retries, health, model information and telemetry.

  Not async: it opens and resets the shared per-backend circuit breakers
  (`:llm_circuit_breaker_<backend_type>`), which `async: false` keeps away from every
  other test that uses them.
  """

  use ExUnit.Case, async: false

  alias Sig.CircuitBreaker
  alias Sig.LLM.Backend
  alias Sig.LLMStub

  @moduletag :capture_log

  @openai %{
    backend_type: :openai,
    model: "gpt-4",
    api_key: "sk-test-0123456789abcdefghij",
    retry_delay: 1
  }

  setup do
    on_exit(fn ->
      CircuitBreaker.reset(:llm_circuit_breaker_test)
      CircuitBreaker.reset(:llm_circuit_breaker_openai)
    end)
  end

  defp attach_telemetry(events) do
    ref = make_ref()
    test_pid = self()
    handler = "llm-backend-#{inspect(ref)}"

    :telemetry.attach_many(
      handler,
      Enum.map(events, &[:sig, :llm, :backend, &1]),
      fn [_, _, _, event], _measurements, metadata, _config ->
        send(test_pid, {ref, event, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    ref
  end

  describe "create_config/2" do
    test "creates a test configuration with the defaults" do
      assert {:ok, config} = Backend.create_config(:test, %{})

      assert config.backend_type == :test
      assert config.model == "test-model"
      assert config.timeout == 30_000
      assert config.max_retries == 3
      assert config.circuit_breaker.failure_threshold == 5
      assert config.rate_limiting.requests_per_minute == 60
    end

    test "keeps the options it is given" do
      assert {:ok, config} =
               Backend.create_config(:test, %{model: "custom", timeout: 60_000, max_retries: 5})

      assert {config.model, config.timeout, config.max_retries} == {"custom", 60_000, 5}

      assert {:ok, %{backend_type: :lm_studio, model: "qwen/qwen3-8b"}} =
               Backend.create_config(:lm_studio, %{model: "qwen/qwen3-8b"})
    end

    test "refuses an unknown backend, a missing model and bad limits" do
      assert {:error, {:unsupported_backend, :invalid}} = Backend.create_config(:invalid, %{})
      assert {:error, {:unsupported_backend, :mock}} = Backend.create_config(:mock, %{})

      # only the test backend has a default model
      assert {:error, {:missing_required_field, :model}} = Backend.create_config(:openai, %{})

      assert {:error, {:empty_required_field, :model}} =
               Backend.create_config(:anthropic, %{model: ""})

      assert {:error, {:invalid_timeout, 0}} = Backend.create_config(:test, %{timeout: 0})

      assert {:error, {:invalid_max_retries, -1}} =
               Backend.create_config(:test, %{max_retries: -1})
    end

    test "reports the configuration over telemetry" do
      ref = attach_telemetry([:config_created])
      assert {:ok, _config} = Backend.create_config(:test)
      assert_received {^ref, :config_created, %{backend_type: :test}}
    end
  end

  describe "validate_config/1" do
    test "accepts a valid configuration, also one that leaves limits to the backend" do
      ref = attach_telemetry([:config_validated])
      {:ok, config} = Backend.create_config(:test, %{})

      assert :ok = Backend.validate_config(config)
      assert_received {^ref, :config_validated, %{backend_type: :test}}

      assert :ok = Backend.validate_config(@openai)
    end

    test "refuses a configuration without a backend type or with an unknown one" do
      assert {:error, {:missing_required_field, :backend_type}} =
               Backend.validate_config(%{model: "test"})

      assert {:error, {:unsupported_backend, :mock}} =
               Backend.validate_config(%{backend_type: :mock, model: "m"})
    end

    test "refuses bad limits" do
      {:ok, config} = Backend.create_config(:test, %{})

      assert {:error, {:invalid_timeout, -1}} = Backend.validate_config(%{config | timeout: -1})

      assert {:error, {:invalid_max_retries, "3"}} =
               Backend.validate_config(%{config | max_retries: "3"})
    end

    test "passes on what the backend refuses" do
      assert {:error, {:missing_required_fields, [:api_key]}} =
               Backend.validate_config(Map.delete(@openai, :api_key))

      assert {:error, {:invalid_error_rate, 2.0}} =
               Backend.validate_config(%{backend_type: :test, model: "m", error_rate: 2.0})
    end
  end

  describe "generate_response/3" do
    test "answers through the test backend" do
      ref = attach_telemetry([:request_start, :request_stop])

      {:ok, config} =
        Backend.create_config(:test, %{responses: %{"analyze this" => "Analysis complete."}})

      assert {:ok, response} = Backend.generate_response(config, "analyze this", %{})
      assert response.content == "Analysis complete."
      assert response.metadata.model == "test-model"

      assert_received {^ref, :request_start, %{backend_type: :test}}
      assert_received {^ref, :request_stop, %{backend_type: :test, success: true}}
    end

    test "passes the context to the backend" do
      {:ok, config} =
        Backend.create_config(:test, %{default_response: String.duplicate("x", 100)})

      assert {:ok, response} = Backend.generate_response(config, "unmatched", %{max_tokens: 5})
      assert response.content == String.duplicate("x", 20)
      assert response.metadata.finish_reason == :length
    end

    test "refuses an invalid configuration without calling the backend" do
      assert {:error, {:missing_required_field, :backend_type}} =
               Backend.generate_response(%{model: "test"}, "Hi", %{})

      assert {:error, :missing_api_key} =
               Backend.generate_response(%{@openai | api_key: nil}, "Hi", %{})

      LLMStub.refute_request()
    end

    test "retries a failure that may pass and answers when it does" do
      calls = :counters.new(1, [])

      LLMStub.stub(fn _request ->
        :counters.add(calls, 1, 1)

        case :counters.get(calls, 1) do
          1 -> {503, %{"error" => %{"message" => "overloaded"}}}
          2 -> {:transport_error, :timeout}
          _ -> {200, %{"choices" => [%{"message" => %{"content" => "third time"}}]}}
        end
      end)

      assert {:ok, response} = Backend.generate_response(Map.put(@openai, :max_retries, 2), "Hi")
      assert response.content == "third time"
      assert :counters.get(calls, 1) == 3
    end

    test "gives up after max_retries and names the last error" do
      ref = attach_telemetry([:request_error])
      LLMStub.respond(503, %{"error" => %{"message" => "overloaded"}})

      assert {:error, {:max_retries_exceeded, :service_unavailable}} =
               Backend.generate_response(Map.put(@openai, :max_retries, 1), "Hi")

      assert %{path: "/v1/chat/completions"} = LLMStub.next_request()
      assert %{path: "/v1/chat/completions"} = LLMStub.next_request()
      LLMStub.refute_request()

      assert_received {^ref, :request_error,
                       %{
                         backend_type: :openai,
                         error: {:max_retries_exceeded, :service_unavailable}
                       }}
    end

    test "does not retry a failure that cannot pass" do
      LLMStub.respond(401, %{"error" => %{"message" => "Incorrect API key"}})

      assert {:error, :invalid_api_key} = Backend.generate_response(@openai, "Hi")
      assert %{path: "/v1/chat/completions"} = LLMStub.next_request()
      LLMStub.refute_request()
    end

    test "times out after the backend's timeout for every attempt" do
      config = %{
        backend_type: :test,
        model: "slow",
        simulate_latency: true,
        latency_range: {300, 300},
        timeout: 1,
        max_retries: 0
      }

      assert {:error, :timeout} = Backend.generate_response(config, "Hi")
    end

    test "fails fast while the backend's circuit breaker is open" do
      config = %{
        backend_type: :test,
        model: "slow",
        simulate_latency: true,
        latency_range: {100, 100},
        timeout: 1,
        max_retries: 0
      }

      for _failure <- 1..5 do
        assert {:error, :timeout} = Backend.generate_response(config, "Hi")
      end

      assert CircuitBreaker.state(:llm_circuit_breaker_test) == :open

      {:ok, healthy} = Backend.create_config(:test, %{})
      assert {:error, :circuit_breaker_open} = Backend.generate_response(healthy, "hello")
    end

    test "opens the circuit breaker when the provider answers with errors" do
      LLMStub.respond(503, %{"error" => %{"message" => "overloaded"}})
      config = Map.put(@openai, :max_retries, 0)

      for _failure <- 1..5 do
        assert {:error, {:max_retries_exceeded, :service_unavailable}} =
                 Backend.generate_response(config, "Hi")
      end

      assert %{state: :open, failure_count: 5} = CircuitBreaker.stats(:llm_circuit_breaker_openai)
      assert {:error, :circuit_breaker_open} = Backend.generate_response(config, "Hi")

      # Five requests reached the provider; the sixth was refused before it
      for _request <- 1..5, do: assert(%{path: "/v1/chat/completions"} = LLMStub.next_request())
      LLMStub.refute_request()
    end
  end

  describe "health_check/1" do
    test "reports the backend's health and its kind over telemetry" do
      ref = attach_telemetry([:health_check])
      {:ok, config} = Backend.create_config(:test, %{})

      assert :ok = Backend.health_check(config)
      assert_received {^ref, :health_check, %{backend_type: :test, result: :ok}}

      assert {:degraded, [:high_latency]} =
               Backend.health_check(Map.put(config, :health_status, {:degraded, [:high_latency]}))

      assert_received {^ref, :health_check, %{result: :degraded}}

      assert {:error, :service_down} =
               Backend.health_check(Map.put(config, :health_status, {:error, :service_down}))

      assert_received {^ref, :health_check, %{result: :error}}

      assert :maintenance = Backend.health_check(Map.put(config, :health_status, :maintenance))
      assert_received {^ref, :health_check, %{result: :maintenance}}
    end

    test "refuses an invalid configuration" do
      ref = attach_telemetry([:health_check])

      assert {:error, {:missing_required_field, :backend_type}} =
               Backend.health_check(%{model: "m"})

      assert_received {^ref, :health_check, %{backend_type: nil, result: :error}}
    end

    test "asks a provider backend" do
      LLMStub.respond(200, %{"data" => []})
      assert :ok = Backend.health_check(@openai)
      assert %{path: "/v1/models"} = LLMStub.next_request()
    end
  end

  describe "get_model_info/1" do
    test "describes the configured model" do
      {:ok, config} = Backend.create_config(:test, %{model: "my-test-model"})

      assert {:ok, info} = Backend.get_model_info(config)
      assert info.name == "my-test-model"
      assert info.provider == :test
      assert info.cost_per_input_token == 0.0
    end

    test "refuses an invalid configuration" do
      assert {:error, {:unsupported_backend, :gemini}} =
               Backend.get_model_info(%{backend_type: :gemini, model: "x"})
    end
  end

  describe "available_backends/0" do
    test "lists every backend with an implementation" do
      assert Enum.sort(Backend.available_backends()) ==
               [:anthropic, :lm_studio, :ollama, :openai, :test]

      for backend <- Backend.available_backends() do
        assert {:error, reason} = Backend.create_config(backend, %{model: ""})
        assert reason == {:empty_required_field, :model}
      end
    end
  end
end
