defmodule Mix.Tasks.Deploy.Prepare do
  @moduledoc """
  Prepare application for deployment.

  This task performs comprehensive deployment preparation including
  environment validation, security checks, asset building, testing,
  documentation generation, and deployment manifest creation.

  ## Usage

      mix deploy.prepare

  ## Preparation Steps

  1. Environment validation - Check required environment variables
  2. Security checks - Run Sobelow and dependency audit
  3. Production assets - Build optimized assets
  4. Full test suite - Execute complete test coverage
  5. Documentation - Generate latest documentation
  6. Deployment manifest - Create deployment metadata

  ## Examples

      # Basic deployment preparation
      mix deploy.prepare

  ## Architecture Decision Record Compliance

  This module implements requirements from:
  - ADR-0001: Core System Instructions (operational reliability)
  - ADR-0002: Project Instructions & Workflow (deployment safety)
  - ADR-0009: Mix Task Architecture with dot notation
  """

  use Mix.Task

  @shortdoc "Prepare application for deployment"

  @doc """
  Prepares the application for deployment with comprehensive validation.

  Runs through all preparation steps and reports progress. Exits with
  status code 1 if any preparation step fails.
  """
  def run(_args) do
    Mix.shell().info("🚀 Preparing application for deployment...")

    preparation_tasks = [
      {"Validating environment", &validate_environment/0},
      {"Running security checks", &run_security_checks/0},
      {"Building production assets", &build_production_assets/0},
      {"Running full test suite", &run_full_tests/0},
      {"Generating documentation", &generate_docs/0},
      {"Creating deployment manifest", &create_deployment_manifest/0}
    ]

    success_count =
      preparation_tasks
      |> Enum.reduce(0, fn {description, task_fn}, acc ->
        Mix.shell().info("  → #{description}...")

        case task_fn.() do
          :ok ->
            Mix.shell().info("    ✅ #{description} completed")
            acc + 1

          {:error, reason} ->
            Mix.shell().error("    ❌ #{description} failed: #{reason}")
            acc
        end
      end)

    total_tasks = length(preparation_tasks)

    if success_count == total_tasks do
      Mix.shell().info("✅ Deployment preparation completed successfully!")
      Mix.shell().info("🎯 Ready for deployment")
    else
      Mix.shell().error(
        "❌ Deployment preparation failed (#{total_tasks - success_count} failures)"
      )

      System.halt(1)
    end
  end

  # Private helper functions for deployment preparation

  defp validate_environment do
    required_vars = ["SECRET_KEY_BASE", "DATABASE_URL"]
    missing_vars = Enum.reject(required_vars, &System.get_env/1)

    if missing_vars == [] do
      :ok
    else
      {:error, "Missing environment variables: #{Enum.join(missing_vars, ", ")}"}
    end
  end

  defp run_security_checks do
    Mix.Task.run("sobelow", ["--exit"])
    Mix.Task.run("deps.audit")
    :ok
  rescue
    e -> {:error, "Security checks failed: #{Exception.message(e)}"}
  end

  defp build_production_assets do
    Mix.Task.run("assets.deploy")
    :ok
  rescue
    e -> {:error, "Asset build failed: #{Exception.message(e)}"}
  end

  defp run_full_tests do
    Mix.Task.run("test")
    :ok
  rescue
    e -> {:error, "Tests failed: #{Exception.message(e)}"}
  end

  defp generate_docs do
    Mix.Task.run("docs")
    :ok
  rescue
    e -> {:error, "Documentation generation failed: #{Exception.message(e)}"}
  end

  defp create_deployment_manifest do
    manifest = %{
      version: get_current_version(),
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      git_sha: get_git_commit(),
      elixir_version: System.version(),
      otp_version: System.otp_release(),
      dependencies: get_dependency_versions()
    }

    File.write!("priv/deployment_manifest.json", Jason.encode!(manifest, pretty: true))
    :ok
  rescue
    e -> {:error, "Manifest creation failed: #{Exception.message(e)}"}
  end

  defp get_current_version do
    case System.cmd("git", ["describe", "--tags", "--exact-match"], stderr_to_stdout: true) do
      {version, 0} ->
        String.trim(version)

      _ ->
        case System.cmd("git", ["describe", "--tags", "--always"], stderr_to_stdout: true) do
          {version, 0} -> String.trim(version)
          _ -> "unknown"
        end
    end
  end

  defp get_git_commit do
    case System.cmd("git", ["rev-parse", "--short", "HEAD"], stderr_to_stdout: true) do
      {commit, 0} -> String.trim(commit)
      _ -> "unknown"
    end
  end

  defp get_dependency_versions do
    Mix.Project.deps_apps()
    |> Enum.map(fn app ->
      case Application.spec(app, :vsn) do
        nil -> {app, "unknown"}
        version -> {app, to_string(version)}
      end
    end)
    |> Map.new()
  rescue
    _ -> %{}
  end
end
