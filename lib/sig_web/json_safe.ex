defmodule SigWeb.JSONSafe do
  @moduledoc """
  A JSON-encodable projection of any Elixir term, for the HTTP boundary.

  The blackboard stores any term, but JSON has no PIDs, references, ports, functions or
  tuples. `convert/1` keeps what JSON can carry (maps, lists, strings, numbers, booleans,
  `nil`, atoms, and the date, time and decimal structs Jason encodes), turns a tuple into a
  list and a struct into a map, and writes any other term as its `inspect/1` text.
  """

  @encodable_structs [Date, DateTime, NaiveDateTime, Time, Decimal]

  @doc "Returns `term` in a form `Jason.encode!/1` accepts."
  @spec convert(term()) :: term()
  def convert(%module{} = struct) when module in @encodable_structs, do: struct
  def convert(struct) when is_struct(struct), do: struct |> Map.from_struct() |> convert()
  def convert(map) when is_map(map), do: Map.new(map, fn {k, v} -> {key(k), convert(v)} end)
  def convert(list) when is_list(list), do: list_items(list)
  def convert(tuple) when is_tuple(tuple), do: tuple |> Tuple.to_list() |> convert()

  def convert(value) when is_binary(value) do
    if String.valid?(value), do: value, else: inspect(value)
  end

  def convert(value) when is_atom(value) or is_number(value), do: value
  def convert(value), do: inspect(value)

  # An improper list keeps its items and writes its tail as text
  defp list_items([]), do: []
  defp list_items([head | tail]) when is_list(tail), do: [convert(head) | list_items(tail)]
  defp list_items([head | tail]), do: [convert(head), inspect(tail)]

  defp key(key) when is_binary(key) or is_atom(key) or is_number(key), do: key
  defp key(key), do: inspect(key)
end
