defmodule Sig.Deploy.Reporter.Console do
  @moduledoc """
  Console reporter for deployment validation results.

  This module provides a terminal-friendly display for validation results,
  with color-coded output based on status, detailed metrics, and structured
  presentation of validation failures.
  """

  # Reporter behavior is implemented but not aliased

  @doc """
  Reports validation results to the console in a human-readable format.

  ## Parameters

    * `results` - Map of validation results from validators
    * `options` - Report options including:
      * `:verbose` - Show detailed output (default: false)
      * `:format` - Output format (default: "both")

  ## Returns

    * `:ok` - Report successfully generated
  """
  @spec report(map(), keyword()) :: :ok
  def report(results, options \\ []) do
    verbose = options[:verbose] || false

    # Print report header
    print_header()

    # Print summary section
    print_summary(results)

    # Print detailed results for each validator
    Enum.each(results, fn {validator, result} ->
      print_validator_result(validator, result, verbose)
    end)

    # Print report footer
    print_footer(results)

    :ok
  end

  # Print report header
  defp print_header do
    IO.puts("\n")

    IO.puts(
      IO.ANSI.bright() <> "╔══════════════════════════════════════════════════════════════╗"
    )

    IO.puts("║                DEPLOYMENT VALIDATION RESULTS                 ║")
    IO.puts("╚══════════════════════════════════════════════════════════════╝" <> IO.ANSI.reset())
    IO.puts("\n")
  end

  # Print summary of validation results
  defp print_summary(results) do
    total = map_size(results)
    passed = count_by_status(results, :pass)
    failed = count_by_status(results, :fail)
    warnings = count_by_status(results, :warn)

    IO.puts(IO.ANSI.bright() <> "SUMMARY:" <> IO.ANSI.reset())
    IO.puts("  Total validators: #{total}")
    IO.puts("  " <> status_with_color(:pass) <> ": #{passed}")

    if failed > 0 do
      IO.puts("  " <> status_with_color(:fail) <> ": #{failed}")
    end

    if warnings > 0 do
      IO.puts("  " <> status_with_color(:warn) <> ": #{warnings}")
    end

    IO.puts("\n")
  end

  # Print detailed results for a specific validator
  defp print_validator_result(validator, {:ok, result}, verbose) do
    validator_name = module_name_to_display_name(validator)
    status = result.status

    IO.puts(
      IO.ANSI.bright() <>
        "#{validator_name}" <>
        IO.ANSI.reset() <>
        " - " <> status_with_color(status)
    )

    if verbose do
      print_data(result.data)
    end

    IO.puts("")
  end

  defp print_validator_result(validator, {:error, result}, verbose) do
    validator_name = module_name_to_display_name(validator)

    IO.puts(
      IO.ANSI.bright() <>
        "#{validator_name}" <>
        IO.ANSI.reset() <>
        " - " <> status_with_color(:fail)
    )

    # Always print error details, even in non-verbose mode
    if Map.has_key?(result, :error) do
      error = result.error
      IO.puts("  Error: #{error[:type] || "unknown"}")
      IO.puts("  Details: #{error[:details] || "No details provided"}")
    end

    if verbose && Map.has_key?(result, :data) do
      print_data(result.data)
    end

    IO.puts("")
  end

  # Print footer with overall validation status
  defp print_footer(results) do
    overall_success =
      Enum.all?(results, fn {_validator, result} ->
        case result do
          {:ok, %{status: :pass}} -> true
          _ -> false
        end
      end)

    IO.puts(
      IO.ANSI.bright() <>
        "VALIDATION " <>
        IO.ANSI.reset() <>
        if overall_success do
          IO.ANSI.green() <> "PASSED" <> IO.ANSI.reset()
        else
          IO.ANSI.red() <> "FAILED" <> IO.ANSI.reset()
        end
    )

    IO.puts("\n")
  end

  # Print data map with indentation
  defp print_data(data) when is_map(data) do
    Enum.each(data, fn {key, value} ->
      formatted_key = "#{key}" |> String.replace("_", " ") |> String.capitalize()

      cond do
        is_map(value) ->
          IO.puts("  #{formatted_key}:")
          print_nested_data(value, 4)

        is_list(value) ->
          IO.puts("  #{formatted_key}:")

          Enum.each(value, fn item ->
            if is_map(item) do
              print_nested_data(item, 4)
              IO.puts("")
            else
              IO.puts("    - #{inspect(item)}")
            end
          end)

        # Special handling for response times
        key in [:response_time, "response_time"] ->
          threshold = data[:response_time_threshold] || data["response_time_threshold"] || 1000
          color = response_time_color(value, threshold)
          IO.puts("  #{formatted_key}: " <> color <> "#{value}ms" <> IO.ANSI.reset())

        true ->
          IO.puts("  #{formatted_key}: #{inspect(value)}")
      end
    end)
  end

  defp print_data(_), do: nil

  # Print nested data with indentation
  defp print_nested_data(data, indent) when is_map(data) do
    Enum.each(data, fn {key, value} ->
      formatted_key = "#{key}" |> String.replace("_", " ") |> String.capitalize()
      spaces = String.duplicate(" ", indent)

      cond do
        is_map(value) ->
          IO.puts("#{spaces}#{formatted_key}:")
          print_nested_data(value, indent + 2)

        is_list(value) ->
          IO.puts("#{spaces}#{formatted_key}:")

          Enum.each(value, fn item ->
            if is_map(item) do
              print_nested_data(item, indent + 2)
            else
              IO.puts("#{spaces}  - #{inspect(item)}")
            end
          end)

        true ->
          IO.puts("#{spaces}#{formatted_key}: #{inspect(value)}")
      end
    end)
  end

  defp print_nested_data(_, _), do: nil

  # Count results by status
  defp count_by_status(results, status) do
    Enum.count(results, fn {_validator, result} ->
      case result do
        {:ok, %{status: ^status}} -> true
        _ -> false
      end
    end)
  end

  # Get color-coded status string
  defp status_with_color(:pass), do: IO.ANSI.green() <> "PASS" <> IO.ANSI.reset()
  defp status_with_color(:fail), do: IO.ANSI.red() <> "FAIL" <> IO.ANSI.reset()
  defp status_with_color(:warn), do: IO.ANSI.yellow() <> "WARN" <> IO.ANSI.reset()
  defp status_with_color(_), do: "UNKNOWN"

  # Get color for response time based on threshold
  defp response_time_color(time, threshold) when time <= threshold, do: IO.ANSI.green()
  defp response_time_color(time, threshold) when time <= threshold * 2, do: IO.ANSI.yellow()
  defp response_time_color(_, _), do: IO.ANSI.red()

  # Convert module name to display name
  defp module_name_to_display_name(module) when is_atom(module) do
    module
    |> to_string()
    |> String.split(".")
    |> List.last()
    |> String.replace(~r/([A-Z])/, " \\1")
    |> String.trim()
  end
end
