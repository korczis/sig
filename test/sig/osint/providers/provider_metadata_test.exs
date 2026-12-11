defmodule Sig.OSINT.Providers.ProviderMetadataTest do
  @moduledoc """
  Every provider module under `lib/sig/osint/providers` carries the metadata its readers
  need, and the providers without a live data source say so and invent nothing.

  The metadata is what `Sig.OSINT.ProviderRegistry` stores for a provider: the result of
  `Sig.OSINT.ProviderAdapter.get_provider_info/1`. Required keys:

    * `:id`, read without a default by `ProviderRegistry.register_provider_module/2`;
    * `:name`, `:country`, `:primary`, `:priority`, `:reliability` and `:features`, the
      definition `Sig.OSINT.ProviderGenerator` needs to regenerate a provider;
    * `:live` (a `Sig.OSINT.Provider` module), whether results come from a live source.

  `:region` and `:category` are optional: the registry counts a provider without them
  as `:unknown`.

  Every provider also exposes `provider_info/0`: `Sig.OSINT.Providers.provider_exists?/1`
  requires it, and a provider without it is invisible to the registry facade and the UI.
  The only exceptions are `Mix.Tasks.Osint.ValidateProviders.provider_info_pending/0`,
  each with its reason; `mix osint.validate_providers` checks the same contract.
  """

  use ExUnit.Case, async: true

  alias Sig.OSINT.{ProviderAdapter, ProviderGenerator}

  @providers_dir Path.expand("../../../../lib/sig/osint/providers", __DIR__)

  # {module, source} for every file that declares a provider behaviour (a helper such as
  # the ARES REST client declares none), the module read from its `defmodule`
  @provider_files @providers_dir
                  |> Path.join("**/*.ex")
                  |> Path.wildcard()
                  |> Enum.sort()
                  |> Enum.map(&File.read!/1)
                  |> Enum.filter(&(&1 =~ ~r/^\s*@behaviour Sig\.OSINT\.(Provider|Behaviour)$/m))
                  |> Enum.map(fn source ->
                    [_, name] =
                      Regex.run(~r/^defmodule\s+([A-Za-z0-9_.]+)\s+do/m, source)

                    {Module.concat([name]), source}
                  end)

  defp adapted(module) do
    assert Code.ensure_loaded?(module), "#{inspect(module)} does not load"
    assert {:ok, adapted} = ProviderAdapter.adapt_provider(module)
    adapted
  end

  test "the provider directory holds provider modules" do
    assert length(@provider_files) > 400
  end

  test "every provider implements a supported interface" do
    unsupported =
      for {module, _source} <- @provider_files,
          Code.ensure_loaded?(module),
          ProviderAdapter.adapt_provider(module) == {:error, :unsupported_interface},
          do: module

    assert unsupported == []
  end

  test "every provider's metadata carries the keys its readers need" do
    problems =
      for {module, _source} <- @provider_files,
          adapted = adapted(module),
          info = ProviderAdapter.get_provider_info(adapted),
          problem <- metadata_problems(adapted, info),
          do: {module, problem}

    assert problems == []
  end

  test "every provider exposes provider_info/0, so Sig.OSINT.Providers sees it" do
    missing =
      for {module, _source} <- @provider_files,
          not Sig.OSINT.Providers.provider_exists?(module),
          do: module

    # An exemption goes as soon as its provider exposes provider_info/0
    pending = Mix.Tasks.Osint.ValidateProviders.provider_info_pending()
    assert Enum.sort(missing) == Enum.sort(Map.keys(pending))
  end

  test "provider ids are unique, so the registry keeps every provider" do
    duplicates =
      @provider_files
      |> Enum.map(fn {module, _} -> ProviderAdapter.get_provider_info(adapted(module)).id end)
      |> Enum.frequencies()
      |> Enum.filter(fn {_id, count} -> count > 1 end)

    assert duplicates == []
  end

  describe "providers without a live data source" do
    setup do
      stubs =
        for {module, source} <- @provider_files,
            ProviderGenerator.stub?(source),
            do: module

      %{stubs: stubs}
    end

    test "are the generated stubs, and none of them fabricates search results", %{
      stubs: stubs
    } do
      assert length(stubs) > 400

      fabricated =
        for {module, source} <- @provider_files,
            String.contains?(source, "defp mock_search_results"),
            do: module

      assert fabricated == []
    end

    test "say live: false", %{stubs: stubs} do
      assert Enum.reject(stubs, &(&1.provider_info().live == false)) == []
    end

    test "return no records and a not-found entity", %{stubs: stubs} do
      for module <- stubs do
        assert module.search("Skoda Auto", max_results: 5) == {:ok, []}
        assert module.search(%{id: "00027006"}, []) == {:ok, []}
        assert module.get_entity("00027006", []) == {:error, :not_found}
        assert module.get_documents("00027006", max_results: 5) == {:ok, []}
        assert module.get_relationships("00027006", max_results: 5) == {:ok, []}
      end
    end
  end

  defp metadata_problems(adapted, info) do
    checks = [
      id: &is_atom/1,
      name: &(is_binary(&1) and &1 != ""),
      country: &(is_binary(&1) and &1 != ""),
      primary: &is_boolean/1,
      priority: &is_integer/1,
      reliability: &(is_number(&1) and &1 >= 0 and &1 <= 1),
      features: &is_list/1
    ]

    checks =
      case adapted do
        {:provider, _module} -> checks ++ [live: &is_boolean/1]
        {:behaviour, _module} -> checks
      end

    for {key, valid?} <- checks,
        problem = key_problem(info, key, valid?),
        do: problem
  end

  defp key_problem(info, key, valid?) do
    case Map.fetch(info, key) do
      :error -> {:missing, key}
      {:ok, value} -> if valid?.(value), do: nil, else: {:invalid, key, value}
    end
  end
end
