defmodule Sig.OSINT.Providers.Support.QueryTest do
  use ExUnit.Case, async: true

  alias Sig.OSINT.Providers.Support.Query

  doctest Query

  # The hand-written providers that search by one string; SecEdgar exposes no
  # provider_info/0 yet and is not reached through Sig.OSINT.Provider.search/2
  @providers [
    Sig.OSINT.Providers.Ares,
    Sig.OSINT.Providers.Cnb,
    Sig.OSINT.Providers.Cuzk,
    Sig.OSINT.Providers.JusticeCz,
    Sig.OSINT.Providers.Rzp,
    Sig.OSINT.Providers.UkCompaniesHouse
  ]

  test "every string provider answers a query map as it answers the map's text" do
    for provider <- @providers, query <- [%{}, %{country: "CZ"}, %{name: "  "}] do
      assert provider.search(query, []) == provider.search(Query.text(query), []),
             "#{inspect(provider)} answers #{inspect(query)} differently"
    end
  end

  test "an identifier wins over a name, and keys may be atoms or strings" do
    assert Query.text(%{name: "Škoda", ico: "00177041"}) == "00177041"
    assert Query.text(%{"term" => "ČEZ", query: "x"}) == "ČEZ"
    assert Query.text(%{id: "", name: nil, query: "x"}) == "x"
  end
end
