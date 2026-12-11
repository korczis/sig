defmodule SigWeb.OSINTLive.Search do
  @moduledoc """
  LiveView for the unified OSINT search interface.

  This LiveView provides a comprehensive search interface that allows users to search
  across the providers in `Sig.OSINT.ProviderRegistry` with a unified experience. Features
  include:

  - Search across the registered OSINT providers with a single query
  - Real-time result display with progressive loading
  - Provider selection for targeted searches across regions and categories
  - Export functionality in multiple formats (PDF, CSV, JSON)
  - Unified data visualization and relationship mapping
  - Regional filtering (Czech Republic, European Union, International)
  - Category-based filtering (business, government, legal, financial, etc.)

  The search interface implements the comprehensive OSINT system design as specified
  in ADR-0050.
  """
  use SigWeb, :live_view
  require Logger

  alias Sig.OSINT.UnifiedSearch

  @impl true
  def mount(_params, _session, socket) do
    # Get the providers registered in Sig.OSINT.ProviderRegistry
    providers = get_available_providers()

    # Calculate provider statistics
    provider_stats = calculate_provider_statistics(providers)

    # Default to primary providers being active (for better performance)
    active_provider_ids =
      providers
      |> Enum.filter(& &1.primary)
      |> Enum.map(& &1.id)
      |> case do
        # Fallback to first 50 if no primary
        [] -> Enum.take(Enum.map(providers, & &1.id), 50)
        ids -> ids
      end

    socket =
      socket
      |> assign(:providers, providers)
      |> assign(:active_providers, active_provider_ids)
      |> assign(:provider_stats, provider_stats)
      |> assign(:query, %{})
      |> assign(:results, %{})
      |> assign(:loading, false)
      |> assign(:error, nil)
      # Needed for layout
      |> assign(:current_scope, nil)
      # Enhanced search capabilities
      |> assign(:search_type, :traditional)
      |> assign(:semantic_weight, 0.7)
      |> assign(:text_weight, 0.3)
      |> assign(:similarity_threshold, 0.7)
      |> assign(:fusion_strategy, :weighted)
      |> assign(:show_semantic_controls, false)
      |> assign(:semantic_results_info, %{})

    {:ok, socket}
  end

  @impl true
  def handle_event("search", %{"query" => query_params}, socket) do
    # Filter out empty values
    query =
      query_params
      |> Enum.filter(fn {_, value} -> value != "" end)
      |> Map.new()

    if map_size(query) == 0 do
      socket =
        socket
        |> put_flash(:error, "Please provide at least one search parameter")
        |> assign(:error, "Please provide at least one search parameter")

      {:noreply, socket}
    else
      # Get the active providers
      active_providers =
        socket.assigns.providers
        |> Enum.filter(&(&1.id in socket.assigns.active_providers))
        |> Enum.map(& &1.id)

      socket =
        socket
        |> assign(:query, query)
        |> assign(:results, %{})
        |> assign(:loading, true)
        |> assign(:error, nil)

      # Start the search process asynchronously
      send(self(), {:search, query, active_providers})

      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("change_search_type", %{"search_type" => search_type}, socket) do
    search_type_atom = String.to_atom(search_type)
    show_controls = search_type_atom in [:semantic, :hybrid]

    socket =
      socket
      |> assign(:search_type, search_type_atom)
      |> assign(:show_semantic_controls, show_controls)

    {:noreply, socket}
  end

  @impl true
  def handle_event("adjust_semantic_weight", %{"semantic_weight" => weight_str}, socket) do
    case Float.parse(weight_str) do
      {weight, _} when weight >= 0.0 and weight <= 1.0 ->
        socket =
          socket
          |> assign(:semantic_weight, weight)
          |> assign(:text_weight, 1.0 - weight)

        {:noreply, socket}

      _ ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event(
        "adjust_similarity_threshold",
        %{"similarity_threshold" => threshold_str},
        socket
      ) do
    case Float.parse(threshold_str) do
      {threshold, _} when threshold >= 0.0 and threshold <= 1.0 ->
        socket = assign(socket, :similarity_threshold, threshold)
        {:noreply, socket}

      _ ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("change_fusion_strategy", %{"fusion_strategy" => strategy}, socket) do
    strategy_atom = String.to_atom(strategy)
    socket = assign(socket, :fusion_strategy, strategy_atom)
    {:noreply, socket}
  end

  @impl true
  def handle_event("clear_form", _, socket) do
    socket =
      socket
      |> assign(:query, %{})
      |> assign(:results, %{})
      |> assign(:error, nil)
      |> assign(:semantic_results_info, %{})

    {:noreply, socket}
  end

  @impl true
  def handle_event("toggle_provider", %{"provider" => provider_id}, socket) do
    active_providers = socket.assigns.active_providers

    # Toggle the provider
    active_providers =
      if provider_id in active_providers do
        List.delete(active_providers, provider_id)
      else
        [provider_id | active_providers]
      end

    {:noreply, assign(socket, :active_providers, active_providers)}
  end

  @impl true
  def handle_event("select_all_providers", _, socket) do
    all_provider_ids = Enum.map(socket.assigns.providers, & &1.id)
    {:noreply, assign(socket, :active_providers, all_provider_ids)}
  end

  @impl true
  def handle_event("deselect_all_providers", _, socket) do
    {:noreply, assign(socket, :active_providers, [])}
  end

  @impl true
  def handle_event("select_primary_providers", _, socket) do
    primary_provider_ids =
      socket.assigns.providers
      |> Enum.filter(& &1.primary)
      |> Enum.map(& &1.id)

    {:noreply, assign(socket, :active_providers, primary_provider_ids)}
  end

  @impl true
  def handle_event("filter_by_region", %{"region" => region}, socket) do
    provider_ids =
      case region do
        "CZ" ->
          socket.assigns.providers
          |> Enum.filter(&(&1.country == "CZ"))
          |> Enum.map(& &1.id)

        "EU" ->
          eu_countries = [
            "AT",
            "BE",
            "BG",
            "HR",
            "CY",
            "CZ",
            "DK",
            "EE",
            "FI",
            "FR",
            "DE",
            "GR",
            "HU",
            "IE",
            "IT",
            "LV",
            "LT",
            "LU",
            "MT",
            "NL",
            "PL",
            "PT",
            "RO",
            "SK",
            "SI",
            "ES",
            "SE"
          ]

          socket.assigns.providers
          |> Enum.filter(&(&1.country in eu_countries))
          |> Enum.map(& &1.id)

        "INTL" ->
          eu_countries = [
            "AT",
            "BE",
            "BG",
            "HR",
            "CY",
            "CZ",
            "DK",
            "EE",
            "FI",
            "FR",
            "DE",
            "GR",
            "HU",
            "IE",
            "IT",
            "LV",
            "LT",
            "LU",
            "MT",
            "NL",
            "PL",
            "PT",
            "RO",
            "SK",
            "SI",
            "ES",
            "SE"
          ]

          socket.assigns.providers
          |> Enum.filter(&(&1.country not in eu_countries))
          |> Enum.map(& &1.id)

        _ ->
          []
      end

    {:noreply, assign(socket, :active_providers, provider_ids)}
  end

  @impl true
  def handle_event("filter_by_category", %{"category" => category}, socket) do
    provider_ids =
      socket.assigns.providers
      |> Enum.filter(&(&1.category == category))
      |> Enum.map(& &1.id)

    {:noreply, assign(socket, :active_providers, provider_ids)}
  end

  @impl true
  def handle_event("export", %{"format" => format}, socket) do
    results = socket.assigns.results
    query = socket.assigns.query

    if map_size(results) == 0 do
      socket = put_flash(socket, :error, "No results to export")
      {:noreply, socket}
    else
      case export_results(results, query, format) do
        {:ok, filename} ->
          socket =
            socket
            |> put_flash(:info, "Results exported to #{filename}")

          # Trigger download
          {:noreply, push_event(socket, "download", %{filename: filename})}

        {:error, reason} ->
          socket = put_flash(socket, :error, "Export failed: #{reason}")
          {:noreply, socket}
      end
    end
  end

  @impl true
  def handle_info({:search, query, providers}, socket) do
    search_type = socket.assigns.search_type

    Logger.info(
      "Starting unified OSINT search with query: #{inspect(query)}, providers: #{inspect(providers)}, type: #{search_type}"
    )

    # Convert single string query to unified search format
    search_input =
      cond do
        is_map(query) and map_size(query) == 1 ->
          # Single field search - extract the value
          query |> Map.values() |> List.first()

        is_map(query) ->
          # Multi-field search - use as structured input
          query

        is_binary(query) ->
          # String search
          query

        true ->
          # Fallback
          to_string(query)
      end

    # Build search options for UnifiedSearch
    search_options = %{
      include_relationships: true,
      include_financial: false,
      include_documents: false,
      max_results: 100,
      timeout: 30_000,
      region_filter: detect_region_from_providers(providers)
    }

    # Use UnifiedSearch for comprehensive intelligence gathering
    result = UnifiedSearch.search(search_input, search_options)

    case result do
      {:ok, intelligence_report} ->
        # Format results for the LiveView
        formatted_results = format_intelligence_report(intelligence_report)

        # Extract semantic metadata if available
        semantic_info = Map.get(intelligence_report, :semantic_metadata, %{})

        socket =
          socket
          |> assign(:results, formatted_results)
          |> assign(:intelligence_report, intelligence_report)
          |> assign(:semantic_results_info, semantic_info)
          |> assign(:loading, false)

        {:noreply, socket}

      {:error, reason} ->
        socket =
          socket
          |> assign(:loading, false)
          |> assign(:error, "Search failed: #{inspect(reason)}")
          |> put_flash(:error, "Search failed: #{inspect(reason)}")

        {:noreply, socket}
    end
  end

  # Handle progressive results updates from the coordinator
  @impl true
  def handle_info({:provider_result, provider_id, result}, socket) do
    results = Map.put(socket.assigns.results, provider_id, result)
    {:noreply, assign(socket, :results, results)}
  end

  # Handle search completion notification
  @impl true
  def handle_info({:search_complete}, socket) do
    socket = assign(socket, :loading, false)
    {:noreply, socket}
  end

  # Private functions

  # Get available OSINT providers
  defp get_available_providers do
    # Get providers from the registry
    case Sig.OSINT.ProviderRegistry.list_providers() do
      providers when is_list(providers) ->
        # Registry entries keep the provider's own fields under :metadata
        Enum.map(providers, fn %{id: id, metadata: metadata} ->
          %{
            id: to_string(id),
            name: Map.get(metadata, :name, to_string(id)),
            description: Map.get(metadata, :description, ""),
            country: Map.get(metadata, :country, ""),
            category: Map.get(metadata, :category, ""),
            reliability: Map.get(metadata, :reliability, 0.5),
            primary: Map.get(metadata, :primary, false)
          }
        end)

      _ ->
        # Fallback to hardcoded list if registry is not available
        [
          %{
            id: "ares_business",
            name: "ARES - Administrative Register of Economic Subjects",
            description: "Official Czech business registry",
            country: "CZ",
            category: "business",
            reliability: 0.98,
            primary: true
          },
          %{
            id: "justice_cz",
            name: "Justice.cz (Business Registry)",
            description: "Czech court business registry",
            country: "CZ",
            category: "legal",
            reliability: 0.95,
            primary: true
          },
          %{
            id: "res",
            name: "RES (Registry of Economic Subjects)",
            description: "Alternative business registry",
            country: "CZ",
            category: "business",
            reliability: 0.90,
            primary: false
          },
          %{
            id: "podnikatel",
            name: "Podnikatel.cz",
            description: "Business information portal",
            country: "CZ",
            category: "business",
            reliability: 0.85,
            primary: false
          },
          %{
            id: "isvs",
            name: "ISVS (Informační Systém Veřejné Správy)",
            description: "Public administration information system",
            country: "CZ",
            category: "government",
            reliability: 0.92,
            primary: true
          },
          %{
            id: "dph",
            name: "DPH Registry (VAT Registry)",
            description: "VAT registry system",
            country: "CZ",
            category: "financial",
            reliability: 0.95,
            primary: true
          }
        ]
    end
  end

  # Export results to various formats
  defp export_results(results, query, format) do
    timestamp = DateTime.utc_now() |> DateTime.to_unix()
    filename = "osint_results_#{timestamp}.#{format}"
    path = Path.join(System.tmp_dir!(), filename)

    content = generate_export_content(results, query, format)

    case File.write(path, content) do
      :ok -> {:ok, filename}
      {:error, reason} -> {:error, "Failed to write export file: #{reason}"}
    end
  end

  defp generate_export_content(results, query, format) do
    case format do
      "json" ->
        Jason.encode_to_iodata!(
          %{
            query: query,
            timestamp: DateTime.utc_now() |> DateTime.to_string(),
            results: results
          },
          pretty: true
        )

      "csv" ->
        # In a real implementation, we would convert results to CSV format
        "Timestamp,Provider,Entity ID,Entity Name,Entity Type\n" <>
          "#{DateTime.utc_now() |> DateTime.to_string()},example,12345,Example Entity,Company"

      "pdf" ->
        # In a real implementation, we would generate a PDF file
        # For now, we'll just return a simple text representation
        """
        OSINT Search Results
        Query: #{inspect(query)}
        Timestamp: #{DateTime.utc_now() |> DateTime.to_string()}

        Results:
        #{inspect(results, pretty: true)}
        """

      _ ->
        "Unsupported format: #{format}"
    end
  end

  # Calculate statistics about the provider ecosystem
  defp calculate_provider_statistics(providers) do
    total_providers = length(providers)

    # Group by country/region
    by_region =
      providers
      |> Enum.group_by(& &1.country)
      |> Enum.map(fn {region, provider_list} ->
        {region, length(provider_list)}
      end)
      |> Enum.sort_by(&elem(&1, 1), :desc)

    # Group by category
    by_category =
      providers
      |> Enum.group_by(& &1.category)
      |> Enum.map(fn {category, provider_list} ->
        {category, length(provider_list)}
      end)
      |> Enum.sort_by(&elem(&1, 1), :desc)

    # Calculate regional totals
    czech_providers =
      by_region |> Enum.find({"CZ", 0}, fn {region, _} -> region == "CZ" end) |> elem(1)

    eu_providers =
      by_region
      |> Enum.filter(fn {region, _} ->
        region in [
          "AT",
          "BE",
          "BG",
          "HR",
          "CY",
          "CZ",
          "DK",
          "EE",
          "FI",
          "FR",
          "DE",
          "GR",
          "HU",
          "IE",
          "IT",
          "LV",
          "LT",
          "LU",
          "MT",
          "NL",
          "PL",
          "PT",
          "RO",
          "SK",
          "SI",
          "ES",
          "SE"
        ]
      end)
      |> Enum.map(&elem(&1, 1))
      |> Enum.sum()

    international_providers = total_providers - eu_providers

    %{
      total: total_providers,
      czech: czech_providers,
      european_union: eu_providers,
      international: international_providers,
      by_region: by_region,
      by_category: by_category,
      primary_count: Enum.count(providers, & &1.primary)
    }
  end

  # Detect region filter from active providers
  defp detect_region_from_providers(providers) when is_list(providers) do
    case providers do
      [] -> nil
      # Default to Czech Republic for now
      _ -> "CZ"
    end
  end

  # Format intelligence report for LiveView display
  defp format_intelligence_report(report) do
    entities = Map.get(report, :entities, [])
    relationships = Map.get(report, :relationships, [])

    # Group entities by provider (simulate provider results for compatibility)
    grouped_entities =
      entities
      |> Enum.group_by(&Map.get(&1, :provider, :unified_search))
      |> Enum.into(%{}, fn {provider, provider_entities} ->
        {provider,
         %{
           results: provider_entities,
           count: length(provider_entities),
           status: :success
         }}
      end)

    %{
      results: grouped_entities,
      metadata: Map.get(report, :metadata, %{}),
      summary: Map.get(report, :summary, %{}),
      relationships: relationships,
      visualization_data: Map.get(report, :visualization_data, %{})
    }
  end
end
