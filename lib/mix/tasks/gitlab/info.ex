defmodule Mix.Tasks.Gitlab.Info do
  @moduledoc """
  Display GitLab project information and configuration details.

  This task provides comprehensive GitLab project information including
  project metadata, configuration settings, repository details, and
  integration status with the GitLab API.

  ## Usage

      mix gitlab.info

  ## Project Information

  1. Basic project metadata (ID, name, description)
  2. Repository information (URL, default branch, visibility)
  3. Configuration settings (API URL, authentication status)
  4. CI/CD pipeline configuration
  5. Recent activity and statistics

  ## Examples

      # Display basic project information
      mix gitlab.info

      # Display detailed information with verbose output
      mix gitlab.info --verbose

  ## Configuration Requirements

  Requires GitLab configuration in mix.exs or environment variables:

      config :sig, :gitlab,
        api_url: "https://gitlab.com/api/v4",
        project_id: "73713761",
        access_token: System.get_env("GITLAB_ACCESS_TOKEN")

  Environment variables:
  - `GITLAB_API_URL` - GitLab API URL
  - `GITLAB_PROJECT_ID` - Project ID or namespace/project-name
  - `GITLAB_ACCESS_TOKEN` - Personal or project access token

  ## Architecture Decision Record Compliance

  This module implements requirements from:
  - ADR-0001: Core System Instructions (operational reliability)
  - ADR-0002: Project Instructions & Workflow (integration safety)
  - ADR-0009: Mix Task Architecture with dot notation
  """

  use Mix.Task

  @shortdoc "Display GitLab project information"

  @doc """
  Displays comprehensive GitLab project information.

  Shows project metadata, repository details, configuration status,
  and integration health with formatted output.
  """
  def run(args) do
    {opts, _args} =
      OptionParser.parse(args,
        strict: [
          verbose: :boolean
        ]
      )

    config = get_config()

    unless validate_config(config) do
      Mix.shell().error("❌ GitLab configuration incomplete")
      show_config_help()
      System.halt(1)
    end

    Mix.shell().info("📊 GitLab Project Information")
    Mix.shell().info("=" |> String.duplicate(50))

    show_basic_info(config, opts)
    show_repository_info(config, opts)
    show_configuration_status(config, opts)
    show_activity_info(config, opts)

    if opts[:verbose] do
      show_detailed_info(config, opts)
    end
  end

  # Private helper functions

  defp get_config do
    %{
      api_url: get_api_url(),
      project_id: get_project_id(),
      access_token: get_access_token(),
      default_branch: get_default_branch()
    }
  end

  defp get_api_url do
    System.get_env("GITLAB_API_URL") ||
      Application.get_env(:sig, :gitlab)[:api_url] ||
      "https://gitlab.com/api/v4"
  end

  defp get_project_id do
    System.get_env("CI_PROJECT_ID") ||
      System.get_env("GITLAB_PROJECT_ID") ||
      Application.get_env(:sig, :gitlab)[:project_id] ||
      "73713761"
  end

  defp get_access_token do
    System.get_env("GITLAB_ACCESS_TOKEN") ||
      Application.get_env(:sig, :gitlab)[:access_token]
  end

  defp get_default_branch do
    System.get_env("CI_DEFAULT_BRANCH") ||
      Application.get_env(:sig, :gitlab)[:default_branch] ||
      "main"
  end

  defp validate_config(config) do
    config.project_id != nil and config.access_token != nil
  end

  defp show_config_help do
    Mix.shell().info("""

    📋 GitLab Configuration Help:

    Required configuration (choose one method):

    1. Environment Variables:
       export GITLAB_PROJECT_ID="73713761"
       export GITLAB_ACCESS_TOKEN="your-token-here"

    2. Mix Configuration (config/config.exs):
       config :sig, :gitlab,
         project_id: "73713761",
         access_token: System.get_env("GITLAB_ACCESS_TOKEN")

    3. GitLab CI (automatic):
       Variables are auto-detected in GitLab CI environment

    🔗 Get access token: https://gitlab.com/-/profile/personal_access_tokens
    """)
  end

  defp show_basic_info(config, _opts) do
    Mix.shell().info("\n🏢 Basic Information:")

    case fetch_project_info(config) do
      {:ok, project} ->
        Mix.shell().info("  Name: #{project["name"]}")
        Mix.shell().info("  ID: #{project["id"]}")
        Mix.shell().info("  Path: #{project["path_with_namespace"]}")
        Mix.shell().info("  Description: #{project["description"] || "No description"}")
        Mix.shell().info("  Visibility: #{project["visibility"]}")
        Mix.shell().info("  Created: #{format_date(project["created_at"])}")

      {:error, reason} ->
        Mix.shell().error("  ❌ Failed to fetch project info: #{reason}")
    end
  end

  defp show_repository_info(config, _opts) do
    Mix.shell().info("\n📦 Repository Information:")

    case fetch_project_info(config) do
      {:ok, project} ->
        Mix.shell().info("  Default Branch: #{project["default_branch"]}")
        Mix.shell().info("  Web URL: #{project["web_url"]}")
        Mix.shell().info("  HTTP Clone URL: #{project["http_url_to_repo"]}")
        Mix.shell().info("  SSH Clone URL: #{project["ssh_url_to_repo"]}")
        Mix.shell().info("  Open Issues: #{project["open_issues_count"]}")
        Mix.shell().info("  Forks: #{project["forks_count"]}")
        Mix.shell().info("  Stars: #{project["star_count"]}")

      {:error, reason} ->
        Mix.shell().error("  ❌ Failed to fetch repository info: #{reason}")
    end
  end

  defp show_configuration_status(config, _opts) do
    Mix.shell().info("\n⚙️  Configuration Status:")
    Mix.shell().info("  API URL: #{config.api_url}")
    Mix.shell().info("  Project ID: #{config.project_id}")

    Mix.shell().info(
      "  Access Token: #{if config.access_token, do: "✅ Configured", else: "❌ Missing"}"
    )

    Mix.shell().info("  Default Branch: #{config.default_branch}")

    # Test API connectivity
    case test_api_connection(config) do
      :ok ->
        Mix.shell().info("  API Connection: ✅ Connected")

      {:error, reason} ->
        Mix.shell().error("  API Connection: ❌ Failed (#{reason})")
    end
  end

  defp show_activity_info(config, _opts) do
    Mix.shell().info("\n📈 Recent Activity:")

    case fetch_project_activity(config) do
      {:ok, activities} ->
        if activities == [] do
          Mix.shell().info("  No recent activity found")
        else
          activities
          |> Enum.take(5)
          |> Enum.each(fn activity ->
            Mix.shell().info(
              "  📝 #{activity["action_name"]} - #{format_date(activity["created_at"])}"
            )
          end)
        end

      {:error, reason} ->
        Mix.shell().error("  ❌ Failed to fetch activity: #{reason}")
    end
  end

  defp show_detailed_info(config, _opts) do
    Mix.shell().info("\n🔍 Detailed Information:")

    case fetch_project_info(config) do
      {:ok, project} ->
        Mix.shell().info("  Namespace: #{project["namespace"]["name"]}")
        Mix.shell().info("  Avatar URL: #{project["avatar_url"] || "No avatar"}")
        Mix.shell().info("  Last Activity: #{format_date(project["last_activity_at"])}")
        Mix.shell().info("  Issues Enabled: #{project["issues_enabled"]}")
        Mix.shell().info("  Merge Requests Enabled: #{project["merge_requests_enabled"]}")
        Mix.shell().info("  Wiki Enabled: #{project["wiki_enabled"]}")
        Mix.shell().info("  Pipelines Enabled: #{project["pipelines_enabled"]}")
        Mix.shell().info("  Container Registry Enabled: #{project["container_registry_enabled"]}")
        Mix.shell().info("  Shared Runners Enabled: #{project["shared_runners_enabled"]}")

        if project["topics"] && project["topics"] != [] do
          Mix.shell().info("  Topics: #{Enum.join(project["topics"], ", ")}")
        end

      {:error, reason} ->
        Mix.shell().error("  ❌ Failed to fetch detailed info: #{reason}")
    end
  end

  defp fetch_project_info(config) do
    url = "#{config.api_url}/projects/#{config.project_id}"
    headers = [{"PRIVATE-TOKEN", config.access_token}]

    case Req.get(url, headers: headers) do
      {:ok, %{status: 200, body: project}} ->
        {:ok, project}

      {:ok, %{status: status, body: body}} ->
        {:error, "HTTP #{status}: #{inspect(body)}"}

      {:error, reason} ->
        {:error, inspect(reason)}
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp fetch_project_activity(config) do
    url = "#{config.api_url}/projects/#{config.project_id}/events"
    headers = [{"PRIVATE-TOKEN", config.access_token}]

    case Req.get(url, headers: headers) do
      {:ok, %{status: 200, body: activities}} when is_list(activities) ->
        {:ok, activities}

      {:ok, %{status: status, body: body}} ->
        {:error, "HTTP #{status}: #{inspect(body)}"}

      {:error, reason} ->
        {:error, inspect(reason)}
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp test_api_connection(config) do
    url = "#{config.api_url}/projects/#{config.project_id}"
    headers = [{"PRIVATE-TOKEN", config.access_token}]

    case Req.get(url, headers: headers) do
      {:ok, %{status: 200}} ->
        :ok

      {:ok, %{status: status}} ->
        {:error, "HTTP #{status}"}

      {:error, reason} ->
        {:error, inspect(reason)}
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp format_date(nil), do: "Unknown"

  defp format_date(date_string) when is_binary(date_string) do
    case DateTime.from_iso8601(date_string) do
      {:ok, datetime, _offset} ->
        datetime
        |> DateTime.to_date()
        |> Date.to_string()

      _ ->
        date_string
    end
  end

  defp format_date(_), do: "Invalid date"
end
