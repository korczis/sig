defmodule Sig.OSINT.Providers.Cnb do
  @moduledoc """
  ČNB - Česká národní banka provider.

  This provider interfaces with the Czech National Bank to retrieve
  information about financial institutions and regulated entities.

  **Base URL**: https://www.cnb.cz
  **Category**: financial_authority
  **Region**: czech_republic
  **Authentication**: Not required

  ## Data source

  Not backed by a live data source (`metadata/0` says `live: false`). The supervision
  search page this provider scraped (`/cs/dohled-financni-trh/vyhledavani/`) is gone
  (HTTP 404), and its results were site pages rather than registry entries. The CNB's
  list of regulated and registered financial market entities (JERRS,
  https://apl.cnb.cz/apljerrsdad/JERRS.WEB07.INTRO_PAGE) has no documented API. A search
  returns no results and an entity lookup `{:error, :not_found}`; nothing is invented.

  ## Examples

      iex> alias Sig.OSINT.Providers.Cnb
      iex> Cnb.search("", [])
      {:error, "Empty query"}

  """

  @behaviour Sig.OSINT.Behaviour

  alias Sig.OSINT.Providers.Support.Query

  @provider_id :cnb
  @base_url "https://www.cnb.cz"

  @doc """
  The provider's metadata as `Sig.OSINT.Providers` and `Sig.OSINT.ProviderRegistry` read
  it (the `Sig.OSINT.Provider` shape); `live: false`: the module has no data source (see "Data source").
  """
  def provider_info do
    %{
      id: @provider_id,
      name: "Česká národní banka",
      description: "Czech National Bank financial institutions registry",
      country: "CZ",
      region: "Central Europe",
      category: :financial_authority,
      url: @base_url,
      primary: false,
      priority: 5,
      reliability: 0.8,
      features: [:banking_licenses],
      authentication: :none,
      live: false
    }
  end

  @impl true
  def metadata do
    %{
      id: @provider_id,
      name: "Česká národní banka",
      description: "Czech National Bank financial institutions registry",
      base_url: @base_url,
      category: :financial_authority,
      region: :czech_republic,
      auth_required: false,
      live: false
    }
  end

  @impl true
  def validate_query(query) when is_binary(query) and byte_size(query) > 0, do: :ok
  def validate_query(_), do: {:error, "Query must be a non-empty string"}

  @impl true
  def get_by_id(id) when is_binary(id) do
    get_entity(id, [])
  end

  @impl true
  def search(query, options \\ [], opts \\ [])

  # A query map (Sig.OSINT.Provider.search/2) searches by its identifier or name
  def search(query, options, opts) when is_map(query),
    do: search(Query.text(query), options, opts)

  def search(query, _options, _opts) do
    if String.trim(query) == "", do: {:error, "Empty query"}, else: {:ok, []}
  end

  def get_entity(_entity_id, _opts \\ []), do: {:error, :not_found}

  def get_documents(_entity_id, _opts \\ []) do
    {:ok, []}
  end

  def get_relationships(_entity_id, _opts \\ []) do
    {:ok, []}
  end
end
