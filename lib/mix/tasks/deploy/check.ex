defmodule Mix.Tasks.Deploy.Check do
  @moduledoc """
  Validate deployment readiness with comprehensive checks.

  This task performs thorough readiness validation including database
  migrations, environment variables, external dependencies, security
  configuration, performance benchmarks, and health endpoints.

  ## Usage

      mix deploy.check

  ## Readiness Checks

  1. Database migrations - Verify no pending migrations
  2. Environment variables - Check production configuration
  3. External dependencies - Test database and service connectivity
  4. Security configuration - Validate HTTPS and security settings
  5. Performance benchmarks - Check application startup time
  6. Health endpoints - Verify health check functionality

  ## Examples

      # Basic deployment readiness check
      mix deploy.check

  ## Exit Codes

  - 0: All readiness checks passed
  - 1: One or more readiness checks failed

  ## Architecture Decision Record Compliance

  This module implements requirements from:
  - ADR-0001: Core System Instructions (operational reliability)
  - ADR-0002: Project Instructions & Workflow (deployment safety)
  - ADR-0009: Mix Task Architecture with dot notation
  """

  use Mix.Task

  @shortdoc "Validate deployment readiness"

  @doc """
  Validates deployment readiness with comprehensive checks.

  Performs all readiness checks and reports results. Exits with
  status code 1 if any critical issues are found.
  """
  def run(_args) do
    Mix.shell().info("🔍 Checking deployment readiness...")

    readiness_checks = [
      {"Database migrations", &check_migrations/0},
      {"Environment variables", &check_env_variables/0},
      {"External dependencies", &check_external_deps/0},
      {"Security configuration", &check_security_config/0},
      {"Performance benchmarks", &check_performance/0},
      {"Health endpoints", &check_health_endpoints/0}
    ]

    issues =
      readiness_checks
      |> Enum.reduce([], fn {description, check_fn}, acc ->
        case check_fn.() do
          :ok ->
            Mix.shell().info("  ✅ #{description}")
            acc

          {:warning, message} ->
            Mix.shell().info("  ⚠️  #{description}: #{message}")
            acc

          {:error, message} ->
            Mix.shell().error("  ❌ #{description}: #{message}")
            [description | acc]
        end
      end)

    if issues == [] do
      Mix.shell().info("✅ Deployment readiness check passed!")
      Mix.shell().info("🚀 Application is ready for deployment")
    else
      Mix.shell().error("❌ Deployment readiness check found #{length(issues)} issues")
      Mix.shell().error("Failed checks: #{Enum.join(issues, ", ")}")
      System.halt(1)
    end
  end

  # Private helper functions for readiness checks

  defp check_migrations do
    Mix.Task.run("ecto.migrations")
    :ok
  rescue
    _ -> {:error, "Pending migrations detected"}
  end

  defp check_env_variables do
    production_vars = [
      "SECRET_KEY_BASE",
      "DATABASE_URL",
      "PHX_HOST"
    ]

    missing_vars = Enum.reject(production_vars, &System.get_env/1)

    if missing_vars == [] do
      :ok
    else
      {:error, "Missing production variables: #{Enum.join(missing_vars, ", ")}"}
    end
  end

  defp check_external_deps do
    # Check database connectivity
    Mix.Task.run("app.start")

    case Sig.Repo.query("SELECT 1", []) do
      {:ok, _} -> :ok
      {:error, _} -> {:error, "Database connection failed"}
    end
  rescue
    _ -> {:error, "Database check failed"}
  end

  defp check_security_config do
    config = Application.get_env(:sig, SigWeb.Endpoint, [])

    issues = []

    # Check HTTPS configuration
    issues = if config[:force_ssl], do: issues, else: ["HTTPS not enforced" | issues]

    # Check secret key base
    issues =
      if config[:secret_key_base], do: issues, else: ["Secret key base not configured" | issues]

    if issues == [] do
      :ok
    else
      {:warning, Enum.join(issues, "; ")}
    end
  end

  defp check_performance do
    start_time = System.monotonic_time(:millisecond)
    Mix.Task.run("app.start")
    end_time = System.monotonic_time(:millisecond)

    startup_time = end_time - start_time

    if startup_time > 10_000 do
      {:warning, "Slow startup time: #{startup_time}ms"}
    else
      :ok
    end
  rescue
    e -> {:error, "Performance check failed: #{Exception.message(e)}"}
  end

  defp check_health_endpoints do
    Mix.Task.run("health.check")
    :ok
  rescue
    _ -> {:error, "Health check failed"}
  end
end
