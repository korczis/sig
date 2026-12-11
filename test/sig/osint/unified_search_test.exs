defmodule Sig.OSINT.UnifiedSearchTest.Provider do
  @moduledoc false
  # A Czech provider that answers every search with a company, a duplicate of it and a
  # person, and knows six relationships of the company

  def provider_info do
    %{
      id: :unified_search_test,
      name: "Unified search test",
      region: "czech_republic",
      category: :business,
      features: [:ico_search, :email_search],
      data_types: [:entity, :document, :relationship],
      reliability: 0.9
    }
  end

  def search("many", _opts) do
    {:ok, for(n <- 1..11, do: %{id: "company_#{n}", name: "Company #{n}", type: :company})}
  end

  def search(query, _opts) do
    send(test_pid(), {:provider_search, query})

    {:ok,
     [
       %{ico: "27074358", name: "Example a.s.", type: :company},
       %{ico: "27074358", name: "Example a.s.", type: :company},
       %{id: "person_1", name: "Jan Novák", type: :person}
     ]}
  end

  def get_entity("27074358", _opts) do
    relationships =
      for n <- 1..6 do
        %{
          id: "rel_#{n}",
          from_entity: "27074358",
          to_entity: "person_#{n}",
          relationship_type: Enum.at([:ownership, :management, :other], rem(n, 3)),
          strength: 0.5
        }
      end

    {:ok, %{ico: "27074358", relationships: relationships}}
  end

  def get_entity(_id, _opts), do: {:error, :not_found}
  def get_documents(_id, _opts), do: {:ok, []}
  def get_relationships(_id, _opts), do: {:ok, []}

  # The test process that started the search (the provider runs in a coordinator task)
  defp test_pid, do: :"$callers" |> Process.get([self()]) |> List.last()
end

defmodule Sig.OSINT.UnifiedSearchTest.StubProvider do
  @moduledoc false
  # A provider without a live data source, which reports any search to the test
  def provider_info do
    %{id: :unified_search_test_stub, name: "Stub", region: "czech_republic", live: false}
  end

  def search(query, _opts) do
    send(:"$callers" |> Process.get([self()]) |> List.last(), {:stub_search, query})
    {:ok, []}
  end

  def get_entity(_id, _opts), do: {:error, :not_found}
  def get_documents(_id, _opts), do: {:ok, []}
  def get_relationships(_id, _opts), do: {:ok, []}
end

defmodule Sig.OSINT.UnifiedSearchTest do
  @moduledoc """
  Tests for `Sig.OSINT.UnifiedSearch` with one stub provider. The search reads the
  application's `Sig.OSINT.ProviderRegistry`, so each test gives that registry only the
  stub provider and restores it afterwards; the registry is shared, so these tests run
  synchronously.
  """

  use ExUnit.Case, async: false

  alias Sig.OSINT.{ProviderAdapter, ProviderRegistry, UnifiedSearch}
  alias Sig.OSINT.UnifiedSearchTest.Provider

  @moduletag :capture_log

  setup do
    {:ok, adapted} = ProviderAdapter.adapt_provider(Provider)
    info = ProviderAdapter.get_provider_info(adapted)

    entry = %{
      id: info.id,
      module: Provider,
      adapted_provider: adapted,
      metadata: info,
      status: :active,
      health_status: :unknown,
      registered_at: DateTime.utc_now(),
      last_health_check: nil,
      total_searches: 0,
      total_entity_lookups: 0,
      average_response_time: 0.0,
      last_activity: nil
    }

    original = :sys.get_state(ProviderRegistry)
    :sys.replace_state(ProviderRegistry, &%{&1 | providers: %{info.id => entry}})
    on_exit(fn -> :sys.replace_state(ProviderRegistry, fn _ -> original end) end)
  end

  describe "search/2" do
    test "searches an IČO with the regional providers and enriches the entities" do
      assert {:ok, report} =
               UnifiedSearch.search("27074358", %{
                 include_relationships: true,
                 include_financial: true,
                 include_documents: true
               })

      assert_received {:provider_search, "27074358"}
      assert report.query == %{type: :ico, value: "27074358", region: "CZ"}

      company = Enum.find(report.entities, &(Map.get(&1, :ico) == "27074358"))
      assert company.financial == %{revenue: nil, employees: nil, credit_rating: nil}
      assert company.documents == []
      assert length(company.relationships) == 6

      assert length(report.entities) == 2
      assert length(report.relationships) == 6
      assert report.metadata.total_relationships == 6
      assert report.summary.relationship_types == %{ownership: 2, management: 2, other: 2}

      assert [finding] = report.summary.key_findings
      assert finding =~ "Complex relationship network identified (6 connections)"

      nodes = Map.new(report.visualization_data.nodes, &{&1.id, &1})
      assert %{size: 22, color: "#2E86C1"} = nodes["27074358"]
      assert %{size: 10, color: "#28B463"} = nodes["person_1"]
      assert length(report.visualization_data.edges) == 6
    end

    test "leaves the entities as found without enrichment options" do
      assert {:ok, report} = UnifiedSearch.search("Example")

      assert Enum.all?(report.entities, &(not Map.has_key?(&1, :financial)))
      assert report.relationships == []
      assert report.summary.key_findings == []
    end

    test "notes a large number of entities" do
      assert {:ok, report} = UnifiedSearch.search("many")

      assert length(report.entities) == 11
      assert ["Large number of related entities found (11)"] = report.summary.key_findings
    end

    test "searches a structured input by its fields" do
      assert {:ok, report} = UnifiedSearch.search(%{name: "Example", ico: "27074358"})

      assert_received {:provider_search, %{name: "Example", ico: "27074358"}}
      assert report.query.type == :structured
    end

    test "leaves out the providers without a live data source" do
      stub = Sig.OSINT.UnifiedSearchTest.StubProvider
      {:ok, adapted} = ProviderAdapter.adapt_provider(stub)
      info = ProviderAdapter.get_provider_info(adapted)
      entry = %{id: info.id, module: stub, adapted_provider: adapted, metadata: info}
      :sys.replace_state(ProviderRegistry, &put_in(&1.providers[info.id], entry))

      assert {:ok, report} = UnifiedSearch.search("27074358")

      assert_received {:provider_search, "27074358"}
      refute_received {:stub_search, _query}
      assert report.metadata.providers_queried == 1
    end

    test "refuses a structured input without a search field" do
      assert {:error, "Invalid search input: At least one search field must be provided"} =
               UnifiedSearch.search(%{color: "blue"})
    end
  end

  test "investigate/1 searches an email address with everything included" do
    assert {:ok, report} = UnifiedSearch.investigate("someone@example.com")

    assert_received {:provider_search, "someone@example.com"}
    assert report.metadata.search_options.include_financial
    assert Enum.all?(report.entities, &Map.has_key?(&1, :financial))
  end

  test "quick_search/1 returns the entities" do
    assert {:ok, [_ | _] = entities} = UnifiedSearch.quick_search("Example")
    assert length(entities) <= 10
  end

  test "get_available_providers/2 filters by region and category" do
    assert [%{id: :unified_search_test, features: [:ico_search, :email_search]}] =
             UnifiedSearch.get_available_providers("czech_republic", "business")

    assert [] = UnifiedSearch.get_available_providers("slovakia")
  end
end
