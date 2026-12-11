defmodule Sig.OSINT.Providers.Support.Query do
  @moduledoc """
  The text of a provider query. `c:Sig.OSINT.Provider.search/2` takes a string or a query map;
  the hand-written providers search by one string, the map's identifier or name.
  """

  # The keys a query map names its search text by, the most specific first
  @keys [:ico, :id, :name, :term, :query]

  @doc """
  The search text of `query`: a string as given, or the first non-empty string a query map
  holds under `:ico`, `:id`, `:name`, `:term` or `:query` (atom or string keys), or `""`.

      iex> Sig.OSINT.Providers.Support.Query.text("Škoda Auto")
      "Škoda Auto"

      iex> Sig.OSINT.Providers.Support.Query.text(%{id: "00177041", name: "Škoda"})
      "00177041"

      iex> Sig.OSINT.Providers.Support.Query.text(%{"name" => "ČEZ"})
      "ČEZ"

      iex> Sig.OSINT.Providers.Support.Query.text(%{country: "CZ"})
      ""
  """
  @spec text(String.t() | map()) :: String.t()
  def text(query) when is_binary(query), do: query

  def text(query) when is_map(query) do
    Enum.find_value(@keys, "", fn key ->
      case Map.get(query, key, Map.get(query, Atom.to_string(key))) do
        value when is_binary(value) and value != "" -> value
        _other -> nil
      end
    end)
  end
end
