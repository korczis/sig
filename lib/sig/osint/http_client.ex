defmodule Sig.OSINT.HTTPClient do
  @moduledoc """
  Shared HTTP client for OSINT providers.

  This module provides a standardized HTTP client interface for all OSINT providers,
  including error handling, retries, rate limiting, and telemetry.

  ## Errors

  - `{:error, {:http_status, status, body}}` for a response outside 2xx; `body` is decoded
    like a successful one (JSON when `:decode_json` is on and the response says JSON).
  - `{:error, reason}` for a transport failure, `reason` being the `Req` reason
    (`:timeout`, `:econnrefused`, ...).

  A request is retried (`:retries`, `:retry_delay`) after a transport failure, a 5xx, a 408
  or a 429. Any other 4xx is the server's answer and is returned at once.
  """

  require Logger

  @default_timeout 15_000
  @default_retries 3
  @default_retry_delay 1_000

  @doc """
  Makes an HTTP GET request with standard error handling and retries.

  ## Parameters

  - `url`: The URL to request
  - `opts`: Options for the request

  ## Options

  - `:headers`: HTTP headers (default: `[]`)
  - `:timeout`: Bounds each phase of the request in milliseconds: the pool checkout, the
    connect and every receive (default: `15000`)
  - `:retries`: Number of retries on failure (default: `3`)
  - `:retry_delay`: Delay between retries in milliseconds (default: `1000`)
  - `:params`: URL parameters (default: `%{}`)
  - `:decode_json`: Whether to decode JSON response (default: `true`)

  ## Returns

  - `{:ok, response}` on success
  - `{:error, reason}` on failure
  """
  def get(url, opts \\ []) do
    headers = Keyword.get(opts, :headers, [])
    timeout = Keyword.get(opts, :timeout, @default_timeout)
    retries = Keyword.get(opts, :retries, @default_retries)
    retry_delay = Keyword.get(opts, :retry_delay, @default_retry_delay)
    params = Keyword.get(opts, :params, %{})
    decode_json = Keyword.get(opts, :decode_json, true)

    request_opts = base_req_options(timeout) ++ [headers: headers, params: params]

    do_request_with_retries(:get, url, request_opts, retries, retry_delay, decode_json)
  end

  @doc """
  Makes an HTTP POST request with standard error handling and retries.

  A binary `body` is sent as is; a map or keyword list is sent as a URL-encoded form.

  ## Parameters

  - `url`: The URL to request
  - `body`: Request body
  - `opts`: Options for the request

  ## Options

  - `:headers`: HTTP headers (default: `[]`)
  - `:timeout`: Bounds each phase of the request in milliseconds: the pool checkout, the
    connect and every receive (default: `15000`)
  - `:retries`: Number of retries on failure (default: `3`)
  - `:retry_delay`: Delay between retries in milliseconds (default: `1000`)
  - `:decode_json`: Whether to decode JSON response (default: `true`)

  ## Returns

  - `{:ok, response}` on success
  - `{:error, reason}` on failure
  """
  def post(url, body, opts \\ []) do
    headers = Keyword.get(opts, :headers, [])
    timeout = Keyword.get(opts, :timeout, @default_timeout)
    retries = Keyword.get(opts, :retries, @default_retries)
    retry_delay = Keyword.get(opts, :retry_delay, @default_retry_delay)
    decode_json = Keyword.get(opts, :decode_json, true)

    request_opts = base_req_options(timeout) ++ [{:headers, headers}, body_option(body)]

    do_request_with_retries(:post, url, request_opts, retries, retry_delay, decode_json)
  end

  @doc """
  Makes an HTTP PUT request with standard error handling and retries.
  """
  def put(url, body, opts \\ []) do
    headers = Keyword.get(opts, :headers, [])
    timeout = Keyword.get(opts, :timeout, @default_timeout)
    retries = Keyword.get(opts, :retries, @default_retries)
    retry_delay = Keyword.get(opts, :retry_delay, @default_retry_delay)
    decode_json = Keyword.get(opts, :decode_json, true)

    request_opts = base_req_options(timeout) ++ [{:headers, headers}, body_option(body)]

    do_request_with_retries(:put, url, request_opts, retries, retry_delay, decode_json)
  end

  @doc """
  Makes an HTTP DELETE request with standard error handling and retries.
  """
  def delete(url, opts \\ []) do
    headers = Keyword.get(opts, :headers, [])
    timeout = Keyword.get(opts, :timeout, @default_timeout)
    retries = Keyword.get(opts, :retries, @default_retries)
    retry_delay = Keyword.get(opts, :retry_delay, @default_retry_delay)
    decode_json = Keyword.get(opts, :decode_json, true)

    request_opts = base_req_options(timeout) ++ [headers: headers]

    do_request_with_retries(:delete, url, request_opts, retries, retry_delay, decode_json)
  end

  @doc """
  Builds URL with query parameters.

  ## Parameters

  - `base_url`: Base URL
  - `params`: Map of query parameters

  ## Returns

  - URL string with encoded query parameters
  """
  def build_url(base_url, params) when is_map(params) do
    if map_size(params) == 0 do
      base_url
    else
      query_string = URI.encode_query(params)
      "#{base_url}?#{query_string}"
    end
  end

  def build_url(base_url, _), do: base_url

  @doc """
  Validates if a URL is reachable and responds with 2xx status.

  Returns `{:ok, :reachable}`, `{:error, {:http_status, status, body}}` for another status,
  or `{:error, reason}` when the URL cannot be reached.
  """
  def validate_url(url, opts \\ []) do
    timeout = Keyword.get(opts, :timeout, 5_000)

    case Req.head(url, base_req_options(timeout)) do
      {:ok, %{status: status}} when status >= 200 and status < 300 ->
        {:ok, :reachable}

      {:ok, %{status: status, body: body}} ->
        {:error, {:http_status, status, body}}

      {:error, %{reason: reason}} ->
        {:error, reason}
    end
  end

  # Private functions

  # Extra `Req` options merged into every request, read from
  # `config :sig, Sig.OSINT.HTTPClient, req_options: [...]` (tests set a `Req.Test` plug there).
  defp configured_req_options do
    :sig
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:req_options, [])
  end

  # `Req` options shared by every request: the timeout bounds each phase of a request (the
  # pool checkout, the connect and every receive), Req's own retries are off (this module
  # retries itself), and bodies are decoded here, not by Req.
  defp base_req_options(timeout) do
    Keyword.merge(
      [
        pool_timeout: timeout,
        connect_options: [timeout: timeout],
        receive_timeout: timeout,
        retry: false,
        decode_body: false
      ],
      configured_req_options()
    )
  end

  # A binary body is sent as is; a map or keyword list is sent as a URL-encoded form
  defp body_option(body) when is_map(body), do: {:form, body}

  defp body_option([{key, _value} | _] = body) when is_atom(key) or is_binary(key),
    do: {:form, body}

  defp body_option(body), do: {:body, body}

  defp do_request_with_retries(method, url, opts, retries, retry_delay, decode_json) do
    case do_request(method, url, opts, decode_json) do
      {:ok, response} ->
        {:ok, response}

      {:error, reason} = error ->
        cond do
          not retryable?(reason) ->
            error

          retries > 0 ->
            Logger.warning(
              "HTTP request failed, retrying in #{retry_delay}ms. Reason: #{inspect(reason)}"
            )

            Process.sleep(retry_delay)
            do_request_with_retries(method, url, opts, retries - 1, retry_delay, decode_json)

          true ->
            Logger.error("HTTP request failed after all retries. Reason: #{inspect(reason)}")
            error
        end
    end
  end

  # A 4xx is the server's answer, except a request timeout (408) or rate limit (429)
  defp retryable?({:http_status, status, _body}), do: status in [408, 429] or status >= 500
  defp retryable?(_transport_reason), do: true

  defp do_request(method, url, opts, decode_json) do
    Logger.debug("Making HTTP #{method} request to: #{url}")

    start_time = System.monotonic_time(:millisecond)

    result =
      case method do
        :get -> Req.get(url, opts)
        :post -> Req.post(url, opts)
        :put -> Req.put(url, opts)
        :delete -> Req.delete(url, opts)
      end

    duration = System.monotonic_time(:millisecond) - start_time

    case result do
      {:ok, %{status: status, body: body, headers: headers}}
      when status >= 200 and status < 300 ->
        response = %{
          status: status,
          body: decode_body(body, headers, decode_json),
          headers: headers,
          duration_ms: duration
        }

        Logger.debug("HTTP request successful: #{status} (#{duration}ms)")
        {:ok, response}

      {:ok, %{status: status, body: body, headers: headers}} ->
        Logger.warning("HTTP request returned non-2xx status: #{status}")
        {:error, {:http_status, status, decode_body(body, headers, decode_json)}}

      {:error, %{reason: reason}} ->
        Logger.error("HTTP request failed: #{inspect(reason)}")
        {:error, reason}

      {:error, reason} ->
        Logger.error("HTTP request failed: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp decode_body(body, headers, decode_json) do
    if decode_json and is_json?(headers), do: decode_json_body(body), else: body
  end

  defp is_json?(headers) do
    # Req returns headers as a map of downcased names to lists of values
    content_type =
      headers
      |> Enum.find(fn {key, _} -> String.downcase(key) == "content-type" end)
      |> case do
        {_, [value | _]} -> String.downcase(value)
        _ -> ""
      end

    String.contains?(content_type, "application/json") or
      String.contains?(content_type, "text/json")
  end

  defp decode_json_body(body) do
    case Jason.decode(body) do
      {:ok, decoded} -> decoded
      {:error, _} -> body
    end
  end
end
