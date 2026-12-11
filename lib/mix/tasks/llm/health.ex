defmodule Mix.Tasks.Llm.Health do
  @moduledoc """
  Comprehensive health check for all LLM backends in the system.

  This task performs detailed health checks on all configured LLM backends,
  providing status reports, performance metrics, and diagnostics.

  ## Usage

      mix llm.health                           # Check all backends
      mix llm.health --backend openai          # Check specific backend
      mix llm.health --verbose                 # Detailed output
      mix llm.health --json                    # JSON output format
      mix llm.health --timeout 30000           # Custom timeout

  ## Output Formats

  - **Default**: Human-readable table format
  - **JSON**: Machine-readable JSON format for automation
  - **Verbose**: Detailed diagnostic information

  ## Examples

      # Basic health check of all backends
      mix llm.health

      # Check specific backend with verbose output
      mix llm.health --backend anthropic --verbose

      # Generate JSON report for monitoring systems
      mix llm.health --json > llm_health.json

      # Quick check with custom timeout
      mix llm.health --timeout 5000
  """

  use Mix.Task
  alias Sig.LLM.Client
  require Logger

  @switches [
    backend: :string,
    verbose: :boolean,
    json: :boolean,
    timeout: :integer,
    help: :boolean
  ]

  @aliases [
    b: :backend,
    v: :verbose,
    j: :json,
    t: :timeout,
    h: :help
  ]

  @impl Mix.Task
  def run(args) do
    {options, [], []} = OptionParser.parse(args, switches: @switches, aliases: @aliases)

    if options[:help] do
      show_help()
    else
      # Start application if needed
      Mix.Task.run("app.start")

      options
      |> perform_health_checks()
      |> format_output(options)
      |> output_results(options)
    end
  end

  defp show_help do
    IO.puts(@moduledoc)
  end

  defp perform_health_checks(options) do
    backends = get_backends_to_check(options)
    timeout = options[:timeout] || 30_000

    Mix.shell().info("🔍 Performing LLM health checks...")

    results =
      backends
      |> Enum.map(fn backend ->
        Mix.shell().info("  Checking #{backend}...")
        check_backend_health(backend, timeout, options[:verbose] || false)
      end)

    %{
      timestamp: DateTime.utc_now(),
      results: results,
      summary: generate_summary(results)
    }
  end

  defp get_backends_to_check(options) do
    if backend = options[:backend] do
      [String.to_atom(backend)]
    else
      [:test, :openai, :anthropic, :ollama, :lm_studio]
    end
  end

  defp check_backend_health(backend, timeout, verbose) do
    start_time = System.monotonic_time(:millisecond)

    # Basic health check
    health_result =
      try do
        case Client.health_check(backend) do
          :ok -> :healthy
          {:error, reason} -> {:unhealthy, reason}
        end
      rescue
        error -> {:error, error}
      end

    # Response time
    response_time = System.monotonic_time(:millisecond) - start_time

    # Circuit breaker status
    circuit_breaker = Client.circuit_breaker_state(backend)

    # Additional diagnostics if verbose
    diagnostics = if verbose, do: get_backend_diagnostics(backend, timeout), else: %{}

    %{
      backend: backend,
      status: health_result,
      response_time_ms: response_time,
      circuit_breaker: circuit_breaker,
      diagnostics: diagnostics,
      checked_at: DateTime.utc_now()
    }
  end

  defp get_backend_diagnostics(backend, timeout) do
    diagnostics = %{}

    # Try to list models
    diagnostics =
      try do
        case Client.list_models(backend) do
          {:ok, models} ->
            Map.put(diagnostics, :models, %{
              count: length(models),
              available: models |> Enum.take(3) |> Enum.map(& &1.name)
            })

          {:error, reason} ->
            Map.put(diagnostics, :models, %{error: reason})
        end
      rescue
        error -> Map.put(diagnostics, :models, %{error: inspect(error)})
      end

    # Try a simple generation test
    diagnostics =
      try do
        test_prompt = "Hello, this is a health check test."
        context = %{max_tokens: 10, timeout: timeout}

        case Client.generate(test_prompt, %{backend: backend} |> Map.merge(context)) do
          {:ok, response} ->
            Map.put(diagnostics, :generation_test, %{
              success: true,
              tokens_used: response.metadata.tokens_used,
              model: response.metadata.model
            })

          {:error, reason} ->
            Map.put(diagnostics, :generation_test, %{
              success: false,
              error: reason
            })
        end
      rescue
        error ->
          Map.put(diagnostics, :generation_test, %{
            success: false,
            error: inspect(error)
          })
      end

    diagnostics
  end

  defp generate_summary(results) do
    total = length(results)
    healthy = Enum.count(results, fn r -> r.status == :healthy end)
    unhealthy = Enum.count(results, fn r -> match?({:unhealthy, _}, r.status) end)
    errors = Enum.count(results, fn r -> match?({:error, _}, r.status) end)

    avg_response_time =
      if total > 0 do
        results
        |> Enum.map(& &1.response_time_ms)
        |> Enum.sum()
        |> div(total)
      else
        0
      end

    %{
      total: total,
      healthy: healthy,
      unhealthy: unhealthy,
      errors: errors,
      health_percentage: if(total > 0, do: round(healthy / total * 100), else: 0),
      average_response_time_ms: avg_response_time
    }
  end

  defp format_output(health_data, options) do
    if options[:json] do
      format_json_output(health_data)
    else
      format_table_output(health_data, options[:verbose] || false)
    end
  end

  defp format_json_output(health_data) do
    Jason.encode!(health_data, pretty: true)
  end

  defp format_table_output(health_data, verbose) do
    lines = []

    # Header
    lines =
      lines ++
        [
          "",
          "🏥 LLM Backend Health Report",
          "=" <> String.duplicate("=", 50),
          "Generated: #{health_data.timestamp}",
          ""
        ]

    # Summary
    summary = health_data.summary

    lines =
      lines ++
        [
          "📊 Summary:",
          "  Total Backends: #{summary.total}",
          "  Healthy: #{summary.healthy} (#{summary.health_percentage}%)",
          "  Unhealthy: #{summary.unhealthy}",
          "  Errors: #{summary.errors}",
          "  Average Response Time: #{summary.average_response_time_ms}ms",
          ""
        ]

    # Individual results
    lines = lines ++ ["🔍 Backend Details:", ""]

    lines =
      health_data.results
      |> Enum.reduce(lines, fn result, acc ->
        status_icon =
          case result.status do
            :healthy -> "✅"
            {:unhealthy, _} -> "❌"
            {:error, _} -> "⚠️"
          end

        status_text =
          case result.status do
            :healthy -> "HEALTHY"
            {:unhealthy, reason} -> "UNHEALTHY (#{inspect(reason)})"
            {:error, error} -> "ERROR (#{inspect(error)})"
          end

        circuit_icon =
          case result.circuit_breaker do
            :closed -> "🟢"
            :open -> "🔴"
            :half_open -> "🟡"
            _ -> "⚪"
          end

        backend_lines = [
          "#{status_icon} #{String.upcase(to_string(result.backend))}",
          "    Status: #{status_text}",
          "    Response Time: #{result.response_time_ms}ms",
          "    Circuit Breaker: #{circuit_icon} #{result.circuit_breaker}",
          "    Checked At: #{result.checked_at}"
        ]

        # Add verbose diagnostics if available
        backend_lines =
          if verbose and map_size(result.diagnostics) > 0 do
            backend_lines ++ format_diagnostics(result.diagnostics)
          else
            backend_lines
          end

        acc ++ backend_lines ++ [""]
      end)

    # Footer
    overall_status =
      if health_data.summary.healthy == health_data.summary.total do
        "✅ All systems operational"
      else
        "⚠️  Some systems require attention"
      end

    lines =
      lines ++
        [
          String.duplicate("=", 52),
          overall_status,
          ""
        ]

    Enum.join(lines, "\n")
  end

  defp format_diagnostics(diagnostics) do
    lines = ["    Diagnostics:"]

    lines =
      if models = diagnostics[:models] do
        if models[:error] do
          lines ++ ["      Models: Error - #{inspect(models.error)}"]
        else
          available_models = models.available |> Enum.join(", ")
          lines ++ ["      Models: #{models.count} available (#{available_models}...)"]
        end
      else
        lines
      end

    lines =
      if generation = diagnostics[:generation_test] do
        if generation.success do
          lines ++
            [
              "      Generation Test: ✅ Success (#{generation.tokens_used} tokens, #{generation.model})"
            ]
        else
          lines ++ ["      Generation Test: ❌ Failed - #{inspect(generation.error)}"]
        end
      else
        lines
      end

    lines
  end

  defp output_results(formatted_output, options) do
    if options[:json] do
      IO.puts(formatted_output)
    else
      Mix.shell().info(formatted_output)
    end

    # A non-zero exit status when a backend is down; exit/1 rather than System.halt/1,
    # which would also stop a test run or an IEx session
    unless String.contains?(formatted_output, "All systems operational") do
      exit({:shutdown, 1})
    end
  end
end
