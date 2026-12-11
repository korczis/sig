defmodule Mix.Tasks.LlmTasksTest do
  use ExUnit.Case, async: false
  import ExUnit.CaptureIO

  alias Mix.Tasks.Llm.{Benchmark, Health, Models}
  alias Mix.Tasks.Llm.Test, as: LlmTest
  alias Sig.LLMStub

  # A priced OpenAI model answering from `Sig.LLMStub`: 10 prompt and 5 completion tokens at
  # gpt-4's $0.03 / $0.06 per 1K tokens cost $0.0006 a request
  @request_cost 0.0006

  defp with_stubbed_openai do
    original = Application.get_env(:sig, Sig.LLM.Client)

    openai = %{
      backend_type: :openai,
      model: "gpt-4",
      api_key: "sk-test-0123456789abcdefghij",
      timeout: 5_000
    }

    Application.put_env(
      :sig,
      Sig.LLM.Client,
      Keyword.put(original, :backends, %{openai: openai})
    )

    on_exit(fn ->
      Application.put_env(:sig, Sig.LLM.Client, original)
      # A refused request counts against the shared breaker
      Sig.CircuitBreaker.reset(:llm_circuit_breaker_openai)
    end)

    LLMStub.stub(fn
      %{path: "/v1/models"} ->
        {200, %{"data" => [%{"id" => "gpt-4", "object" => "model", "owned_by" => "openai"}]}}

      %{path: "/v1/chat/completions"} ->
        {200,
         %{
           "choices" => [%{"message" => %{"content" => "Hi"}, "finish_reason" => "stop"}],
           "usage" => %{"prompt_tokens" => 10, "completion_tokens" => 5, "total_tokens" => 15}
         }}
    end)
  end

  describe "Mix.Tasks.Llm.Health" do
    test "shows help when --help flag is provided" do
      output =
        capture_io(fn ->
          Health.run(["--help"])
        end)

      assert output =~ "Comprehensive health check for all LLM backends"
      assert output =~ "mix llm.health"
    end

    test "runs without errors" do
      # Start required services
      Application.ensure_all_started(:sig)

      output =
        capture_io(fn ->
          Health.run(["--backend", "test"])
        end)

      assert output =~ "LLM Backend Health Report"
      assert output =~ "All systems operational"
    end

    test "exits with a non-zero status when a backend is unhealthy" do
      output =
        capture_io(fn ->
          assert catch_exit(Health.run(["--backend", "no_such_backend"])) ==
                   {:shutdown, 1}
        end)

      assert output =~ "LLM Backend Health Report"
      refute output =~ "All systems operational"
    end
  end

  describe "Mix.Tasks.Llm.Test" do
    test "shows help when --help flag is provided" do
      output =
        capture_io(fn ->
          LlmTest.run(["--help"])
        end)

      assert output =~ "Comprehensive testing suite for LLM backends"
      assert output =~ "mix llm.test"
    end

    test "runs basic test suite" do
      # Start required services
      Application.ensure_all_started(:sig)

      # The test backend answers with canned replies that carry none of the keywords the
      # functional cases look for, so the suite reports failures and exits non-zero
      output =
        capture_io(fn ->
          assert catch_exit(LlmTest.run(["--backend", "test", "--suite", "functional"])) ==
                   {:shutdown, 1}
        end)

      assert output =~ "Starting LLM backend test suite"
      assert output =~ "LLM Backend Test Results"
    end
  end

  describe "Mix.Tasks.Llm.Models" do
    test "shows help when --help flag is provided" do
      output =
        capture_io(fn ->
          Models.run(["--help"])
        end)

      assert output =~ "Comprehensive model management for LLM backends"
      assert output =~ "mix llm.models"
    end

    test "lists models without errors" do
      # Start required services
      Application.ensure_all_started(:sig)

      output =
        capture_io(fn ->
          Models.run(["--backend", "test"])
        end)

      assert output =~ "LLM Model Directory"
      assert output =~ "test-model-v1"
    end

    test "shows a model found by name" do
      output =
        capture_io(fn ->
          Models.run(["--backend", "test", "--info", "test-model-v1"])
        end)

      assert output =~ "Model Information"
      assert output =~ "test-model-v1 (test)"
    end

    test "describes every field a backend reports and skips the rest" do
      model = %{
        name: "big-model",
        id: "big-model:latest",
        description: "A model",
        provider: :ollama,
        max_tokens: 4096,
        context_window: 8192,
        capabilities: [:text_generation, :embeddings],
        cost_per_input_token: 0.002,
        cost_per_output_token: 0.004,
        size_bytes: 3 * 1024 * 1024,
        parameter_count: 7_000_000
      }

      lines = Models.model_info_lines(model)

      assert "ID: big-model:latest" in lines
      assert "Description: A model" in lines
      assert "Provider: ollama" in lines
      assert "Capabilities: text_generation, embeddings" in lines
      assert "Input Cost per Token: $0.002" in lines
      assert "Output Cost per Token: $0.004" in lines
      assert Enum.any?(lines, &(&1 =~ ~r/^Size: 3\b.* MB$/))
      assert Enum.any?(lines, &String.starts_with?(&1, "Parameters: "))
      assert Enum.any?(lines, &String.starts_with?(&1, "Max Tokens: "))

      assert Models.model_info_lines(%{name: "m", id: "m", capabilities: []}) == []
    end

    test "describes every model when verbose" do
      output = capture_io(fn -> Models.run(["--backend", "test", "--verbose"]) end)

      assert output =~ "📋 test-model-v1"
      assert output =~ "📋 test-model-v2"
      assert output =~ "        Capabilities: text_generation, conversation, function_calling"
      assert output =~ "        Input Cost per Token: $0.0"
      assert output =~ "        Context Window: 16,384"
    end

    test "draws the capabilities matrix with a column per capability" do
      output = capture_io(fn -> Models.run(["--capabilities", "--backend", "test"]) end)

      assert output =~ "Model                     conversation function_calling text_generation"

      row =
        "test-model-v1 (test)      " <>
          String.pad_trailing("✓", 12) <> " " <> String.duplicate(" ", 16) <> " " <> "✓"

      assert output =~ row <> String.duplicate(" ", 14) <> "\n"
    end

    test "names each backend it could not ask, and why" do
      # No stub answers: the provider backends are unreachable or have no API key
      output = capture_io(fn -> Models.run(["--verbose"]) end)

      assert output =~ "🧪 ✅ TEST"
      assert output =~ "🤖 ❌ OPENAI"
      assert output =~ "🧠 ❌ ANTHROPIC"
      assert output =~ "🦙 ❌ OLLAMA"
      assert output =~ "🏠 ❌ LM_STUDIO"
      assert output =~ "    ollama: Error - "

      output = capture_io(fn -> Models.run(["--backend", "gemini"]) end)
      assert output =~ "⚙️ ❌ GEMINI"
    end

    test "reports a quick test the backend refused" do
      with_stubbed_openai()

      LLMStub.stub(fn
        %{path: "/v1/models"} -> {200, %{"data" => [%{"id" => "gpt-4", "object" => "model"}]}}
        %{path: "/v1/chat/completions"} -> {401, %{"error" => %{"message" => "bad key"}}}
      end)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          output =
            capture_io(fn ->
              Models.run(["--backend", "openai", "--info", "gpt-4", "--verbose"])
            end)

          assert output =~ "❌ Test failed: :invalid_api_key"
        end)

      assert log =~ "[warning] OpenAI API error"
      assert log =~ "[warning] LLM request failed"
    end

    test "compares models by family with their context windows" do
      output = capture_io(fn -> Models.run(["--compare", "--backend", "test"]) end)

      assert output =~ "Total Models: 2"
      assert output =~ "🧪 test-model-v2 (16,384 ctx)"
    end

    test "prices sample requests at the backend's input and output prices" do
      with_stubbed_openai()

      output = capture_io(fn -> Models.run(["--costs", "--backend", "openai"]) end)

      # gpt-4: $0.03 / $0.06 per 1K tokens
      assert output =~ "🤖 gpt-4 (openai)"
      assert output =~ "Short Query (100 tokens): $0.003 as input, $0.006 as output"
      assert output =~ "Long Analysis (10000 tokens): $0.3 as input, $0.6 as output"
    end

    test "calls a model without a price free" do
      output = capture_io(fn -> Models.run(["--costs", "--backend", "test"]) end)

      assert output =~ "🧪 test-model-v1 (test)"
      assert output =~ "Medium Document (1000 tokens): free"
    end

    test "prices the quick test at what the backend reports" do
      with_stubbed_openai()

      output =
        capture_io(fn ->
          Models.run(["--backend", "openai", "--info", "gpt-4", "--verbose"])
        end)

      assert output =~ "gpt-4 (openai)"
      assert output =~ "Tokens used: 15"
      assert output =~ "Estimated cost: $#{@request_cost}"
    end

    test "stops with an error for a model no backend has" do
      assert_raise Mix.Error, ~r/Model 'no-such-model' not found/, fn ->
        capture_io(fn ->
          Models.run(["--backend", "test", "--info", "no-such-model"])
        end)
      end
    end
  end

  describe "Mix.Tasks.Llm.Benchmark" do
    test "shows help when --help flag is provided" do
      output =
        capture_io(fn ->
          Benchmark.run(["--help"])
        end)

      assert output =~ "Comprehensive benchmarking suite for LLM backends"
      assert output =~ "mix llm.benchmark"
    end

    test "runs benchmark without errors" do
      # Start required services
      Application.ensure_all_started(:sig)

      output =
        capture_io(fn ->
          Benchmark.run([
            "--backend",
            "test",
            "--duration",
            "1",
            "--iterations",
            "1"
          ])
        end)

      assert output =~ "Starting LLM Benchmark Suite"
    end

    @tag :tmp_dir
    test "sums the cost the backend reports for each request", %{tmp_dir: tmp_dir} do
      with_stubbed_openai()
      json = Path.join(tmp_dir, "benchmark.json")

      capture_io(fn ->
        Benchmark.run(~w(--backend openai --suite cost --iterations 1 --json --output #{json}))
      end)

      assert %{"backend_results" => [%{"backend" => "openai", "summary" => summary}]} =
               json |> File.read!() |> Jason.decode!()

      # One request per benchmark prompt, every one of them answered and priced
      assert %{"analyzed_prompts" => 5, "total_requests" => 5, "total_tokens" => 75} = summary
      assert_in_delta summary["total_cost"], 5 * @request_cost, 1.0e-9
      assert_in_delta summary["avg_cost_per_request"], @request_cost, 1.0e-9
    end
  end
end
