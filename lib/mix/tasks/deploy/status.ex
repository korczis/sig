defmodule Mix.Tasks.Deploy.Status do
  @moduledoc """
  Display comprehensive deployment status information.

  This task provides detailed status reporting including current version,
  git commit information, build details, environment status, database
  connectivity, health status, deployment history, and system uptime.

  ## Usage

      mix deploy.status

  ## Status Information

  1. Current Version - Active application version
  2. Git Commit - Current commit hash and branch
  3. Build Time - When the current build was created
  4. Environment - Current Mix environment
  5. Database Status - Database connectivity check
  6. Health Status - Application health verification
  7. Last Deployment - Timestamp of most recent deployment
  8. System Uptime - Application runtime duration

  ## Examples

      # Display full deployment status
      mix deploy.status

  ## Output Format

  The status is displayed in a formatted table with key-value pairs
  showing all relevant deployment and runtime information.

  ## Architecture Decision Record Compliance

  This module implements requirements from:
  - ADR-0001: Core System Instructions (operational reliability)
  - ADR-0002: Project Instructions & Workflow (deployment safety)
  - ADR-0009: Mix Task Architecture with dot notation
  """

  use Mix.Task

  @shortdoc "Display deployment status information"

  @doc """
  Displays comprehensive deployment status information.

  Shows current version, git information, build details, environment
  status, database connectivity, health status, and uptime information.
  """
  def run(_args) do
    Mix.shell().info("📊 Deployment Status")
    Mix.shell().info("=" |> String.duplicate(50))

    status_info = [
      {"Current Version", get_current_version()},
      {"Git Commit", get_git_commit()},
      {"Git Branch", get_git_branch()},
      {"Build Time", get_build_time()},
      {"Environment", Mix.env()},
      {"Database Status", get_database_status()},
      {"Health Status", get_health_status()},
      {"Last Deployment", get_last_deployment_time()},
      {"System Uptime", get_uptime()}
    ]

    Enum.each(status_info, fn {key, value} ->
      Mix.shell().info("#{String.pad_trailing(key <> ":", 20)} #{value}")
    end)

    Mix.shell().info("")
    Mix.shell().info("🔍 Additional Information:")
    Mix.shell().info("  Elixir Version:     #{System.version()}")
    Mix.shell().info("  OTP Version:        #{System.otp_release()}")
    Mix.shell().info("  Node Name:          #{Node.self()}")
    Mix.shell().info("  System Time:        #{format_system_time()}")
  end

  # Private helper functions for status information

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

  defp get_git_branch do
    case System.cmd("git", ["branch", "--show-current"], stderr_to_stdout: true) do
      {branch, 0} -> String.trim(branch)
      _ -> "unknown"
    end
  end

  defp get_build_time do
    case File.stat("_build/prod/rel/sig/releases/RELEASES") do
      {:ok, %{mtime: mtime}} ->
        mtime
        |> NaiveDateTime.from_erl!()
        |> DateTime.from_naive!("Etc/UTC")
        |> DateTime.to_iso8601()

      _ ->
        case File.stat("_build") do
          {:ok, %{mtime: mtime}} ->
            mtime
            |> NaiveDateTime.from_erl!()
            |> DateTime.from_naive!("Etc/UTC")
            |> DateTime.to_iso8601()

          _ ->
            "unknown"
        end
    end
  end

  defp get_database_status do
    try do
      Mix.Task.run("app.start")

      case Sig.Repo.query("SELECT 1", []) do
        {:ok, _} -> "✅ Connected"
        {:error, reason} -> "❌ Connection failed: #{inspect(reason)}"
      end
    rescue
      e -> "❌ Error: #{Exception.message(e)}"
    end
  end

  defp get_health_status do
    try do
      Mix.Task.run("health.check")
      "✅ Healthy"
    rescue
      e -> "❌ Unhealthy: #{Exception.message(e)}"
    end
  end

  defp get_last_deployment_time do
    manifest_files = [
      "priv/deployment_manifest.json",
      "deployment-manifest.json",
      "priv/static/deployment-manifest.json"
    ]

    manifest_files
    |> Enum.find_value(fn file_path ->
      case File.read(file_path) do
        {:ok, content} ->
          case Jason.decode(content) do
            {:ok, %{"timestamp" => timestamp}} -> timestamp
            _ -> nil
          end

        _ ->
          nil
      end
    end) || "unknown"
  end

  defp get_uptime do
    try do
      Mix.Task.run("app.start")

      # Get application start time (approximation)
      start_time = :erlang.system_info(:start_time)
      current_time = :erlang.system_time(:second)
      uptime_seconds = current_time - start_time

      format_uptime(uptime_seconds)
    rescue
      _ -> "unknown"
    end
  end

  defp format_uptime(seconds) when seconds < 60, do: "#{seconds}s"

  defp format_uptime(seconds) when seconds < 3600 do
    minutes = div(seconds, 60)
    remaining_seconds = rem(seconds, 60)
    "#{minutes}m #{remaining_seconds}s"
  end

  defp format_uptime(seconds) do
    hours = div(seconds, 3600)
    remaining_minutes = div(rem(seconds, 3600), 60)
    "#{hours}h #{remaining_minutes}m"
  end

  defp format_system_time do
    DateTime.utc_now()
    |> DateTime.to_iso8601()
  end
end
