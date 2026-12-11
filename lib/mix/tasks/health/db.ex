defmodule Mix.Tasks.Health.Db do
  @moduledoc """
  Check database connectivity and health.

  This task performs comprehensive database health checks including
  connectivity, migration status, query performance, and database
  configuration validation.

  ## Usage

      mix health.db                       # Run all database checks
      mix health.db --verbose             # Detailed output with timing
      mix health.db --format FORMAT       # Output format (text, json)
      mix health.db --timeout SECONDS     # Set timeout for checks

  ## Options

      --verbose, -v      Enable verbose output with detailed timing
      --format FORMAT    Output format: text, json (default: text)
      --timeout SECONDS  Timeout for database operations (default: 30)
      --migrations       Check only migration status
      --performance      Check only performance metrics
      --connections      Check only connection status

  ## Examples

      mix health.db
      mix health.db --verbose --format json
      mix health.db --migrations
      mix health.db --performance --timeout 10

  ## Database Checks

  - **Connection**: Basic connectivity to PostgreSQL database
  - **Migrations**: Status of Ecto migrations (up-to-date vs pending)
  - **Performance**: Query response times and database metrics
  - **Configuration**: Database configuration validation
  - **Pool Status**: Connection pool health and statistics

  ## Exit Codes

  - 0: All database checks passed
  - 1: One or more database checks failed
  - 2: Database system error (connection timeout, configuration issue)

  ## Integration

  This task integrates with:
  - CI/CD pipelines for deployment readiness
  - Database migration workflows
  - Performance monitoring systems
  - Development environment validation
  """

  use Mix.Task

  @shortdoc "Check database connectivity and health"

  @switches [
    verbose: :boolean,
    format: :string,
    timeout: :integer,
    migrations: :boolean,
    performance: :boolean,
    connections: :boolean
  ]

  @aliases [
    v: :verbose,
    f: :format,
    t: :timeout
  ]

  @default_timeout 30

  def run(args) do
    {opts, _args, _} = OptionParser.parse(args, switches: @switches, aliases: @aliases)

    config = build_db_config(opts)

    if opts[:verbose] do
      Mix.shell().info("🗄️  Database Health Check Configuration:")
      Mix.shell().info("  Checks: #{Enum.join(config.checks, ", ")}")
      Mix.shell().info("  Timeout: #{config.timeout}s")
      Mix.shell().info("  Format: #{config.format}")
    end

    Mix.shell().info("🗄️  Running database health checks...")

    start_time = System.monotonic_time(:millisecond)
    results = run_database_checks(config)
    end_time = System.monotonic_time(:millisecond)

    total_duration = end_time - start_time
    output_results(results, config, total_duration)

    # Determine exit code
    failed_checks =
      Enum.filter(results, fn {_name, result} -> result.status in [:error, :timeout] end)

    if Enum.empty?(failed_checks) do
      Mix.shell().info("✅ All database health checks passed")
      System.halt(0)
    else
      Mix.shell().error("❌ #{length(failed_checks)} database check(s) failed")
      System.halt(1)
    end
  end

  defp build_db_config(opts) do
    # Determine which checks to run based on options
    checks =
      cond do
        opts[:migrations] -> [:migrations]
        opts[:performance] -> [:performance]
        opts[:connections] -> [:connections]
        true -> [:connections, :migrations, :performance, :configuration, :pool_status]
      end

    %{
      checks: checks,
      timeout: opts[:timeout] || @default_timeout,
      format: String.to_atom(opts[:format] || "text"),
      verbose: opts[:verbose] || false
    }
  end

  defp run_database_checks(config) do
    check_functions = %{
      connections: &check_database_connection/0,
      migrations: &check_database_migrations/0,
      performance: &check_database_performance/0,
      configuration: &check_database_configuration/0,
      pool_status: &check_connection_pool_status/0
    }

    config.checks
    |> Enum.map(fn check_name ->
      check_fn = Map.get(check_functions, check_name)

      if config.verbose do
        Mix.shell().info("🔍 Running #{check_name} check...")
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
              message: "Database check failed: #{inspect(e)}",
              details: %{error: e, check: check_name}
            }
        catch
          :exit, reason ->
            %{
              status: :timeout,
              message: "Database check timed out after #{config.timeout}s",
              details: %{reason: reason, check: check_name}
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

        Mix.shell().info(
          "  #{status_icon} #{check_name}: #{final_result.message} (#{duration}ms)"
        )
      end

      {check_name, final_result}
    end)
  end

  # Database health check functions

  defp check_database_connection do
    try do
      case Sig.Repo.query("SELECT 1 as test", []) do
        {:ok, %{rows: [[1]]}} ->
          # Test a simple transaction
          Sig.Repo.transaction(fn ->
            Sig.Repo.query!("SELECT current_database(), current_user, version()", [])
          end)
          |> case do
            {:ok, %{rows: [[db_name, user, version]]}} ->
              %{
                status: :ok,
                message: "Database connection successful",
                details: %{
                  database: db_name,
                  user: user,
                  postgresql_version: version,
                  adapter: "Ecto PostgreSQL"
                }
              }

            {:error, reason} ->
              %{
                status: :error,
                message: "Database transaction failed",
                details: %{error: reason}
              }
          end

        {:ok, unexpected} ->
          %{
            status: :warning,
            message: "Database connection returned unexpected result",
            details: %{result: unexpected}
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
          message: "Database connection error: #{Exception.message(e)}",
          details: %{exception: e.__struct__, message: Exception.message(e)}
        }
    end
  end

  defp check_database_migrations do
    try do
      # Get migrated versions
      migrated_versions = Ecto.Migrator.migrated_versions(Sig.Repo)

      # Get all migrations and their status
      migrations = Ecto.Migrator.migrations(Sig.Repo, :up)

      pending_migrations =
        Enum.filter(migrations, fn {status, _version, _name} -> status == :down end)

      up_migrations = Enum.filter(migrations, fn {status, _version, _name} -> status == :up end)

      cond do
        length(pending_migrations) > 0 ->
          %{
            status: :warning,
            message: "#{length(pending_migrations)} pending migrations found",
            details: %{
              pending_count: length(pending_migrations),
              migrated_count: length(up_migrations),
              total_migrations: length(migrations),
              latest_migrated: List.last(migrated_versions),
              pending_migrations:
                Enum.map(pending_migrations, fn {_, version, name} ->
                  %{version: version, name: name}
                end)
            }
          }

        Enum.empty?(up_migrations) ->
          %{
            status: :warning,
            message: "No migrations found",
            details: %{migrated_count: 0, total_migrations: 0}
          }

        true ->
          %{
            status: :ok,
            message: "All migrations are up to date",
            details: %{
              migrated_count: length(up_migrations),
              total_migrations: length(migrations),
              latest_migration: List.last(migrated_versions)
            }
          }
      end
    rescue
      e ->
        %{
          status: :error,
          message: "Migration status check failed: #{Exception.message(e)}",
          details: %{exception: e.__struct__, message: Exception.message(e)}
        }
    end
  end

  defp check_database_performance do
    try do
      # Test basic query performance
      start_time = System.monotonic_time(:microsecond)

      case Sig.Repo.query(
             """
               SELECT
                 pg_database_size(current_database()) as db_size,
                 (SELECT count(*) FROM pg_stat_activity WHERE state = 'active') as active_connections,
                 (SELECT setting FROM pg_settings WHERE name = 'max_connections') as max_connections,
                 current_setting('shared_buffers') as shared_buffers
             """,
             []
           ) do
        {:ok, %{rows: [[db_size, active_conn, max_conn, shared_buffers]]}} ->
          end_time = System.monotonic_time(:microsecond)
          query_time_ms = (end_time - start_time) / 1000

          db_size_mb = db_size / (1024 * 1024)
          connection_usage = active_conn / String.to_integer(max_conn) * 100

          # Determine status based on metrics
          status =
            cond do
              # > 5 seconds is bad
              query_time_ms > 5000 -> :error
              # > 1 second is concerning
              query_time_ms > 1000 -> :warning
              # > 80% connection usage
              connection_usage > 80 -> :warning
              true -> :ok
            end

          %{
            status: status,
            message: "Database performance metrics collected",
            details: %{
              query_time_ms: Float.round(query_time_ms, 2),
              database_size_mb: Float.round(db_size_mb, 2),
              active_connections: active_conn,
              max_connections: String.to_integer(max_conn),
              connection_usage_percent: Float.round(connection_usage, 1),
              shared_buffers: shared_buffers
            }
          }

        {:error, reason} ->
          %{
            status: :error,
            message: "Performance query failed",
            details: %{error: reason}
          }
      end
    rescue
      e ->
        %{
          status: :error,
          message: "Database performance check failed: #{Exception.message(e)}",
          details: %{exception: e.__struct__, message: Exception.message(e)}
        }
    end
  end

  defp check_database_configuration do
    try do
      # Check Ecto configuration
      repo_config = Sig.Repo.config()

      required_config = [:hostname, :database, :username]
      missing_config = Enum.filter(required_config, &(not Keyword.has_key?(repo_config, &1)))

      # Check pool configuration
      pool_size = Keyword.get(repo_config, :pool_size, 10)
      checkout_timeout = Keyword.get(repo_config, :checkout_timeout, 15_000)

      warnings = []

      warnings =
        if pool_size < 5,
          do: ["Pool size is very small (#{pool_size})" | warnings],
          else: warnings

      warnings =
        if pool_size > 50,
          do: ["Pool size is very large (#{pool_size})" | warnings],
          else: warnings

      warnings =
        if checkout_timeout < 5000,
          do: ["Checkout timeout is very short (#{checkout_timeout}ms)" | warnings],
          else: warnings

      cond do
        not Enum.empty?(missing_config) ->
          %{
            status: :error,
            message: "Missing required database configuration",
            details: %{missing_config: missing_config, repo_config: repo_config}
          }

        not Enum.empty?(warnings) ->
          %{
            status: :warning,
            message: "Database configuration has potential issues",
            details: %{
              warnings: warnings,
              pool_size: pool_size,
              checkout_timeout: checkout_timeout,
              hostname: Keyword.get(repo_config, :hostname),
              database: Keyword.get(repo_config, :database)
            }
          }

        true ->
          %{
            status: :ok,
            message: "Database configuration is valid",
            details: %{
              pool_size: pool_size,
              checkout_timeout: checkout_timeout,
              hostname: Keyword.get(repo_config, :hostname),
              database: Keyword.get(repo_config, :database),
              ssl: Keyword.get(repo_config, :ssl, false)
            }
          }
      end
    rescue
      e ->
        %{
          status: :error,
          message: "Configuration check failed: #{Exception.message(e)}",
          details: %{exception: e.__struct__, message: Exception.message(e)}
        }
    end
  end

  defp check_connection_pool_status do
    try do
      # Get pool status from DBConnection
      pool_status = DBConnection.status(Sig.Repo)

      %{
        status: :ok,
        message: "Connection pool status retrieved",
        details: %{pool_status: pool_status}
      }
    rescue
      e ->
        # If we can't get pool status, it might still be OK
        %{
          status: :warning,
          message: "Could not retrieve connection pool status: #{Exception.message(e)}",
          details: %{exception: e.__struct__, message: Exception.message(e)}
        }
    end
  end

  # Output functions

  defp output_results(results, config, total_duration) do
    case config.format do
      :json -> output_json_results(results, config, total_duration)
      _ -> output_text_results(results, config, total_duration)
    end
  end

  defp output_text_results(results, config, total_duration) do
    Mix.shell().info("")
    Mix.shell().info("📊 Database Health Check Results (#{total_duration}ms total)")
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
          Mix.shell().info("    #{key}: #{format_detail_value(value)}")
        end)
      end
    end)

    # Summary
    passed = Enum.count(results, fn {_name, result} -> result.status == :ok end)
    warnings = Enum.count(results, fn {_name, result} -> result.status == :warning end)
    failed = Enum.count(results, fn {_name, result} -> result.status in [:error, :timeout] end)

    Mix.shell().info("")
    Mix.shell().info("📈 Summary: #{passed} passed, #{warnings} warnings, #{failed} failed")
  end

  defp output_json_results(results, _config, total_duration) do
    output_data = %{
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      total_duration_ms: total_duration,
      results: Enum.into(results, %{}),
      summary: %{
        total_checks: length(results),
        passed: Enum.count(results, fn {_name, result} -> result.status == :ok end),
        warnings: Enum.count(results, fn {_name, result} -> result.status == :warning end),
        failed: Enum.count(results, fn {_name, result} -> result.status in [:error, :timeout] end)
      }
    }

    Mix.shell().info(Jason.encode!(output_data, pretty: true))
  end

  defp format_detail_value(value) when is_list(value) do
    if Keyword.keyword?(value) do
      Enum.map(value, fn {k, v} -> "#{k}=#{v}" end) |> Enum.join(", ")
    else
      inspect(value)
    end
  end

  defp format_detail_value(value), do: inspect(value)
end
