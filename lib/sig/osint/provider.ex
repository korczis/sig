defmodule Sig.OSINT.Provider do
  @moduledoc """
  Behaviour defining the interface for OSINT providers.

  This behaviour standardizes how data is accessed from different OSINT sources,
  ensuring consistency across providers regardless of the underlying API or data format.

  All OSINT providers must implement this behaviour to be compatible with the
  OSINT coordinator and registry systems.
  """

  @doc """
  Returns metadata about the provider including source information and capabilities.

  The metadata includes:
  - `:id` - Unique identifier for the provider (atom)
  - `:name` - Human-readable name of the provider (string)
  - `:country` - ISO country code (string)
  - `:primary` - Whether this is a primary source (boolean)
  - `:priority` - Priority level for search results (1-10)
  - `:reliability` - Reliability score (0.0-1.0)
  - `:features` - List of supported features (atoms)
  - `:description` - Detailed provider description (string)
  - `:url` - Base URL for the data source (string)
  - `:language` - Language code (string)
  - `:data_types` - List of data types provided (atoms)
  - `:entity_types` - List of entity types supported (atoms)
  - `:source_type` - Type of source (:official, :commercial, :aggregated)
  - `:last_updated` - Date of last information update
  - `:rate_limits` - Map containing rate limiting information
  """
  @callback provider_info() :: map()

  @doc """
  Searches the provider for entities, documents, or relationships.

  ## Parameters

  * `query` - Search query (string or map)
  * `opts` - Search options (keyword list)
    * `:search_type` - Type of search (:all, :entity, :document, :relationship)
    * `:max_results` - Maximum number of results to return
    * `:timeout` - Request timeout in milliseconds
    * Other provider-specific options

  ## Returns

  * `{:ok, results}` - List of search results
  * `{:error, reason}` - Error information
  """
  @callback search(query :: String.t() | map(), opts :: Keyword.t()) ::
              {:ok, list()} | {:error, any()}

  @doc """
  Retrieves detailed information about a specific entity.

  ## Parameters

  * `id` - Entity identifier
  * `opts` - Retrieval options (keyword list)

  ## Returns

  * `{:ok, entity}` - Entity data
  * `{:error, reason}` - Error information
  """
  @callback get_entity(id :: String.t(), opts :: Keyword.t()) ::
              {:ok, map()} | {:error, any()}

  @doc """
  Retrieves documents associated with an entity.

  ## Parameters

  * `entity_id` - Entity identifier
  * `opts` - Retrieval options (keyword list)
    * `:max_results` - Maximum number of documents to return
    * `:document_types` - Types of documents to retrieve
    * Other provider-specific options

  ## Returns

  * `{:ok, documents}` - List of documents
  * `{:error, reason}` - Error information
  """
  @callback get_documents(entity_id :: String.t(), opts :: Keyword.t()) ::
              {:ok, list()} | {:error, any()}

  @doc """
  Retrieves relationships associated with an entity.

  ## Parameters

  * `entity_id` - Entity identifier
  * `opts` - Retrieval options (keyword list)
    * `:max_results` - Maximum number of relationships to return
    * `:relationship_types` - Types of relationships to retrieve
    * Other provider-specific options

  ## Returns

  * `{:ok, relationships}` - List of relationships
  * `{:error, reason}` - Error information
  """
  @callback get_relationships(entity_id :: String.t(), opts :: Keyword.t()) ::
              {:ok, list()} | {:error, any()}
end
