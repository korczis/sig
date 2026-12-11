defmodule Sig.OSINT.Providers.RegistryTestNoRegion do
  @moduledoc false
  # A provider whose metadata has neither :region nor :category
  def provider_info, do: %{id: :registry_test_no_region, name: "No region"}
  def search(_query, _opts), do: {:ok, []}
  def get_entity(_id, _opts), do: {:error, :not_found}
  def get_documents(_id, _opts), do: {:ok, []}
  def get_relationships(_id, _opts), do: {:ok, []}
end

defmodule Sig.OSINT.Providers.RegistryTestBroken do
  @moduledoc false
  # Looks like a provider, but its metadata cannot be read
  def provider_info, do: raise("broken metadata")
  def search(_query, _opts), do: {:ok, []}
  def get_entity(_id, _opts), do: {:error, :not_found}
  def get_documents(_id, _opts), do: {:ok, []}
  def get_relationships(_id, _opts), do: {:ok, []}
end

defmodule Sig.OSINT.Providers.RegistryTestStub do
  @moduledoc false
  # A behaviour provider without a live data source
  def metadata, do: %{name: "Stub registry", live: false}
  def search(_query), do: {:ok, []}
  def get_by_id(_id), do: {:error, :not_found}
end

defmodule Sig.OSINT.Providers.RegistryTestUnmarked do
  @moduledoc false
  # A behaviour provider whose metadata says nothing about a live data source
  def metadata, do: %{name: "Unmarked registry"}
  def search(_query), do: {:ok, []}
  def get_by_id(_id), do: {:error, :not_found}
end

defmodule Sig.OSINT.ProviderRegistryTest do
  @moduledoc """
  Tests for `Sig.OSINT.ProviderRegistry`: discovery, statistics, health checks and activity
  broadcasts. Each test runs its own unregistered registry over the stub providers above,
  so the application's registry is left alone.
  """

  use ExUnit.Case, async: true

  # Discovery logs the provider whose metadata cannot be read
  @moduletag :capture_log

  alias Sig.OSINT.{ProviderAdapter, ProviderRegistry}
  alias Sig.OSINT.Providers.{RegistryTestNoRegion, RegistryTestStub, RegistryTestUnmarked}

  @modules [RegistryTestNoRegion, Sig.OSINT.Providers.RegistryTestBroken, RegistryTestStub]

  setup do
    for module <- @modules, do: Code.ensure_loaded!(module)
    %{registry: start_registry(modules: @modules)}
  end

  defp start_registry(opts) do
    start_supervised!(%{
      id: make_ref(),
      start: {GenServer, :start_link, [ProviderRegistry, opts]}
    })
  end

  describe "discovery" do
    test "finds the application's provider modules whatever is loaded" do
      registry = start_registry([])
      modules = registry |> GenServer.call(:list_providers) |> Enum.map(& &1.module)

      provider_files =
        Path.wildcard("lib/sig/osint/providers/**/*.ex")
        |> Enum.count(&(File.read!(&1) =~ ~r/^\s*@behaviour Sig\.OSINT\.(Provider|Behaviour)$/m))

      assert length(modules) == provider_files
      assert Sig.OSINT.Providers.CzechRepublic.Business.ARES in modules
      # A helper under the providers namespace that declares no behaviour is not a provider
      refute Sig.OSINT.Providers.CzechRepublic.AresApi in modules
      # Test modules are not part of the application
      refute RegistryTestNoRegion in modules
    end

    test "registers the given modules instead when told to", %{registry: registry} do
      modules = registry |> GenServer.call(:list_providers) |> Enum.map(& &1.module)

      assert Enum.sort(modules) == Enum.sort([RegistryTestNoRegion, RegistryTestStub])
    end
  end

  test "counts a provider without region or category as :unknown", %{registry: registry} do
    providers = GenServer.call(registry, :list_providers)
    assert Enum.any?(providers, &(&1.id == :registry_test_no_region))

    statistics = GenServer.call(registry, :get_statistics)

    assert statistics.total_providers == length(providers)
    assert statistics.providers_by_region[:unknown] >= 1
    assert statistics.providers_by_category[:unknown] >= 1
  end

  test "skips a provider whose metadata cannot be read", %{registry: registry} do
    modules = registry |> GenServer.call(:list_providers) |> Enum.map(& &1.module)

    assert RegistryTestNoRegion in modules
    refute Sig.OSINT.Providers.RegistryTestBroken in modules
  end

  test "keeps search, lookup and health statistics", %{registry: registry} do
    id = :registry_test_no_region

    assert {:ok, []} = GenServer.call(registry, {:execute_search, id, "query", []})
    assert {:error, :not_found} = GenServer.call(registry, {:execute_get_entity, id, "1", []})
    assert %{status: :healthy} = GenServer.call(registry, {:check_provider_health, id})

    statistics = GenServer.call(registry, :get_statistics)
    assert statistics.total_searches == 1
    assert statistics.total_entity_lookups == 1
    assert is_float(statistics.average_response_time)
  end

  test "keeps a behaviour provider's live flag in its metadata, and adds none" do
    assert %{live: false} = ProviderAdapter.get_provider_info({:behaviour, RegistryTestStub})

    unmarked = ProviderAdapter.get_provider_info({:behaviour, RegistryTestUnmarked})
    refute Map.has_key?(unmarked, :live)
  end

  test "reports a provider without a live data source as a stub, without searching it", %{
    registry: registry
  } do
    assert %{status: :stub, response_time_ms: nil, message: "Provider has no live data source"} =
             GenServer.call(registry, {:check_provider_health, :registry_test_stub})

    health = GenServer.call(registry, :get_health_status)
    assert health[:registry_test_stub].status == :stub
    assert health[:registry_test_no_region].status == :unknown
    assert GenServer.call(registry, :get_statistics).total_searches == 0
  end

  test "broadcasts a refresh on the activity topic", %{registry: registry} do
    Phoenix.PubSub.subscribe(Sig.PubSub, "osint_activities")

    assert :ok = GenServer.call(registry, :refresh)

    assert_receive {:osint_activity, %{type: :registry_refreshed, provider_count: count}}
    assert count >= 1
  end
end
