defmodule Sig.Deploy.Metrics do
  @moduledoc """
  Defines the behavior for metrics providers that publish validation metrics.

  Metrics providers are responsible for publishing metrics about validation results to
  external monitoring systems, which can include:
  - Fly.io metrics integration
  - Prometheus
  - StatsD
  - CloudWatch

  Each metrics provider implements the `publish/2` callback, which takes the validation results
  and publishes metrics as appropriate.
  """

  @doc """
  Publishes metrics about validation results.

  ## Parameters

  - `results` - The validation results to publish metrics for
  - `options` - A keyword list of options specific to the metrics provider

  ## Returns

  Returns `:ok` on successful metrics publication.

  Returns `{:error, reason}` if metrics publication fails.
  """
  @callback publish(results :: map(), options :: keyword()) ::
              :ok | {:error, any()}

  @doc """
  Run all registered metrics providers with the provided validation results.

  ## Parameters

  - `results` - The validation results to publish metrics for
  - `options` - Options to pass to the metrics providers

  ## Returns

  Returns `:ok` if all metrics providers succeed.

  Returns `{:error, errors}` where `errors` is a map of metrics provider to error reason.
  """
  def run_all(results, options \\ []) do
    metrics_providers =
      options[:metrics_providers] ||
        [
          Sig.Deploy.Metrics.FlyMetrics
        ]

    errors =
      metrics_providers
      |> Task.async_stream(
        fn metrics_provider ->
          {metrics_provider, metrics_provider.publish(results, options)}
        end,
        timeout: :infinity
      )
      |> Enum.reduce(%{}, fn {:ok, {metrics_provider, result}}, acc ->
        case result do
          :ok -> acc
          {:error, reason} -> Map.put(acc, metrics_provider, reason)
        end
      end)

    if map_size(errors) == 0 do
      :ok
    else
      {:error, errors}
    end
  end
end
