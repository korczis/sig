defmodule Sig.Deploy.Reporter do
  @moduledoc """
  Defines the behavior for reporters that output validation results.

  Reporters are responsible for formatting and outputting the results of validators,
  which can include:
  - Console output with colorization
  - JSON file output
  - Custom formats for different consumers

  Each reporter implements the `report/2` callback, which takes the validation results
  and outputs them in the appropriate format.
  """

  @doc """
  Reports validation results in an appropriate format.

  ## Parameters

  - `results` - The validation results to report
  - `options` - A keyword list of options specific to the reporter

  ## Returns

  Returns `:ok` on successful reporting.

  Returns `{:error, reason}` if reporting fails.
  """
  @callback report(results :: map(), options :: keyword()) ::
              :ok | {:error, any()}

  @doc """
  Run all registered reporters with the provided validation results.

  ## Parameters

  - `results` - The validation results to report
  - `options` - Options to pass to the reporters

  ## Returns

  Returns `:ok` if all reporters succeed.

  Returns `{:error, errors}` where `errors` is a map of reporter to error reason.
  """
  def run_all(results, options \\ []) do
    reporters =
      options[:reporters] ||
        [
          Sig.Deploy.Reporters.ConsoleReporter,
          Sig.Deploy.Reporters.JsonReporter
        ]

    errors =
      reporters
      |> Task.async_stream(
        fn reporter ->
          {reporter, reporter.report(results, options)}
        end,
        timeout: :infinity
      )
      |> Enum.reduce(%{}, fn {:ok, {reporter, result}}, acc ->
        case result do
          :ok -> acc
          {:error, reason} -> Map.put(acc, reporter, reason)
        end
      end)

    if map_size(errors) == 0 do
      :ok
    else
      {:error, errors}
    end
  end
end
