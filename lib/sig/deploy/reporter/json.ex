defmodule Sig.Deploy.Reporter.JSON do
  @moduledoc """
  JSON reporter for deployment validation results.

  This module formats validation results as JSON and provides options
  for file output. The JSON format is structured for both human readability
  and machine processing, making it suitable for CI/CD systems, webhook
  payloads, and monitoring tools.
  """

  @doc """
  Reports validation results in JSON format.

  ## Parameters

    * `results` - Map of validation results from validators
    * `options` - Report options including:
      * `:report` - Path to save JSON report (default: nil, outputs to console)
      * `:pretty` - Whether to format JSON with indentation (default: true)

  ## Returns

    * `:ok` - Report successfully generated
    * `{:error, reason}` - Failed to generate or save report
  """
  @spec report(map(), keyword()) :: :ok | {:error, any()}
  def report(results, options \\ []) do
    report_path = options[:report]
    pretty = Keyword.get(options, :pretty, true)

    # Generate JSON report
    json_report = generate_json_report(results)

    # Format JSON (with or without pretty printing)
    formatted_json =
      if pretty do
        Jason.encode!(json_report, pretty: true)
      else
        Jason.encode!(json_report)
      end

    # Output JSON to file or console
    case report_path do
      nil ->
        # Output to console if no file path provided
        IO.puts("\n#{formatted_json}\n")
        :ok

      path ->
        # Ensure directory exists
        path |> Path.dirname() |> File.mkdir_p!()

        # Write to file
        case File.write(path, formatted_json) do
          :ok ->
            Mix.shell().info("JSON report saved to #{path}")
            :ok

          {:error, reason} ->
            Mix.shell().error("Failed to save JSON report to #{path}: #{inspect(reason)}")
            {:error, reason}
        end
    end
  end

  # Generate JSON report structure
  defp generate_json_report(results) do
    # Calculate overall status
    overall_status = calculate_overall_status(results)

    # Get timestamp in ISO 8601 format
    timestamp = DateTime.utc_now() |> DateTime.to_iso8601()

    # Count results by status
    status_counts = %{
      pass: count_by_status(results, :pass),
      fail: count_by_status(results, :fail),
      warn: count_by_status(results, :warn)
    }

    # Build the JSON report structure
    %{
      validation: %{
        status: overall_status,
        timestamp: timestamp,
        total_validators: map_size(results),
        status_counts: status_counts,
        validators: format_validator_results(results)
      }
    }
  end

  # Format validator results for JSON output
  defp format_validator_results(results) do
    Enum.map(results, fn {validator, result} ->
      validator_name = module_name_to_json_name(validator)

      case result do
        {:ok, data} ->
          %{
            name: validator_name,
            status: data.status,
            data: format_data_for_json(data.data)
          }

        {:error, data} ->
          error = Map.get(data, :error, %{type: :unknown_error, details: "Unknown error"})

          %{
            name: validator_name,
            status: :fail,
            data: format_data_for_json(Map.get(data, :data, %{})),
            error: %{
              type: error[:type] || :unknown_error,
              details: error[:details] || "Unknown error"
            }
          }
      end
    end)
  end

  # Format data map for JSON output
  defp format_data_for_json(data) when is_map(data) do
    data
    |> Enum.map(fn {key, value} -> {key, format_value_for_json(value)} end)
    |> Map.new()
  end

  defp format_data_for_json(nil), do: %{}
  defp format_data_for_json(other), do: other

  # Format value for JSON output
  defp format_value_for_json(value) when is_map(value) do
    format_data_for_json(value)
  end

  defp format_value_for_json(value) when is_list(value) do
    Enum.map(value, &format_value_for_json/1)
  end

  defp format_value_for_json(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
  defp format_value_for_json(%NaiveDateTime{} = dt), do: NaiveDateTime.to_iso8601(dt)
  defp format_value_for_json(%Date{} = d), do: Date.to_iso8601(d)
  defp format_value_for_json(%Time{} = t), do: Time.to_iso8601(t)

  defp format_value_for_json(other), do: other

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

  # Convert module name to JSON-friendly name
  defp module_name_to_json_name(module) when is_atom(module) do
    module
    |> to_string()
    |> String.split(".")
    |> List.last()
    |> Macro.underscore()
  end
end
