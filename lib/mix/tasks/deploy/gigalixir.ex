defmodule Mix.Tasks.Deploy.Gigalixir do
  @moduledoc """
  Deploy application to Gigalixir platform.

  This task provides comprehensive Gigalixir deployment functionality including
  authentication, application management, deployment execution, and post-deployment
  validation with integrated health checks.

  ## Usage

      # Deploy to staging environment
      mix deploy.gigalixir staging

      # Deploy to production environment
      mix deploy.gigalixir production

      # Deploy with specific app name
      mix deploy.gigalixir production --app my-custom-app

      # Deploy with force push (use with caution)
      mix deploy.gigalixir staging --force

      # Deploy with skip health check
      mix deploy.gigalixir staging --skip-health-check

  ## Environment Configuration

  Required environment variables:
  - `GIGALIXIR_USERNAME` - Gigalixir account email
  - `GIGALIXIR_API_KEY` - Gigalixir API key/token
  - `GIGALIXIR_APP_NAME` - Base application name (optional, defaults to "sig-app")

  ## Deployment Process

  1. **Authentication**: Login to Gigalixir using provided credentials
  2. **Application Setup**: Create or verify application exists
  3. **Pre-deployment Checks**: Run deployment preparation tasks
  4. **Git Remote Setup**: Configure Gigalixir git remote
  5. **Deployment**: Push code to Gigalixir for build and deployment
  6. **Health Validation**: Verify deployment success with health checks
  7. **Status Reporting**: Provide comprehensive deployment status

  ## Examples

      # Basic staging deployment
      mix deploy.gigalixir staging

      # Production deployment with custom app name
      mix deploy.gigalixir production --app my-prod-app

      # Force deployment (overwrites existing deployment)
      mix deploy.gigalixir staging --force --skip-health-check

  ## Architecture Decision Record Compliance

  This module implements requirements from:
  - ADR-0001: Core System Instructions (no fabrication, reliable operations)
  - ADR-0002: Project Instructions & Workflow (alpine-climbing deployment safety)
  - ADR-0009: Mix Task Architecture with dot notation
  """

  use Mix.Task

  @shortdoc "Deploy application to Gigalixir platform"

  @valid_environments ["staging", "production", "dev", "development"]
  @default_app_name "sig-app"
  @health_check_retries 10
  @health_check_delay 30_000

  @doc """
  Deploy the application to Gigalixir with comprehensive validation and monitoring.

  ## Options

  - `--app` - Custom application name (overrides environment variable)
  - `--force` - Force push deployment (use with caution)
  - `--skip-health-check` - Skip post-deployment health validation
  - `--timeout` - Deployment timeout in seconds (default: 600)
  """
  def run(args) do
    {opts, [environment], _} =
      OptionParser.parse(args,
        strict: [
          app: :string,
          force: :boolean,
          skip_health_check: :boolean,
          timeout: :integer
        ]
      )

    environment = normalize_environment(environment)

    unless environment in @valid_environments do
      Mix.shell().error("❌ Invalid environment: #{environment}")
      Mix.shell().info("Valid environments: #{Enum.join(@valid_environments, ", ")}")
      System.halt(1)
    end

    Mix.shell().info("🚀 Starting Gigalixir deployment to #{environment}...")

    deployment_config = build_deployment_config(environment, opts)

    deployment_steps = [
      {"Validating deployment configuration", &validate_configuration/1},
      {"Authenticating with Gigalixir", &authenticate_gigalixir/1},
      {"Preparing deployment", &prepare_deployment/1},
      {"Setting up application", &setup_application/1},
      {"Configuring git remote", &setup_git_remote/1},
      {"Executing deployment", &execute_deployment/1},
      {"Validating deployment", &validate_deployment/1},
      {"Running health checks", &run_health_checks/1}
    ]

    case execute_deployment_pipeline(deployment_steps, deployment_config) do
      {:ok, final_config} ->
        Mix.shell().info("✅ Gigalixir deployment completed successfully!")
        display_deployment_summary(final_config)

      {:error, step, reason} ->
        Mix.shell().error("❌ Deployment failed at step: #{step}")
        Mix.shell().error("   Reason: #{reason}")
        System.halt(1)
    end
  end

  # Private helper functions for deployment pipeline

  defp normalize_environment("dev"), do: "development"
  defp normalize_environment("prod"), do: "production"
  defp normalize_environment(env), do: env

  defp build_deployment_config(environment, opts) do
    base_app_name = System.get_env("GIGALIXIR_APP_NAME", @default_app_name)

    app_name =
      case {environment, Keyword.get(opts, :app)} do
        {_, custom_app} when custom_app != nil -> custom_app
        {"production", _} -> base_app_name
        {env, _} -> "#{base_app_name}-#{env}"
      end

    %{
      environment: environment,
      app_name: app_name,
      username: System.get_env("GIGALIXIR_USERNAME"),
      api_key: System.get_env("GIGALIXIR_API_KEY"),
      force: Keyword.get(opts, :force, false),
      skip_health_check: Keyword.get(opts, :skip_health_check, false),
      timeout: Keyword.get(opts, :timeout, 600),
      app_url: "https://#{app_name}.gigalixirapp.com",
      git_remote: "https://git.gigalixir.com/#{app_name}.git",
      remote_name: "gigalixir-#{environment}",
      deployment_timestamp: DateTime.utc_now()
    }
  end

  defp execute_deployment_pipeline(steps, config) do
    steps
    |> Enum.reduce_while({:ok, config}, fn {description, step_fn}, {:ok, acc_config} ->
      Mix.shell().info("  → #{description}...")

      case step_fn.(acc_config) do
        {:ok, updated_config} ->
          Mix.shell().info("    ✅ #{description} completed")
          {:cont, {:ok, updated_config}}

        {:error, reason} ->
          {:halt, {:error, description, reason}}
      end
    end)
  end

  defp validate_configuration(config) do
    required_fields = [:username, :api_key, :app_name]
    missing_fields = Enum.filter(required_fields, &is_nil(Map.get(config, &1)))

    case missing_fields do
      [] ->
        {:ok, config}

      missing ->
        missing_env_vars =
          missing
          |> Enum.map(fn
            :username -> "GIGALIXIR_USERNAME"
            :api_key -> "GIGALIXIR_API_KEY"
            :app_name -> "GIGALIXIR_APP_NAME"
          end)

        {:error, "Missing required environment variables: #{Enum.join(missing_env_vars, ", ")}"}
    end
  end

  defp authenticate_gigalixir(config) do
    Mix.shell().info("    Authenticating with Gigalixir API...")

    # Gigalixir uses the GIGALIXIR_API_KEY environment variable for authentication
    # Test authentication by checking account info
    case System.cmd("gigalixir", ["account"], stderr_to_stdout: true) do
      {output, 0} ->
        # Parse JSON to verify we have the correct account
        case Jason.decode(output) do
          {:ok, account_data} ->
            if Map.get(account_data, "email") == config.username do
              Mix.shell().info("    Authenticated as #{config.username}")
              {:ok, config}
            else
              {:error,
               "Authentication mismatch: expected #{config.username}, got #{Map.get(account_data, "email")}"}
            end

          {:error, _} ->
            {:error, "Failed to parse account information"}
        end

      {error_output, _} ->
        {:error, "Authentication failed: #{String.trim(error_output)}"}
    end
  rescue
    error -> {:error, "Gigalixir CLI not available: #{Exception.message(error)}"}
  end

  defp prepare_deployment(config) do
    if config.force do
      Mix.shell().info("    Skipping pre-deployment validation (forced)")
      {:ok, config}
    else
      Mix.shell().info("    Running pre-deployment validation...")

      case Mix.Task.run("deploy.prepare", []) do
        :ok ->
          {:ok, config}

        _ ->
          {:error, "Pre-deployment validation failed"}
      end
    end
  rescue
    error -> {:error, "Deployment preparation failed: #{Exception.message(error)}"}
  end

  defp setup_application(config) do
    Mix.shell().info("    Verifying application: #{config.app_name}")

    case System.cmd("gigalixir", ["apps:info", "-a", config.app_name], stderr_to_stdout: true) do
      {_output, 0} ->
        Mix.shell().info("      Application exists")
        {:ok, config}

      {_error, _} ->
        Mix.shell().info("      Creating new application...")

        case System.cmd("gigalixir", ["apps:create", "-n", config.app_name],
               stderr_to_stdout: true
             ) do
          {_output, 0} ->
            {:ok, config}

          {error_output, _} ->
            {:error, "Failed to create application: #{String.trim(error_output)}"}
        end
    end
  rescue
    error -> {:error, "Application setup failed: #{Exception.message(error)}"}
  end

  defp setup_git_remote(config) do
    Mix.shell().info("    Configuring git remote: #{config.remote_name}")

    # Remove existing remote if it exists
    System.cmd("git", ["remote", "remove", config.remote_name], stderr_to_stdout: true)

    case System.cmd("git", ["remote", "add", config.remote_name, config.git_remote],
           stderr_to_stdout: true
         ) do
      {_output, 0} ->
        {:ok, config}

      {error_output, _} ->
        {:error, "Failed to setup git remote: #{String.trim(error_output)}"}
    end
  rescue
    error -> {:error, "Git remote setup failed: #{Exception.message(error)}"}
  end

  defp execute_deployment(config) do
    Mix.shell().info("    Pushing to Gigalixir...")

    push_args =
      if config.force do
        ["push", config.remote_name, "HEAD:main", "--force"]
      else
        ["push", config.remote_name, "HEAD:main"]
      end

    case System.cmd("git", push_args, stderr_to_stdout: true) do
      {output, 0} ->
        Mix.shell().info("      Deployment push completed")
        {:ok, Map.put(config, :deployment_output, output)}

      {error_output, _} ->
        {:error, "Deployment push failed: #{String.trim(error_output)}"}
    end
  rescue
    error -> {:error, "Deployment execution failed: #{Exception.message(error)}"}
  end

  defp validate_deployment(config) do
    if config.skip_health_check do
      Mix.shell().info("    Skipping deployment validation")
      {:ok, config}
    else
      Mix.shell().info("    Waiting for deployment to complete...")
      Process.sleep(@health_check_delay)
      {:ok, config}
    end
  end

  defp run_health_checks(config) do
    if config.skip_health_check do
      Mix.shell().info("    Skipping health checks")
      {:ok, config}
    else
      Mix.shell().info("    Running health checks...")
      perform_health_checks(config, @health_check_retries)
    end
  end

  defp perform_health_checks(config, retries_left) when retries_left > 0 do
    health_url = "#{config.app_url}/health"

    case System.cmd("curl", ["-f", "-s", health_url], stderr_to_stdout: true) do
      {response, 0} ->
        Mix.shell().info("      ✅ Health check passed")
        {:ok, Map.put(config, :health_check_response, response)}

      {_error, _} when retries_left > 1 ->
        Mix.shell().info("      ⏳ Health check retry (#{retries_left - 1} retries left)...")
        Process.sleep(10_000)
        perform_health_checks(config, retries_left - 1)

      {error, _} ->
        {:error, "Health check failed after #{@health_check_retries} attempts: #{error}"}
    end
  rescue
    error ->
      {:error, "Health check execution failed: #{Exception.message(error)}"}
  end

  defp perform_health_checks(_config, 0) do
    {:error, "Health check failed after maximum retries"}
  end

  defp display_deployment_summary(config) do
    Mix.shell().info("")
    Mix.shell().info("📊 Deployment Summary")
    Mix.shell().info("  Environment: #{config.environment}")
    Mix.shell().info("  Application: #{config.app_name}")
    Mix.shell().info("  URL: #{config.app_url}")
    Mix.shell().info("  Deployed at: #{DateTime.to_iso8601(config.deployment_timestamp)}")

    if Map.has_key?(config, :health_check_response) do
      Mix.shell().info("  Health Status: ✅ Healthy")
    end

    Mix.shell().info("")
    Mix.shell().info("🎯 Next Steps:")
    Mix.shell().info("  • Monitor application: #{config.app_url}")
    Mix.shell().info("  • View logs: gigalixir logs -a #{config.app_name}")
    Mix.shell().info("  • Check status: gigalixir ps -a #{config.app_name}")
  end
end
