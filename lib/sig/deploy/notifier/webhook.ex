defmodule Sig.Deploy.Notifier.Webhook do
  @moduledoc """
  Webhook notifier for deployment validation results.

  This module sends webhook notifications with validation results to a configured
  endpoint. It supports API key authentication as the primary method, with options
  for header, query parameter, or request body placement.

  The webhook payload is structured for easy consumption by monitoring systems,
  CI/CD pipelines, and custom notification services. The module includes retry
  functionality with exponential backoff for improved reliability.
  """

  @behaviour Sig.Deploy.Notifier

  require Logger

  @doc """
  Sends validation results via webhook notification.

  ## Parameters

    * `results` - Map of validation results from validators
    * `options` - Notification options including:
      * `:webhook_url` - Webhook URL for notifications (required)
      * `:webhook_auth` - Auth type (default: "api_key")
      * `:webhook_key` - Authentication key/token
      * `:webhook_key_name` - Name of API key header/param (default: "X-API-Key")
      * `:webhook_key_location` - Location [header|query|body] (default: "header")
      * `:webhook_max_retries` - Maximum retry attempts (default: 3)
      * `:webhook_timeout` - Webhook request timeout in ms (default: 5000)

  ## Returns

    * `:ok` - Notification successfully sent
    * `{:error, reason}` - Failed to send notification with details
  """
  @spec notify(map(), keyword()) :: :ok | {:error, map()}
  @impl true
  def notify(results, options \\ []) do
    webhook_url = options[:webhook_url]

    if webhook_url do
      # Prepare webhook request with authentication
      webhook_request = prepare_webhook_request(results, options)

      # Send webhook with retry
      max_retries = options[:webhook_max_retries] || 3
      send_webhook_with_retry(webhook_request, max_retries, 0)
    else
      {:error, %{reason: :no_webhook_url, message: "No webhook URL provided"}}
    end
  end

  # Prepare webhook request with proper authentication
  defp prepare_webhook_request(results, options) do
    webhook_url = options[:webhook_url]
    auth_type = options[:webhook_auth] || "api_key"
    key = options[:webhook_key]
    key_name = options[:webhook_key_name] || "X-API-Key"
    key_location = options[:webhook_key_location] || "header"
    timeout = options[:webhook_timeout] || 5000

    # Prepare payload
    payload = generate_webhook_payload(results, options)

    # Base request with timeout
    req =
      Req.new(
        url: webhook_url,
        json: payload,
        connect_options: [timeout: timeout],
        receive_timeout: timeout
      )

    # Add authentication based on type and location
    case auth_type do
      "api_key" ->
        apply_api_key_auth(req, key, key_name, key_location)

      "basic" ->
        if is_binary(key) && String.contains?(key, ":") do
          Req.merge(req, auth: {:basic, key})
        else
          req
        end

      "jwt" ->
        if key do
          Req.merge(req, headers: [{"Authorization", "Bearer #{key}"}])
        else
          req
        end

      _ ->
        req
    end
  end

  # Apply API key authentication based on location
  defp apply_api_key_auth(req, nil, _key_name, _location), do: req

  defp apply_api_key_auth(req, key, key_name, "header") do
    Req.merge(req, headers: [{key_name, key}])
  end

  defp apply_api_key_auth(req, key, key_name, "query") do
    Req.merge(req, params: [{key_name, key}])
  end

  defp apply_api_key_auth(req, key, key_name, "body") do
    # Add API key to the body without overwriting existing content.
    # The JSON payload lives in the request options, not on the struct itself.
    updated_body =
      req.options
      |> Map.get(:json, %{})
      |> Map.put(key_name, key)

    Req.merge(req, json: updated_body)
  end

  defp apply_api_key_auth(req, _key, _key_name, _location), do: req

  # Send webhook with exponential backoff retry
  defp send_webhook_with_retry(_req, max_retries, attempt) when attempt > max_retries do
    {:error,
     %{
       reason: :max_retries_exceeded,
       message: "Failed to send webhook after #{max_retries} attempts"
     }}
  end

  defp send_webhook_with_retry(req, max_retries, attempt) do
    try do
      response = Req.post!(req)

      case response.status do
        status when status >= 200 and status < 300 ->
          # Success
          :ok

        status ->
          # Retry on non-success status codes
          maybe_retry(req, max_retries, attempt, %{
            reason: :non_success_status,
            status: status,
            message: "Webhook returned non-success status: #{status}"
          })
      end
    rescue
      e in Req.TransportError ->
        maybe_retry(req, max_retries, attempt, transport_error(e))

      e in Req.HTTPError ->
        maybe_retry(req, max_retries, attempt, %{
          reason: :request_failed,
          message: Exception.message(e)
        })

      e ->
        maybe_retry(req, max_retries, attempt, %{
          reason: :unknown_error,
          message: "Unknown error: #{Exception.message(e)}"
        })
    end
  end

  # Req reports timeouts as a transport error with reason :timeout
  defp transport_error(%Req.TransportError{reason: :timeout} = e) do
    %{reason: :timeout, message: "Webhook request timed out: #{Exception.message(e)}"}
  end

  defp transport_error(e) do
    %{reason: :request_failed, message: Exception.message(e)}
  end

  # Decide whether to retry and handle backoff
  defp maybe_retry(req, max_retries, attempt, error) do
    if attempt < max_retries do
      # Calculate exponential backoff with jitter
      backoff_ms = :math.pow(2, attempt) * 100 + :rand.uniform(100)

      # Log retry (Mix is not available at runtime in a release)
      Logger.warning(
        "Webhook attempt #{attempt + 1} failed (#{error.reason}). " <>
          "Retrying in #{trunc(backoff_ms)}ms..."
      )

      # Wait before retry
      Process.sleep(trunc(backoff_ms))

      # Retry
      send_webhook_with_retry(req, max_retries, attempt + 1)
    else
      {:error, error}
    end
  end

  # Generate webhook payload
  defp generate_webhook_payload(results, _options) do
    # Get overall status
    overall_status = calculate_overall_status(results)

    # Get timestamp
    timestamp = DateTime.utc_now() |> DateTime.to_iso8601()

    # Count results by status
    status_counts = %{
      pass: count_by_status(results, :pass),
      fail: count_by_status(results, :fail),
      warn: count_by_status(results, :warn)
    }

    # Extract system information
    system_info = %{
      app_name: Application.get_env(:sig, :app_name, "sig"),
      environment: Application.get_env(:sig, :environment, "production"),
      version: Application.spec(:sig, :vsn),
      node: Node.self() |> to_string(),
      host: :inet.gethostname() |> elem(1) |> to_string()
    }

    # List failed validators
    failed_validators =
      results
      |> Enum.filter(fn {_, result} ->
        case result do
          {:error, _} -> true
          {:ok, %{status: :fail}} -> true
          _ -> false
        end
      end)
      |> Enum.map(fn {validator, _} ->
        validator |> to_string() |> String.split(".") |> List.last()
      end)

    # Build the webhook payload
    %{
      event: "deploy_validation",
      status: overall_status,
      timestamp: timestamp,
      system: system_info,
      validation: %{
        total_validators: map_size(results),
        status_counts: status_counts,
        failed_validators: failed_validators
      },
      # Include full results for detailed debugging
      results: format_results_for_webhook(results)
    }
  end

  # Format results for webhook payload
  defp format_results_for_webhook(results) do
    results
    |> Enum.map(fn {validator, result} ->
      validator_name = module_name_to_string(validator)

      case result do
        {:ok, data} ->
          %{
            name: validator_name,
            status: data.status,
            data: data.data
          }

        {:error, data} ->
          error = Map.get(data, :error, %{type: :unknown_error, details: "Unknown error"})

          %{
            name: validator_name,
            status: :fail,
            data: Map.get(data, :data, %{}),
            error: %{
              type: error[:type] || :unknown_error,
              details: error[:details] || "Unknown error"
            }
          }
      end
    end)
  end

  # Calculate overall validation status
  defp calculate_overall_status(results) do
    cond do
      Enum.any?(results, fn {_, result} ->
        case result do
          {:error, _} -> true
          {:ok, %{status: :fail}} -> true
          _ -> false
        end
      end) ->
        :fail

      Enum.any?(results, fn {_, result} ->
        case result do
          {:ok, %{status: :warn}} -> true
          _ -> false
        end
      end) ->
        :warn

      true ->
        :pass
    end
  end

  # Count results by status
  defp count_by_status(results, status) do
    Enum.count(results, fn {_validator, result} ->
      case result do
        {:ok, %{status: ^status}} -> true
        _ -> false
      end
    end)
  end

  # Convert module name to string
  defp module_name_to_string(module) when is_atom(module) do
    module
    |> to_string()
    |> String.split(".")
    |> List.last()
  end
end
