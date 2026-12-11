defmodule Sig.Deploy.Validator.Base do
  @moduledoc """
  Base implementation for API endpoint validators.

  This module provides common functionality for all validators, including
  HTTP request handling with proper timeout management, response time tracking,
  and result formatting.

  It uses the `:req` library for HTTP requests as mandated by project guidelines.
  """

  @doc """
  Makes an HTTP request to the specified endpoint and tracks response time.

  ## Parameters

    * `url` - The full URL to request
    * `options` - Request options including:
      * `:timeout` - Request timeout in milliseconds (default: 5000)
      * `:method` - HTTP method to use (default: :get)
      * `:headers` - HTTP headers to include
      * `:body` - Request body (for POST/PUT/PATCH requests)
      * `:response_type` - Expected response type (:json, :html, :text) (default: :json)
      * `:retry` - Number of retries for transient failures; `0` disables retries
        (default: Req's own retry policy)
      * `:retry_delay` - Delay between retries in milliseconds (default: Req's backoff)

  ## Returns

    * `{:ok, result}` - Where result is a map containing:
      * `:status_code` - HTTP status code
      * `:body` - Response body
      * `:headers` - Response headers
      * `:response_time` - Time taken for the request in milliseconds
      * `:request_url` - The URL that was requested
    * `{:error, reason}` - Where reason explains the failure
  """
  @spec request(String.t(), keyword()) :: {:ok, map()} | {:error, any()}
  def request(url, options \\ []) do
    timeout = options[:timeout] || 5000
    method = options[:method] || :get
    headers = options[:headers] || []
    body = options[:body]
    response_type = options[:response_type] || :json

    start_time = System.monotonic_time(:millisecond)

    try do
      # Build the Req options
      req_options = [
        connect_options: [timeout: timeout],
        receive_timeout: timeout
      ]

      # Add body if provided
      req_options = if body, do: Keyword.put(req_options, :body, body), else: req_options

      # Configure the response type. `:decode_json` takes Jason options, not a boolean;
      # JSON decoding itself is switched by `:decode_body`.
      req_options =
        case response_type do
          :json -> Keyword.put(req_options, :decode_body, true)
          :html -> Keyword.put(req_options, :decode_body, false)
          :text -> Keyword.put(req_options, :decode_body, false)
          _ -> req_options
        end

      req_options = put_retry_options(req_options, options[:retry], options[:retry_delay])

      # Make the request with Req
      response =
        Req.new(url: url, headers: headers)
        |> Req.merge(req_options)
        |> Req.request!(method: method)

      end_time = System.monotonic_time(:millisecond)
      response_time = end_time - start_time

      result = %{
        status_code: response.status,
        body: response.body,
        headers: response.headers,
        response_time: response_time,
        request_url: url
      }

      {:ok, result}
    rescue
      e in Req.TransportError ->
        if e.reason == :timeout do
          {:error, %{reason: :timeout, message: "Request timed out after #{timeout}ms", url: url}}
        else
          {:error, %{reason: :request_failed, message: Exception.message(e), url: url}}
        end

      e in Req.HTTPError ->
        {:error, %{reason: :request_failed, message: Exception.message(e), url: url}}

      e ->
        {:error, %{reason: :unknown_error, message: Exception.message(e), url: url}}
    catch
      :exit, {:timeout, _} ->
        {:error, %{reason: :timeout, message: "Request timed out after #{timeout}ms", url: url}}

      kind, reason ->
        {:error, %{reason: kind, message: inspect(reason), url: url}}
    end
  end

  # Maps the validator retry options onto Req's: a count of 0 disables retries.
  defp put_retry_options(req_options, retry, retry_delay) do
    req_options =
      case retry do
        nil ->
          req_options

        0 ->
          Keyword.put(req_options, :retry, false)

        count when is_integer(count) and count > 0 ->
          Keyword.put(req_options, :max_retries, count)

        _ ->
          req_options
      end

    if retry_delay, do: Keyword.put(req_options, :retry_delay, retry_delay), else: req_options
  end

  @doc """
  Formats a validation result for consistent reporting.

  ## Parameters

    * `endpoint` - The endpoint that was validated
    * `status` - The validation status (:pass, :fail, :warn)
    * `data` - Additional data about the validation
    * `error` - Error information if validation failed

  ## Returns

    * A map with standardized validation result format
  """
  @spec format_result(String.t(), atom(), map(), map() | nil) :: map()
  def format_result(endpoint, status, data, error \\ nil) do
    result = %{
      endpoint: endpoint,
      status: status,
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      data: data
    }

    if error do
      Map.put(result, :error, error)
    else
      result
    end
  end

  @doc """
  Evaluates whether a response time meets the required threshold.

  ## Parameters

    * `response_time` - The measured response time in milliseconds
    * `threshold` - The maximum acceptable response time in milliseconds

  ## Returns

    * `:pass` - If the response time is within the threshold
    * `:warn` - If the response time is within 2x the threshold
    * `:fail` - If the response time exceeds 2x the threshold
  """
  @spec evaluate_response_time(integer(), integer()) :: :pass | :warn | :fail
  def evaluate_response_time(response_time, threshold) do
    cond do
      response_time <= threshold -> :pass
      response_time <= threshold * 2 -> :warn
      true -> :fail
    end
  end
end
