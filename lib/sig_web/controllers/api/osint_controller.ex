defmodule SigWeb.API.OSINTController do
  use SigWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias Sig.OSINT.{Coordinator, ProviderRegistry}
  alias SigWeb.Schemas.API.OSINTSchemas

  require Logger

  tags(["OSINT"])

  operation(:list_providers,
    summary: "List OSINT Providers",
    description: "List all available OSINT providers with optional filtering",
    parameters: [
      region: [in: :query, type: :string, description: "Region the provider covers"],
      category: [in: :query, type: :string, description: "Provider category"],
      country: [in: :query, type: :string, description: "ISO country code"],
      data_type: [in: :query, type: :string, description: "Data type the provider returns"],
      primary: [in: :query, type: :boolean, description: "Only primary (or non-primary) ones"]
    ],
    responses: [
      ok: {"Providers list", "application/json", OSINTSchemas.ProvidersResponse},
      bad_request: {"Invalid parameters", "application/json", OSINTSchemas.ErrorResponse}
    ]
  )

  operation(:get_provider,
    summary: "Get Provider Details",
    description: "Get detailed information about a specific OSINT provider",
    responses: [
      ok: {"Provider details", "application/json", OSINTSchemas.ProviderDetail},
      not_found: {"Provider not found", "application/json", OSINTSchemas.ErrorResponse}
    ]
  )

  operation(:search,
    summary: "Search OSINT Providers",
    description: "Search across multiple OSINT providers for entities",
    request_body: {"Search request", "application/json", OSINTSchemas.SearchRequest},
    responses: [
      ok: {"Search results", "application/json", OSINTSchemas.SearchResponse},
      bad_request: {"Invalid search request", "application/json", OSINTSchemas.ErrorResponse},
      internal_server_error: {"Search error", "application/json", OSINTSchemas.ErrorResponse}
    ]
  )

  operation(:get_entity,
    summary: "Get Entity Details",
    description: "Get detailed information about a specific entity",
    responses: [
      ok: {"Entity details", "application/json", OSINTSchemas.EntityDetail},
      not_found: {"Entity not found", "application/json", OSINTSchemas.ErrorResponse},
      internal_server_error:
        {"Entity retrieval error", "application/json", OSINTSchemas.ErrorResponse}
    ]
  )

  operation(:get_entity_relationships,
    summary: "Get Entity Relationships",
    description: "Get relationships for a specific entity",
    responses: [
      ok: {"Entity relationships", "application/json", OSINTSchemas.RelationshipsResponse},
      not_found: {"Entity not found", "application/json", OSINTSchemas.ErrorResponse},
      internal_server_error:
        {"Relationships retrieval error", "application/json", OSINTSchemas.ErrorResponse}
    ]
  )

  operation(:get_entity_documents,
    summary: "Get Entity Documents",
    description: "Get documents associated with a specific entity",
    responses: [
      ok: {"Entity documents", "application/json", OSINTSchemas.DocumentsResponse},
      not_found: {"Entity not found", "application/json", OSINTSchemas.ErrorResponse},
      internal_server_error:
        {"Documents retrieval error", "application/json", OSINTSchemas.ErrorResponse}
    ]
  )

  @doc """
  GET /api/osint/providers

  List all available OSINT providers with filtering options.
  """
  def list_providers(conn, params) do
    Logger.info("API: Listing OSINT providers with params: #{inspect(params)}")

    providers = Enum.map(ProviderRegistry.list_providers(), &provider_fields/1)

    # Apply filters
    filtered_providers = apply_filters(providers, params)

    # Generate region statistics
    region_stats = generate_region_stats(providers)

    response = %{
      providers: format_providers(filtered_providers),
      total_count: length(providers),
      filtered_count: length(filtered_providers),
      regions: region_stats
    }

    conn
    |> put_resp_header("cache-control", "public, max-age=3600")
    |> json(response)
  end

  @doc """
  GET /api/osint/providers/:provider_id

  Get detailed information about a specific provider.
  """
  def get_provider(conn, %{"provider_id" => provider_id}) do
    Logger.info("API: Getting provider info for: #{provider_id}")

    case ProviderRegistry.get_provider_info(registry_key(provider_id)) do
      {:ok, provider_info} ->
        response = provider_info |> provider_fields() |> format_provider_detail()

        conn
        |> put_resp_header("cache-control", "public, max-age=1800")
        |> json(response)

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "provider_not_found", message: "Provider '#{provider_id}' not found"})

      {:error, reason} ->
        Logger.error("Failed to get provider info for #{provider_id}: #{inspect(reason)}")

        conn
        |> put_status(:internal_server_error)
        |> json(%{error: "provider_error", message: "Failed to get provider information"})
    end
  end

  @doc """
  POST /api/osint/search

  Search across multiple OSINT providers.
  """
  def search(conn, params) do
    Logger.info("API: OSINT search with params: #{inspect(params)}")

    with {:ok, search_request} <- validate_search_request(params),
         {:ok, results} <- perform_search(search_request) do
      response = format_search_response(search_request, results)

      conn
      |> put_resp_header("cache-control", "no-cache")
      |> json(response)
    else
      {:error, :invalid_request, message} ->
        conn
        |> put_status(:bad_request)
        |> json(%{error: "invalid_request", message: message})

      {:error, reason} ->
        Logger.error("Search failed: #{inspect(reason)}")

        conn
        |> put_status(:internal_server_error)
        |> json(%{error: "search_error", message: "Search operation failed"})
    end
  end

  @doc """
  GET /api/osint/entity/:entity_id

  Get detailed information about a specific entity.
  """
  def get_entity(conn, %{"entity_id" => entity_id} = params) do
    Logger.info("API: Getting entity details for: #{entity_id}")

    provider = Map.get(params, "provider")
    include_relationships = Map.get(params, "include_relationships", "true") == "true"
    include_financial = Map.get(params, "include_financial", "false") == "true"

    opts = [
      include_relationships: include_relationships,
      include_financial: include_financial
    ]

    case get_entity_details(entity_id, provider, opts) do
      {:ok, entity} ->
        response = format_entity_detail(entity)

        conn
        |> put_resp_header("cache-control", "public, max-age=900")
        |> json(response)

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "entity_not_found", message: "Entity '#{entity_id}' not found"})

      {:error, :provider_not_found} ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "provider_not_found", message: "Provider '#{provider}' not found"})

      {:error, reason} ->
        Logger.error("Failed to get entity #{entity_id}: #{inspect(reason)}")

        conn
        |> put_status(:internal_server_error)
        |> json(%{error: "entity_error", message: "Failed to get entity information"})
    end
  end

  @doc """
  GET /api/osint/entity/:entity_id/relationships

  Get relationships for a specific entity.
  """
  def get_entity_relationships(conn, %{"entity_id" => entity_id} = params) do
    Logger.info("API: Getting relationships for entity: #{entity_id}")

    relationship_types = parse_relationship_types(params["relationship_types"])

    case get_entity_relationships_impl(entity_id, relationship_types) do
      {:ok, relationships} ->
        response = %{
          entity_id: entity_id,
          relationships:
            relationships |> limit_results(parse_limit(params["limit"])) |> format_relationships(),
          total_count: length(relationships)
        }

        conn
        |> put_resp_header("cache-control", "public, max-age=900")
        |> json(response)

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "entity_not_found", message: "Entity '#{entity_id}' not found"})

      {:error, reason} ->
        Logger.error("Failed to get relationships for #{entity_id}: #{inspect(reason)}")

        conn
        |> put_status(:internal_server_error)
        |> json(%{error: "relationships_error", message: "Failed to get relationships"})
    end
  end

  @doc """
  GET /api/osint/entity/:entity_id/documents

  Get documents for a specific entity.
  """
  def get_entity_documents(conn, %{"entity_id" => entity_id} = params) do
    Logger.info("API: Getting documents for entity: #{entity_id}")

    case get_entity_documents_impl(entity_id) do
      {:ok, documents} ->
        documents = filter_documents_by_type(documents, params["type"])

        response = %{
          entity_id: entity_id,
          documents: format_documents(documents),
          total_count: length(documents)
        }

        conn
        |> put_resp_header("cache-control", "public, max-age=1800")
        |> json(response)

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "entity_not_found", message: "Entity '#{entity_id}' not found"})

      {:error, reason} ->
        Logger.error("Failed to get documents for #{entity_id}: #{inspect(reason)}")

        conn
        |> put_status(:internal_server_error)
        |> json(%{error: "documents_error", message: "Failed to get documents"})
    end
  end

  # Private helper functions

  defp apply_filters(providers, params) do
    providers
    |> filter_by_region(params["region"])
    |> filter_by_category(params["category"])
    |> filter_by_country(params["country"])
    |> filter_by_data_type(params["data_type"])
    |> filter_by_primary(params["primary"])
  end

  defp filter_by_primary(providers, nil), do: providers

  defp filter_by_primary(providers, primary) do
    wanted = primary == "true"
    Enum.filter(providers, &(Map.get(&1, :primary, false) == wanted))
  end

  defp filter_by_region(providers, nil), do: providers

  defp filter_by_region(providers, region) do
    Enum.filter(providers, fn provider ->
      Map.get(provider, :region) == region
    end)
  end

  defp filter_by_category(providers, nil), do: providers

  defp filter_by_category(providers, category) do
    Enum.filter(providers, fn provider ->
      to_string(Map.get(provider, :category)) == category
    end)
  end

  defp filter_by_country(providers, nil), do: providers

  defp filter_by_country(providers, country) do
    Enum.filter(providers, fn provider ->
      Map.get(provider, :country) == String.upcase(country)
    end)
  end

  defp filter_by_data_type(providers, nil), do: providers

  defp filter_by_data_type(providers, data_types) when is_list(data_types) do
    data_types_atoms = Enum.map(data_types, &String.to_atom/1)

    Enum.filter(providers, fn provider ->
      provider_data_types = Map.get(provider, :data_types, [])
      Enum.any?(data_types_atoms, &(&1 in provider_data_types))
    end)
  end

  defp filter_by_data_type(providers, data_type) when is_binary(data_type) do
    filter_by_data_type(providers, [data_type])
  end

  defp generate_region_stats(providers) do
    providers
    |> Enum.group_by(fn provider -> Map.get(provider, :region, "unknown") end)
    |> Enum.map(fn {region, region_providers} -> {region, length(region_providers)} end)
    |> Map.new()
  end

  # The registry is keyed by the providers' atom ids; an id no provider uses was never made
  # an atom, and stays a string that matches nothing
  defp registry_key(provider_id) do
    String.to_existing_atom(provider_id)
  rescue
    ArgumentError -> provider_id
  end

  # Registry entries carry the provider's own fields under :metadata
  defp provider_fields(%{metadata: metadata} = entry) when is_map(metadata) do
    Map.merge(metadata, Map.delete(entry, :metadata))
  end

  defp provider_fields(entry), do: entry

  defp format_providers(providers) do
    Enum.map(providers, &format_provider/1)
  end

  defp format_provider(provider) do
    %{
      id: provider.id,
      name: Map.get(provider, :name),
      description: Map.get(provider, :description),
      country: Map.get(provider, :country),
      region: Map.get(provider, :region),
      category: Map.get(provider, :category),
      subcategory: Map.get(provider, :subcategory),
      url: Map.get(provider, :url),
      api_url: Map.get(provider, :api_url),
      language: Map.get(provider, :language),
      data_types: Map.get(provider, :data_types, []),
      entity_types: Map.get(provider, :entity_types, []),
      primary: Map.get(provider, :primary, false),
      priority: Map.get(provider, :priority, 1),
      reliability: Map.get(provider, :reliability, 0.5),
      source_type: Map.get(provider, :source_type),
      features: Map.get(provider, :features, []),
      authentication: Map.get(provider, :authentication, "none"),
      cost: Map.get(provider, :cost, "unknown"),
      rate_limits: Map.get(provider, :rate_limits, %{}),
      # A provider is live unless its metadata says `live: false` (Sig.OSINT.Providers)
      live: Map.get(provider, :live) != false
    }
  end

  defp format_provider_detail(provider) do
    base = format_provider(provider)

    Map.merge(base, %{
      last_updated: Map.get(provider, :last_updated),
      terms_url: Map.get(provider, :terms_url),
      example_queries: generate_example_queries(provider)
    })
  end

  defp generate_example_queries(provider) do
    case provider.id do
      :ares_business ->
        [
          %{
            type: "ico_search",
            query: "70994226",
            description: "Search by IČO for České dráhy (Czech Railways)"
          },
          %{
            type: "name_search",
            query: "ČEZ",
            description: "Search by company name for ČEZ energy company"
          }
        ]

      _ ->
        []
    end
  end

  # The request follows `OSINTSearchRequest` (/api/openapi.json): `query` is a search
  # string or a query object (`term`, `type`, `country`, `entity_type`), `providers` lists
  # provider IDs (empty or absent = all providers), and `options` may carry `max_results`,
  # `search_type` and `timeout`, which are also read from the top level of the request.
  defp validate_search_request(params) do
    options = if is_map(params["options"]), do: params["options"], else: %{}
    option = fn name -> Map.get(options, name, params[name]) end

    with {:ok, query} <- validate_query(params["query"]),
         {:ok, providers} <- validate_providers(params["providers"]),
         :ok <- validate_options(params["options"]),
         {:ok, timeout} <- validate_positive_integer(option.("timeout"), "timeout"),
         {:ok, max_results} <- validate_positive_integer(option.("max_results"), "max_results"),
         {:ok, search_type} <- validate_search_type(option.("search_type")) do
      {:ok,
       %{
         query: query,
         providers: providers,
         timeout: timeout,
         max_results: max_results,
         search_type: search_type
       }}
    else
      {:error, reason} -> {:error, :invalid_request, reason}
    end
  end

  defp validate_query(nil), do: {:error, "Query is required"}
  defp validate_query(query) when is_map(query) and map_size(query) > 0, do: {:ok, query}

  defp validate_query(query) when is_binary(query) do
    if String.trim(query) == "", do: {:error, "Query must not be empty"}, else: {:ok, query}
  end

  defp validate_query(_), do: {:error, "Query must be a non-empty string or object"}

  defp validate_providers(nil), do: {:ok, []}

  defp validate_providers(providers) when is_list(providers) do
    if Enum.all?(providers, &is_binary/1),
      do: {:ok, providers},
      else: {:error, "Providers must be a list of provider IDs"}
  end

  defp validate_providers(_), do: {:error, "Providers must be a list of provider IDs"}

  defp validate_options(nil), do: :ok
  defp validate_options(options) when is_map(options), do: :ok
  defp validate_options(_), do: {:error, "Options must be an object"}

  defp validate_positive_integer(nil, _name), do: {:ok, nil}

  defp validate_positive_integer(value, _name) when is_integer(value) and value > 0,
    do: {:ok, value}

  defp validate_positive_integer(_value, name), do: {:error, "#{name} must be a positive integer"}

  @search_types %{
    "all" => :all,
    "entity" => :entity,
    "document" => :document,
    "relationship" => :relationship
  }

  defp validate_search_type(nil), do: {:ok, nil}

  defp validate_search_type(search_type) do
    case Map.fetch(@search_types, search_type) do
      {:ok, type} -> {:ok, type}
      :error -> {:error, "search_type must be one of: all, document, entity, relationship"}
    end
  end

  defp perform_search(search_request) do
    start_time = System.monotonic_time(:millisecond)
    query = coordinator_query(search_request.query)

    case Coordinator.search(query, coordinator_opts(search_request)) do
      {:ok, results} ->
        duration = System.monotonic_time(:millisecond) - start_time
        {:ok, Map.put(results, :duration_ms, duration)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Providers take a search string or a query map (`Sig.OSINT.Provider.search/2`): a query
  # object with only a term is the term; otherwise its known fields, keyed by atom.
  @query_fields %{
    "term" => :term,
    "name" => :name,
    "id" => :id,
    "type" => :type,
    "country" => :country,
    "entity_type" => :entity_type
  }

  defp coordinator_query(query) when is_binary(query), do: query
  defp coordinator_query(%{"term" => term} = query) when map_size(query) == 1, do: term

  defp coordinator_query(query) do
    for {key, value} <- query, field = @query_fields[key], into: %{}, do: {field, value}
  end

  # `max_results` caps the response, so no provider needs to return more than that
  defp coordinator_opts(search_request) do
    [providers: provider_modules(search_request.providers)]
    |> put_present(:timeout, search_request.timeout)
    |> put_present(:max_results_per_provider, search_request.max_results)
    |> put_present(:search_type, search_request.search_type)
  end

  defp put_present(opts, _key, nil), do: opts
  defp put_present(opts, key, value), do: Keyword.put(opts, key, value)

  # Provider IDs name modules under Sig.OSINT.Providers; an ID that names no loaded
  # module is skipped rather than turned into a new atom.
  defp provider_modules([]), do: :all

  defp provider_modules(provider_ids) do
    Enum.flat_map(provider_ids, fn id ->
      try do
        [Module.safe_concat(Sig.OSINT.Providers, Macro.camelize(id))]
      rescue
        ArgumentError -> []
      end
    end)
  end

  # The response follows `OSINTSearchResponse` (/api/openapi.json). The Coordinator's
  # `results` are already merged across providers; `providers` maps each provider searched
  # to its own result.
  defp format_search_response(search_request, results) do
    provider_results = Map.get(results, :providers, %{})

    entities =
      results
      |> Map.get(:results, [])
      |> limit_results(search_request.max_results)
      |> Enum.map(fn entity ->
        entity
        |> format_entity()
        |> Map.put(:provider, provider_id(Map.get(entity, :__provider__)))
      end)

    %{
      query: search_request.query,
      results: entities,
      providers_searched: Enum.map(Map.keys(provider_results), &provider_id/1),
      total_results: length(entities),
      search_time_ms: Map.get(results, :duration_ms, 0),
      search_metadata: %{
        providers_queried: map_size(provider_results),
        providers_succeeded: Enum.count(provider_results, fn {_, r} -> r.status == :ok end),
        providers_failed: Enum.count(provider_results, fn {_, r} -> r.status != :ok end)
      }
    }
  end

  defp limit_results(entities, nil), do: entities
  defp limit_results(entities, max_results), do: Enum.take(entities, max_results)

  defp provider_id(nil), do: nil

  defp provider_id(provider) when is_atom(provider) do
    provider |> Module.split() |> List.last() |> Macro.underscore()
  rescue
    ArgumentError -> to_string(provider)
  end

  defp provider_id(provider), do: to_string(provider)

  defp get_entity_details(entity_id, nil, opts),
    do: get_entity_from_best_provider(entity_id, opts)

  defp get_entity_details(entity_id, provider_id, opts) do
    with [module] <- provider_modules([provider_id]),
         # A module is loaded on first use; function_exported?/3 does not load it
         true <- Code.ensure_loaded?(module) and function_exported?(module, :get_entity, 2) do
      module.get_entity(entity_id, opts)
    else
      _ -> {:error, :provider_not_found}
    end
  end

  # An entity is looked up in the provider that holds its identifier: ARES for a Czech
  # IČO (eight digits). No provider holds any other identifier, so it is not found.
  defp best_provider(entity_id) do
    if String.match?(entity_id, ~r/^\d{8}$/),
      do: {:ok, Sig.OSINT.Providers.Ares},
      else: {:error, :not_found}
  end

  defp get_entity_from_best_provider(entity_id, opts) do
    with {:ok, module} <- best_provider(entity_id) do
      module.get_entity(entity_id, opts)
    end
  end

  defp get_entity_relationships_impl(entity_id, relationship_types) do
    opts = if relationship_types, do: [relationship_types: relationship_types], else: []

    with {:ok, module} <- best_provider(entity_id),
         {:ok, _entity} <- module.get_entity(entity_id, []) do
      module.get_relationships(entity_id, opts)
    end
  end

  defp get_entity_documents_impl(entity_id) do
    with {:ok, module} <- best_provider(entity_id),
         {:ok, _entity} <- module.get_entity(entity_id, []) do
      module.get_documents(entity_id, [])
    end
  end

  defp parse_limit(nil), do: nil

  defp parse_limit(limit) do
    case Integer.parse(to_string(limit)) do
      {value, ""} when value > 0 -> value
      _ -> nil
    end
  end

  defp filter_documents_by_type(documents, nil), do: documents

  defp filter_documents_by_type(documents, type) do
    Enum.filter(documents, &(to_string(Map.get(&1, :type)) == type))
  end

  defp parse_relationship_types(nil), do: nil

  defp parse_relationship_types(types) when is_binary(types) do
    types |> String.split(",") |> Enum.map(&String.to_atom/1)
  end

  defp parse_relationship_types(types) when is_list(types) do
    Enum.map(types, &String.to_atom/1)
  end

  defp format_entity(entity) do
    %{
      id: Map.get(entity, :id),
      name: Map.get(entity, :name),
      type: Map.get(entity, :type),
      ico: Map.get(entity, :ico),
      dic: Map.get(entity, :dic),
      legal_form: Map.get(entity, :legal_form),
      address: format_address(Map.get(entity, :address)),
      status: Map.get(entity, :status),
      founded: Map.get(entity, :founded),
      share_capital: Map.get(entity, :share_capital),
      currency: Map.get(entity, :currency),
      business_activities: Map.get(entity, :business_activities, []),
      confidence: Map.get(entity, :confidence),
      source: Map.get(entity, :source),
      provider: Map.get(entity, :provider),
      last_updated: Map.get(entity, :last_updated)
    }
  end

  defp format_entity_detail(entity) do
    base = format_entity(entity)

    Map.merge(base, %{
      officers: Map.get(entity, :officers, []),
      relationships: format_relationships(Map.get(entity, :relationships, [])),
      financial: Map.get(entity, :financial)
    })
  end

  defp format_address(nil), do: nil

  defp format_address(address) when is_map(address) do
    %{
      street: Map.get(address, :street),
      city: Map.get(address, :city),
      postal_code: Map.get(address, :postal_code),
      country: Map.get(address, :country),
      region: Map.get(address, :region)
    }
  end

  defp format_relationships(relationships) do
    Enum.map(relationships, &format_relationship/1)
  end

  defp format_relationship(relationship) do
    %{
      id: Map.get(relationship, :id),
      from_entity: Map.get(relationship, :from_entity),
      to_entity: Map.get(relationship, :to_entity),
      to_entity_name: Map.get(relationship, :to_entity_name),
      relationship_type: Map.get(relationship, :relationship_type),
      strength: Map.get(relationship, :strength),
      ownership_percentage: Map.get(relationship, :ownership_percentage),
      confidence: Map.get(relationship, :confidence),
      source: Map.get(relationship, :source),
      established_date: Map.get(relationship, :established_date)
    }
  end

  defp format_documents(documents) do
    Enum.map(documents, &format_document/1)
  end

  defp format_document(document) do
    %{
      id: Map.get(document, :id),
      entity_id: Map.get(document, :entity_id),
      title: Map.get(document, :title),
      type: Map.get(document, :type),
      description: Map.get(document, :description),
      date: Map.get(document, :date),
      url: Map.get(document, :url),
      provider: Map.get(document, :provider),
      confidence: Map.get(document, :confidence)
    }
  end
end
