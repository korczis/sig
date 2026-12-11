defmodule Sig.Deploy.Validator.Blackboard do
  @moduledoc """
  Validates the accessibility and performance of Blackboard API endpoints.

  This validator checks the following blackboard endpoints:
  - `/api/blackboard/entries` - Blackboard entries endpoint
  - `/api/blackboard/health` - Blackboard health status endpoint
  - `/api/blackboard/stats` - Blackboard statistics endpoint
  - `/api/blackboard/messages` - Blackboard messages endpoint

  Each endpoint is checked for:
  - Accessibility (HTTP 200 OK response)
  - Response time (must be below configured threshold)
  - Schema validation (response must match expected structure)
  """

  @behaviour Sig.Deploy.Validator

  require Logger

  alias Sig.Deploy.Validator.Base

  @default_threshold 2000
  @blackboard_endpoints [
    "/api/blackboard/entries",
    "/api/blackboard/health",
    "/api/blackboard/stats",
    "/api/blackboard/messages"
  ]

  @impl true
  def endpoints, do: @blackboard_endpoints

  @doc """
  Validates all blackboard API endpoints.

  ## Parameters

  - `base_url` - Base URL of the API (e.g. `"http://localhost:4000"`)
  - `options` - A keyword list of options:
    - `:threshold` - Response time threshold in milliseconds (defaults to 2000ms)
    - `:headers` - Additional headers to include in requests
    - `:timeout` - Request timeout in milliseconds (defaults to 5000)
    - `:retry` - Number of retries for failed requests (defaults to 1)
    - `:retry_delay` - Delay between retries in milliseconds (defaults to 1000)

  ## Returns

  `{:ok, result}` when every endpoint passes and `{:error, result}` otherwise, where `result`
  is built by `Sig.Deploy.Validator.Base.format_result/4` and its `:data` holds `:results`,
  one map per endpoint with the following keys:
  - `:endpoint` - The endpoint that was validated
  - `:success` - Boolean indicating whether validation was successful
  - `:response_time` - Response time in milliseconds
  - `:status_code` - HTTP status code
  - `:schema_valid` - Boolean indicating whether schema validation passed (if applicable)
  - `:error` - Error message (if validation failed)
  - `:performance_threshold` - The configured threshold for response time
  - `:threshold_exceeded` - Boolean indicating whether the response time exceeded the threshold
  """
  @impl true
  def validate(base_url, options \\ []) do
    threshold = options[:threshold] || @default_threshold

    # Define common request options
    request_options = [
      headers: options[:headers] || [],
      timeout: options[:timeout] || 5000,
      retry: options[:retry] || 1,
      retry_delay: options[:retry_delay] || 1000
    ]

    results =
      Enum.map(@blackboard_endpoints, fn endpoint ->
        validate_endpoint(base_url, endpoint, threshold, request_options)
      end)

    data = %{results: results, performance_threshold: threshold}

    if Enum.all?(results, & &1.success) do
      {:ok, Base.format_result("blackboard_endpoints", :pass, data)}
    else
      {:error,
       Base.format_result("blackboard_endpoints", :fail, data, %{
         type: :blackboard_check_failed,
         details: "One or more blackboard endpoints failed validation"
       })}
    end
  end

  defp validate_endpoint(base_url, endpoint, threshold, request_options) do
    Logger.info("Validating #{endpoint}")

    # Make the request and measure response time
    case Base.request(base_url <> endpoint, request_options) do
      {:ok, %{status_code: status, body: body, response_time: response_time}} ->
        # Check if response time exceeds threshold
        threshold_exceeded = response_time > threshold

        # Perform schema validation based on endpoint
        {schema_valid, schema_error} = validate_schema(endpoint, body)

        # Determine overall success
        success = status >= 200 and status < 300 and schema_valid and not threshold_exceeded

        # Prepare result
        result = %{
          endpoint: endpoint,
          success: success,
          response_time: response_time,
          status_code: status,
          schema_valid: schema_valid,
          performance_threshold: threshold,
          threshold_exceeded: threshold_exceeded
        }

        # Add error message if validation failed
        if not success do
          error_message =
            cond do
              status < 200 or status >= 300 ->
                "Unexpected status code: #{status}"

              not schema_valid ->
                "Schema validation failed: #{schema_error}"

              # success is false here, so the response time exceeded the threshold
              true ->
                "Response time (#{response_time}ms) exceeded threshold (#{threshold}ms)"
            end

          Map.put(result, :error, error_message)
        else
          result
        end

      {:error, reason} ->
        # Handle request error
        %{
          endpoint: endpoint,
          success: false,
          error: "Request failed: #{inspect(reason)}",
          performance_threshold: threshold
        }
    end
  end

  @doc """
  Validates that the response body conforms to the expected schema for the given endpoint.

  ## Parameters

  - `endpoint` - The endpoint being validated
  - `body` - The response body to validate

  ## Returns

  Returns a tuple `{valid, error}` where:
  - `valid` - Boolean indicating whether the body is valid
  - `error` - Error message if validation failed, nil otherwise
  """
  def validate_schema(endpoint, body) do
    case endpoint do
      "/api/blackboard/entries" ->
        validate_entries_schema(body)

      "/api/blackboard/health" ->
        validate_health_schema(body)

      "/api/blackboard/stats" ->
        validate_stats_schema(body)

      "/api/blackboard/messages" ->
        validate_messages_schema(body)

      _ ->
        {false, "Unknown endpoint"}
    end
  end

  # Base.request/2 returns JSON bodies already decoded; a raw binary is decoded here.
  defp decode_body(body) when is_binary(body), do: Jason.decode(body)
  defp decode_body(body), do: {:ok, body}

  # Validates the schema of the entries endpoint response
  defp validate_entries_schema(body) do
    # Attempt to decode JSON
    case decode_body(body) do
      {:ok, decoded} when is_list(decoded) ->
        # Check if all entries have required fields
        valid =
          Enum.all?(decoded, fn entry ->
            is_map(entry) and
              Map.has_key?(entry, "id") and
              Map.has_key?(entry, "content") and
              Map.has_key?(entry, "timestamp")
          end)

        if valid do
          {true, nil}
        else
          {false, "Entries missing required fields (id, content, timestamp)"}
        end

      {:ok, _} ->
        {false, "Response body is not a list of entries"}

      {:error, error} ->
        {false, "Invalid JSON: #{inspect(error)}"}
    end
  end

  # Validates the schema of the health endpoint response
  defp validate_health_schema(body) do
    case decode_body(body) do
      {:ok, decoded} when is_map(decoded) ->
        # Check for required health fields
        valid =
          Map.has_key?(decoded, "status") and
            Map.has_key?(decoded, "uptime") and
            Map.has_key?(decoded, "memory")

        if valid do
          {true, nil}
        else
          {false, "Health response missing required fields (status, uptime, memory)"}
        end

      {:ok, _} ->
        {false, "Health response is not a valid object"}

      {:error, error} ->
        {false, "Invalid JSON: #{inspect(error)}"}
    end
  end

  # Validates the schema of the stats endpoint response
  defp validate_stats_schema(body) do
    case decode_body(body) do
      {:ok, decoded} when is_map(decoded) ->
        # Check for required stats fields
        valid =
          Map.has_key?(decoded, "total_entries") and
            Map.has_key?(decoded, "active_users") and
            Map.has_key?(decoded, "response_time")

        if valid do
          {true, nil}
        else
          {false,
           "Stats response missing required fields (total_entries, active_users, response_time)"}
        end

      {:ok, _} ->
        {false, "Stats response is not a valid object"}

      {:error, error} ->
        {false, "Invalid JSON: #{inspect(error)}"}
    end
  end

  # Validates the schema of the messages endpoint response
  defp validate_messages_schema(body) do
    case decode_body(body) do
      {:ok, decoded} when is_list(decoded) ->
        # Check if all messages have required fields
        valid =
          Enum.all?(decoded, fn message ->
            is_map(message) and
              Map.has_key?(message, "id") and
              Map.has_key?(message, "text") and
              Map.has_key?(message, "sender") and
              Map.has_key?(message, "timestamp")
          end)

        if valid do
          {true, nil}
        else
          {false, "Messages missing required fields (id, text, sender, timestamp)"}
        end

      {:ok, _} ->
        {false, "Response body is not a list of messages"}

      {:error, error} ->
        {false, "Invalid JSON: #{inspect(error)}"}
    end
  end
end
