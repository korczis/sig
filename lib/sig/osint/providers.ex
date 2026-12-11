defmodule Sig.OSINT.Providers do
  @moduledoc """
  Module for discovering and managing OSINT providers.

  This module provides functions for listing available providers, checking
  provider capabilities, and interfacing with the provider registry.
  """

  alias Sig.OSINT.ProviderRegistry

  @doc """
  Lists all available provider modules.

  Returns a list of provider module atoms that can be used to access
  provider implementations.
  """
  def list_providers do
    ProviderRegistry.list_providers()
    |> Enum.map(& &1.module)
    |> Enum.filter(&provider_module_exists?/1)
  end

  @doc """
  Lists the provider modules with a live data source.

  A provider whose metadata says `live: false` (a generated stub) answers every search with
  no records, so default fan-outs such as `Sig.OSINT.Coordinator.search/2` with
  `providers: :all` leave it out. A caller that names a provider still reaches it.
  """
  def live_providers do
    ProviderRegistry.list_providers()
    |> Enum.reject(&(Map.get(&1.metadata, :live) == false))
    |> Enum.map(& &1.module)
    |> Enum.filter(&provider_module_exists?/1)
  end

  @doc """
  Gets provider information for a specific provider.

  ## Parameters

  * `provider` - Provider module or atom ID

  ## Returns

  * `{:ok, provider_info}` - Provider metadata
  * `{:error, reason}` - If provider not found or unavailable
  """
  def get_provider_info(provider) when is_atom(provider) do
    if provider_exists?(provider) do
      {:ok, provider.provider_info()}
    else
      {:error, :provider_not_found}
    end
  end

  @doc """
  Checks if a provider module exists and is available.

  ## Parameters

  * `provider` - Provider module atom

  ## Returns

  * `true` if provider exists and is loadable
  * `false` otherwise
  """
  def provider_exists?(provider) when is_atom(provider) do
    provider_module_exists?(provider)
  end

  @doc """
  Searches a specific provider.

  ## Parameters

  * `provider` - Provider module atom
  * `query` - Search query
  * `opts` - Search options

  ## Returns

  * `{:ok, results}` - Search results
  * `{:error, reason}` - Error information
  """
  def search(provider, query, opts \\ []) do
    if provider_exists?(provider) do
      provider.search(query, opts)
    else
      {:error, :provider_not_found}
    end
  end

  @doc """
  Checks if a provider supports a specific search type.

  ## Parameters

  * `provider` - Provider module atom
  * `search_type` - Search type (:entity, :document, :relationship, :all)

  ## Returns

  * `true` if provider supports the search type
  * `false` otherwise
  """
  def supports_search_type?(provider, search_type) do
    case get_provider_info(provider) do
      {:ok, info} ->
        data_types = Map.get(info, :data_types, [:entity, :document, :relationship])
        search_type == :all or search_type in data_types

      {:error, _} ->
        false
    end
  end

  @doc """
  Checks if a provider is a primary source.

  ## Parameters

  * `provider` - Provider module atom

  ## Returns

  * `true` if provider is primary
  * `false` otherwise
  """
  def is_primary?(provider) do
    case get_provider_info(provider) do
      {:ok, info} -> Map.get(info, :primary, false)
      {:error, _} -> false
    end
  end

  @doc """
  Gets the priority of a provider.

  ## Parameters

  * `provider` - Provider module atom

  ## Returns

  * Integer priority (1-10) or 1 if not found
  """
  def get_priority(provider) do
    case get_provider_info(provider) do
      {:ok, info} -> Map.get(info, :priority, 1)
      {:error, _} -> 1
    end
  end

  @doc """
  Gets the reliability score of a provider.

  ## Parameters

  * `provider` - Provider module atom

  ## Returns

  * Float reliability score (0.0-1.0) or 0.5 if not found
  """
  def get_reliability(provider) do
    case get_provider_info(provider) do
      {:ok, info} -> Map.get(info, :reliability, 0.5)
      {:error, _} -> 0.5
    end
  end

  @doc """
  Filters providers by country.

  ## Parameters

  * `country` - ISO country code string

  ## Returns

  * List of provider modules for the specified country
  """
  def providers_by_country(country) do
    # Every listed provider exposes provider_info/0 (list_providers/0)
    Enum.filter(list_providers(), &(Map.get(&1.provider_info(), :country) == country))
  end

  @doc """
  Filters providers by feature.

  ## Parameters

  * `feature` - Feature atom

  ## Returns

  * List of provider modules supporting the specified feature
  """
  def providers_by_feature(feature) do
    # Every listed provider exposes provider_info/0 (list_providers/0)
    Enum.filter(list_providers(), &(feature in Map.get(&1.provider_info(), :features, [])))
  end

  @doc """
  Gets all primary providers.

  ## Returns

  * List of primary provider modules
  """
  def primary_providers do
    list_providers()
    |> Enum.filter(&is_primary?/1)
  end

  @doc """
  Gets providers sorted by priority (highest first).

  ## Returns

  * List of provider modules sorted by priority
  """
  def providers_by_priority do
    list_providers()
    |> Enum.sort_by(&get_priority/1, :desc)
  end

  @doc """
  Gets providers with reliability above the given threshold.

  ## Parameters

  * `min_reliability` - Minimum reliability score (0.0-1.0)

  ## Returns

  * List of provider modules meeting the reliability threshold
  """
  def providers_by_reliability(min_reliability) do
    list_providers()
    |> Enum.filter(fn provider ->
      get_reliability(provider) >= min_reliability
    end)
  end

  # Private functions

  # Check if a provider module exists and can be loaded (neither call raises for an atom)
  defp provider_module_exists?(module) when is_atom(module) do
    Code.ensure_loaded?(module) and function_exported?(module, :provider_info, 0)
  end
end
