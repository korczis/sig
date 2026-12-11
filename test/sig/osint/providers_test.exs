defmodule Sig.OSINT.ProvidersTest.Live do
  @moduledoc false
  # A primary Czech provider with a live data source
  def provider_info do
    %{
      id: :providers_test_live,
      name: "Live",
      country: "CZ",
      features: [:ico_search],
      primary: true,
      priority: 9,
      reliability: 0.9,
      data_types: [:entity],
      live: true
    }
  end

  def search(query, opts), do: {:ok, [%{query: query, opts: opts}]}
  def get_entity(_id, _opts), do: {:error, :not_found}
  def get_documents(_id, _opts), do: {:ok, []}
  def get_relationships(_id, _opts), do: {:ok, []}
end

defmodule Sig.OSINT.ProvidersTest.Stub do
  @moduledoc false
  # A generated stub: no live data source, and no metadata beyond the required keys
  def provider_info, do: %{id: :providers_test_stub, name: "Stub", country: "SK", live: false}
  def search(_query, _opts), do: {:ok, []}
  def get_entity(_id, _opts), do: {:error, :not_found}
  def get_documents(_id, _opts), do: {:ok, []}
  def get_relationships(_id, _opts), do: {:ok, []}
end

defmodule Sig.OSINT.ProvidersTest.BehaviourOnly do
  @moduledoc false
  # A Sig.OSINT.Behaviour provider: the registry holds it, but it has no provider_info/0
  def metadata, do: %{name: "Behaviour only", features: [:entity_search]}
  def search(_query), do: {:ok, []}
  def get_by_id(_id), do: {:error, :not_found}
end

defmodule Sig.OSINT.ProvidersTest do
  @moduledoc """
  Tests for `Sig.OSINT.Providers` over two stub providers. It reads the application's
  `Sig.OSINT.ProviderRegistry`, so each test gives that registry only the stubs and
  restores it afterwards; the registry is shared, so these tests run synchronously.
  """

  use ExUnit.Case, async: false

  alias Sig.OSINT.{Coordinator, ProviderAdapter, ProviderRegistry, Providers}
  alias Sig.OSINT.ProvidersTest.{Live, Stub}

  setup do
    providers =
      Map.new([Live, Stub], fn module ->
        {:ok, adapted} = ProviderAdapter.adapt_provider(module)
        info = ProviderAdapter.get_provider_info(adapted)
        {info.id, %{id: info.id, module: module, adapted_provider: adapted, metadata: info}}
      end)

    original = :sys.get_state(ProviderRegistry)
    :sys.replace_state(ProviderRegistry, &%{&1 | providers: providers})
    on_exit(fn -> :sys.replace_state(ProviderRegistry, fn _ -> original end) end)
  end

  test "list_providers/0 lists every registered provider module" do
    assert Enum.sort(Providers.list_providers()) == [Live, Stub]
  end

  test "live_providers/0 leaves out the providers without a live data source" do
    assert Providers.live_providers() == [Live]
  end

  test "Coordinator.search/2 searches stubs only when they are named" do
    assert {:ok, %{providers: providers}} = Coordinator.search("Example", providers: :all)
    assert Map.keys(providers) == [Live]

    assert {:ok, %{providers: providers}} = Coordinator.search("Example", providers: [Stub])
    assert Map.keys(providers) == [Stub]
  end

  test "get_provider_info/1, provider_exists?/1 and search/3 know only provider modules" do
    assert {:ok, %{id: :providers_test_live}} = Providers.get_provider_info(Live)
    assert Providers.provider_exists?(Live)

    assert {:ok, [%{query: "Example", opts: [limit: 1]}]} =
             Providers.search(Live, "Example", limit: 1)

    assert {:error, :provider_not_found} = Providers.get_provider_info(:no_such_provider)
    refute Providers.provider_exists?(:no_such_provider)
    assert {:error, :provider_not_found} = Providers.search(:no_such_provider, "Example")
  end

  test "the metadata readers use defaults for missing keys and unknown providers" do
    assert Providers.supports_search_type?(Live, :entity)
    assert Providers.supports_search_type?(Live, :all)
    refute Providers.supports_search_type?(Live, :document)
    # Without :data_types a provider supports every search type
    assert Providers.supports_search_type?(Stub, :document)
    refute Providers.supports_search_type?(:no_such_provider, :entity)

    assert Providers.is_primary?(Live)
    refute Providers.is_primary?(Stub)
    refute Providers.is_primary?(:no_such_provider)

    assert {Providers.get_priority(Live), Providers.get_priority(Stub)} == {9, 1}
    assert Providers.get_priority(:no_such_provider) == 1

    assert {Providers.get_reliability(Live), Providers.get_reliability(Stub)} == {0.9, 0.5}
    assert Providers.get_reliability(:no_such_provider) == 0.5
  end

  test "a registered provider without provider_info/0 is not listed" do
    module = Sig.OSINT.ProvidersTest.BehaviourOnly
    {:ok, adapted} = ProviderAdapter.adapt_provider(module)
    info = ProviderAdapter.get_provider_info(adapted)
    entry = %{id: info.id, module: module, adapted_provider: adapted, metadata: info}
    :sys.replace_state(ProviderRegistry, &%{&1 | providers: %{info.id => entry}})

    assert Providers.list_providers() == []
    assert Providers.live_providers() == []
    assert Providers.providers_by_feature(:entity_search) == []
  end

  test "the filters select by country, feature, primary flag, priority and reliability" do
    assert Providers.providers_by_country("CZ") == [Live]
    assert Providers.providers_by_feature(:ico_search) == [Live]
    assert Providers.primary_providers() == [Live]
    assert Providers.providers_by_priority() == [Live, Stub]
    assert Providers.providers_by_reliability(0.8) == [Live]
  end
end
