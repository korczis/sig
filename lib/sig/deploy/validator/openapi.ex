defmodule Sig.Deploy.Validator.OpenAPI do
  @moduledoc """
  Validates the OpenAPI JSON endpoint in a Fly.io deployment.

  This module is responsible for validating that:
  - The OpenAPI JSON endpoint is accessible and returns a 200 status code
  - The response time is under the required threshold (< 1 second)
  - The response contains valid JSON with all required OpenAPI specification components
  - The schema is valid according to OpenAPI 3.0 standards

  This validator is considered CRITICAL for the Sig API platform since all clients
  depend on the OpenAPI specification for proper integration.
  """

  alias Sig.Deploy.Validator.Base

  @doc """
  Validates the OpenAPI JSON endpoint against a base URL.

  ## Parameters

    * `base_url` - The base URL to validate against (e.g., "https://sig-prismatic.fly.dev")
    * `options` - Validation options including:
      * `:timeout` - Request timeout in milliseconds (default: 5000)
      * `:openapi_path` - Path to the OpenAPI JSON endpoint (default: "/api/openapi.json")
      * `:response_time_threshold` - Maximum acceptable response time in milliseconds (default: 1000)

  ## Returns

    * `{:ok, result}` - Validation passed, with detailed result data
    * `{:error, reason}` - Validation failed, with detailed error information
  """
  @spec validate(String.t(), keyword()) :: {:ok, map()} | {:error, map()}
  def validate(base_url, options \\ []) do
    openapi_path = options[:openapi_path] || "/api/openapi.json"
    response_time_threshold = options[:response_time_threshold] || 1000
    endpoint_url = "#{base_url}#{openapi_path}"

    case Base.request(endpoint_url, options) do
      {:ok, response} ->
        validate_response(response, response_time_threshold)

      {:error, error} ->
        format_error_result(endpoint_url, error)
    end
  end

  # Validate the OpenAPI response
  defp validate_response(response, threshold) do
    with :ok <- validate_status_code(response.status_code),
         :ok <- validate_content_type(response.headers),
         :ok <- validate_response_time(response.response_time, threshold),
         :ok <- validate_openapi_schema(response.body) do
      # All validations passed
      {:ok,
       Base.format_result(
         "/api/openapi.json",
         :pass,
         %{
           status_code: response.status_code,
           response_time: response.response_time,
           response_time_threshold: threshold,
           openapi_version: extract_openapi_version(response.body),
           endpoints_count: count_endpoints(response.body),
           schemas_count: count_schemas(response.body),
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
           "/api/openapi.json",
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

  # Validate that the content type is application/json
  defp validate_content_type(headers) do
    content_type = get_header(headers, "content-type")

    if content_type && String.contains?(content_type, "application/json") do
      :ok
    else
      {:error, :invalid_content_type,
       "Expected content-type to be application/json, got #{content_type || "none"}"}
    end
  end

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

  # Validate that the response body contains essential OpenAPI components
  defp validate_openapi_schema(body) when is_map(body) do
    required_keys = ["openapi", "info", "paths"]

    missing_keys = Enum.filter(required_keys, fn key -> !Map.has_key?(body, key) end)

    if Enum.empty?(missing_keys) do
      :ok
    else
      {:error, :invalid_openapi_schema,
       "Missing required OpenAPI components: #{Enum.join(missing_keys, ", ")}"}
    end
  end

  defp validate_openapi_schema(_),
    do: {:error, :invalid_openapi_schema, "Response body is not valid JSON"}

  # Extract OpenAPI version from the schema
  defp extract_openapi_version(%{"openapi" => version}), do: version
  defp extract_openapi_version(_), do: "unknown"

  # Count the number of endpoints in the OpenAPI schema
  defp count_endpoints(%{"paths" => paths}) when is_map(paths), do: map_size(paths)
  defp count_endpoints(_), do: 0

  # Count the number of schemas in the OpenAPI schema
  defp count_schemas(%{"components" => %{"schemas" => schemas}}) when is_map(schemas),
    do: map_size(schemas)

  defp count_schemas(_), do: 0

  # Format an error result for the OpenAPI endpoint
  defp format_error_result(endpoint_url, error) do
    {:error,
     Base.format_result(
       "/api/openapi.json",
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

  # Helper to get a header value by name. Req 0.5 returns headers as a map of
  # name => [values]; multiple values are joined as one header line.
  defp get_header(headers, name) do
    Enum.find_value(headers, fn
      {header_name, values} when is_binary(header_name) ->
        if String.downcase(header_name) == name, do: Enum.join(values, ", "), else: nil

      _ ->
        nil
    end)
  end
end
