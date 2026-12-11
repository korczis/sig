defmodule Mix.Tasks.Deploy.Validate do
  @moduledoc """
  Validates API endpoints in a Fly.io deployment.

  This task performs comprehensive validation of critical API endpoints
  in a Fly.io deployment, including response time checks, schema validation,
  and concurrent request testing. It can also send webhook notifications
  and publish metrics to monitoring systems.

  ## Usage

      mix deploy.validate [options]

  ## Options

      --url URL                    Target URL to validate (default: "https://sig-prismatic.fly.dev")
      --report PATH                Path to save JSON report (default: "deploy_validation_report.json")
      --level LEVEL                Validation level [basic|standard|comprehensive] (default: "standard")
      --timeout MILLISECONDS       Request timeout in milliseconds (default: 5000)
      --concurrent-threads NUMBER  Number of threads for concurrent testing (default: 10)
      --skip TYPE                  Skip validation type [openapi|health|blackboard|links|concurrent]
      --only TYPE                  Run only specified validation type
      --format FORMAT              Output format [console|json|both] (default: "both")
      --verbose                    Show detailed output
      
      # Webhook options
      --webhook-url URL            Webhook URL for notifications
      --webhook-auth TYPE          Auth type [api_key|jwt|basic] (default: "api_key")
      --webhook-key VALUE          Authentication key/token
      --webhook-key-name NAME      Name of API key header/param (default: "X-API-Key")
      --webhook-key-location LOC   Location [header|query|body] (default: "header")
      --webhook-max-retries NUMBER Maximum retry attempts (default: 3)
      
      # Metrics options
      --metrics-enabled            Enable Fly.io metrics integration (default: false)
      --metrics-namespace STRING   Metrics namespace (default: "sig")
      --metrics-prefix STRING      Metrics prefix (default: "api_validation")

  ## Examples

      # Validate all endpoints with default settings
      mix deploy.validate

      # Validate against a custom URL
      mix deploy.validate --url https://custom-deployment.fly.dev

      # Validate only OpenAPI and health endpoints
      mix deploy.validate --only openapi --only health

      # Skip link validation
      mix deploy.validate --skip links

      # Send webhook notifications
      mix deploy.validate --webhook-url https://hooks.example.com/deploy-validation

      # Enable metrics publishing
      mix deploy.validate --metrics-enabled

      # Save detailed report to a custom location
      mix deploy.validate --report /path/to/report.json --verbose
  """

  use Mix.Task

  @shortdoc "Validates API endpoints in a Fly.io deployment"

  @default_options [
    url: "https://sig-prismatic.fly.dev",
    report: "deploy_validation_report.json",
    level: "standard",
    timeout: 5000,
    concurrent_threads: 10,
    format: "both",
    verbose: false,
    webhook_auth: "api_key",
    webhook_key_name: "X-API-Key",
    webhook_key_location: "header",
    webhook_max_retries: 3,
    metrics_enabled: false,
    metrics_namespace: "sig",
    metrics_prefix: "api_validation"
  ]

  @impl Mix.Task
  def run(args) do
    {parsed, _args, _invalid} =
      OptionParser.parse(
        args,
        strict: [
          url: :string,
          report: :string,
          level: :string,
          timeout: :integer,
          concurrent_threads: :integer,
          skip: :keep,
          only: :keep,
          format: :string,
          verbose: :boolean,
          webhook_url: :string,
          webhook_auth: :string,
          webhook_key: :string,
          webhook_key_name: :string,
          webhook_key_location: :string,
          webhook_max_retries: :integer,
          metrics_enabled: :boolean,
          metrics_namespace: :string,
          metrics_prefix: :string
        ]
      )

    options = Keyword.merge(@default_options, parsed)
    run_validation(options)
  end

  defp run_validation(options) do
    if options[:verbose], do: print_banner()

    # 1. Run validation
    base_url = options[:url]
    validation_results = Sig.Deploy.Validator.run_all(base_url, options)

    # 2. Report results
    :ok = Sig.Deploy.Reporter.run_all(validation_results, options)

    # 3. Send notifications (if configured)
    if options[:webhook_url] do
      :ok = Sig.Deploy.Notifier.run_all(validation_results, options)
    end

    # 4. Publish metrics (if enabled)
    if options[:metrics_enabled] do
      :ok = Sig.Deploy.Metrics.run_all(validation_results, options)
    end

    # 5. Return status code based on validation success
    case overall_success?(validation_results) do
      true ->
        Mix.shell().info("✅ Validation successful")
        0

      false ->
        Mix.shell().error("❌ Validation failed")
        1
    end
  end

  defp print_banner do
    Mix.shell().info("""

    ╔══════════════════════════════════════════════════╗
    ║               DEPLOY VALIDATION                  ║
    ╚══════════════════════════════════════════════════╝
    """)
  end

  defp overall_success?(validation_results) do
    # Check if any validators returned error results
    validation_results
    |> Enum.all?(fn {_validator, result} ->
      case result do
        {:ok, %{status: :pass}} -> true
        _ -> false
      end
    end)
  end
end
