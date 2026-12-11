defmodule Sig.Deploy.Validator.Concurrent do
  @moduledoc """
  Validates API reliability under concurrent load conditions.

  This validator performs concurrent requests to specified endpoints to test:
  - Response time stability under load
  - Error rate during concurrent access
  - Resource contention issues
  - Throughput capabilities

  The module is designed to identify potential bottlenecks and performance issues
  that might only manifest under production-like traffic patterns.
  """

  @behaviour Sig.Deploy.Validator

  require Logger

  alias Sig.Deploy.Validator.Base

  @default_concurrency 10
  @default_iterations 3
  @default_threshold 5000
  @default_endpoints [
    "/api/health",
    "/api/health/ready",
    "/api/health/live",
    "/api/openapi.json",
    "/api/blackboard/entries",
    "/api/blackboard/health",
    "/api/blackboard/stats"
  ]

  @impl true
  def endpoints, do: @default_endpoints

  @doc """
  Validates API reliability by making concurrent requests to specified endpoints.

  ## Parameters

  - `base_url` - Base URL of the API (e.g. `"http://localhost:4000"`)
  - `options` - A keyword list of options:
    - `:endpoints` - List of endpoints to test (defaults to `endpoints/0`)
    - `:concurrency` - Number of concurrent requests per endpoint (defaults to 10)
    - `:iterations` - Number of test iterations to run (defaults to 3)
    - `:threshold` - Maximum acceptable response time in milliseconds (defaults to 5000ms)
    - `:headers` - Additional headers to include in requests
    - `:delay` - Delay between iterations in milliseconds (defaults to 1000ms)

  ## Returns

  `{:ok, result}` when every endpoint passes and `{:error, result}` otherwise, where `result`
  is built by `Sig.Deploy.Validator.Base.format_result/4` and its `:data` holds `:results`,
  one map per endpoint with the following keys:
  - `:endpoint` - The endpoint that was validated
  - `:success` - Boolean indicating whether the validation succeeded
  - `:min_response_time` - Minimum response time observed
  - `:max_response_time` - Maximum response time observed
  - `:avg_response_time` - Average response time
  - `:success_rate` - Percentage of successful requests
  - `:error_rate` - Percentage of failed requests
  - `:status_codes` - Map of status codes to their occurrence count
  - `:performance_threshold` - The configured threshold for response time
  - `:error` - Error message if validation failed
  """
  @impl true
  def validate(base_url, options \\ []) do
    endpoints = options[:endpoints] || @default_endpoints
    concurrency = options[:concurrency] || @default_concurrency
    iterations = options[:iterations] || @default_iterations
    threshold = options[:threshold] || @default_threshold
    headers = options[:headers] || []
    delay = options[:delay] || 1000

    Logger.info(
      "Starting concurrent validation with #{concurrency} concurrent requests per endpoint"
    )

    results =
      Enum.map(endpoints, fn endpoint ->
        Logger.info(
          "Testing endpoint #{endpoint} with #{concurrency} concurrent requests over #{iterations} iterations"
        )

        # Run multiple iterations of concurrent testing
        iteration_results =
          Enum.map(1..iterations, fn iteration ->
            Logger.info("Running iteration #{iteration} for #{endpoint}")

            # Make concurrent requests to the endpoint
            run_concurrent_requests(base_url, endpoint, concurrency, headers)
            |> tap(fn _ -> Process.sleep(delay) end)
          end)
          |> List.flatten()

        # Calculate performance metrics
        metrics = calculate_metrics(iteration_results)

        # Determine if the endpoint passed the test
        success =
          metrics.error_rate < 5.0 and
            metrics.avg_response_time < threshold and
            metrics.max_response_time < threshold * 1.5

        # Format the validation result
        %{
          endpoint: endpoint,
          success: success,
          min_response_time: metrics.min_response_time,
          max_response_time: metrics.max_response_time,
          avg_response_time: metrics.avg_response_time,
          success_rate: metrics.success_rate,
          error_rate: metrics.error_rate,
          status_codes: metrics.status_codes,
          performance_threshold: threshold
        }
        |> add_error_if_failed(success, metrics, threshold)
      end)

    data = %{results: results, concurrency: concurrency, iterations: iterations}

    if Enum.all?(results, & &1.success) do
      {:ok, Base.format_result("concurrent_load", :pass, data)}
    else
      {:error,
       Base.format_result("concurrent_load", :fail, data, %{
         type: :concurrent_check_failed,
         details: "One or more endpoints failed under concurrent load"
       })}
    end
  end

  @doc """
  Executes concurrent requests to a single endpoint.

  ## Parameters

  - `base_url` - Base URL of the API
  - `endpoint` - Endpoint to test
  - `concurrency` - Number of concurrent requests
  - `headers` - Headers to include in requests

  ## Returns

  Returns a list of request results, where each result is a map containing
  response time, status code, and error information.
  """
  def run_concurrent_requests(base_url, endpoint, concurrency, headers, opts \\ []) do
    timeout = Keyword.get(opts, :timeout, 5_000)

    # Configure common request options
    request_options = [
      headers: headers,
      timeout: timeout,
      # No retries for concurrent testing to accurately measure reliability
      retry: 0
    ]

    # Generate a list of task functions
    request_tasks =
      for _ <- 1..concurrency do
        fn -> Base.request(base_url <> endpoint, request_options) end
      end

    # Execute all requests concurrently
    request_tasks
    # A request is bounded by its connect and receive timeouts; the task gets a margin over
    # both, and one that still overruns is counted as a failure instead of crashing the run.
    |> Task.async_stream(& &1.(),
      timeout: 2 * timeout + 1_000,
      on_timeout: :kill_task,
      ordered: false
    )
    |> Enum.map(fn
      {:ok, {:ok, %{status_code: status, response_time: response_time}}} ->
        %{
          status: status,
          response_time: response_time,
          success: status >= 200 and status < 300,
          error: nil
        }

      {:ok, {:error, reason}} ->
        %{
          status: nil,
          response_time: nil,
          success: false,
          error: reason
        }

      {:exit, reason} ->
        %{
          status: nil,
          response_time: nil,
          success: false,
          error: "Task exited: #{inspect(reason)}"
        }
    end)
  end

  @doc """
  Calculates performance metrics from a list of request results.

  ## Parameters

  - `results` - List of request results

  ## Returns

  Returns a map containing aggregated metrics:
  - `:min_response_time` - Minimum response time
  - `:max_response_time` - Maximum response time
  - `:avg_response_time` - Average response time
  - `:success_rate` - Percentage of successful requests
  - `:error_rate` - Percentage of failed requests
  - `:status_codes` - Map of status codes to occurrence count
  """
  def calculate_metrics(results) do
    total_requests = length(results)
    successful_results = Enum.filter(results, & &1.success)
    successful_count = length(successful_results)

    # Calculate response time statistics (only from successful requests)
    response_times = Enum.map(successful_results, & &1.response_time)

    {min_response_time, max_response_time, avg_response_time} =
      if successful_count > 0 do
        {
          Enum.min(response_times),
          Enum.max(response_times),
          Enum.sum(response_times) / successful_count
        }
      else
        {nil, nil, nil}
      end

    # Count status codes
    status_codes =
      results
      |> Enum.filter(& &1.status)
      |> Enum.group_by(& &1.status)
      |> Enum.map(fn {status, occurrences} -> {status, length(occurrences)} end)
      |> Enum.into(%{})

    # Calculate success and error rates
    success_rate = successful_count / total_requests * 100
    error_rate = 100 - success_rate

    %{
      min_response_time: min_response_time,
      max_response_time: max_response_time,
      avg_response_time: avg_response_time,
      success_rate: success_rate,
      error_rate: error_rate,
      status_codes: status_codes
    }
  end

  # Add error message if validation failed
  defp add_error_if_failed(result, true, _metrics, _threshold), do: result

  defp add_error_if_failed(result, false, metrics, threshold) do
    error_message =
      cond do
        metrics.error_rate >= 5.0 ->
          "Error rate (#{Float.round(metrics.error_rate, 2)}%) exceeds acceptable threshold (5%)"

        metrics.avg_response_time >= threshold ->
          "Average response time (#{Float.round(metrics.avg_response_time, 2)}ms) exceeds threshold (#{threshold}ms)"

        metrics.max_response_time >= threshold * 1.5 ->
          "Maximum response time (#{Float.round(metrics.max_response_time, 2)}ms) exceeds threshold (#{threshold * 1.5}ms)"

        true ->
          "Unknown concurrent validation failure"
      end

    Map.put(result, :error, error_message)
  end
end
