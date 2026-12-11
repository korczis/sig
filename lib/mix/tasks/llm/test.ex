defmodule Mix.Tasks.Llm.Test do
  @moduledoc """
  Comprehensive testing suite for LLM backends.

  This task provides extensive testing capabilities for all LLM backends,
  including functionality tests, performance benchmarks, and integration tests.

  ## Usage

      mix llm.test                                    # Test all backends
      mix llm.test --backend openai                   # Test specific backend
      mix llm.test --suite functional                 # Run specific test suite
      mix llm.test --benchmark                        # Include performance benchmarks
      mix llm.test --stress                           # Run stress tests
      mix llm.test --report json                      # Generate JSON report

  ## Test Suites

  - **functional**: Basic functionality tests (default)
  - **integration**: Integration tests with real APIs
  - **performance**: Performance and latency tests
  - **stress**: High-load stress tests
  - **compatibility**: Model compatibility tests

  ## Examples

      # Run functional tests on all backends
      mix llm.test

      # Benchmark OpenAI backend performance
      mix llm.test --backend openai --benchmark

      # Full integration test suite
      mix llm.test --suite integration --verbose

      # Generate detailed report
      mix llm.test --report json --output test_report.json
  """

  use Mix.Task
  alias Sig.LLM.Client
  require Logger

  @switches [
    backend: :string,
    suite: :string,
    benchmark: :boolean,
    stress: :boolean,
    report: :string,
    output: :string,
    verbose: :boolean,
    timeout: :integer,
    iterations: :integer,
    help: :boolean
  ]

  @aliases [
    b: :backend,
    s: :suite,
    r: :report,
    o: :output,
    v: :verbose,
    t: :timeout,
    i: :iterations,
    h: :help
  ]

  @default_test_cases [
    %{
      name: "basic_generation",
      prompt: "Hello! Please respond with a brief greeting.",
      expected_keywords: ["hello", "hi", "greet"],
      max_tokens: 50
    },
    %{
      name: "reasoning",
      prompt: "What is 2 + 2? Please show your work.",
      expected_keywords: ["4", "four", "plus", "add"],
      max_tokens: 100
    },
    %{
      name: "creative",
      prompt: "Write a short haiku about coding.",
      expected_keywords: ["code", "program", "debug", "build"],
      max_tokens: 100
    },
    %{
      name: "factual",
      prompt: "What is the capital of France?",
      expected_keywords: ["paris"],
      max_tokens: 50
    }
  ]

  @impl Mix.Task
  def run(args) do
    {options, [], []} = OptionParser.parse(args, switches: @switches, aliases: @aliases)

    if options[:help] do
      show_help()
      :ok
    else
      # Start application if needed
      Mix.Task.run("app.start")

      test_config = %{
        backends: get_backends_to_test(options),
        suite: options[:suite] || "functional",
        benchmark: options[:benchmark] || false,
        stress: options[:stress] || false,
        timeout: options[:timeout] || 60_000,
        iterations: options[:iterations] || 1,
        verbose: options[:verbose] || false
      }

      results = run_test_suite(test_config)

      output_results(results, options)
    end
  end

  defp show_help do
    IO.puts(@moduledoc)
  end

  defp get_backends_to_test(options) do
    if backend = options[:backend] do
      [String.to_atom(backend)]
    else
      [:test, :openai, :anthropic, :ollama, :lm_studio]
    end
  end

  defp run_test_suite(config) do
    Mix.shell().info("🧪 Starting LLM backend test suite...")
    Mix.shell().info("   Suite: #{config.suite}")
    Mix.shell().info("   Backends: #{Enum.join(config.backends, ", ")}")
    Mix.shell().info("")

    start_time = System.monotonic_time(:millisecond)

    results = %{
      suite: config.suite,
      started_at: DateTime.utc_now(),
      config: config,
      backend_results: run_backend_tests(config),
      benchmarks: if(config.benchmark, do: run_benchmarks(config), else: []),
      stress_tests: if(config.stress, do: run_stress_tests(config), else: [])
    }

    end_time = System.monotonic_time(:millisecond)
    total_duration = end_time - start_time

    Map.put(results, :duration_ms, total_duration)
    |> Map.put(:completed_at, DateTime.utc_now())
    |> add_summary()
  end

  defp run_backend_tests(config) do
    config.backends
    |> Enum.map(fn backend ->
      Mix.shell().info("Testing #{backend}...")
      test_backend(backend, config)
    end)
  end

  defp test_backend(backend, config) do
    test_cases = get_test_cases(config.suite)

    results =
      test_cases
      |> Enum.map(fn test_case ->
        run_test_case(backend, test_case, config)
      end)

    %{
      backend: backend,
      test_cases: results,
      passed: Enum.count(results, & &1.passed),
      failed: Enum.count(results, &(not &1.passed)),
      total: length(results)
    }
  end

  defp get_test_cases("functional"), do: @default_test_cases
  defp get_test_cases("integration"), do: @default_test_cases ++ integration_test_cases()
  defp get_test_cases("performance"), do: performance_test_cases()
  defp get_test_cases("compatibility"), do: compatibility_test_cases()
  defp get_test_cases(_), do: @default_test_cases

  defp integration_test_cases do
    [
      %{
        name: "conversation_context",
        prompt: "Continue our conversation about AI.",
        conversation: [
          %{role: "user", content: "Tell me about AI"},
          %{role: "assistant", content: "AI is artificial intelligence..."}
        ],
        expected_keywords: ["ai", "artificial", "intelligence", "continue"],
        max_tokens: 100
      },
      %{
        name: "parameter_handling",
        prompt: "Write exactly 5 words.",
        max_tokens: 10,
        temperature: 0.1,
        expected_validation: :token_limit
      }
    ]
  end

  defp performance_test_cases do
    [
      %{
        name: "latency_test",
        prompt: "Hi",
        max_tokens: 5,
        measure: :latency
      },
      %{
        name: "throughput_test",
        prompt: "Generate a paragraph about technology.",
        max_tokens: 200,
        measure: :throughput
      }
    ]
  end

  defp compatibility_test_cases do
    [
      %{
        name: "model_selection",
        prompt: "Hello",
        models: ["default", "large", "fast"],
        max_tokens: 20
      },
      %{
        name: "parameter_compatibility",
        prompt: "Test",
        test_params: [
          %{temperature: 0.0},
          %{temperature: 1.0},
          %{max_tokens: 1},
          %{max_tokens: 1000}
        ]
      }
    ]
  end

  defp run_test_case(backend, test_case, config) do
    start_time = System.monotonic_time(:millisecond)

    if config.verbose do
      Mix.shell().info("  Running: #{test_case.name}")
    end

    try do
      context = build_test_context(test_case, config)

      result = Client.generate(test_case.prompt, %{backend: backend} |> Map.merge(context))

      end_time = System.monotonic_time(:millisecond)
      duration = end_time - start_time

      case result do
        {:ok, response} ->
          validation = validate_response(response, test_case)

          %{
            name: test_case.name,
            passed: validation.passed,
            response: response.content,
            tokens_used: response.metadata.tokens_used,
            duration_ms: duration,
            validation: validation,
            error: nil
          }

        {:error, reason} ->
          %{
            name: test_case.name,
            passed: false,
            response: nil,
            tokens_used: 0,
            duration_ms: duration,
            validation: %{passed: false, reason: "Generation failed"},
            error: inspect(reason)
          }
      end
    rescue
      error ->
        end_time = System.monotonic_time(:millisecond)
        duration = end_time - start_time

        %{
          name: test_case.name,
          passed: false,
          response: nil,
          tokens_used: 0,
          duration_ms: duration,
          validation: %{passed: false, reason: "Exception occurred"},
          error: inspect(error)
        }
    end
  end

  defp build_test_context(test_case, config) do
    context = %{
      timeout: config.timeout,
      max_tokens: test_case[:max_tokens] || 100
    }

    context =
      if test_case[:temperature] do
        Map.put(context, :temperature, test_case.temperature)
      else
        context
      end

    context =
      if test_case[:conversation] do
        Map.put(context, :conversation, test_case.conversation)
      else
        context
      end

    context
  end

  defp validate_response(response, test_case) do
    validations = []

    # Check for expected keywords
    validations =
      if test_case[:expected_keywords] do
        content_lower = String.downcase(response.content)

        keyword_found =
          Enum.any?(test_case.expected_keywords, fn keyword ->
            String.contains?(content_lower, String.downcase(keyword))
          end)

        validations ++
          [
            %{
              type: :keywords,
              passed: keyword_found,
              message: if(keyword_found, do: "Keywords found", else: "No expected keywords found")
            }
          ]
      else
        validations
      end

    # Check response is not empty
    validations =
      validations ++
        [
          %{
            type: :non_empty,
            passed: String.trim(response.content) != "",
            message:
              if(String.trim(response.content) != "",
                do: "Response not empty",
                else: "Response is empty"
              )
          }
        ]

    # Check token usage
    validations =
      if test_case[:max_tokens] do
        # Allow 20% tolerance
        within_limit = response.metadata.tokens_used <= test_case.max_tokens * 1.2

        validations ++
          [
            %{
              type: :token_limit,
              passed: within_limit,
              message: if(within_limit, do: "Within token limit", else: "Exceeded token limit")
            }
          ]
      else
        validations
      end

    passed = Enum.all?(validations, & &1.passed)

    %{
      passed: passed,
      validations: validations,
      summary: if(passed, do: "All validations passed", else: "Some validations failed")
    }
  end

  defp run_benchmarks(config) do
    if config.benchmark do
      Mix.shell().info("\n🏁 Running performance benchmarks...")

      config.backends
      |> Enum.map(fn backend ->
        benchmark_backend(backend, config)
      end)
    else
      []
    end
  end

  defp benchmark_backend(backend, config) do
    iterations = max(config.iterations, 5)
    prompt = "Hello, this is a benchmark test."

    Mix.shell().info("  Benchmarking #{backend} (#{iterations} iterations)...")

    results =
      1..iterations
      |> Enum.map(fn _i ->
        start_time = System.monotonic_time(:millisecond)

        result =
          Client.generate(prompt, %{
            backend: backend,
            max_tokens: 10,
            timeout: config.timeout
          })

        end_time = System.monotonic_time(:millisecond)
        duration = end_time - start_time

        case result do
          {:ok, response} ->
            %{success: true, duration: duration, tokens: response.metadata.tokens_used}

          {:error, _} ->
            %{success: false, duration: duration, tokens: 0}
        end
      end)

    successful = Enum.filter(results, & &1.success)

    if length(successful) > 0 do
      avg_duration =
        successful |> Enum.map(& &1.duration) |> Enum.sum() |> div(length(successful))

      avg_tokens = successful |> Enum.map(& &1.tokens) |> Enum.sum() |> div(length(successful))

      %{
        backend: backend,
        iterations: iterations,
        successful: length(successful),
        failed: length(results) - length(successful),
        avg_duration_ms: avg_duration,
        avg_tokens: avg_tokens,
        tokens_per_second:
          if(avg_duration > 0, do: round(avg_tokens * 1000 / avg_duration), else: 0)
      }
    else
      %{
        backend: backend,
        iterations: iterations,
        successful: 0,
        failed: length(results),
        error: "All benchmark iterations failed"
      }
    end
  end

  defp run_stress_tests(config) do
    if config.stress do
      Mix.shell().info("\n💪 Running stress tests...")
      # TODO: Implement stress testing logic
      []
    else
      []
    end
  end

  defp add_summary(results) do
    backend_results = results.backend_results

    total_tests = Enum.sum(Enum.map(backend_results, & &1.total))
    total_passed = Enum.sum(Enum.map(backend_results, & &1.passed))
    total_failed = Enum.sum(Enum.map(backend_results, & &1.failed))

    success_rate = if total_tests > 0, do: round(total_passed / total_tests * 100), else: 0

    summary = %{
      total_backends: length(backend_results),
      total_tests: total_tests,
      passed: total_passed,
      failed: total_failed,
      success_rate: success_rate,
      duration_seconds: round(results.duration_ms / 1000)
    }

    Map.put(results, :summary, summary)
  end

  defp output_results(results, options) do
    case options[:report] do
      "json" -> output_json_report(results, options)
      _ -> output_console_report(results, options)
    end

    # A non-zero exit status when a test failed; exit/1 rather than System.halt/1,
    # which would also stop a test run or an IEx session
    unless results.summary.success_rate == 100 do
      exit({:shutdown, 1})
    end
  end

  defp output_json_report(results, options) do
    json = Jason.encode!(results, pretty: true)

    if output_file = options[:output] do
      File.write!(output_file, json)
      Mix.shell().info("JSON report written to #{output_file}")
    else
      IO.puts(json)
    end
  end

  defp output_console_report(results, options) do
    Mix.shell().info("\n" <> String.duplicate("=", 60))
    Mix.shell().info("🧪 LLM Backend Test Results")
    Mix.shell().info(String.duplicate("=", 60))

    # Summary
    summary = results.summary
    Mix.shell().info("📊 Summary:")
    Mix.shell().info("   Duration: #{summary.duration_seconds}s")
    Mix.shell().info("   Backends: #{summary.total_backends}")
    Mix.shell().info("   Total Tests: #{summary.total_tests}")
    Mix.shell().info("   Passed: #{summary.passed} (#{summary.success_rate}%)")
    Mix.shell().info("   Failed: #{summary.failed}")

    # Backend details
    Mix.shell().info("\n🔍 Backend Results:")

    Enum.each(results.backend_results, fn backend_result ->
      status_icon = if backend_result.passed == backend_result.total, do: "✅", else: "❌"

      Mix.shell().info("\n#{status_icon} #{String.upcase(to_string(backend_result.backend))}")
      Mix.shell().info("   Tests: #{backend_result.passed}/#{backend_result.total} passed")

      if options[:verbose] do
        Enum.each(backend_result.test_cases, fn test ->
          test_icon = if test.passed, do: "  ✓", else: "  ✗"
          Mix.shell().info("#{test_icon} #{test.name} (#{test.duration_ms}ms)")

          if not test.passed and test.error do
            Mix.shell().info("     Error: #{test.error}")
          end
        end)
      end
    end)

    # Benchmarks
    if length(results.benchmarks) > 0 do
      Mix.shell().info("\n🏁 Benchmark Results:")

      Enum.each(results.benchmarks, fn benchmark ->
        Mix.shell().info(
          "  #{benchmark.backend}: #{benchmark.avg_duration_ms}ms avg, #{benchmark.tokens_per_second} tokens/sec"
        )
      end)
    end

    overall_status =
      case summary.success_rate do
        100 -> "✅ All tests passed!"
        rate when rate >= 80 -> "⚠️  Most tests passed (#{rate}%)"
        _ -> "❌ Many tests failed (#{summary.success_rate}%)"
      end

    Mix.shell().info("\n" <> String.duplicate("=", 60))
    Mix.shell().info(overall_status)
    Mix.shell().info("")
  end
end
