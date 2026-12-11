defmodule Sig.Deploy.Metrics.FlyMetrics do
  @moduledoc """
  Publishes metrics about validation results to Fly.io's metrics system.

  This module implements the `Sig.Deploy.Metrics` protocol, allowing validation
  results to be published as metrics to Fly.io's monitoring system. Metrics are
  published in Prometheus format and include:

  - Endpoint response times
  - Success/failure counters
  - Schema validation results
  - Performance thresholds monitoring

  ## Configuration

  The module requires the following environment variables or configuration options:

  - `FLY_API_TOKEN` - Authentication token for Fly.io API
  - `FLY_APP_NAME` - Name of the Fly application (defaults to "sig-prismatic")

  These can be provided via environment variables or passed as options.

  ## Usage

  ```elixir
  # Automatically called by `Sig.Deploy.Metrics.run_all/2`
  Sig.Deploy.Metrics.FlyMetrics.publish(results, token: "your_fly_token")
  ```

  ## Metrics Format

  The following metrics are published:

  - `sig_api_response_time_ms{endpoint="/api/health"}` - Gauge for response time in ms
  - `sig_api_success{endpoint="/api/health"}` - Counter for successful validations
  - `sig_api_failure{endpoint="/api/health"}` - Counter for failed validations
  - `sig_api_schema_validation{endpoint="/api/openapi.json"}` - Counter for schema validation results
  """

  @behaviour Sig.Deploy.Metrics

  require Logger

  @fly_metrics_url "https://api.fly.io/prometheus/api/v1/metrics"

  @doc """
  Publishes metrics about validation results to Fly.io.

  ## Parameters

  - `results` - The validation results to publish metrics for
  - `options` - A keyword list of options:
    - `:token` - Fly.io API token (defaults to FLY_API_TOKEN env var)
    - `:app_name` - Fly application name (defaults to FLY_APP_NAME env var or "sig-prismatic")
    - `:env` - Environment label (defaults to FLY_ENV env var or "production")
    - `:namespace` - Metrics namespace (defaults to "sig")
    - `:endpoint` - Custom metrics API endpoint (defaults to Fly.io's metrics API)

  ## Returns

  Returns `:ok` on successful metrics publication.

  Returns `{:error, reason}` if metrics publication fails.
  """
  @impl true
  def publish(results, options \\ []) do
    token = options[:token] || System.get_env("FLY_API_TOKEN")
    app_name = options[:app_name] || System.get_env("FLY_APP_NAME") || "sig-prismatic"
    env = options[:env] || System.get_env("FLY_ENV") || "production"
    namespace = options[:namespace] || "sig"
    endpoint = options[:endpoint] || @fly_metrics_url

    if is_nil(token) do
      Logger.error("FLY_API_TOKEN not found in environment or options")
      {:error, :missing_token}
    else
      metrics = format_metrics(results, namespace, app_name, env)

      case send_metrics(metrics, endpoint, token) do
        {:ok, _response} ->
          Logger.info("Successfully published metrics to Fly.io")
          :ok

        {:error, reason} = error ->
          Logger.error("Failed to publish metrics to Fly.io: #{inspect(reason)}")
          error
      end
    end
  end

  @doc """
  Formats validation results into Prometheus metrics format.

  ## Parameters

  - `results` - The validation results map
  - `namespace` - Metrics namespace prefix
  - `app_name` - Fly application name
  - `env` - Environment label

  ## Returns

  Returns a string containing Prometheus-formatted metrics.
  """
  def format_metrics(results, namespace, app_name, env) do
    timestamp = :os.system_time(:seconds)
    metrics = []

    # Add response time metrics
    metrics =
      Enum.reduce(results, metrics, fn {validator_module, validator_results}, acc ->
        _endpoint_name = get_endpoint_name(validator_module)

        Enum.reduce(validator_results, acc, fn result, inner_acc ->
          case result do
            %{endpoint: endpoint, response_time: response_time, success: success} ->
              # Response time metric
              response_time_metric = """
              #{namespace}_api_response_time_ms{endpoint="#{endpoint}", app="#{app_name}", env="#{env}"} #{response_time} #{timestamp}
              """

              # Success/failure metric
              status_value = if success, do: 1, else: 0

              status_metric = """
              #{namespace}_api_status{endpoint="#{endpoint}", app="#{app_name}", env="#{env}", status="#{if success, do: "success", else: "failure"}"} #{status_value} #{timestamp}
              """

              [response_time_metric, status_metric | inner_acc]

            _ ->
              inner_acc
          end
        end)
      end)

    # Add schema validation metrics if present
    metrics =
      Enum.reduce(results, metrics, fn {validator_module, validator_results}, acc ->
        _endpoint_name = get_endpoint_name(validator_module)

        Enum.reduce(validator_results, acc, fn result, inner_acc ->
          case result do
            %{endpoint: endpoint, schema_valid: schema_valid} when not is_nil(schema_valid) ->
              schema_value = if schema_valid, do: 1, else: 0

              schema_metric = """
              #{namespace}_api_schema_validation{endpoint="#{endpoint}", app="#{app_name}", env="#{env}"} #{schema_value} #{timestamp}
              """

              [schema_metric | inner_acc]

            _ ->
              inner_acc
          end
        end)
      end)

    # Add performance threshold metrics if present
    metrics =
      Enum.reduce(results, metrics, fn {validator_module, validator_results}, acc ->
        _endpoint_name = get_endpoint_name(validator_module)

        Enum.reduce(validator_results, acc, fn result, inner_acc ->
          case result do
            %{endpoint: endpoint, performance_threshold: threshold, response_time: response_time}
            when not is_nil(threshold) and not is_nil(response_time) ->
              threshold_met = response_time <= threshold
              threshold_value = if threshold_met, do: 1, else: 0

              threshold_metric = """
              #{namespace}_api_threshold_met{endpoint="#{endpoint}", app="#{app_name}", env="#{env}", threshold_ms="#{threshold}"} #{threshold_value} #{timestamp}
              """

              [threshold_metric | inner_acc]

            _ ->
              inner_acc
          end
        end)
      end)

    Enum.join(metrics, "\n")
  end

  @doc """
  Sends metrics to the Fly.io metrics API.

  ## Parameters

  - `metrics` - Prometheus-formatted metrics string
  - `endpoint` - Fly.io metrics API endpoint
  - `token` - Fly.io API token

  ## Returns

  Returns `{:ok, response}` on success, or `{:error, reason}` on failure.
  """
  def send_metrics(metrics, endpoint, token) do
    headers = [
      {"Authorization", "Bearer #{token}"},
      {"Content-Type", "text/plain"}
    ]

    # Use Req as the preferred HTTP client per project guidelines
    Req.post(endpoint, body: metrics, headers: headers)
    |> handle_response()
  end

  # Handle response from the metrics API
  defp handle_response({:ok, %{status: status} = response}) when status in 200..299 do
    {:ok, response}
  end

  defp handle_response({:ok, %{status: status, body: body} = _response}) do
    error_message = "Fly metrics API returned status #{status}: #{inspect(body)}"
    Logger.error(error_message)
    {:error, error_message}
  end

  defp handle_response({:error, reason} = error) do
    Logger.error("Error sending metrics to Fly.io: #{inspect(reason)}")
    error
  end

  # Extract a more readable endpoint name from validator module
  defp get_endpoint_name(validator_module) when is_atom(validator_module) do
    validator_module
    |> to_string()
    |> String.split(".")
    |> List.last()
    |> String.downcase()
  end

  defp get_endpoint_name(_), do: "unknown"
end
