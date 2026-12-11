defmodule Sig.OSINT.UnifiedSearch do
  @moduledoc """
  Unified OSINT search interface implementing ADR-0050 requirements.

  This module provides a simple, user-friendly interface that accepts basic inputs
  (name, address, ID) and returns comprehensive intelligence reports by coordinating
  searches across all available OSINT providers.

  ## Features

  - Simple input interface (name, address, ID)
  - Automatic provider selection based on input type
  - Parallel searches across multiple sources
  - Result aggregation and deduplication
  - Comprehensive intelligence reporting
  - Entity relationship visualization support
  - Export capabilities (PDF, CSV, JSON)

  ## Usage

      # Simple search by name
      {:ok, report} = UnifiedSearch.search("ČEZ")

      # Search by Czech company ID (IČO)
      {:ok, report} = UnifiedSearch.search("45274649")

      # Advanced search with multiple parameters
      {:ok, report} = UnifiedSearch.search(%{
        name: "ČEZ",
        address: "Prague",
        country: "CZ"
      })

      # Search with specific options
      {:ok, report} = UnifiedSearch.search("ČEZ", %{
        include_relationships: true,
        include_financial: true,
        export_format: :json
      })
  """

  require Logger
  alias Sig.OSINT.{Coordinator, ProviderRegistry}

  @type search_input :: String.t() | map()
  @type search_options :: %{
          optional(:include_relationships) => boolean(),
          optional(:include_financial) => boolean(),
          optional(:include_documents) => boolean(),
          optional(:max_results) => non_neg_integer(),
          optional(:timeout) => non_neg_integer(),
          optional(:export_format) => :json | :csv | :pdf,
          optional(:language) => String.t(),
          optional(:region_filter) => String.t()
        }

  @type intelligence_report :: %{
          query: search_input(),
          entities: [map()],
          relationships: [map()],
          documents: [map()],
          summary: map(),
          metadata: map(),
          visualization_data: map()
        }

  @doc """
  Performs a unified OSINT search with automatic provider selection.

  This is the main entry point for OSINT searches. It automatically determines
  the best providers to use based on the input type and coordinates parallel
  searches across multiple sources.

  ## Parameters

  - `input`: Search input (string or map with search parameters)
  - `options`: Optional search configuration

  ## Returns

  - `{:ok, intelligence_report}` on success
  - `{:error, reason}` on failure
  """
  @spec search(search_input(), search_options()) ::
          {:ok, intelligence_report()} | {:error, any()}
  def search(input, options \\ %{})

  def search(input, options) when is_binary(input) do
    Logger.info("Unified OSINT search: #{input}")

    # Detect input type and normalize
    normalized_query = detect_and_normalize_input(input)

    # Select appropriate providers
    providers = select_providers_for_query(normalized_query)

    # Execute coordinated search
    execute_unified_search(normalized_query, providers, options)
  end

  def search(input, options) when is_map(input) do
    Logger.info("Unified OSINT search with structured input: #{inspect(input)}")

    # Validate and normalize structured input
    case normalize_structured_input(input) do
      {:ok, normalized_query} ->
        providers = select_providers_for_query(normalized_query)
        execute_unified_search(normalized_query, providers, options)

      {:error, reason} ->
        {:error, "Invalid search input: #{reason}"}
    end
  end

  @doc """
  Performs a quick search for immediate results.

  Returns the first meaningful results found across providers,
  useful for real-time search suggestions and quick lookups.
  """
  @spec quick_search(search_input()) :: {:ok, [map()]} | {:error, any()}
  def quick_search(input) do
    search(input, %{max_results: 10, timeout: 5_000})
    |> case do
      {:ok, report} -> {:ok, Enum.take(report.entities, 10)}
      error -> error
    end
  end

  @doc """
  Performs a comprehensive investigation for detailed analysis.

  Includes relationships, financial data, documents, and cross-referencing
  across all available sources. Suitable for detailed investigations.
  """
  @spec investigate(search_input()) :: {:ok, intelligence_report()} | {:error, any()}
  def investigate(input) do
    options = %{
      include_relationships: true,
      include_financial: true,
      include_documents: true,
      max_results: 1000,
      timeout: 60_000
    }

    search(input, options)
  end

  @doc """
  Gets available providers for a specific region or category.
  """
  @spec get_available_providers(String.t() | nil, String.t() | nil) :: [map()]
  def get_available_providers(region \\ nil, category \\ nil) do
    providers = ProviderRegistry.list_providers()

    providers
    |> filter_by_region(region)
    |> filter_by_category(category)
    |> Enum.map(&extract_provider_summary/1)
  end

  # Private implementation functions

  defp detect_and_normalize_input(input) when is_binary(input) do
    cond do
      # Czech IČO (8 digits)
      String.match?(input, ~r/^\d{8}$/) ->
        %{type: :ico, value: input, region: "CZ"}

      # Czech DIČ (CZ followed by 8-10 digits)
      String.match?(input, ~r/^CZ\d{8,10}$/) ->
        %{type: :dic, value: input, region: "CZ"}

      # Email address
      String.match?(input, ~r/^[^@]+@[^@]+\.[^@]+$/) ->
        %{type: :email, value: input}

      # URL
      String.match?(input, ~r/^https?:\/\//) ->
        %{type: :url, value: input}

      # Phone number (basic detection)
      String.match?(input, ~r/^\+?[\d\s\-\(\)]{7,}$/) ->
        %{type: :phone, value: input}

      # Address (contains street indicators)
      String.match?(input, ~r/\b(street|st|avenue|ave|road|rd|boulevard|blvd|ulice|náměstí)\b/i) ->
        %{type: :address, value: input}

      # Default to name search
      true ->
        %{type: :name, value: input}
    end
  end

  defp normalize_structured_input(input) when is_map(input) do
    required_fields = [:name, :ico, :dic, :address, :email, :phone]

    if Enum.any?(required_fields, &Map.has_key?(input, &1)) do
      {:ok, Map.put(input, :type, :structured)}
    else
      {:error, "At least one search field must be provided"}
    end
  end

  defp select_providers_for_query(%{region: "CZ"}) do
    # Czech-specific providers
    ProviderRegistry.find_providers_by_region("czech_republic")
  end

  defp select_providers_for_query(%{type: :ico}) do
    # Providers that support Czech IČO lookup
    ProviderRegistry.list_providers()
    |> Enum.filter(fn provider ->
      :ico_search in Map.get(provider.metadata, :features, [])
    end)
  end

  defp select_providers_for_query(%{type: :email}) do
    # Providers that support email-based search
    ProviderRegistry.list_providers()
    |> Enum.filter(fn provider ->
      :email_search in Map.get(provider.metadata, :features, [])
    end)
  end

  defp select_providers_for_query(_query) do
    # Default: use all available providers
    ProviderRegistry.list_providers()
  end

  defp execute_unified_search(query, providers, options) do
    start_time = System.monotonic_time(:millisecond)

    # The selection is a default fan-out: providers without a live data source are left out
    providers = Enum.reject(providers, &(Map.get(&1.metadata, :live) == false))

    # Prepare search options for coordinator
    search_opts = [
      strategy: :all,
      timeout: Map.get(options, :timeout, 30_000),
      max_results_per_provider: Map.get(options, :max_results, 100),
      # The coordinator calls provider modules; the registry knows them by id
      providers: Enum.map(providers, & &1.module)
    ]

    provider_ids = Map.new(providers, &{&1.module, &1.id})

    # Execute coordinated search
    case Coordinator.search(search_value(query), search_opts) do
      {:ok, search_results} ->
        # Enhance results with additional data if requested
        enhanced_results = enhance_search_results(search_results, options, provider_ids)

        # Generate intelligence report
        report = generate_intelligence_report(query, enhanced_results, options, start_time)

        {:ok, report}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # A detected input searches for its value, a structured input for its fields
  defp search_value(%{value: value}), do: value
  defp search_value(query), do: Map.delete(query, :type)

  defp enhance_search_results(results, options, provider_ids) do
    entities = extract_entities_from_results(results)

    # Enhance with relationships if requested
    entities =
      if Map.get(options, :include_relationships, false) do
        add_relationship_data(entities, provider_ids)
      else
        entities
      end

    # Enhance with financial data if requested
    entities =
      if Map.get(options, :include_financial, false) do
        add_financial_data(entities)
      else
        entities
      end

    # Enhance with documents if requested
    entities =
      if Map.get(options, :include_documents, false) do
        add_document_data(entities)
      else
        entities
      end

    Map.put(results, :entities, entities)
  end

  # The coordinator merges the results of every provider into one list
  defp extract_entities_from_results(results) do
    results
    |> Map.get(:results, [])
    |> deduplicate_entities()
  end

  defp deduplicate_entities(entities) do
    # Simple deduplication by IČO or name
    entities
    |> Enum.uniq_by(fn entity ->
      Map.get(entity, :ico) || Map.get(entity, :name) || Map.get(entity, :id)
    end)
  end

  defp add_relationship_data(entities, provider_ids) do
    Enum.map(entities, fn entity ->
      case get_entity_relationships(entity, provider_ids) do
        {:ok, relationships} ->
          Map.put(entity, :relationships, relationships)

        {:error, _} ->
          entity
      end
    end)
  end

  defp add_financial_data(entities) do
    Enum.map(entities, fn entity ->
      {:ok, financial} = get_entity_financial_data(entity)
      Map.put(entity, :financial, financial)
    end)
  end

  defp add_document_data(entities) do
    Enum.map(entities, fn entity ->
      {:ok, documents} = get_entity_documents(entity)
      Map.put(entity, :documents, documents)
    end)
  end

  defp get_entity_relationships(entity, provider_ids) do
    entity_id = Map.get(entity, :ico) || Map.get(entity, :id)
    # The coordinator marks each result with the provider module that found it
    provider_id = Map.get(provider_ids, Map.get(entity, :__provider__))

    if entity_id && provider_id do
      # Ask the provider that found the entity for its details
      case ProviderRegistry.execute_get_entity(provider_id, entity_id, []) do
        {:ok, detailed_entity} ->
          {:ok, Map.get(detailed_entity, :relationships, [])}

        {:error, reason} ->
          {:error, reason}
      end
    else
      {:ok, []}
    end
  end

  defp get_entity_financial_data(_entity) do
    # Placeholder for financial data enhancement
    {:ok,
     %{
       revenue: nil,
       employees: nil,
       credit_rating: nil
     }}
  end

  defp get_entity_documents(_entity) do
    # Placeholder for document enhancement
    {:ok, []}
  end

  defp generate_intelligence_report(query, results, options, start_time) do
    end_time = System.monotonic_time(:millisecond)
    execution_time = end_time - start_time

    entities = Map.get(results, :entities, [])
    relationships = extract_all_relationships(entities)
    documents = extract_all_documents(entities)

    %{
      query: query,
      entities: entities,
      relationships: relationships,
      documents: documents,
      summary: generate_summary(entities, relationships),
      metadata: %{
        execution_time_ms: execution_time,
        total_entities: length(entities),
        total_relationships: length(relationships),
        total_documents: length(documents),
        providers_queried: Map.get(results, :metadata, %{}) |> Map.get(:provider_count, 0),
        timestamp: DateTime.utc_now(),
        search_options: options
      },
      visualization_data: generate_visualization_data(entities, relationships)
    }
  end

  defp extract_all_relationships(entities) do
    entities
    |> Enum.flat_map(&Map.get(&1, :relationships, []))
    |> Enum.uniq_by(&Map.get(&1, :id))
  end

  defp extract_all_documents(entities) do
    entities
    |> Enum.flat_map(&Map.get(&1, :documents, []))
    |> Enum.uniq_by(&Map.get(&1, :id))
  end

  defp generate_summary(entities, relationships) do
    entity_types = entities |> Enum.map(&Map.get(&1, :type)) |> Enum.frequencies()

    relationship_types =
      relationships |> Enum.map(&Map.get(&1, :relationship_type)) |> Enum.frequencies()

    %{
      total_entities: length(entities),
      entity_types: entity_types,
      total_relationships: length(relationships),
      relationship_types: relationship_types,
      key_findings: generate_key_findings(entities, relationships)
    }
  end

  defp generate_key_findings(entities, relationships) do
    findings = []

    # Add findings based on entity analysis
    findings =
      if length(entities) > 10 do
        ["Large number of related entities found (#{length(entities)})" | findings]
      else
        findings
      end

    # Add findings based on relationship analysis
    findings =
      if length(relationships) > 5 do
        [
          "Complex relationship network identified (#{length(relationships)} connections)"
          | findings
        ]
      else
        findings
      end

    findings
  end

  defp generate_visualization_data(entities, relationships) do
    # Generate data suitable for network visualization
    nodes =
      Enum.map(entities, fn entity ->
        %{
          id: Map.get(entity, :ico) || Map.get(entity, :id),
          label: Map.get(entity, :name),
          type: Map.get(entity, :type, :unknown),
          size: calculate_node_size(entity),
          color: determine_node_color(entity)
        }
      end)

    edges =
      Enum.map(relationships, fn rel ->
        %{
          from: Map.get(rel, :from_entity),
          to: Map.get(rel, :to_entity),
          type: Map.get(rel, :relationship_type),
          weight: Map.get(rel, :strength, 1.0),
          label: format_relationship_label(rel)
        }
      end)

    %{
      nodes: nodes,
      edges: edges,
      layout: "force-directed",
      metrics: %{
        node_count: length(nodes),
        edge_count: length(edges),
        density: calculate_network_density(nodes, edges)
      }
    }
  end

  defp calculate_node_size(entity) do
    # Size based on entity importance/connectivity
    base_size = 10
    relationship_count = length(Map.get(entity, :relationships, []))
    base_size + min(relationship_count * 2, 20)
  end

  defp determine_node_color(entity) do
    case Map.get(entity, :type) do
      :company -> "#2E86C1"
      :person -> "#28B463"
      :government -> "#F39C12"
      _ -> "#85929E"
    end
  end

  defp format_relationship_label(relationship) do
    case Map.get(relationship, :relationship_type) do
      :ownership -> "owns"
      :management -> "manages"
      :subsidiary -> "subsidiary of"
      _ -> "related to"
    end
  end

  defp calculate_network_density(nodes, edges) do
    n = length(nodes)

    if n > 1 do
      max_edges = n * (n - 1) / 2
      length(edges) / max_edges
    else
      0.0
    end
  end

  defp filter_by_region(providers, nil), do: providers

  defp filter_by_region(providers, region) do
    Enum.filter(providers, &(Map.get(&1.metadata, :region) == region))
  end

  defp filter_by_category(providers, nil), do: providers

  defp filter_by_category(providers, category) do
    Enum.filter(providers, &(Map.get(&1.metadata, :category) == String.to_atom(category)))
  end

  defp extract_provider_summary(provider) do
    %{
      id: provider.id,
      name: Map.get(provider.metadata, :name),
      region: Map.get(provider.metadata, :region),
      category: Map.get(provider.metadata, :category),
      features: Map.get(provider.metadata, :features, []),
      reliability: Map.get(provider.metadata, :reliability, 0.0)
    }
  end
end
