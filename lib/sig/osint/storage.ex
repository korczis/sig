defmodule Sig.OSINT.Storage do
  @moduledoc """
  Unified storage interface for OSINT data.

  This module serves as the primary entry point for storing, retrieving, and
  searching OSINT data across multiple specialized databases. It implements a
  multi-database architecture where:

  - **PostgreSQL**: System of record, primary source of truth
  - **MeiliSearch**: Full-text search engine
  - **KuzuDB**: Graph database for relationship traversal

  The storage module maintains consistency between these databases by:

  1. Always writing to PostgreSQL as the primary database
  2. Publishing events to notify secondary databases of changes
  3. Routing read operations to the most appropriate database
  4. Providing fallback mechanisms for resilience

  ## Usage Examples

  ```elixir
  # Store an entity
  {:ok, entity_id} = Sig.OSINT.Storage.store_entity("justice.cz", %{
    name: "ACME Corporation",
    ico: "12345678",
    address: "123 Main St, Prague"
  })

  # Retrieve an entity
  {:ok, entity} = Sig.OSINT.Storage.get_entity("12345678")

  # Search for entities
  {:ok, results} = Sig.OSINT.Storage.search(%{name: "ACME"})

  # Find related entities
  {:ok, related} = Sig.OSINT.Storage.get_related_entities("12345678")
  ```
  """

  require Logger
  alias Sig.OSINT.Storage.Postgres

  @doc """
  Stores an entity in the database.

  This function writes the entity to PostgreSQL as the system of record, and
  triggers synchronization events for other databases.

  ## Parameters

  - `provider_id`: String identifier of the OSINT provider
  - `entity`: Map containing the entity data
  - `opts`: Optional keyword list of options

  ## Options

  - `:sync`: Whether to synchronize with secondary databases immediately (default: `true`)
  - `:update`: Whether to update existing entities (default: `true`)

  ## Returns

  - `{:ok, entity_id}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.store_entity("justice.cz", %{
      ...>   ico: "12345678",
      ...>   name: "Test Company s.r.o.",
      ...>   address: "Dlouhá 123, Praha"
      ...> })
      {:ok, "12345678"}
  """
  def store_entity(provider_id, entity, opts \\ [])
      when is_binary(provider_id) and is_map(entity) do
    Logger.info("Storing entity from provider #{provider_id}")

    # Always store in PostgreSQL first as the system of record
    case Postgres.store_entity(provider_id, entity, opts) do
      {:ok, entity_id} ->
        # Secondary database synchronization happens via event subscribers
        # which react to events published by the Postgres adapter

        # If sync is explicitly disabled, we're done
        if Keyword.get(opts, :sync, true) == false do
          {:ok, entity_id}
        else
          # For immediate synchronization, we can explicitly sync with secondary databases
          sync_entity_with_secondary_dbs(entity_id, entity)

          {:ok, entity_id}
        end

      {:error, _reason} = error ->
        error
    end
  end

  @doc """
  Retrieves an entity by its ID.

  This function attempts to retrieve the entity from the most appropriate database
  based on the query type, with fallback mechanisms for resilience.

  ## Parameters

  - `entity_id`: ID of the entity to retrieve
  - `opts`: Optional keyword list of options

  ## Options

  - `:include_related`: Whether to include related entities (default: `false`)
  - `:source`: Force a specific data source (`:postgres`, `:meilisearch`, `:kuzudb`)

  ## Returns

  - `{:ok, entity}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.get_entity("12345678")
      {:ok, %{ico: "12345678", name: "Test Company s.r.o.", ...}}
  """
  def get_entity(entity_id, opts \\ []) when is_binary(entity_id) do
    Logger.info("Retrieving entity #{entity_id}")

    # Determine the appropriate data source based on options
    source = Keyword.get(opts, :source)

    case source do
      :postgres ->
        Postgres.get_entity(entity_id, opts)

      :meilisearch ->
        if Code.ensure_loaded?(Sig.OSINT.Storage.MeiliSearch) do
          case Sig.OSINT.Storage.MeiliSearch.get_entity(entity_id, opts) do
            {:ok, _entity} = result -> result
            {:error, _reason} -> fallback_get_entity(entity_id, opts)
          end
        else
          fallback_get_entity(entity_id, opts)
        end

      :kuzudb ->
        if Code.ensure_loaded?(Sig.OSINT.Storage.KuzuDB) do
          case Sig.OSINT.Storage.KuzuDB.get_entity(entity_id, opts) do
            {:ok, _entity} = result -> result
            {:error, _reason} -> fallback_get_entity(entity_id, opts)
          end
        else
          fallback_get_entity(entity_id, opts)
        end

      _ ->
        # Default to PostgreSQL as the system of record
        Postgres.get_entity(entity_id, opts)
    end
  end

  @doc """
  Searches for entities matching the given query.

  This function routes the search to the most appropriate database based on the
  query type, with fallback mechanisms for resilience.

  ## Parameters

  - `query`: Map containing search parameters
  - `opts`: Optional keyword list of options

  ## Options

  - `:limit`: Maximum number of results to return (default: `100`)
  - `:offset`: Number of results to skip (default: `0`)
  - `:source`: Force a specific data source (`:postgres`, `:meilisearch`, `:kuzudb`)

  ## Returns

  - `{:ok, entities}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.search(%{name: "Test"})
      {:ok, [%{ico: "12345678", name: "Test Company s.r.o.", ...}]}
  """
  def search(query, opts \\ []) when is_map(query) do
    Logger.info("Searching entities with query: #{inspect(query)}")

    # Determine if this is a full-text search or a graph traversal
    {source, search_opts} = determine_search_source(query, opts)

    case source do
      :meilisearch ->
        if Code.ensure_loaded?(Sig.OSINT.Storage.MeiliSearch) do
          case Sig.OSINT.Storage.MeiliSearch.search(query, search_opts) do
            {:ok, _results} = result -> result
            {:error, _reason} -> fallback_search(query, search_opts)
          end
        else
          fallback_search(query, search_opts)
        end

      :kuzudb ->
        if Code.ensure_loaded?(Sig.OSINT.Storage.KuzuDB) do
          case Sig.OSINT.Storage.KuzuDB.search(query, search_opts) do
            {:ok, _results} = result -> result
            {:error, _reason} -> fallback_search(query, search_opts)
          end
        else
          fallback_search(query, search_opts)
        end

      :postgres ->
        Postgres.search(query, search_opts)
    end
  end

  @doc """
  Retrieves entities related to the given entity.

  This function is typically routed to KuzuDB for graph traversal, with fallback
  to PostgreSQL if KuzuDB is not available.

  ## Parameters

  - `entity_id`: ID of the entity to find relationships for
  - `opts`: Optional keyword list of options

  ## Options

  - `:relationship_types`: List of relationship types to include
  - `:max_depth`: Maximum traversal depth for graph searches
  - `:limit`: Maximum number of results to return (default: `100`)
  - `:source`: Force a specific data source (`:postgres`, `:kuzudb`)

  ## Returns

  - `{:ok, related_entities}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.get_related_entities("12345678")
      {:ok, [%{ico: "87654321", name: "Related Company a.s.", relationship: "subsidiary", ...}]}
  """
  def get_related_entities(entity_id, opts \\ []) when is_binary(entity_id) do
    Logger.info("Retrieving related entities for #{entity_id}")

    # Force a specific source if provided
    source = Keyword.get(opts, :source)

    case source do
      :postgres ->
        Postgres.get_related_entities(entity_id, opts)

      :kuzudb ->
        if Code.ensure_loaded?(Sig.OSINT.Storage.KuzuDB) do
          case Sig.OSINT.Storage.KuzuDB.get_related_entities(entity_id, opts) do
            {:ok, _results} = result -> result
            {:error, _reason} -> fallback_get_related_entities(entity_id, opts)
          end
        else
          fallback_get_related_entities(entity_id, opts)
        end

      _ ->
        # Default to KuzuDB for relationship queries if available
        if Code.ensure_loaded?(Sig.OSINT.Storage.KuzuDB) do
          case Sig.OSINT.Storage.KuzuDB.get_related_entities(entity_id, opts) do
            {:ok, _results} = result -> result
            {:error, _reason} -> fallback_get_related_entities(entity_id, opts)
          end
        else
          fallback_get_related_entities(entity_id, opts)
        end
    end
  end

  @doc """
  Synchronizes an entity across all storage backends.

  This function is useful for manual synchronization when automatic synchronization
  has been disabled or when recovering from database inconsistencies.

  ## Parameters

  - `entity_id`: ID of the entity to synchronize
  - `opts`: Optional keyword list of options

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.synchronize_entity("12345678")
      :ok
  """
  def synchronize_entity(entity_id, opts \\ []) when is_binary(entity_id) do
    Logger.info("Manually synchronizing entity #{entity_id} across all storage backends")

    # First, get the entity from the system of record
    case Postgres.get_entity(entity_id, opts) do
      {:ok, entity} ->
        # Synchronize with secondary databases
        sync_entity_with_secondary_dbs(entity_id, schema_fields(entity))
        :ok

      {:error, _reason} = error ->
        error
    end
  end

  # Private functions

  defp determine_search_source(query, opts) do
    # If a source is explicitly specified, use it
    if source = Keyword.get(opts, :source) do
      {source, opts}
    else
      cond do
        # If the query contains text fields, prefer MeiliSearch
        Map.has_key?(query, :text) or Map.has_key?(query, :name) or Map.has_key?(query, :q) ->
          {:meilisearch, opts}

        # If the query contains relationship fields, prefer KuzuDB
        Map.has_key?(query, :relationship) or Map.has_key?(query, :related_to) ->
          {:kuzudb, opts}

        # For exact matches or structured queries, prefer PostgreSQL
        Map.has_key?(query, :id) or Map.has_key?(query, :ico) ->
          {:postgres, opts}

        # Default to PostgreSQL
        true ->
          {:postgres, opts}
      end
    end
  end

  # PostgreSQL returns an Ecto schema struct; the secondary databases index its fields
  defp schema_fields(%module{} = entity), do: Map.take(entity, module.__schema__(:fields))

  defp fallback_get_entity(entity_id, opts) do
    # Default to PostgreSQL as the fallback
    Logger.info("Falling back to PostgreSQL for entity retrieval: #{entity_id}")
    Postgres.get_entity(entity_id, opts)
  end

  defp fallback_search(query, opts) do
    # Default to PostgreSQL as the fallback
    Logger.info("Falling back to PostgreSQL for search: #{inspect(query)}")
    Postgres.search(query, opts)
  end

  defp fallback_get_related_entities(entity_id, opts) do
    # Default to PostgreSQL as the fallback
    Logger.info("Falling back to PostgreSQL for related entities: #{entity_id}")
    Postgres.get_related_entities(entity_id, opts)
  end

  defp sync_entity_with_secondary_dbs(entity_id, entity) do
    # Sync with MeiliSearch if available
    if Code.ensure_loaded?(Sig.OSINT.Storage.MeiliSearch) do
      Task.start(fn ->
        try do
          Sig.OSINT.Storage.MeiliSearch.store_entity(entity_id, entity)
        rescue
          error ->
            Logger.error("Failed to sync entity with MeiliSearch: #{inspect(error)}")
        end
      end)
    end

    # Sync with KuzuDB if available
    if Code.ensure_loaded?(Sig.OSINT.Storage.KuzuDB) do
      Task.start(fn ->
        try do
          Sig.OSINT.Storage.KuzuDB.store_entity(entity_id, entity)
        rescue
          error ->
            Logger.error("Failed to sync entity with KuzuDB: #{inspect(error)}")
        end
      end)
    end

    :ok
  end
end
