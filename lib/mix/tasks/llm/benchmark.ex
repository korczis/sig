defmodule Mix.Tasks.Llm.Benchmark do
  @moduledoc """
  Comprehensive benchmarking suite for LLM backends.

  This task provides detailed performance benchmarking capabilities across
  all LLM backends, measuring latency, throughput, cost efficiency, and
  quality metrics under various load conditions.

  ## Usage

      mix llm.benchmark                        # Benchmark all backends
      mix llm.benchmark --backend openai       # Benchmark specific backend
      mix llm.benchmark --suite performance    # Run specific benchmark suite
      mix llm.benchmark --concurrent 10        # Set concurrent requests
      mix llm.benchmark --duration 60          # Run for specific duration (seconds)

  ## Benchmark Suites

  - **performance**: Latency and throughput tests (default)
  - **load**: High-concurrency load testing
  - **cost**: Cost efficiency analysis
  - **quality**: Response quality evaluation
  - **comprehensive**: All benchmark types

  ## Metrics Measured

  - Response latency (p50, p95, p99)
  - Throughput (requests/tokens per second)
  - Cost per token/request
  - Error rates and reliability
  - Resource utilization

  ## Examples

      # Basic performance benchmark
      mix llm.benchmark

      # Load test with 50 concurrent users
      mix llm.benchmark --suite load --concurrent 50

      # Cost analysis across all backends
      mix llm.benchmark --suite cost --verbose

      # Export results to JSON for analysis
      mix llm.benchmark --json --output benchmark_results.json
  """

  use Mix.Task
  alias Sig.LLM.Client
  require Logger

  @switches [
    backend: :string,
    suite: :string,
    concurrent: :integer,
    duration: :integer,
    iterations: :integer,
    verbose: :boolean,
    json: :boolean,
    output: :string,
    help: :boolean
  ]

  @aliases [
    b: :backend,
    s: :suite,
    c: :concurrent,
    d: :duration,
    i: :iterations,
    v: :verbose,
    j: :json,
    o: :output,
    h: :help
  ]

  @benchmark_prompts %{
    short: "Hello!",
    medium: "Explain the concept of machine learning in simple terms for a beginner.",
    long:
      "Write a comprehensive analysis of the current state of artificial intelligence, covering recent developments, applications, challenges, and future prospects. Include specific examples and discuss both benefits and potential risks.",
    creative:
      "Write a short story about a robot learning to paint, incorporating themes of creativity and consciousness.",
    technical:
      "Explain how transformer neural networks work, including attention mechanisms and their mathematical foundations."
  }

  @impl Mix.Task
  def run(args) do
    {options, [], []} = OptionParser.parse(args, switches: @switches, aliases: @aliases)

    if options[:help] do
      show_help()
    else
      # Start application if needed
      Mix.Task.run("app.start")

      config = %{
        backends: get_backends_to_benchmark(options),
        suite: options[:suite] || "performance",
        concurrent: options[:concurrent] || 5,
        duration: options[:duration] || 30,
        iterations: options[:iterations] || 10,
        verbose: options[:verbose] || false
      }

      Mix.shell().info("🏁 Starting LLM Benchmark Suite")
      Mix.shell().info("   Suite: #{config.suite}")
      Mix.shell().info("   Backends: #{Enum.join(config.backends, ", ")}")
      Mix.shell().info("   Configuration: #{format_config(config)}")
      Mix.shell().info("")

      results = run_benchmark_suite(config)
      output_benchmark_results(results, options)
    end
  end

  defp show_help do
    IO.puts(@moduledoc)
  end

  defp get_backends_to_benchmark(options) do
    if backend = options[:backend] do
      [String.to_atom(backend)]
    else
      [:test, :openai, :anthropic, :ollama, :lm_studio]
    end
  end

  defp format_config(config) do
    parts = ["#{config.concurrent} concurrent"]

    parts =
      if config.duration do
        parts ++ ["#{config.duration}s duration"]
      else
        parts
      end

    parts =
      if config.iterations do
        parts ++ ["#{config.iterations} iterations"]
      else
        parts
      end

    Enum.join(parts, ", ")
  end

  defp run_benchmark_suite(config) do
    start_time = System.monotonic_time(:millisecond)

    results = %{
      suite: config.suite,
      config: config,
      started_at: DateTime.utc_now(),
      backend_results: []
    }

    backend_results =
      config.backends
      |> Enum.map(fn backend ->
        Mix.shell().info("🔥 Benchmarking #{backend}...")
        benchmark_backend(backend, config)
      end)

    end_time = System.monotonic_time(:millisecond)
    total_duration = end_time - start_time

    results
    |> Map.put(:backend_results, backend_results)
    |> Map.put(:completed_at, DateTime.utc_now())
    |> Map.put(:total_duration_ms, total_duration)
    |> add_benchmark_summary()
  end

  defp benchmark_backend(backend, config) do
    case config.suite do
      "performance" -> run_performance_benchmark(backend, config)
      "load" -> run_load_benchmark(backend, config)
      "cost" -> run_cost_benchmark(backend, config)
      "quality" -> run_quality_benchmark(backend, config)
      "comprehensive" -> run_comprehensive_benchmark(backend, config)
      _ -> run_performance_benchmark(backend, config)
    end
  end

  defp run_performance_benchmark(backend, config) do
    Mix.shell().info("  Running performance tests...")

    prompt_results =
      @benchmark_prompts
      |> Enum.map(fn {type, prompt} ->
        %{
          prompt_type: type,
          prompt: prompt,
          results: run_latency_test(backend, prompt, config)
        }
      end)

    %{
      backend: backend,
      suite: "performance",
      prompt_results: prompt_results,
      summary: calculate_performance_summary(prompt_results)
    }
  end

  defp run_latency_test(backend, prompt, config) do
    iterations = config.iterations

    results =
      1..iterations
      |> Enum.map(fn _i ->
        measure_single_request(backend, prompt, config)
      end)

    successful = Enum.filter(results, & &1.success)

    if length(successful) > 0 do
      latencies = Enum.map(successful, & &1.latency_ms)

      %{
        total_requests: iterations,
        successful_requests: length(successful),
        failed_requests: iterations - length(successful),
        success_rate: length(successful) / iterations * 100,
        latency: calculate_latency_stats(latencies),
        throughput: calculate_throughput_stats(successful),
        tokens: calculate_token_stats(successful)
      }
    else
      %{
        total_requests: iterations,
        successful_requests: 0,
        failed_requests: iterations,
        success_rate: 0,
        error: "All requests failed"
      }
    end
  end

  defp measure_single_request(backend, prompt, _config) do
    start_time = System.monotonic_time(:millisecond)

    try do
      result =
        Client.generate(prompt, %{
          backend: backend,
          max_tokens: 200,
          timeout: 60_000
        })

      end_time = System.monotonic_time(:millisecond)
      latency = end_time - start_time

      case result do
        {:ok, response} ->
          %{
            success: true,
            latency_ms: latency,
            tokens_used: response.metadata.tokens_used,
            # What the backend priced the request at; a model without a price adds nothing
            cost: Map.get(response.metadata, :estimated_cost_usd) || 0.0,
            response_length: String.length(response.content)
          }

        {:error, reason} ->
          %{
            success: false,
            latency_ms: latency,
            error: inspect(reason),
            tokens_used: 0,
            cost: 0.0,
            response_length: 0
          }
      end
    rescue
      error ->
        end_time = System.monotonic_time(:millisecond)
        latency = end_time - start_time

        %{
          success: false,
          latency_ms: latency,
          error: inspect(error),
          tokens_used: 0,
          cost: 0.0,
          response_length: 0
        }
    end
  end

  defp calculate_latency_stats(latencies) when length(latencies) > 0 do
    sorted = Enum.sort(latencies)
    count = length(sorted)

    %{
      min: Enum.min(sorted),
      max: Enum.max(sorted),
      mean: round(Enum.sum(sorted) / count),
      p50: percentile(sorted, 50),
      p95: percentile(sorted, 95),
      p99: percentile(sorted, 99)
    }
  end

  defp calculate_latency_stats(_), do: %{}

  defp calculate_throughput_stats(successful_results) when length(successful_results) > 0 do
    total_tokens = Enum.sum(Enum.map(successful_results, & &1.tokens_used))
    total_time_seconds = Enum.sum(Enum.map(successful_results, & &1.latency_ms)) / 1000

    %{
      requests_per_second:
        if(total_time_seconds > 0,
          do: round(length(successful_results) / total_time_seconds),
          else: 0
        ),
      tokens_per_second:
        if(total_time_seconds > 0, do: round(total_tokens / total_time_seconds), else: 0),
      avg_tokens_per_request:
        if(length(successful_results) > 0,
          do: round(total_tokens / length(successful_results)),
          else: 0
        )
    }
  end

  defp calculate_throughput_stats(_), do: %{}

  defp calculate_token_stats(successful_results) when length(successful_results) > 0 do
    tokens = Enum.map(successful_results, & &1.tokens_used)

    %{
      total_tokens: Enum.sum(tokens),
      avg_tokens: round(Enum.sum(tokens) / length(tokens)),
      min_tokens: Enum.min(tokens),
      max_tokens: Enum.max(tokens)
    }
  end

  defp calculate_token_stats(_), do: %{}

  defp percentile(sorted_list, percentile) do
    count = length(sorted_list)
    index = max(0, round(percentile / 100 * count) - 1)
    Enum.at(sorted_list, index)
  end

  defp run_load_benchmark(backend, config) do
    Mix.shell().info("  Running load tests with #{config.concurrent} concurrent requests...")

    # Run concurrent load test
    tasks =
      1..config.concurrent
      |> Enum.map(fn _i ->
        Task.async(fn ->
          run_load_worker(backend, config)
        end)
      end)

    # Wait for all tasks to complete
    results = Task.await_many(tasks, 120_000)

    %{
      backend: backend,
      suite: "load",
      concurrent_requests: config.concurrent,
      worker_results: results,
      summary: calculate_load_summary(results)
    }
  end

  defp run_load_worker(backend, config) do
    duration_ms = config.duration * 1000
    start_time = System.monotonic_time(:millisecond)
    end_time = start_time + duration_ms

    requests = collect_requests_until(end_time, backend, @benchmark_prompts.short, config, [])

    %{
      requests: length(requests),
      successful: Enum.count(requests, & &1.success),
      failed: Enum.count(requests, &(not &1.success)),
      total_tokens: Enum.sum(Enum.map(requests, & &1.tokens_used)),
      avg_latency:
        if(length(requests) > 0,
          do: round(Enum.sum(Enum.map(requests, & &1.latency_ms)) / length(requests)),
          else: 0
        )
    }
  end

  # Fake while loop using recursion
  defp collect_requests_until(end_time, backend, prompt, config, acc) do
    current_time = System.monotonic_time(:millisecond)

    if current_time >= end_time do
      acc
    else
      request_result = measure_single_request(backend, prompt, config)
      collect_requests_until(end_time, backend, prompt, config, [request_result | acc])
    end
  end

  defp calculate_load_summary(worker_results) do
    total_requests = Enum.sum(Enum.map(worker_results, & &1.requests))
    total_successful = Enum.sum(Enum.map(worker_results, & &1.successful))
    total_failed = Enum.sum(Enum.map(worker_results, & &1.failed))
    total_tokens = Enum.sum(Enum.map(worker_results, & &1.total_tokens))

    avg_latencies = Enum.map(worker_results, & &1.avg_latency)

    overall_avg_latency =
      if length(avg_latencies) > 0,
        do: round(Enum.sum(avg_latencies) / length(avg_latencies)),
        else: 0

    %{
      total_requests: total_requests,
      successful_requests: total_successful,
      failed_requests: total_failed,
      success_rate: if(total_requests > 0, do: total_successful / total_requests * 100, else: 0),
      total_tokens: total_tokens,
      avg_latency_ms: overall_avg_latency,
      concurrent_workers: length(worker_results)
    }
  end

  defp run_cost_benchmark(backend, config) do
    Mix.shell().info("  Running cost analysis...")

    prompt_costs =
      @benchmark_prompts
      |> Enum.map(fn {type, prompt} ->
        cost_result = measure_cost_efficiency(backend, prompt, config)
        %{prompt_type: type, cost_data: cost_result}
      end)

    %{
      backend: backend,
      suite: "cost",
      prompt_costs: prompt_costs,
      summary: calculate_cost_summary(prompt_costs)
    }
  end

  defp measure_cost_efficiency(backend, prompt, config) do
    # Fewer iterations for cost analysis
    iterations = min(config.iterations, 5)

    results =
      1..iterations
      |> Enum.map(fn _i ->
        measure_single_request(backend, prompt, config)
      end)
      |> Enum.filter(& &1.success)

    if length(results) > 0 do
      total_cost = Enum.sum(Enum.map(results, & &1.cost))
      total_tokens = Enum.sum(Enum.map(results, & &1.tokens_used))

      %{
        requests: length(results),
        total_cost: total_cost,
        avg_cost_per_request: total_cost / length(results),
        total_tokens: total_tokens,
        avg_cost_per_token: if(total_tokens > 0, do: total_cost / total_tokens, else: 0.0),
        avg_tokens_per_request: total_tokens / length(results)
      }
    else
      %{error: "No successful requests for cost analysis"}
    end
  end

  defp calculate_cost_summary(prompt_costs) do
    successful_analyses = Enum.filter(prompt_costs, &(not Map.has_key?(&1.cost_data, :error)))

    if length(successful_analyses) > 0 do
      total_cost = Enum.sum(Enum.map(successful_analyses, & &1.cost_data.total_cost))
      total_tokens = Enum.sum(Enum.map(successful_analyses, & &1.cost_data.total_tokens))
      total_requests = Enum.sum(Enum.map(successful_analyses, & &1.cost_data.requests))

      %{
        analyzed_prompts: length(successful_analyses),
        total_cost: total_cost,
        total_tokens: total_tokens,
        total_requests: total_requests,
        avg_cost_per_token: if(total_tokens > 0, do: total_cost / total_tokens, else: 0.0),
        avg_cost_per_request: if(total_requests > 0, do: total_cost / total_requests, else: 0.0)
      }
    else
      %{error: "No successful cost analyses"}
    end
  end

  defp run_quality_benchmark(backend, _config) do
    Mix.shell().info("  Running quality evaluation...")

    # Quality metrics would be more complex in a real implementation
    # This is a simplified version
    %{
      backend: backend,
      suite: "quality",
      note: "Quality benchmarking requires more sophisticated evaluation metrics",
      placeholder: true
    }
  end

  defp run_comprehensive_benchmark(backend, config) do
    Mix.shell().info("  Running comprehensive benchmark suite...")

    performance = run_performance_benchmark(backend, config)
    load = run_load_benchmark(backend, config)
    cost = run_cost_benchmark(backend, config)

    %{
      backend: backend,
      suite: "comprehensive",
      performance: performance,
      load: load,
      cost: cost
    }
  end

  defp calculate_performance_summary(prompt_results) do
    successful_prompts =
      Enum.filter(prompt_results, fn pr ->
        pr.results && pr.results.successful_requests > 0
      end)

    if length(successful_prompts) > 0 do
      all_latencies =
        successful_prompts
        |> Enum.flat_map(fn pr ->
          if pr.results.latency do
            [pr.results.latency.mean]
          else
            []
          end
        end)

      avg_success_rate =
        successful_prompts
        |> Enum.map(& &1.results.success_rate)
        |> Enum.sum()
        |> Kernel./(length(successful_prompts))

      %{
        tested_prompts: map_size(@benchmark_prompts),
        successful_prompts: length(successful_prompts),
        avg_success_rate: round(avg_success_rate),
        avg_latency_ms:
          if(length(all_latencies) > 0,
            do: round(Enum.sum(all_latencies) / length(all_latencies)),
            else: 0
          )
      }
    else
      %{
        tested_prompts: map_size(@benchmark_prompts),
        successful_prompts: 0,
        error: "No successful benchmark runs"
      }
    end
  end

  defp add_benchmark_summary(results) do
    backend_count = length(results.backend_results)

    successful_backends =
      Enum.count(results.backend_results, fn br ->
        not Map.has_key?(br, :error) and not (br.summary && Map.has_key?(br.summary, :error))
      end)

    summary = %{
      total_backends: backend_count,
      successful_backends: successful_backends,
      failed_backends: backend_count - successful_backends,
      total_duration_seconds: round(results.total_duration_ms / 1000)
    }

    Map.put(results, :summary, summary)
  end

  defp output_benchmark_results(results, options) do
    if options[:json] do
      output_json_benchmark(results, options)
    else
      output_console_benchmark(results, options)
    end
  end

  defp output_json_benchmark(results, options) do
    json = Jason.encode!(results, pretty: true)

    if output_file = options[:output] do
      File.write!(output_file, json)
      Mix.shell().info("Benchmark results written to #{output_file}")
    else
      IO.puts(json)
    end
  end

  defp output_console_benchmark(results, _options) do
    Mix.shell().info("\n" <> String.duplicate("=", 60))
    Mix.shell().info("🏁 LLM Benchmark Results")
    Mix.shell().info(String.duplicate("=", 60))
    Mix.shell().info("Suite: #{results.suite}")
    Mix.shell().info("Duration: #{results.summary.total_duration_seconds}s")

    Mix.shell().info(
      "Backends Tested: #{results.summary.successful_backends}/#{results.summary.total_backends}"
    )

    Mix.shell().info("")

    Enum.each(results.backend_results, fn backend_result ->
      output_backend_benchmark(backend_result)
    end)

    overall_status =
      if results.summary.successful_backends == results.summary.total_backends do
        "✅ All backends completed successfully"
      else
        "⚠️  #{results.summary.failed_backends} backends had issues"
      end

    Mix.shell().info(String.duplicate("=", 60))
    Mix.shell().info(overall_status)
    Mix.shell().info("")
  end

  defp output_backend_benchmark(backend_result) do
    backend_icon =
      case backend_result.backend do
        :test -> "🧪"
        :openai -> "🤖"
        :anthropic -> "🧠"
        :ollama -> "🦙"
        :lm_studio -> "🏠"
        _ -> "⚙️"
      end

    Mix.shell().info("#{backend_icon} #{String.upcase(to_string(backend_result.backend))}")

    case backend_result.suite do
      "performance" -> output_performance_results(backend_result)
      "load" -> output_load_results(backend_result)
      "cost" -> output_cost_results(backend_result)
      "comprehensive" -> output_comprehensive_results(backend_result)
      _ -> Mix.shell().info("   Results: #{inspect(backend_result.summary)}")
    end

    Mix.shell().info("")
  end

  defp output_performance_results(backend_result) do
    if backend_result.summary[:error] do
      Mix.shell().info("   ❌ Error: #{backend_result.summary.error}")
    else
      summary = backend_result.summary
      Mix.shell().info("   📊 Performance Summary:")
      Mix.shell().info("      Success Rate: #{summary.avg_success_rate}%")
      Mix.shell().info("      Avg Latency: #{summary.avg_latency_ms}ms")

      Mix.shell().info(
        "      Successful Prompts: #{summary.successful_prompts}/#{summary.tested_prompts}"
      )
    end
  end

  defp output_load_results(backend_result) do
    summary = backend_result.summary
    Mix.shell().info("   🚀 Load Test Summary:")
    Mix.shell().info("      Concurrent Workers: #{summary.concurrent_workers}")
    Mix.shell().info("      Total Requests: #{summary.total_requests}")
    Mix.shell().info("      Success Rate: #{Float.round(summary.success_rate, 1)}%")
    Mix.shell().info("      Avg Latency: #{summary.avg_latency_ms}ms")
    Mix.shell().info("      Total Tokens: #{summary.total_tokens}")
  end

  defp output_cost_results(backend_result) do
    if backend_result.summary[:error] do
      Mix.shell().info("   ❌ Cost Analysis Error: #{backend_result.summary.error}")
    else
      summary = backend_result.summary
      Mix.shell().info("   💰 Cost Analysis:")
      Mix.shell().info("      Total Cost: $#{Float.round(summary.total_cost, 6)}")
      Mix.shell().info("      Avg Cost/Request: $#{Float.round(summary.avg_cost_per_request, 6)}")
      Mix.shell().info("      Avg Cost/Token: $#{Float.round(summary.avg_cost_per_token, 8)}")
      Mix.shell().info("      Total Tokens: #{summary.total_tokens}")
    end
  end

  defp output_comprehensive_results(backend_result) do
    Mix.shell().info("   📈 Comprehensive Benchmark:")
    output_performance_results(backend_result.performance)
    output_load_results(backend_result.load)
    output_cost_results(backend_result.cost)
  end
end
