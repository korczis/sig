defmodule Sig.OSINT.ProviderAdapter do
  @moduledoc """
  Adapter to unify different provider behavior interfaces.

  This module provides a unified interface to work with providers that implement
  either the `Sig.OSINT.Provider` behavior or the `Sig.OSINT.Behaviour` interface.

  This ensures compatibility across all providers regardless of which behavior
  contract they implement, following the principle outlined in ADR-0025.
  """

  require Logger

  @doc """
  Adapts a provider module to the unified interface.

  This function detects which behavior the provider implements and creates
  a unified adapter interface.
  """
  def adapt_provider(provider_module) do
    cond do
      implements_provider_behavior?(provider_module) ->
        {:ok, {:provider, provider_module}}

      implements_behaviour_interface?(provider_module) ->
        {:ok, {:behaviour, provider_module}}

      true ->
        {:error, :unsupported_interface}
    end
  end

  @doc """
  Gets provider information from any supported provider.
  """
  def get_provider_info({:provider, module}), do: module.provider_info()

  def get_provider_info({:behaviour, module}) do
    metadata = module.metadata()

    # Convert behaviour metadata to provider_info format
    %{
      id: extract_provider_id(module),
      name: Map.get(metadata, :name, format_provider_name(module)),
      description: Map.get(metadata, :description, ""),
      # Default for Czech providers
      country: "CZ",
      region: "Central Europe",
      category: :general,
      subcategory: nil,
      url: Map.get(metadata, :url),
      api_url: Map.get(metadata, :url),
      language: "cs",
      data_types: [:entity],
      entity_types: [:general],
      primary: false,
      priority: 5,
      reliability: 0.8,
      source_type: :government,
      features: [:entity_search],
      authentication: :none,
      cost: :free,
      rate_limits: Map.get(metadata, :rate_limits, %{})
    }
    # Whether results come from a live source, when the provider says so
    |> Map.merge(Map.take(metadata, [:live]))
  end

  @doc """
  Performs a search using any supported provider.
  """
  def search({:provider, module}, query, opts) do
    module.search(query, opts)
  end

  def search({:behaviour, module}, query, _opts) when is_binary(query) do
    # Convert string query to map for behaviour interface
    normalized_query = %{name: query}
    module.search(normalized_query)
  end

  def search({:behaviour, module}, query, _opts) when is_map(query) do
    module.search(query)
  end

  @doc """
  Gets entity details using any supported provider.
  """
  def get_entity({:provider, module}, entity_id, opts) do
    module.get_entity(entity_id, opts)
  end

  def get_entity({:behaviour, module}, entity_id, _opts) do
    module.get_by_id(entity_id)
  end

  @doc """
  Gets entity documents using any supported provider.
  """
  def get_documents({:provider, module}, entity_id, opts) do
    module.get_documents(entity_id, opts)
  end

  def get_documents({:behaviour, _module}, _entity_id, _opts) do
    # Behaviour interface doesn't support documents, return empty list
    {:ok, []}
  end

  @doc """
  Gets entity relationships using any supported provider.
  """
  def get_relationships({:provider, module}, entity_id, opts) do
    module.get_relationships(entity_id, opts)
  end

  def get_relationships({:behaviour, _module}, _entity_id, _opts) do
    # Behaviour interface doesn't support relationships, return empty list
    {:ok, []}
  end

  # Private helper functions

  defp implements_provider_behavior?(module) do
    function_exported?(module, :provider_info, 0) and
      function_exported?(module, :search, 2) and
      function_exported?(module, :get_entity, 2) and
      function_exported?(module, :get_documents, 2) and
      function_exported?(module, :get_relationships, 2)
  end

  defp implements_behaviour_interface?(module) do
    function_exported?(module, :search, 1) and
      function_exported?(module, :get_by_id, 1) and
      function_exported?(module, :metadata, 0)
  end

  defp extract_provider_id(module) do
    module
    |> to_string()
    |> String.replace("Elixir.Sig.OSINT.Providers.", "")
    |> Macro.underscore()
    |> String.to_atom()
  end

  defp format_provider_name(module) do
    module
    |> extract_provider_id()
    |> Atom.to_string()
    |> String.split(".")
    |> Enum.map(&String.replace(&1, "_", " "))
    |> Enum.map(&String.capitalize/1)
    |> Enum.join(" ")
  end
end
