defmodule Sig.OSINT.Behaviour do
  @moduledoc """
  Behaviour for Open Source Intelligence (OSINT) providers.

  This behaviour defines the contract that all OSINT registry providers must
  implement. Each provider will access a specific Czech public data source
  and standardize the results for unified access.

  All providers must implement at least the standard search capabilities
  and entity data retrieval with well-defined return structures.
  """

  @doc """
  Search the registry with given query parameters.

  Query should be a map that includes standardized search parameters:
  - name: String for person/entity name search
  - address: String for address-based search
  - id: String for identifier-based search (ICO, etc.)
  - date: Date/range for temporal searches
  - custom: Provider-specific parameters

  Returns `{:ok, results}` where results is a list of standardized entity maps,
  or `{:error, reason}` on failure.
  """
  @callback search(query :: map()) :: {:ok, list(map())} | {:error, term()}

  @doc """
  Fetch detailed information about a specific entity by ID.

  This retrieves the complete available dataset for a specific entity,
  identified by the given ID (which might be ICO, personal ID, etc.)

  Returns `{:ok, entity}` with detailed entity information,
  or `{:error, reason}` on failure.
  """
  @callback get_by_id(id :: String.t()) :: {:ok, map()} | {:error, term()}

  @doc """
  Returns metadata about the provider including source information and capabilities.

  The metadata includes:
  - name: Registry provider name
  - url: Base URL for the data source
  - description: Human-readable description of this data source
  - fields: List of supported search fields
  - rate_limit: Any rate limiting information
  - supports: Map of supported features (e.g. %{bulk_search: true})
  """
  @callback metadata() :: map()

  @doc """
  Validates the query parameters before performing a search.

  This optional callback can implement provider-specific validation
  to ensure the query parameters are valid before attempting a search.

  Returns `:ok` if parameters are valid, or `{:error, reason}` if invalid.
  """
  @callback validate_query(query :: map()) :: :ok | {:error, term()}

  @optional_callbacks [validate_query: 1]
end
