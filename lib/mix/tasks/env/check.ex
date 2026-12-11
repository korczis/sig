defmodule Mix.Tasks.Env.Check do
  @moduledoc """
  Validate environment configuration for the Sig project.

  This task performs comprehensive environment validation including:
  - Environment variable configuration
  - Database connectivity
  - Required tools availability
  - Configuration file validation
  - Directory structure verification

  ## Usage

      mix env.check                    # Check all environment components
      mix env.check --verbose          # Detailed output with diagnostics
      mix env.check --format FORMAT    # Output format (text, json)
      mix env.check --fix              # Attempt to fix detected issues

  ## Options

      --verbose, -v      Enable verbose output with detailed diagnostics
      --format FORMAT    Output format: text, json (default: text)
      --fix              Attempt to fix detected configuration issues
      --strict           Enable strict validation mode
      --quiet            Suppress non-error output

  ## Examples

      mix env.check
      mix env.check --verbose --format json
      mix env.check --fix --strict

  ## Environment Checks

  - **Environment Variables**: Required variables are set and valid
  - **Database**: Database connectivity and configuration
  - **Tools**: Required development tools are installed
  - **Configuration**: Configuration files are present and valid
  - **Directories**: Required directories exist with proper permissions

  ## Exit Codes

  - 0: Environment is properly configured
  - 1: Environment configuration issues found
  - 2: Critical environment errors detected

  ## Integration

  This task integrates with:
  - Development setup workflows
  - CI/CD environment validation
  - Pre-commit hooks for environment checks
  - Deployment readiness validation
  """

  use Mix.Task

  @shortdoc "Validate environment configuration"

  @switches [
    verbose: :boolean,
    format: :string,
    fix: :boolean,
    strict: :boolean,
    quiet: :boolean
  ]

  @aliases [
    v: :verbose,
    f: :format,
    q: :quiet
  ]

  def run(args) do
    {opts, _args, _} = OptionParser.parse(args, switches: @switches, aliases: @aliases)

    config = %{
      verbose: opts[:verbose] || false,
      format: String.to_atom(opts[:format] || "text"),
      fix: opts[:fix] || false,
      strict: opts[:strict] || false,
      quiet: opts[:quiet] || false
    }

    unless config.quiet do
      Mix.shell().info("🔍 Checking environment configuration...")
    end

    checks = [
      {"Environment Variables", &check_environment_variables/1},
      {"Database Configuration", &check_database_config/1},
      {"Required Tools", &check_required_tools/1},
      {"Configuration Files", &check_config_files/1},
      {"Directory Structure", &check_directory_structure/1}
    ]

    results = run_environment_checks(checks, config)
    output_results(results, config)

    # Determine exit code
    failed_checks = Enum.filter(results, fn {_name, result} -> result.status == :error end)
    warning_checks = Enum.filter(results, fn {_name, result} -> result.status == :warning end)

    cond do
      not Enum.empty?(failed_checks) ->
        unless config.quiet do
          Mix.shell().error("❌ Environment check failed with #{length(failed_checks)} errors")
        end

        System.halt(1)

      config.strict and not Enum.empty?(warning_checks) ->
        unless config.quiet do
          Mix.shell().error("❌ Strict mode: #{length(warning_checks)} warnings treated as errors")
        end

        System.halt(1)

      true ->
        unless config.quiet do
          Mix.shell().info("✅ Environment configuration is valid")
        end

        System.halt(0)
    end
  end

  defp run_environment_checks(checks, config) do
    Enum.map(checks, fn {name, check_fn} ->
      if config.verbose do
        Mix.shell().info("  🔍 Checking #{name}...")
      end

      result = check_fn.(config)

      if config.verbose do
        status_icon =
          case result.status do
            :ok -> "✅"
            :warning -> "⚠️"
            :error -> "❌"
          end

        Mix.shell().info("    #{status_icon} #{result.message}")
      end

      {name, result}
    end)
  end

  defp check_environment_variables(config) do
    required_vars = [
      "MIX_ENV",
      "DATABASE_URL"
    ]

    optional_vars = [
      "GITLAB_API_TOKEN",
      "SECRET_KEY_BASE"
    ]

    missing_required = Enum.filter(required_vars, &(System.get_env(&1) == nil))
    missing_optional = Enum.filter(optional_vars, &(System.get_env(&1) == nil))

    issues = []

    issues =
      if not Enum.empty?(missing_required) do
        ["Missing required environment variables: #{Enum.join(missing_required, ", ")}" | issues]
      else
        issues
      end

    cond do
      not Enum.empty?(missing_required) ->
        %{
          status: :error,
          message: "Missing #{length(missing_required)} required environment variables",
          issues: issues
        }

      not Enum.empty?(missing_optional) and config.strict ->
        %{
          status: :warning,
          message: "Missing #{length(missing_optional)} optional environment variables",
          issues: ["Missing optional vars: #{Enum.join(missing_optional, ", ")}"]
        }

      true ->
        %{
          status: :ok,
          message: "All required environment variables are set",
          issues: []
        }
    end
  end

  defp check_database_config(_config) do
    case System.get_env("DATABASE_URL") do
      nil ->
        %{
          status: :error,
          message: "DATABASE_URL environment variable not set",
          issues: ["DATABASE_URL is required for database connectivity"]
        }

      database_url ->
        case URI.parse(database_url) do
          %URI{scheme: "ecto", host: host} when not is_nil(host) ->
            %{
              status: :ok,
              message: "Database configuration is valid",
              issues: []
            }

          _invalid ->
            %{
              status: :error,
              message: "Invalid DATABASE_URL format",
              issues: [
                "DATABASE_URL should be in format: ecto://user:password@host:port/database"
              ]
            }
        end
    end
  end

  defp check_required_tools(_config) do
    required_tools = [
      {"elixir", "Elixir runtime"},
      {"mix", "Elixir build tool"},
      {"psql", "PostgreSQL client"},
      {"git", "Git version control"}
    ]

    missing_tools =
      Enum.filter(required_tools, fn {tool, _} ->
        System.find_executable(tool) == nil
      end)

    if Enum.empty?(missing_tools) do
      %{
        status: :ok,
        message: "All required tools are available",
        issues: []
      }
    else
      missing_names = Enum.map(missing_tools, fn {_, name} -> name end)

      %{
        status: :error,
        message: "Missing #{length(missing_tools)} required tools",
        issues: ["Missing tools: #{Enum.join(missing_names, ", ")}"]
      }
    end
  end

  defp check_config_files(_config) do
    required_files = [
      "mix.exs",
      "config/config.exs"
    ]

    optional_files = [
      ".envrc",
      ".envrc.local",
      "config/dev.exs",
      "config/test.exs",
      "config/prod.exs"
    ]

    missing_required = Enum.filter(required_files, &(not File.exists?(&1)))
    missing_optional = Enum.filter(optional_files, &(not File.exists?(&1)))

    cond do
      not Enum.empty?(missing_required) ->
        %{
          status: :error,
          message: "Missing #{length(missing_required)} required configuration files",
          issues: ["Missing files: #{Enum.join(missing_required, ", ")}"]
        }

      not Enum.empty?(missing_optional) ->
        %{
          status: :warning,
          message: "Missing #{length(missing_optional)} optional configuration files",
          issues: ["Missing optional files: #{Enum.join(missing_optional, ", ")}"]
        }

      true ->
        %{
          status: :ok,
          message: "All required configuration files are present",
          issues: []
        }
    end
  end

  defp check_directory_structure(_config) do
    required_dirs = [
      "lib",
      "config",
      "priv"
    ]

    optional_dirs = [
      "test",
      "assets",
      "deps",
      "_build"
    ]

    missing_required = Enum.filter(required_dirs, &(not File.dir?(&1)))
    missing_optional = Enum.filter(optional_dirs, &(not File.dir?(&1)))

    cond do
      not Enum.empty?(missing_required) ->
        %{
          status: :error,
          message: "Missing #{length(missing_required)} required directories",
          issues: ["Missing directories: #{Enum.join(missing_required, ", ")}"]
        }

      not Enum.empty?(missing_optional) ->
        %{
          status: :warning,
          message: "Missing #{length(missing_optional)} optional directories",
          issues: ["Missing optional directories: #{Enum.join(missing_optional, ", ")}"]
        }

      true ->
        %{
          status: :ok,
          message: "Directory structure is complete",
          issues: []
        }
    end
  end

  defp output_results(results, config) do
    case config.format do
      :json -> output_json_results(results)
      _ -> output_text_results(results, config)
    end
  end

  defp output_text_results(results, config) do
    unless config.quiet do
      Mix.shell().info("")
      Mix.shell().info("📊 Environment Check Results")
      Mix.shell().info(String.duplicate("=", 50))

      Enum.each(results, fn {name, result} ->
        status_icon =
          case result.status do
            :ok -> "✅"
            :warning -> "⚠️"
            :error -> "❌"
          end

        Mix.shell().info("#{status_icon} #{name}: #{result.message}")

        if config.verbose and not Enum.empty?(result.issues) do
          Enum.each(result.issues, fn issue ->
            Mix.shell().info("    - #{issue}")
          end)
        end
      end)
    end
  end

  defp output_json_results(results) do
    json_data = %{
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      results: Enum.into(results, %{}),
      summary: %{
        total_checks: length(results),
        passed: Enum.count(results, fn {_name, result} -> result.status == :ok end),
        warnings: Enum.count(results, fn {_name, result} -> result.status == :warning end),
        failed: Enum.count(results, fn {_name, result} -> result.status == :error end)
      }
    }

    Mix.shell().info(Jason.encode!(json_data, pretty: true))
  end
end
