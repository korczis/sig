defmodule Sig.Telemetry.JsonEncoder do
  @moduledoc """
  Custom JSON encoders for types that don't have built-in Jason support.

  This addresses TelemetryUI crashes when unsupported types are present in 
  telemetry event data by providing fallback encoding strategies for:
  - Tuples (converted to lists)
  - Postgrex.Result structs (converted to summary maps)
  """

  defimpl Jason.Encoder, for: Tuple do
    def encode(tuple, opts) do
      tuple
      |> Tuple.to_list()
      |> Jason.Encoder.List.encode(opts)
    end
  end

  defimpl Jason.Encoder, for: Postgrex.Result do
    def encode(result, opts) do
      %{
        columns: result.columns,
        num_rows: result.num_rows,
        command: result.command,
        connection_id: result.connection_id
      }
      |> Jason.Encoder.Map.encode(opts)
    end
  end
end
