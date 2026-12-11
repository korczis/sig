defmodule Sig.Deploy.Validator.Health do
  @moduledoc """
  Validates the health endpoints in a Fly.io deployment.

  This module is responsible for validating that:
  - The health endpoints are accessible and return 200 status codes
  - The response time is acceptable (typically < 500ms for health checks)
  - The response JSON has the expected format with status information

  This validator checks the following health endpoints:
  - /api/health - General system health check
  - /api/health/ready - Readiness probe for deployment platforms
  - /api/health/live - Liveness probe for runtime monitoring

  These health endpoints are critical for deployment platforms like Fly.io
  to determine if the application is healthy and ready to receive traffic.
  """

  alias Sig.Deploy.Validator.Base

  @doc """
  Validates the health endpoints against a base URL.

  ## Parameters

    * `base_url` - The base URL to validate against (e.g., "https://sig-prismatic.fly.dev")
    * `options` - Validation options including:
      * `:timeout` - Request timeout in milliseconds (default: 5000)
      * `:health_paths` - List of health endpoint paths (default: ["/api/health", "/api/health/ready", "/api/health/live"])
      * `:response_time_threshold` - Maximum acceptable response time in milliseconds (default: 500)

  ## Returns

    * `{:ok, result}` - Validation passed, with detailed result data
    * `{:error, reason}` - Validation failed, with detailed error information
  """
  @spec validate(String.t(), keyword()) :: {:ok, map()} | {:error, map()}
  def validate(base_url, options \\ []) do
    health_paths =
      options[:health_paths] || ["/api/health", "/api/health/ready", "/api/health/live"]

    response_time_threshold = options[:response_time_threshold] || 500

    # Validate each health endpoint
    results =
      Enum.map(health_paths, fn path ->
        validate_endpoint(base_url, path, response_time_threshold, options)
      end)

    # Check if all endpoints passed validation
    if Enum.all?(results, fn {status, _} -> status == :ok end) do
      # All passed, combine results
      data = %{
        endpoints: Enum.map(results, fn {:ok, result} -> result.data end),
        timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
      }

      {:ok, Base.format_result("health_endpoints", :pass, data)}
    else
      # Some failed, format error result
      failed = Enum.filter(results, fn {status, _} -> status == :error end)

      error_data = %{
        type: :health_check_failed,
        details: "One or more health endpoints failed validation",
        failed_endpoints: Enum.map(failed, fn {_, result} -> result end)
      }

      {:error,
       Base.format_result(
         "health_endpoints",
         :fail,
         %{
           timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
         },
         error_data
       )}
    end
  end

  # Validate a single health endpoint
  defp validate_endpoint(base_url, path, threshold, options) do
    endpoint_url = "#{base_url}#{path}"

    case Base.request(endpoint_url, options) do
      {:ok, response} ->
        validate_health_response(path, response, threshold)

      {:error, error} ->
        {:error,
         Base.format_result(
           path,
           :fail,
           %{
             request_url: endpoint_url,
             timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
           },
           %{
             type: error[:reason] || :unknown_error,
             details: error[:message] || "Unknown error occurred"
           }
         )}
    end
  end

  # Validate a health response
  defp validate_health_response(path, response, threshold) do
    with :ok <- validate_status_code(response.status_code),
         :ok <- validate_response_time(response.response_time, threshold),
         :ok <- validate_health_content(response.body) do
      # All validations passed
      {:ok,
       Base.format_result(
         path,
         :pass,
         %{
           status_code: response.status_code,
           response_time: response.response_time,
           response_time_threshold: threshold,
           health_status: extract_health_status(response.body),
           timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
         }
       )}
    else
      {:error, type, details} ->
        # Return formatted error result
        error_data = %{
          type: type,
          details: details
        }

        {:error,
         Base.format_result(
           path,
           :fail,
           %{
             status_code: response[:status_code],
             response_time: response[:response_time],
             timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
           },
           error_data
         )}
    end
  end

  # Validate that the status code is 200
  defp validate_status_code(200), do: :ok

  defp validate_status_code(status_code),
    do: {:error, :invalid_status_code, "Expected status code 200, got #{status_code}"}

  # Validate that the response time is within threshold
  defp validate_response_time(response_time, threshold) do
    case Base.evaluate_response_time(response_time, threshold) do
      :pass ->
        :ok

      # We'll accept warnings but flag them in the report
      :warn ->
        :ok

      :fail ->
        {:error, :response_time_exceeded,
         "Response time #{response_time}ms exceeds threshold of #{threshold}ms"}
    end
  end

  # Validate that the response body contains expected health information
  defp validate_health_content(%{"status" => _} = _body), do: :ok

  defp validate_health_content(body) when is_map(body) do
    if Map.has_key?(body, "health") || Map.has_key?(body, "healthy") || Map.has_key?(body, "ok") do
      :ok
    else
      {:error, :invalid_health_format,
       "Response does not contain expected health status information"}
    end
  end

  defp validate_health_content(_),
    do: {:error, :invalid_health_format, "Response is not valid JSON or is missing health status"}

  # Extract health status from response body
  defp extract_health_status(%{"status" => status}), do: status
  defp extract_health_status(%{"health" => health}), do: health
  defp extract_health_status(%{"healthy" => healthy}), do: healthy
  defp extract_health_status(%{"ok" => ok}), do: ok
  defp extract_health_status(_), do: "unknown"
end
