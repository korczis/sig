defmodule Sig.LLM.Impl.TestBackendTest do
  @moduledoc """
  The test backend: configured and default answers, conversations, simulated errors and
  latency, the `max_tokens` limit, token counts, health, models and its validation.
  """

  use ExUnit.Case, async: true

  alias Sig.LLM.Impl.TestBackend

  @config %{backend_type: :test, model: "test-model-v1"}

  describe "generate_response/3" do
    test "answers an unknown prompt with the default response" do
      config = Map.put(@config, :default_response, "Test response")

      assert {:ok, response} = TestBackend.generate_response(config, "unknown prompt", %{})
      assert response.content == "Test response"
      assert response.backend == :test
      assert response.model == "test-model-v1"
      assert response.metadata.model == "test-model-v1"
      assert response.metadata.finish_reason == :stop
      assert response.metadata.estimated_cost_usd == 0.0
      assert response.metadata.provider_metadata.test_backend
    end

    test "answers a configured prompt, and a conversation by its last message" do
      config =
        Map.put(@config, :responses, %{
          "hello" => "Hello there!",
          "who are you" => "I am a test LLM backend."
        })

      assert {:ok, %{content: "Hello there!"}} =
               TestBackend.generate_response(config, "hello", %{})

      conversation = [
        %{role: "system", content: "Be brief."},
        %{role: "user", content: "who are you"}
      ]

      assert {:ok, %{content: "I am a test LLM backend."}} =
               TestBackend.generate_response(config, conversation, %{})

      assert {:ok, %{content: "Hello there!"}} =
               TestBackend.generate_response(
                 config,
                 [%{"role" => "user", "content" => "hello"}],
                 %{}
               )

      assert {:ok, %{content: "Hello there!"}} =
               TestBackend.generate_response(config, ["first", "hello"], %{})
    end

    test "answers from its own responses when the config has none" do
      assert {:ok, %{content: "Hi there!"}} = TestBackend.generate_response(@config, "hello", %{})

      assert {:ok, %{content: "Quick test response!"}} =
               TestBackend.generate_response(@config, [], %{})
    end

    test "returns the error configured for a prompt" do
      config = Map.put(@config, :responses, %{"error" => {:error, :test_error}})
      assert {:error, :test_error} = TestBackend.generate_response(config, "error", %{})
    end

    test "turns a configured non-string answer into text, and fails on one it cannot" do
      config = Map.put(@config, :responses, %{"count" => 42, "map" => %{not: "text"}})

      assert {:ok, %{content: "42"}} = TestBackend.generate_response(config, "count", %{})

      assert {:error, {:error, %Protocol.UndefinedError{}}} =
               TestBackend.generate_response(config, "map", %{})
    end

    test "counts tokens at one per four bytes" do
      config = Map.put(@config, :default_response, String.duplicate("x", 40))

      assert {:ok, response} =
               TestBackend.generate_response(config, String.duplicate("y", 20), %{})

      assert response.metadata.input_tokens == 5
      assert response.metadata.prompt_tokens == 5
      assert response.metadata.output_tokens == 10
      assert response.metadata.completion_tokens == 10
      assert response.metadata.tokens_used == 15
    end

    test "cuts an answer longer than max_tokens and finishes with :length" do
      config =
        Map.put(
          @config,
          :default_response,
          "This is a long test response that should be truncated"
        )

      assert {:ok, response} =
               TestBackend.generate_response(config, "unmatched prompt", %{max_tokens: 5})

      assert response.content == "This is a long test "
      assert response.metadata.completion_tokens == 5
      assert response.metadata.finish_reason == :length

      # the config's limit applies when the context has none
      assert {:ok, response} =
               TestBackend.generate_response(
                 Map.put(config, :max_tokens, 2),
                 "unmatched prompt",
                 %{}
               )

      assert response.content == "This is "

      # an answer within the limit is whole
      assert {:ok, response} =
               TestBackend.generate_response(config, "unmatched prompt", %{max_tokens: 100})

      assert response.content == config.default_response
      assert response.metadata.finish_reason == :stop
    end

    test "never cuts a character in half" do
      config = Map.put(@config, :default_response, "aáááá")

      assert {:ok, response} =
               TestBackend.generate_response(config, "unmatched prompt", %{max_tokens: 1})

      assert response.content == "aá"
      assert String.valid?(response.content)
    end

    test "simulates latency" do
      config = TestBackend.latency_config({20, 25})
      started_at = System.monotonic_time(:millisecond)

      assert {:ok, _response} = TestBackend.generate_response(config, "hello", %{})
      assert System.monotonic_time(:millisecond) - started_at >= 20
    end

    test "simulates random errors at the configured rate" do
      config = TestBackend.error_config(1.0)

      for _attempt <- 1..20 do
        assert {:error, reason} = TestBackend.generate_response(config, "hello", %{})

        assert reason in [:timeout, :econnrefused, :rate_limit_exceeded] or
                 reason == {:api_error, 500, "Simulated error"}
      end

      assert {:ok, %{content: "Error simulation response"}} =
               TestBackend.generate_response(TestBackend.error_config(0.0), "hello", %{})
    end

    test "refuses an invalid config" do
      assert {:error, {:invalid_backend_type, :openai}} =
               TestBackend.generate_response(%{@config | backend_type: :openai}, "hi", %{})

      assert {:error, {:invalid_model, nil}} =
               TestBackend.generate_response(Map.delete(@config, :model), "hi", %{})
    end

    test "reports success and failure over telemetry" do
      ref = make_ref()
      test_pid = self()
      handler = "test-backend-#{inspect(ref)}"

      :telemetry.attach_many(
        handler,
        [
          [:sig, :llm, :impl, :test_backend, :request_start],
          [:sig, :llm, :impl, :test_backend, :request_success],
          [:sig, :llm, :impl, :test_backend, :request_error]
        ],
        fn event, _measurements, metadata, _config ->
          if self() == test_pid, do: send(test_pid, {ref, event, metadata})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      assert {:ok, _response} = TestBackend.generate_response(@config, "hello", %{})

      assert_received {^ref, [_, _, _, _, :request_start],
                       %{prompt_length: 5, model: "test-model-v1"}}

      assert_received {^ref, [_, _, _, _, :request_success], %{tokens_used: 3}}

      config = Map.put(@config, :responses, %{"boom" => {:error, :boom}})
      assert {:error, :boom} = TestBackend.generate_response(config, "boom", %{})
      assert_received {^ref, [_, _, _, _, :request_error], %{error: :boom}}
    end
  end

  describe "validate_config/1" do
    test "returns the config it validated" do
      assert {:ok, @config} = TestBackend.validate_config(@config)
    end

    test "refuses a wrong backend type, a missing model and bad simulation settings" do
      assert {:error, {:invalid_backend_type, nil}} = TestBackend.validate_config(%{model: "m"})
      assert {:error, {:invalid_model, ""}} = TestBackend.validate_config(%{@config | model: ""})

      assert {:error, {:invalid_error_rate, 1.5}} =
               TestBackend.validate_config(Map.put(@config, :error_rate, 1.5))

      assert {:error, {:invalid_latency_config, _}} =
               TestBackend.validate_config(TestBackend.latency_config({50, 10}))

      assert {:error, {:invalid_latency_config, _}} =
               TestBackend.validate_config(Map.put(@config, :simulate_latency, :sometimes))
    end

    test "refuses the limits a provider backend refuses" do
      assert {:error, {:invalid_timeout, "invalid"}} =
               TestBackend.validate_config(Map.put(@config, :timeout, "invalid"))

      assert {:error, {:invalid_max_tokens, 0}} =
               TestBackend.validate_config(Map.put(@config, :max_tokens, 0))

      assert {:error, {:invalid_temperature, "hot"}} =
               TestBackend.validate_config(Map.put(@config, :temperature, "hot"))

      limits = %{timeout: 5_000, max_tokens: 10, temperature: 0.0}
      assert {:ok, _config} = TestBackend.validate_config(Map.merge(@config, limits))
    end
  end

  describe "health_check/1" do
    test "is healthy by default and answers what the config says" do
      assert :ok = TestBackend.health_check(@config)

      assert {:degraded, [:slow]} =
               TestBackend.health_check(Map.put(@config, :health_status, {:degraded, [:slow]}))

      assert {:error, :simulated_failure} =
               TestBackend.health_check(
                 Map.put(@config, :health_status, {:error, :simulated_failure})
               )

      assert :maintenance =
               TestBackend.health_check(Map.put(@config, :health_status, :maintenance))
    end
  end

  describe "models" do
    test "list_models/1 lists the two test models" do
      assert {:ok, [v1, v2]} = TestBackend.list_models(@config)

      assert v1.name == "test-model-v1"
      assert v1.provider == :test
      assert v1.context_window == 8192
      refute v1.supports_functions

      assert v2.name == "test-model-v2"
      assert v2.supports_functions
      assert :function_calling in v2.capabilities
    end

    test "get_model_info/1 describes the configured model" do
      assert {:ok, info} = TestBackend.get_model_info(%{@config | model: "my-model"})
      assert info.name == "my-model"
      assert info.max_tokens == 4096

      custom = %{name: "ignored", max_tokens: 10}

      assert {:ok, %{name: "my-model", max_tokens: 10}} =
               TestBackend.get_model_info(
                 %{@config | model: "my-model"}
                 |> Map.put(:model_info, custom)
               )
    end
  end

  describe "estimate_cost/3" do
    test "estimates tokens and costs nothing" do
      prompt = String.duplicate("abcd", 100)

      assert {:ok, estimate} = TestBackend.estimate_cost(@config, prompt, %{max_tokens: 50})
      assert estimate.estimated_input_tokens == 100
      assert estimate.estimated_output_tokens == 50
      assert estimate.estimated_cost_usd == 0.0
      assert estimate.confidence == :high

      assert {:ok, %{estimated_output_tokens: 120}} =
               TestBackend.estimate_cost(@config, prompt, %{})
    end
  end

  describe "configuration helpers" do
    test "build test, error and latency configs" do
      config = TestBackend.test_config(%{"hello" => "Hi there!"}, %{model: "m2"})
      assert config.responses == %{"hello" => "Hi there!"}
      assert config.model == "m2"
      assert config.backend_type == :test

      assert %{error_rate: 0.2, responses: %{"t" => {:error, :timeout}}} =
               TestBackend.error_config(0.2, %{"t" => {:error, :timeout}})

      assert %{simulate_latency: true, latency_range: {100, 500}, model: "slow"} =
               TestBackend.latency_config({100, 500}, %{model: "slow"})
    end
  end
end
