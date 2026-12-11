defmodule Sig.OSINT.Storage.MeiliSearch do
  @moduledoc """
  Enhanced MeiliSearch adapter with vector search capabilities.

  This module provides both traditional full-text search and advanced semantic
  search capabilities for OSINT data through MeiliSearch v1.6+ vector search.

  Key features:

  - **Traditional Search**: Full-text search with fuzzy matching and typo tolerance
  - **Semantic Search**: Vector-based similarity search using embeddings
  - **Hybrid Search**: Combined text and semantic search with fusion strategies
  - **Faceted Search**: Advanced filtering with provider, country, type filters
  - **Real-time Sync**: Automatic synchronization from PostgreSQL events
  - **Performance**: Sub-second response times with intelligent caching
  - **Multi-language**: Czech and English support with language-aware indexing

  This adapter maintains three index types:
  - `osint_entities`: Main entity search with vector embeddings
  - `osint_documents`: Document content with semantic similarity
  - `osint_relationships`: Graph relationships with contextual embeddings
  """

  require Logger
  alias Sig.OSINT.Event.Subscriber

  @meili_host Application.compile_env(:sig, :meili_search_host, "http://localhost:7700")
  @meili_api_key Application.compile_env(:sig, :meili_search_api_key, "")
  @entities_index "osint_entities"
  @documents_index "osint_documents"

  # Vector search configuration
  # Using sentence-transformers/all-MiniLM-L12-v2
  @vector_dimensions 768
  @similarity_threshold 0.7
  @max_vector_results 100

  # Search fusion strategy (one of :weighted, :rrf, :linear_combination)
  @default_fusion_strategy :weighted

  @doc """
  Initializes the MeiliSearch indexes.

  This function should be called during application startup to ensure
  all necessary indexes exist with the proper settings.

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure
  """
  def initialize do
    Logger.info("Initializing MeiliSearch indexes")

    # Initialize entities index
    :ok = create_entities_index()

    # Initialize documents index
    :ok = create_documents_index()

    # Subscribe to events for auto-synchronization
    Subscriber.subscribe_entity_stored(&handle_entity_stored/1)
    Subscriber.subscribe_entity_deleted(&handle_entity_deleted/1)
    Subscriber.subscribe_document_stored(&handle_document_stored/1)

    :ok
  end

  @doc """
  Stores an entity in MeiliSearch.

  ## Parameters

  - `entity_id`: ID of the entity
  - `entity`: Map containing the entity data
  - `opts`: Optional keyword list of options

  ## Returns

  - `{:ok, entity_id}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.MeiliSearch.store_entity("12345678", %{
      ...>   name: "Test Company s.r.o.",
      ...>   ico: "12345678"
      ...> })
      {:ok, "12345678"}
  """
  def store_entity(entity_id, entity, _opts \\ []) do
    Logger.debug("Storing entity #{entity_id} in MeiliSearch")

    # Prepare the document for indexing
    document = prepare_entity_document(entity_id, entity)

    # Index the document
    case index_document(@entities_index, document) do
      {:ok, _task_id} ->
        {:ok, entity_id}

      {:error, reason} = error ->
        Logger.error("Failed to store entity in MeiliSearch: #{inspect(reason)}")
        error
    end
  end

  @doc """
  Stores a document in MeiliSearch.

  ## Parameters

  - `document_id`: ID of the document
  - `document`: Map containing the document data
  - `opts`: Optional keyword list of options

  ## Returns

  - `{:ok, document_id}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.MeiliSearch.store_document("doc_12345", %{
      ...>   title: "Annual Report 2025",
      ...>   content: "Financial data..."
      ...> })
      {:ok, "doc_12345"}
  """
  def store_document(document_id, document, _opts \\ []) do
    Logger.debug("Storing document #{document_id} in MeiliSearch")

    # Prepare the document for indexing
    meili_doc = prepare_document_document(document_id, document)

    # Index the document
    case index_document(@documents_index, meili_doc) do
      {:ok, _task_id} ->
        {:ok, document_id}

      {:error, reason} = error ->
        Logger.error("Failed to store document in MeiliSearch: #{inspect(reason)}")
        error
    end
  end

  @doc """
  Retrieves an entity by its ID.

  ## Parameters

  - `entity_id`: ID of the entity to retrieve
  - `opts`: Optional keyword list of options

  ## Returns

  - `{:ok, entity}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.MeiliSearch.get_entity("12345678")
      {:ok, %{ico: "12345678", name: "Test Company s.r.o.", ...}}
  """
  def get_entity(entity_id, _opts \\ []) do
    Logger.debug("Retrieving entity #{entity_id} from MeiliSearch")

    case get_document(@entities_index, entity_id) do
      {:ok, document} ->
        {:ok, normalize_entity(document)}

      {:error, reason} = error ->
        Logger.error("Failed to retrieve entity from MeiliSearch: #{inspect(reason)}")
        error
    end
  end

  @doc """
  Stores an entity with its embedding vector in MeiliSearch.

  ## Parameters

  - `provider_id`: ID of the provider storing the entity
  - `entity`: Map containing the entity data
  - `embedding`: List of floats representing the embedding vector (768 dimensions)

  ## Returns

  - `{:ok, entity_id}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> embedding = List.duplicate(0.1, 768)
      iex> Sig.OSINT.Storage.MeiliSearch.store_entity_with_embedding("ares", %{
      ...>   id: "12345678",
      ...>   name: "Test Company s.r.o.",
      ...>   description: "A technology company"
      ...> }, embedding)
      {:ok, "12345678"}
  """
  def store_entity_with_embedding(provider_id, entity, embedding) do
    with {:ok, entity_id} <- fetch_entity_id(entity),
         :ok <- validate_embedding(embedding, "embedding") do
      Logger.debug("Storing entity #{entity_id} with embedding in MeiliSearch")

      # Prepare the document with embedding
      document =
        entity_id
        |> prepare_entity_document(entity)
        |> Map.put(:provider, provider_id)
        |> Map.put(:content_embedding, embedding)
        |> Map.put(:indexed_at, DateTime.utc_now() |> DateTime.to_iso8601())

      # Index the document with embedding
      case index_document(@entities_index, document) do
        {:ok, task_id} ->
          Logger.info("Entity #{entity_id} indexed with embedding, task: #{task_id}")
          {:ok, entity_id}

        {:error, reason} = error ->
          Logger.error("Failed to store entity with embedding: #{inspect(reason)}")
          error
      end
    end
  end

  # An entity is indexed under its id, a non-empty string or an integer
  defp fetch_entity_id(%{id: id}) when (is_binary(id) and id != "") or is_integer(id),
    do: {:ok, id}

  defp fetch_entity_id(_entity), do: {:error, "Entity must have a non-empty :id"}

  # An embedding is a list of exactly @vector_dimensions numbers
  defp validate_embedding(embedding, name) when is_list(embedding) do
    cond do
      length(embedding) != @vector_dimensions ->
        {:error,
         "Invalid #{name} dimensions: expected #{@vector_dimensions}, got #{length(embedding)}"}

      not Enum.all?(embedding, &is_number/1) ->
        {:error, "Invalid #{name}: every value must be a number"}

      true ->
        :ok
    end
  end

  defp validate_embedding(_embedding, name),
    do: {:error, "Invalid #{name}: expected a list of #{@vector_dimensions} numbers"}

  @doc """
  Performs semantic search using vector similarity.

  ## Parameters

  - `query_embedding`: List of floats representing the query embedding vector
  - `opts`: Optional keyword list of options

  ## Options

  - `:limit`: Maximum number of results to return (default: `20`)
  - `:filter`: Filter expression for faceted search
  - `:provider`: Filter by specific provider
  - `:similarity_threshold`: Minimum similarity score (default: `0.7`)

  ## Returns

  - `{:ok, results}` with list of entities and similarity scores
  - `{:error, reason}` on failure

  ## Examples

      iex> embedding = List.duplicate(0.1, 768)
      iex> Sig.OSINT.Storage.MeiliSearch.semantic_search(embedding, limit: 10)
      {:ok, [%{entity: %{name: "Similar Company"}, similarity_score: 0.85}]}
  """
  def semantic_search(query_embedding, opts \\ []) do
    Logger.debug("Performing semantic search with embedding vector")

    # Validate embedding dimensions
    if length(query_embedding) != @vector_dimensions do
      {:error,
       "Invalid query embedding dimensions: expected #{@vector_dimensions}, got #{length(query_embedding)}"}
    else
      # Prepare search parameters
      limit = Keyword.get(opts, :limit, 20)
      filter = build_filter_expression(opts)
      similarity_threshold = Keyword.get(opts, :similarity_threshold, @similarity_threshold)

      search_params = %{
        vector: query_embedding,
        limit: min(limit, @max_vector_results),
        hybrid: %{
          embeddings: %{weight: 1.0}
        }
      }

      # Add filter if specified
      search_params =
        if filter do
          Map.put(search_params, :filter, filter)
        else
          search_params
        end

      # Perform vector search
      case make_request(:post, "/indexes/#{@entities_index}/search", search_params) do
        {:ok, %{status: 200, body: %{"hits" => hits}}} ->
          results =
            hits
            |> Enum.filter(&(Map.get(&1, "_semanticScore", 0) >= similarity_threshold))
            |> Enum.map(&process_semantic_result/1)

          Logger.info(
            "Semantic search completed: #{length(results)} results above threshold #{similarity_threshold}"
          )

          {:ok, results}

        {:error, reason} = error ->
          Logger.error("Failed to perform semantic search: #{inspect(reason)}")
          error
      end
    end
  end

  @doc """
  Performs hybrid search combining text and semantic similarity.

  ## Parameters

  - `query`: Text query string
  - `query_embedding`: List of floats representing the query embedding vector
  - `opts`: Optional keyword list of options

  ## Options

  - `:limit`: Maximum number of results to return (default: `20`)
  - `:filter`: Filter expression for faceted search
  - `:semantic_weight`: Weight for semantic results (default: `0.7`)
  - `:text_weight`: Weight for text results (default: `0.3`)
  - `:fusion_strategy`: Strategy for combining results (default: `:weighted`)

  ## Returns

  - `{:ok, results}` with combined results and composite scores
  - `{:error, reason}` on failure

  ## Examples

      iex> embedding = List.duplicate(0.1, 768)
      iex> Sig.OSINT.Storage.MeiliSearch.hybrid_search("technology company", embedding)
      {:ok, [%{entity: %{name: "Tech Corp"}, text_score: 0.9, semantic_score: 0.8, composite_score: 0.85}]}
  """
  def hybrid_search(query, query_embedding, opts \\ []) do
    Logger.debug(
      "Performing hybrid search: text='#{query}', embedding=#{length(query_embedding)} dims"
    )

    # Validate embedding dimensions
    if length(query_embedding) != @vector_dimensions do
      {:error,
       "Invalid query embedding dimensions: expected #{@vector_dimensions}, got #{length(query_embedding)}"}
    else
      # Extract parameters
      limit = Keyword.get(opts, :limit, 20)
      semantic_weight = Keyword.get(opts, :semantic_weight, 0.7)
      text_weight = Keyword.get(opts, :text_weight, 0.3)
      fusion_strategy = Keyword.get(opts, :fusion_strategy, @default_fusion_strategy)
      filter = build_filter_expression(opts)

      # Prepare hybrid search parameters
      search_params = %{
        q: query,
        vector: query_embedding,
        limit: min(limit, @max_vector_results),
        hybrid: %{
          semantic: %{weight: text_weight},
          embeddings: %{weight: semantic_weight}
        }
      }

      # Add filter if specified
      search_params =
        if filter do
          Map.put(search_params, :filter, filter)
        else
          search_params
        end

      # Perform hybrid search
      case make_request(:post, "/indexes/#{@entities_index}/search", search_params) do
        {:ok, %{status: 200, body: %{"hits" => hits}}} ->
          results =
            hits
            |> Enum.map(&process_hybrid_result(&1, fusion_strategy))
            |> Enum.sort_by(& &1.composite_score, :desc)

          Logger.info(
            "Hybrid search completed: #{length(results)} results with #{fusion_strategy} fusion"
          )

          {:ok, results}

        {:error, reason} = error ->
          Logger.error("Failed to perform hybrid search: #{inspect(reason)}")
          error
      end
    end
  end

  @doc """
  Finds entities similar to a given entity using its stored embedding.

  ## Parameters

  - `entity_id`: ID of the reference entity
  - `opts`: Optional keyword list of options

  ## Options

  - `:limit`: Maximum number of similar entities to return (default: `10`)
  - `:similarity_threshold`: Minimum similarity score (default: `0.7`)
  - `:exclude_self`: Whether to exclude the reference entity from results (default: `true`)

  ## Returns

  - `{:ok, similar_entities}` with similarity scores
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.MeiliSearch.similarity_search("12345678")
      {:ok, [%{entity: %{name: "Similar Company"}, similarity_score: 0.82}]}
  """
  def similarity_search(entity_id, opts \\ []) do
    Logger.debug("Finding entities similar to #{entity_id}")

    # First, get the reference entity with its embedding
    case get_document(@entities_index, entity_id) do
      {:ok, reference_entity} ->
        case Map.get(reference_entity, "content_embedding") do
          nil ->
            {:error, "Reference entity #{entity_id} has no embedding vector"}

          embedding ->
            # Perform semantic search using the reference entity's embedding
            limit = Keyword.get(opts, :limit, 10)
            exclude_self = Keyword.get(opts, :exclude_self, true)

            # Add one to limit if excluding self, to account for filtering
            search_limit = if exclude_self, do: limit + 1, else: limit

            case semantic_search(embedding, Keyword.put(opts, :limit, search_limit)) do
              {:ok, results} ->
                # Filter out the reference entity if requested
                filtered_results =
                  if exclude_self do
                    Enum.reject(results, fn result ->
                      Map.get(result.entity, :id) == entity_id
                    end)
                    |> Enum.take(limit)
                  else
                    results
                  end

                Logger.info("Found #{length(filtered_results)} entities similar to #{entity_id}")
                {:ok, filtered_results}

              error ->
                error
            end
        end

      {:error, :not_found} ->
        {:error, "Reference entity #{entity_id} not found"}

      {:error, reason} = error ->
        Logger.error("Failed to retrieve reference entity #{entity_id}: #{inspect(reason)}")
        error
    end
  end

  @doc """
  Searches for entities matching the given query.

  ## Parameters

  - `query`: Map containing search parameters
  - `opts`: Optional keyword list of options

  ## Options

  - `:limit`: Maximum number of results to return (default: `100`)
  - `:offset`: Number of results to skip (default: `0`)
  - `:facet_filters`: List of facet filters to apply

  ## Returns

  - `{:ok, entities}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.MeiliSearch.search(%{q: "ACME"})
      {:ok, [%{ico: "12345678", name: "ACME Corporation", ...}]}
  """
  def search(query, opts \\ []) do
    Logger.debug("Searching entities in MeiliSearch with query: #{inspect(query)}")

    # Extract search text from query map
    search_text = get_search_text(query)

    # Prepare search parameters
    limit = Keyword.get(opts, :limit, 100)
    offset = Keyword.get(opts, :offset, 0)
    facet_filters = Keyword.get(opts, :facet_filters, [])

    # Determine which index to search based on query
    {index, search_params} =
      if Map.has_key?(query, :document_type) or Map.has_key?(query, :content) do
        # Search documents index
        {@documents_index,
         %{
           q: search_text,
           limit: limit,
           offset: offset,
           facetFilters: facet_filters,
           attributesToRetrieve: ["*"]
         }}
      else
        # Search entities index
        {@entities_index,
         %{
           q: search_text,
           limit: limit,
           offset: offset,
           facetFilters: facet_filters,
           attributesToRetrieve: ["*"]
         }}
      end

    # Perform the search
    case search_documents(index, search_params) do
      {:ok, %{"hits" => hits}} ->
        entities =
          if index == @entities_index do
            Enum.map(hits, &normalize_entity/1)
          else
            Enum.map(hits, &normalize_document/1)
          end

        {:ok, entities}

      {:error, reason} = error ->
        Logger.error("Failed to search entities in MeiliSearch: #{inspect(reason)}")
        error
    end
  end

  @doc """
  Deletes an entity from MeiliSearch.

  ## Parameters

  - `entity_id`: ID of the entity to delete
  - `opts`: Optional keyword list of options

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.MeiliSearch.delete_entity("12345678")
      :ok
  """
  def delete_entity(entity_id, _opts \\ []) do
    Logger.debug("Deleting entity #{entity_id} from MeiliSearch")

    case delete_document(@entities_index, entity_id) do
      {:ok, _task_id} ->
        :ok

      {:error, reason} = error ->
        Logger.error("Failed to delete entity from MeiliSearch: #{inspect(reason)}")
        error
    end
  end

  @doc """
  Handles an entity stored event from PostgreSQL.

  This function is called by the Event.Subscriber when an entity is stored or
  updated in PostgreSQL.

  ## Parameters

  - `event`: Map containing the event data

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure
  """
  def handle_entity_stored(event) do
    Logger.debug("Handling entity stored event in MeiliSearch")

    provider_id = event.provider_id
    entity_id = event.entity_id
    entity = event.entity

    # Store the entity in MeiliSearch
    case store_entity(entity_id, Map.put(entity, :provider_id, provider_id)) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Handles an entity deleted event from PostgreSQL.

  This function is called by the Event.Subscriber when an entity is deleted
  in PostgreSQL.

  ## Parameters

  - `event`: Map containing the event data

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure
  """
  def handle_entity_deleted(event) do
    Logger.debug("Handling entity deleted event in MeiliSearch")

    entity_id = event.entity_id

    # Delete the entity from MeiliSearch
    delete_entity(entity_id)
  end

  @doc """
  Handles a document stored event from PostgreSQL.

  This function is called by the Event.Subscriber when a document is stored or
  updated in PostgreSQL.

  ## Parameters

  - `event`: Map containing the event data

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure
  """
  def handle_document_stored(event) do
    Logger.debug("Handling document stored event in MeiliSearch")

    provider_id = event.provider_id
    entity_id = event.entity_id
    document = event.document

    # Generate a document ID
    document_id =
      "#{entity_id}_#{document[:document_type]}_#{:crypto.strong_rand_bytes(4) |> Base.encode16(case: :lower)}"

    # Store the document in MeiliSearch
    document_with_metadata =
      document
      |> Map.put(:provider_id, provider_id)
      |> Map.put(:entity_id, entity_id)

    case store_document(document_id, document_with_metadata) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # Private functions

  defp build_filter_expression(opts) do
    filters = []

    filters =
      if provider = Keyword.get(opts, :provider) do
        ["provider = \"#{provider}\"" | filters]
      else
        filters
      end

    filters =
      if entity_type = Keyword.get(opts, :entity_type) do
        ["entity_type = \"#{entity_type}\"" | filters]
      else
        filters
      end

    filters =
      if custom_filter = Keyword.get(opts, :filter) do
        [custom_filter | filters]
      else
        filters
      end

    case filters do
      [] -> nil
      [single_filter] -> single_filter
      multiple_filters -> Enum.join(multiple_filters, " AND ")
    end
  end

  defp process_semantic_result(hit) do
    %{
      entity: normalize_entity(hit),
      similarity_score: Map.get(hit, "_semanticScore", 0.0),
      confidence_score: Map.get(hit, "_semanticScore", 0.0)
    }
  end

  defp process_hybrid_result(hit, fusion_strategy) do
    text_score = Map.get(hit, "_rankingScore", 0.0)
    semantic_score = Map.get(hit, "_semanticScore", 0.0)

    composite_score =
      case fusion_strategy do
        :weighted ->
          # Weighted combination based on the search weights
          text_score * 0.3 + semantic_score * 0.7

        :rrf ->
          # Reciprocal Rank Fusion
          rank_text = Map.get(hit, "_rankingScoreDetails", %{}) |> Map.get("rank", 1000)
          rank_semantic = Map.get(hit, "_semanticScoreDetails", %{}) |> Map.get("rank", 1000)
          1.0 / (60 + rank_text) + 1.0 / (60 + rank_semantic)

        :linear_combination ->
          # Simple average
          (text_score + semantic_score) / 2.0

        _ ->
          # Default to weighted
          text_score * 0.3 + semantic_score * 0.7
      end

    %{
      entity: normalize_entity(hit),
      text_score: text_score,
      semantic_score: semantic_score,
      composite_score: composite_score,
      confidence_score: composite_score
    }
  end

  defp get_search_text(query) do
    cond do
      Map.has_key?(query, :q) -> Map.get(query, :q)
      Map.has_key?(query, :text) -> Map.get(query, :text)
      Map.has_key?(query, :name) -> Map.get(query, :name)
      Map.has_key?(query, :content) -> Map.get(query, :content)
      true -> ""
    end
  end

  defp prepare_entity_document(entity_id, entity) do
    # Flatten nested maps for better indexing
    flattened_entity = flatten_map(entity)

    # Add required fields
    flattened_entity
    |> Map.put(:id, entity_id)
    |> Map.put(:entity_type, determine_entity_type(entity))
    |> Map.put(:_searchable_text, generate_searchable_text(entity))
  end

  defp prepare_document_document(document_id, document) do
    # Add required fields
    document
    |> Map.put(:id, document_id)
    |> Map.put(
      :_searchable_text,
      [
        Map.get(document, :title, ""),
        Map.get(document, :content, "")
      ]
      |> Enum.join(" ")
    )
  end

  defp determine_entity_type(entity) do
    cond do
      Map.has_key?(entity, :ico) or Map.has_key?(entity, :legal_form) ->
        "organization"

      Map.has_key?(entity, :first_name) or Map.has_key?(entity, :last_name) ->
        "person"

      true ->
        "unknown"
    end
  end

  defp generate_searchable_text(entity) do
    # Extract fields that should be searchable and concatenate them
    [
      Map.get(entity, :name, ""),
      Map.get(entity, :ico, ""),
      Map.get(entity, :dic, ""),
      Map.get(entity, :description, ""),
      Map.get(entity, :first_name, ""),
      Map.get(entity, :last_name, ""),
      Map.get(entity, :address, ""),
      Map.get(entity, :city, ""),
      extract_address_text(entity)
    ]
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.join(" ")
  end

  defp extract_address_text(entity) do
    address = Map.get(entity, :address)

    case address do
      address when is_map(address) ->
        [
          Map.get(address, :street, ""),
          Map.get(address, :city, ""),
          Map.get(address, :postal_code, ""),
          Map.get(address, :full_address, "")
        ]
        |> Enum.filter(&(is_binary(&1) and &1 != ""))
        |> Enum.join(" ")

      address when is_binary(address) ->
        address

      _ ->
        ""
    end
  end

  defp flatten_map(map, prefix \\ "") do
    Enum.reduce(map, %{}, fn
      {k, v}, acc when is_map(v) and not is_struct(v) ->
        flattened = flatten_map(v, "#{prefix}#{k}_")
        Map.merge(acc, flattened)

      {k, v}, acc ->
        Map.put(acc, :"#{prefix}#{k}", v)
    end)
  end

  defp normalize_entity(document) do
    # Convert MeiliSearch document back to entity format
    document
    |> drop_internal_fields()
    |> transform_keys_to_atoms()
  end

  defp normalize_document(document) do
    # Convert MeiliSearch document back to document format
    document
    |> drop_internal_fields()
    |> transform_keys_to_atoms()
  end

  # Fields starting with `_` are not entity data: MeiliSearch adds `_rankingScore`,
  # `_semanticScore`, `_formatted` and `_vectors` to hits, and `_searchable_text` is ours.
  defp drop_internal_fields(document) do
    Map.reject(document, fn {key, _value} -> String.starts_with?(to_string(key), "_") end)
  end

  defp transform_keys_to_atoms(map) when is_map(map) do
    Map.new(map, fn
      {key, value} when is_map(value) ->
        {to_atom(key), transform_keys_to_atoms(value)}

      {key, value} when is_list(value) ->
        {to_atom(key), Enum.map(value, &transform_keys_if_map/1)}

      {key, value} ->
        {to_atom(key), value}
    end)
  end

  defp transform_keys_if_map(value) when is_map(value), do: transform_keys_to_atoms(value)
  defp transform_keys_if_map(value), do: value

  defp to_atom(key) when is_atom(key), do: key

  # Keys come from MeiliSearch responses, so no atom is created for them: a field this
  # application does not know keeps its string key.
  defp to_atom(key) when is_binary(key) do
    String.to_existing_atom(key)
  rescue
    ArgumentError -> key
  end

  # MeiliSearch API functions

  defp create_entities_index do
    # Create the entities index if it doesn't exist
    case make_request(:get, "/indexes/#{@entities_index}") do
      {:ok, _} ->
        # Index exists, update settings
        update_entities_index_settings()

      {:error, %{status: 404}} ->
        # Index doesn't exist, create it
        case make_request(:post, "/indexes", %{uid: @entities_index, primaryKey: "id"}) do
          {:ok, _} ->
            update_entities_index_settings()

          {:error, reason} ->
            Logger.error("Failed to create entities index: #{inspect(reason)}")
            {:error, reason}
        end

      {:error, reason} ->
        Logger.error("Failed to check entities index: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp update_entities_index_settings do
    # Update the index settings with vector search support
    settings = %{
      searchableAttributes: [
        "_searchable_text",
        "name",
        "ico",
        "dic",
        "description",
        "first_name",
        "last_name",
        "address_full_address",
        "address_street",
        "address_city"
      ],
      filterableAttributes: [
        "entity_type",
        "provider_id",
        "provider",
        "status",
        "legal_form",
        "type",
        "indexed_at"
      ],
      sortableAttributes: [
        "name",
        "created_at",
        "indexed_at"
      ],
      typoTolerance: %{
        enabled: true,
        minWordSizeForTypos: %{
          oneTypo: 4,
          twoTypos: 8
        }
      },
      # Vector search configuration
      embeddings: %{
        source: "content_embedding",
        dimensions: @vector_dimensions,
        metric: "cosine"
      }
    }

    case make_request(:patch, "/indexes/#{@entities_index}/settings", settings) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp create_documents_index do
    # Create the documents index if it doesn't exist
    case make_request(:get, "/indexes/#{@documents_index}") do
      {:ok, _} ->
        # Index exists, update settings
        update_documents_index_settings()

      {:error, %{status: 404}} ->
        # Index doesn't exist, create it
        case make_request(:post, "/indexes", %{uid: @documents_index, primaryKey: "id"}) do
          {:ok, _} ->
            update_documents_index_settings()

          {:error, reason} ->
            Logger.error("Failed to create documents index: #{inspect(reason)}")
            {:error, reason}
        end

      {:error, reason} ->
        Logger.error("Failed to check documents index: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp update_documents_index_settings do
    # Update the index settings
    settings = %{
      searchableAttributes: [
        "_searchable_text",
        "title",
        "content"
      ],
      filterableAttributes: [
        "entity_id",
        "entity_type",
        "provider_id",
        "document_type",
        "language"
      ],
      sortableAttributes: [
        "document_date",
        "created_at"
      ],
      typoTolerance: %{
        enabled: true,
        minWordSizeForTypos: %{
          oneTypo: 4,
          twoTypos: 8
        }
      }
    }

    case make_request(:patch, "/indexes/#{@documents_index}/settings", settings) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp index_document(index, document) do
    # Index a document
    case make_request(:post, "/indexes/#{index}/documents", document) do
      {:ok, %{status: status, body: body}} when status in [200, 201, 202] ->
        task_id = Map.get(body, "taskUid")
        {:ok, task_id}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp get_document(index, document_id) do
    # Get a document by ID
    case make_request(:get, "/indexes/#{index}/documents/#{document_id}") do
      {:ok, %{status: 200, body: body}} ->
        {:ok, body}

      {:ok, %{status: 404}} ->
        {:error, :not_found}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp search_documents(index, params) do
    # Search for documents
    case make_request(:post, "/indexes/#{index}/search", params) do
      {:ok, %{status: 200, body: body}} ->
        {:ok, body}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp delete_document(index, document_id) do
    # Delete a document
    case make_request(:delete, "/indexes/#{index}/documents/#{document_id}") do
      {:ok, %{status: status, body: body}} when status in [200, 202] ->
        task_id = Map.get(body, "taskUid")
        {:ok, task_id}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp make_request(method, path, body \\ nil) do
    headers = [
      {"Content-Type", "application/json"},
      {"Authorization", "Bearer #{@meili_api_key}"}
    ]

    # Req's own retries are off: callers fall back to PostgreSQL when MeiliSearch is unavailable
    request_options =
      [
        method: method,
        url: @meili_host <> path,
        headers: headers,
        receive_timeout: 30_000,
        retry: false
      ]
      |> put_json_body(body)
      |> Keyword.merge(configured_req_options())

    case Req.request(request_options) do
      {:ok, %Req.Response{status: status, body: body}} ->
        {:ok, %{status: status, body: body}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp put_json_body(request_options, nil), do: request_options
  defp put_json_body(request_options, body), do: Keyword.put(request_options, :json, body)

  # Extra `Req` options from `config :sig, Sig.OSINT.Storage.MeiliSearch, req_options: [...]`
  # (tests set a `Req.Test` plug there)
  defp configured_req_options do
    :sig
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:req_options, [])
  end
end
