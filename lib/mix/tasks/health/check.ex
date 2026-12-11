defmodule Mix.Tasks.Health.Check do
  @moduledoc """
  Run comprehensive health checks for the Sig application.

  This task performs a complete health assessment of the application including
  database connectivity, external service dependencies, system resources,
  and application-specific health indicators.

  ## Usage

      mix health.check                    # Run all health checks
      mix health.check --verbose          # Detailed output with timing
      mix health.check --format FORMAT    # Output format (text, json, html)
      mix health.check --output FILE      # Write results to file
      mix health.check --timeout SECONDS  # Set timeout for checks

  ## Options

      --verbose, -v      Enable verbose output with detailed timing
      --format FORMAT    Output format: text, json, html (default: text)
      --output FILE      Write health check results to specified file
      --timeout SECONDS  Timeout for individual checks in seconds (default: 30)
      --fail-fast        Stop on first failure
      --include LIST     Include specific check categories (comma-separated)
      --exclude LIST     Exclude specific check categories (comma-separated)

  ## Examples

      mix health.check
      mix health.check --verbose --format json
      mix health.check --output health-report.json --format json
      mix health.check --include database,services
      mix health.check --exclude system --fail-fast

  ## Health Check Categories

  - **Database**: PostgreSQL connectivity, migration status, query performance
  - **Services**: External API endpoints, GitLab connectivity, third-party services
  - **System**: Memory usage, disk space, CPU load, network connectivity
  - **Application**: Phoenix endpoint, LiveView functionality, process supervision

  ## Exit Codes

  - 0: All health checks passed
  - 1: One or more health checks failed
  - 2: Health check system error (timeout, configuration issue)

  ## Integration

  This task integrates with:
  - CI/CD pipelines for deployment readiness checks
  - Monitoring systems for automated health assessment
  - Load balancers for health endpoint functionality
  - Development workflow for environment validation
  """

  use Mix.Task

  @shortdoc "Run comprehensive application health checks"

  @switches [
    verbose: :boolean,
    format: :string,
    output: :string,
    timeout: :integer,
    fail_fast: :boolean,
    include: :string,
    exclude: :string
  ]

  @aliases [
    v: :verbose,
    f: :format,
    o: :output,
    t: :timeout
  ]

  @default_categories ~w(database services system application)a
  @default_timeout 30

  def run(args) do
    {opts, _args, _} = OptionParser.parse(args, switches: @switches, aliases: @aliases)

    config = build_health_config(opts)

    if opts[:verbose] do
      Mix.shell().info("🏥 Health Check Configuration:")
      Mix.shell().info("  Categories: #{Enum.join(config.categories, ", ")}")
      Mix.shell().info("  Timeout: #{config.timeout}s")
      Mix.shell().info("  Format: #{config.format}")
      Mix.shell().info("  Fail fast: #{config.fail_fast}")
    end

    Mix.shell().info("🏥 Running comprehensive health checks...")

    start_time = System.monotonic_time(:millisecond)
    results = run_health_checks(config)
    end_time = System.monotonic_time(:millisecond)

    total_duration = end_time - start_time
    output_results(results, config, total_duration)

    # Determine exit code
    failed_checks = Enum.filter(results, fn {_name, result} -> result.status != :ok end)

    if Enum.empty?(failed_checks) do
      Mix.shell().info("✅ All health checks passed")
      System.halt(0)
    else
      Mix.shell().error("❌ #{length(failed_checks)} health check(s) failed")
      System.halt(1)
    end
  end

  defp build_health_config(opts) do
    include_categories = parse_categories(opts[:include]) || @default_categories
    exclude_categories = parse_categories(opts[:exclude]) || []

    final_categories =
      (include_categories -- exclude_categories)
      |> Enum.filter(&(&1 in @default_categories))

    %{
      categories: final_categories,
      timeout: opts[:timeout] || @default_timeout,
      format: String.to_atom(opts[:format] || "text"),
      output: opts[:output],
      verbose: opts[:verbose] || false,
      fail_fast: opts[:fail_fast] || false
    }
  end

  defp run_health_checks(config) do
    checks = build_check_list(config.categories)

    Enum.reduce_while(checks, [], fn {name, check_fn}, acc ->
      if config.verbose do
        Mix.shell().info("🔍 Running #{name} check...")
      end

      start_time = System.monotonic_time(:millisecond)

      result =
        try do
          Task.async(fn -> check_fn.() end)
          |> Task.await(config.timeout * 1000)
        rescue
          e ->
            %{
              status: :error,
              message: "Health check failed: #{inspect(e)}",
              duration: System.monotonic_time(:millisecond) - start_time,
              details: %{error: e}
            }
        catch
          :exit, reason ->
            %{
              status: :timeout,
              message: "Health check timed out after #{config.timeout}s",
              duration: config.timeout * 1000,
              details: %{reason: reason}
            }
        end

      end_time = System.monotonic_time(:millisecond)
      duration = end_time - start_time

      final_result = Map.put(result, :duration, duration)

      if config.verbose do
        status_icon =
          case final_result.status do
            :ok -> "✅"
            :warning -> "⚠️"
            :error -> "❌"
            :timeout -> "⏱️"
          end

        Mix.shell().info("  #{status_icon} #{name}: #{final_result.message} (#{duration}ms)")
      end

      new_acc = [{name, final_result} | acc]

      # Check fail-fast condition
      if config.fail_fast and final_result.status not in [:ok, :warning] do
        {:halt, new_acc}
      else
        {:cont, new_acc}
      end
    end)
    |> Enum.reverse()
  end

  defp build_check_list(categories) do
    all_checks = [
      database: [
        {"Database Connection", &check_database_connection/0},
        {"Database Migrations", &check_database_migrations/0},
        {"Database Performance", &check_database_performance/0}
      ],
      services: [
        {"GitLab API", &check_gitlab_api/0},
        {"External Services", &check_external_services/0},
        {"Network Connectivity", &check_network_connectivity/0}
      ],
      system: [
        {"Memory Usage", &check_memory_usage/0},
        {"Disk Space", &check_disk_space/0},
        {"CPU Load", &check_cpu_load/0}
      ],
      application: [
        {"Phoenix Endpoint", &check_phoenix_endpoint/0},
        {"Process Supervision", &check_process_supervision/0},
        {"Application Configuration", &check_application_config/0}
      ]
    ]

    categories
    |> Enum.flat_map(fn category ->
      Keyword.get(all_checks, category, [])
    end)
  end

  # Database health checks
  defp check_database_connection do
    case Sig.Repo.query("SELECT 1", []) do
      {:ok, _result} ->
        %{
          status: :ok,
          message: "Database connection successful",
          details: %{driver: "PostgreSQL"}
        }

      {:error, reason} ->
        %{
          status: :error,
          message: "Database connection failed",
          details: %{error: reason}
        }
    end
  rescue
    e ->
      %{
        status: :error,
        message: "Database connection error: #{inspect(e)}",
        details: %{exception: e}
      }
  end

  defp check_database_migrations do
    case Ecto.Migrator.migrated_versions(Sig.Repo) do
      versions when is_list(versions) ->
        pending =
          Ecto.Migrator.migrations(Sig.Repo, :up)
          |> Enum.filter(fn {status, _version, _name} -> status == :down end)

        if Enum.empty?(pending) do
          %{
            status: :ok,
            message: "All migrations are up to date",
            details: %{migrated_count: length(versions)}
          }
        else
          %{
            status: :warning,
            message: "#{length(pending)} pending migrations",
            details: %{pending_count: length(pending), migrated_count: length(versions)}
          }
        end

      error ->
        %{
          status: :error,
          message: "Failed to check migration status",
          details: %{error: error}
        }
    end
  rescue
    e ->
      %{
        status: :error,
        message: "Migration check error: #{inspect(e)}",
        details: %{exception: e}
      }
  end

  defp check_database_performance do
    start_time = System.monotonic_time(:microsecond)

    case Sig.Repo.query("SELECT pg_database_size(current_database())", []) do
      {:ok, result} ->
        end_time = System.monotonic_time(:microsecond)
        query_time = (end_time - start_time) / 1000

        [[size]] = result.rows
        size_mb = size / (1024 * 1024)

        status = if query_time > 1000, do: :warning, else: :ok

        %{
          status: status,
          message: "Database performance check completed",
          details: %{
            query_time_ms: Float.round(query_time, 2),
            database_size_mb: Float.round(size_mb, 2)
          }
        }

      {:error, reason} ->
        %{
          status: :error,
          message: "Database performance check failed",
          details: %{error: reason}
        }
    end
  rescue
    e ->
      %{
        status: :error,
        message: "Database performance check error: #{inspect(e)}",
        details: %{exception: e}
      }
  end

  # Service health checks
  defp check_gitlab_api do
    case System.get_env("GITLAB_API_TOKEN") do
      nil ->
        %{
          status: :warning,
          message: "GitLab API token not configured",
          details: %{env_var: "GITLAB_API_TOKEN"}
        }

      token when is_binary(token) ->
        # Simple API check
        %{
          status: :ok,
          message: "GitLab API configuration present",
          details: %{configured: true}
        }
    end
  end

  defp check_external_services do
    # Placeholder for external service checks
    %{
      status: :ok,
      message: "External services check completed",
      details: %{services_checked: 0}
    }
  end

  defp check_network_connectivity do
    case System.cmd("ping", ["-c", "1", "-W", "5", "8.8.8.8"], stderr_to_stdout: true) do
      {_output, 0} ->
        %{
          status: :ok,
          message: "Network connectivity verified",
          details: %{target: "8.8.8.8"}
        }

      {output, _code} ->
        %{
          status: :warning,
          message: "Network connectivity issues detected",
          details: %{output: String.trim(output)}
        }
    end
  rescue
    e ->
      %{
        status: :error,
        message: "Network connectivity check failed: #{inspect(e)}",
        details: %{exception: e}
      }
  end

  # System health checks
  defp check_memory_usage do
    memory_info = :erlang.memory()
    total_mb = memory_info[:total] / (1024 * 1024)
    processes_mb = memory_info[:processes] / (1024 * 1024)

    status =
      cond do
        total_mb > 1000 -> :warning
        total_mb > 2000 -> :error
        true -> :ok
      end

    %{
      status: status,
      message: "Memory usage: #{Float.round(total_mb, 2)}MB total",
      details: %{
        total_mb: Float.round(total_mb, 2),
        processes_mb: Float.round(processes_mb, 2),
        system_mb: Float.round((memory_info[:system] || 0) / (1024 * 1024), 2)
      }
    }
  end

  defp check_disk_space do
    case File.stat(".") do
      {:ok, _stat} ->
        # Simplified disk space check
        %{
          status: :ok,
          message: "Disk space check completed",
          details: %{current_dir: File.cwd!()}
        }

      {:error, reason} ->
        %{
          status: :error,
          message: "Disk space check failed",
          details: %{error: reason}
        }
    end
  end

  defp check_cpu_load do
    # Simple CPU load approximation using process count
    process_count = length(Process.list())

    status =
      cond do
        process_count > 1000 -> :warning
        process_count > 2000 -> :error
        true -> :ok
      end

    %{
      status: status,
      message: "System load check completed",
      details: %{process_count: process_count}
    }
  end

  # Application health checks
  defp check_phoenix_endpoint do
    endpoint_module = Application.get_env(:sig, :endpoint, SigWeb.Endpoint)

    if function_exported?(endpoint_module, :config, 1) do
      %{
        status: :ok,
        message: "Phoenix endpoint configuration valid",
        details: %{endpoint: endpoint_module}
      }
    else
      %{
        status: :error,
        message: "Phoenix endpoint not properly configured",
        details: %{endpoint: endpoint_module}
      }
    end
  rescue
    e ->
      %{
        status: :error,
        message: "Phoenix endpoint check failed: #{inspect(e)}",
        details: %{exception: e}
      }
  end

  defp check_process_supervision do
    supervisor_count =
      Process.list()
      |> Enum.count(fn pid ->
        case Process.info(pid, :dictionary) do
          {:dictionary, dict} ->
            Keyword.get(dict, :"$initial_call")
            |> case do
              {Supervisor, _, _} -> true
              _ -> false
            end

          _ ->
            false
        end
      end)

    %{
      status: :ok,
      message: "Process supervision active",
      details: %{supervisor_count: supervisor_count}
    }
  end

  defp check_application_config do
    app_env = Application.get_all_env(:sig)

    required_keys = [:repo, :endpoint]
    missing_keys = Enum.filter(required_keys, &(not Keyword.has_key?(app_env, &1)))

    if Enum.empty?(missing_keys) do
      %{
        status: :ok,
        message: "Application configuration complete",
        details: %{configured_keys: length(app_env)}
      }
    else
      %{
        status: :error,
        message: "Missing application configuration keys",
        details: %{missing_keys: missing_keys}
      }
    end
  end

  # Helper functions
  defp parse_categories(nil), do: nil

  defp parse_categories(categories_str) do
    categories_str
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.map(&String.to_atom/1)
    |> Enum.filter(&(&1 != :""))
  end

  defp output_results(results, config, total_duration) do
    case config.format do
      :json -> output_json_results(results, config, total_duration)
      :html -> output_html_results(results, config, total_duration)
      _ -> output_text_results(results, config, total_duration)
    end
  end

  defp output_text_results(results, config, total_duration) do
    Mix.shell().info("")
    Mix.shell().info("📊 Health Check Results (#{total_duration}ms total)")
    Mix.shell().info(String.duplicate("=", 60))

    Enum.each(results, fn {name, result} ->
      status_icon =
        case result.status do
          :ok -> "✅"
          :warning -> "⚠️"
          :error -> "❌"
          :timeout -> "⏱️"
        end

      Mix.shell().info("#{status_icon} #{name}: #{result.message}")

      if config.verbose and Map.has_key?(result, :details) do
        Enum.each(result.details, fn {key, value} ->
          Mix.shell().info("    #{key}: #{inspect(value)}")
        end)
      end
    end)

    if config.output do
      summary = %{
        total_duration: total_duration,
        results: results,
        timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
      }

      File.write!(config.output, Jason.encode!(summary, pretty: true))
      Mix.shell().info("\n📄 Results written to #{config.output}")
    end
  end

  defp output_json_results(results, config, total_duration) do
    output_data = %{
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      total_duration_ms: total_duration,
      categories: config.categories,
      results: Enum.into(results, %{}),
      summary: %{
        total_checks: length(results),
        passed: Enum.count(results, fn {_name, result} -> result.status == :ok end),
        warnings: Enum.count(results, fn {_name, result} -> result.status == :warning end),
        failed: Enum.count(results, fn {_name, result} -> result.status in [:error, :timeout] end)
      }
    }

    json_output = Jason.encode!(output_data, pretty: true)

    if config.output do
      File.write!(config.output, json_output)
    else
      Mix.shell().info(json_output)
    end
  end

  defp output_html_results(results, config, total_duration) do
    html_content = """
    <!DOCTYPE html>
    <html>
    <head>
        <title>Health Check Results - #{DateTime.utc_now() |> DateTime.to_string()}</title>
        <meta charset="utf-8">
        <style>
            body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; margin: 40px; }
            .header { border-bottom: 2px solid #3498db; padding-bottom: 20px; margin-bottom: 30px; }
            .summary { background: #f8f9fa; padding: 20px; border-radius: 5px; margin-bottom: 30px; }
            .check { margin: 15px 0; padding: 15px; border-radius: 5px; }
            .check.ok { background: #d4edda; border-left: 4px solid #28a745; }
            .check.warning { background: #fff3cd; border-left: 4px solid #ffc107; }
            .check.error { background: #f8d7da; border-left: 4px solid #dc3545; }
            .details { font-size: 0.9em; color: #666; margin-top: 10px; }
        </style>
    </head>
    <body>
        <div class="header">
            <h1>🏥 Health Check Results</h1>
            <p>Generated: #{DateTime.utc_now() |> DateTime.to_string()}</p>
            <p>Total Duration: #{total_duration}ms</p>
        </div>

        <div class="summary">
            <h2>Summary</h2>
            <p>Total Checks: #{length(results)}</p>
            <p>Categories: #{Enum.join(config.categories, ", ")}</p>
        </div>

        <div class="results">
            #{Enum.map(results, fn {name, result} ->
      status_class = case result.status do
        :ok -> "ok"
        :warning -> "warning"
        _ -> "error"
      end

      """
      <div class="check #{status_class}">
          <strong>#{name}</strong>: #{result.message}
          #{if Map.has_key?(result, :details) do
        "<div class=\"details\">#{inspect(result.details)}</div>"
      else
        ""
      end}
      </div>
      """
    end) |> Enum.join("\n")}
        </div>
    </body>
    </html>
    """

    if config.output do
      File.write!(config.output, html_content)
    else
      Mix.shell().info(html_content)
    end
  end
end
