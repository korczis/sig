defmodule Sig.LLM.StressTest do
  @moduledoc """
  The LLM client under load and odd input: many concurrent and rapid requests, each
  answered with its own prompt's response, very long and unusual prompts, every context
  key, invalid requests with the error each one earns, switching between backends, and
  health, models and cost for every backend type.

  Not async: it sets the client's configuration and restores it afterwards. Provider
  backends answer from `Sig.LLMStub`; nothing reaches a real provider.
  """

  use ExUnit.Case, async: false

  alias Sig.CircuitBreaker
  alias Sig.LLM.Client
  alias Sig.LLMStub

  @moduletag :capture_log

  @responses Map.new(1..5, &{"Prompt #{&1}", "Answer #{&1}"})
  @default_response "Default answer."

  @backends %{
    test: %{
      backend_type: :test,
      model: "test-model-v1",
      responses: Map.put(@responses, "Привет мир 🌍", "Здравствуйте!"),
      default_response: @default_response
    },
    openai: %{backend_type: :openai, model: "gpt-4", api_key: "sk-test-0123456789abcdefghij"},
    anthropic: %{
      backend_type: :anthropic,
      model: "claude-sonnet-5-5",
      api_key: "sk-ant-api03-test-0123456789"
    },
    ollama: %{backend_type: :ollama, model: "llama3.1:8b", auto_pull_models: false},
    lm_studio: %{backend_type: :lm_studio, model: "qwen/qwen3-8b"}
  }

  setup do
    original = Application.get_env(:sig, Client)

    # The per-backend breakers (`:llm_circuit_breaker_<backend_type>`) are shared with every
    # test that makes a backend fail on purpose (chat fallbacks, Backend's breaker tests). One
    # of those may leave a breaker open, so this test starts from closed breakers.
    for backend_type <- [:openai, :anthropic, :ollama, :lm_studio, :test] do
      CircuitBreaker.reset(:"llm_circuit_breaker_#{backend_type}")
    end

    Application.put_env(:sig, Client,
      default_backend: :test,
      backends: @backends,
      blackboard_integration: %{enabled: false}
    )

    on_exit(fn -> Application.put_env(:sig, Client, original) end)
  end

  # Every provider's API, answering on the paths each backend uses
  defp stub_providers do
    LLMStub.stub(fn
      %{path: "/v1/chat/completions", body: %{"model" => "gpt-4"}} ->
        {200, %{"choices" => [%{"message" => %{"content" => "from openai"}}]}}

      %{path: "/v1/chat/completions"} ->
        {200, %{"choices" => [%{"message" => %{"content" => "from lm studio"}}]}}

      %{path: "/v1/messages"} ->
        {200, %{"content" => [%{"type" => "text", "text" => "from anthropic"}]}}

      %{path: "/api/generate"} ->
        {200, %{"response" => "from ollama", "done" => true}}

      %{path: "/v1/models/" <> id} ->
        {200, %{"id" => id}}

      %{path: "/v1/models"} ->
        {200, %{"data" => [%{"id" => "a-model"}]}}

      %{path: "/api/tags"} ->
        {200, %{"models" => [%{"name" => "a-model"}]}}
    end)
  end

  describe "load" do
    test "answers 1,000 concurrent requests, each with its own prompt's response" do
      results =
        1..1000
        |> Enum.map(fn i ->
          prompt = if rem(i, 6) == 0, do: "Unmatched #{i}", else: "Prompt #{rem(i, 6)}"
          Task.async(fn -> {prompt, Client.generate(prompt, %{backend: :test})} end)
        end)
        |> Task.await_many(30_000)

      assert length(results) == 1000

      for {prompt, result} <- results do
        assert {:ok, response} = result, prompt
        assert response.content == Map.get(@responses, prompt, @default_response), prompt
        assert response.metadata.input_tokens == div(byte_size(prompt), 4)
      end
    end

    test "answers 100 rapid sequential requests" do
      for i <- 1..100 do
        prompt = "Prompt #{rem(i, 5) + 1}"
        assert {:ok, %{content: content}} = Client.generate(prompt, %{})
        assert content == @responses[prompt]
      end
    end

    test "keeps each backend's answers apart when switching between them" do
      stub_providers()

      for _round <- 1..10, {backend, expected} <- [test: "Answer 1", openai: "from openai"] do
        assert {:ok, response} = Client.generate("Prompt 1", %{backend: backend})
        assert response.content == expected
        assert response.backend == backend
      end
    end
  end

  describe "unusual input" do
    test "answers a prompt of almost 3 MB and counts its tokens" do
      prompt = String.duplicate("This is a very long prompt. ", 100_000)

      assert {:ok, response} = Client.generate(prompt, %{backend: :test})
      assert response.content == @default_response
      assert response.metadata.input_tokens == 700_000
    end

    test "answers unicode, control and special characters, and an empty prompt" do
      assert {:ok, %{content: "Здравствуйте!"}} = Client.generate("Привет мир 🌍", %{})

      for prompt <- [
            "émojis and spëciâl chars ñoño",
            "Arabic: مرحبا بالعالم",
            "Emoji fest: 🎉🚀🎯🔥💎⚡🌟🎊",
            "Special chars: !@#$%^&*()_+-=[]{}|;':\",./<>?",
            "Newlines and tabs:\n\t\r\n\t",
            "Zero width chars: ​‌‍﻿",
            ""
          ] do
        assert {:ok, response} = Client.generate(prompt, %{backend: :test})
        assert response.content == @default_response
        assert response.metadata.input_tokens == max(1, div(byte_size(prompt), 4))
      end
    end

    test "accepts every context key, and applies the limits it sets" do
      for context <- [
            %{temperature: 0.0},
            %{temperature: 2.0},
            %{timeout: 100},
            %{timeout: 60_000},
            %{stream: true},
            %{agent_id: "test-agent", operation: :test_operation},
            %{custom_field: "custom_value", nil_field: nil, nested_field: %{inner: "value"}}
          ] do
        assert {:ok, %{content: "Answer 2"}} = Client.generate("Prompt 2", context)
      end

      assert {:ok, response} = Client.generate("Unmatched", %{max_tokens: 1})
      assert response.content == "Defa"
      assert response.metadata.finish_reason == :length

      assert {:ok, %{content: @default_response}} =
               Client.generate("Unmatched", %{max_tokens: 10_000})
    end

    test "names what is wrong with an invalid request" do
      for {context, error} <- [
            {%{backend: :nonexistent}, {:unknown_backend, :nonexistent}},
            {%{backend: "test"}, {:unknown_backend, "test"}},
            {%{backend: :test, model: ""}, {:invalid_model, ""}},
            {%{backend: :test, model: 123}, {:invalid_model, 123}},
            {%{backend: :test, timeout: "invalid"}, {:invalid_timeout, "invalid"}},
            {%{backend: :test, max_tokens: "invalid"}, {:invalid_max_tokens, "invalid"}},
            {%{backend: :test, temperature: "invalid"}, {:invalid_temperature, "invalid"}}
          ] do
        assert {:error, ^error} = Client.generate("Prompt 1", context), inspect(context)
      end
    end

    test "falls back to the default backend and its model when the context names neither" do
      for context <- [%{}, %{backend: nil}, %{backend: :test}, %{model: "another-model"}] do
        assert {:ok, response} = Client.generate("Prompt 3", context)
        assert response.content == "Answer 3"
        assert response.model == Map.get(context, :model, "test-model-v1")
      end
    end
  end

  describe "every backend type" do
    test "answers through each one" do
      stub_providers()

      for {backend, expected} <- [
            test: "Answer 4",
            openai: "from openai",
            anthropic: "from anthropic",
            ollama: "from ollama",
            lm_studio: "from lm studio"
          ] do
        assert {:ok, response} = Client.generate("Prompt 4", %{backend: backend})
        assert {response.backend, response.content} == {backend, expected}
      end
    end

    test "is healthy and lists its models" do
      stub_providers()

      for backend <- Map.keys(@backends) do
        assert :ok = Client.health_check(backend), inspect(backend)
        assert {:ok, [_ | _] = models} = Client.list_models(backend), inspect(backend)
        assert Enum.all?(models, &is_binary(&1.name))
      end
    end

    test "estimates the cost of every prompt" do
      for backend <- Map.keys(@backends),
          prompt <- ["", "Prompt 1", String.duplicate("x", 4000)] do
        assert {:ok, estimate} = Client.estimate_cost(prompt, %{backend: backend})
        assert estimate.estimated_input_tokens == max(1, div(String.length(prompt), 4))
        assert is_float(estimate.estimated_cost_usd) and estimate.estimated_cost_usd >= 0.0
      end
    end
  end
end
