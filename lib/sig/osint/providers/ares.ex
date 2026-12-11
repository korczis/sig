defmodule Sig.OSINT.Providers.Ares do
  @moduledoc """
  ARES - Administrativní registr ekonomických subjektů provider.

  This provider interfaces with the Czech ARES system to retrieve information about
  business entities registered in the Czech Republic.

  **Base URL**: https://ares.gov.cz
  **API URL**: https://ares.gov.cz/ekonomicke-subjekty-v-be/rest/ekonomicke-subjekty
  **Category**: business_registry
  **Region**: czech_republic
  **Authentication**: Not required

  Reads the ARES REST API through `Sig.OSINT.Providers.CzechRepublic.AresApi`: an
  8-digit query is looked up as an IČO (`GET /ekonomicke-subjekty/{ico}`; unknown is no
  result), any other text is a business name (`POST /ekonomicke-subjekty/vyhledat`).
  ARES refuses a name matching more than 1,000 subjects: `{:error, :too_many_results}`.
  `get_entity/2` of an unknown IČO is `{:error, :not_found}`.

  ## Real Examples

  ```elixir
  # Search for a company by name
  {:ok, results} = Ares.search("Google Czech Republic", [])

  # Search by ICO number
  {:ok, results} = Ares.search("27074358", [])

  # Get entity details
  {:ok, entity} = Ares.get_entity("27074358", [])
  ```

  ## Doctests

      iex> alias Sig.OSINT.Providers.Ares
      iex> {:ok, results} = Ares.search("27074358", [])
      iex> is_list(results)
      true

      iex> alias Sig.OSINT.Providers.Ares
      iex> Ares.search("", [])
      {:error, "Empty query"}

  """

  @behaviour Sig.OSINT.Behaviour

  alias Sig.OSINT.Providers.CzechRepublic.AresApi
  alias Sig.OSINT.Providers.Support.Query
  require Logger

  @provider_id :ares
  @base_url "https://ares.gov.cz"
  @timeout 15_000

  @impl true
  def search(query, options \\ [], opts \\ [])

  # A query map (Sig.OSINT.Provider.search/2) searches by its identifier or name
  def search(query, options, opts) when is_map(query),
    do: search(Query.text(query), options, opts)

  def search(query, options, opts) do
    query = String.trim(query)

    if query == "" do
      {:error, "Empty query"}
    else
      # Callers pass options second (Sig.OSINT.ProviderAdapter) or third
      opts = Keyword.merge(options, opts)
      timeout = Keyword.get(opts, :timeout, @timeout)
      max_results = Keyword.get(opts, :max_results, 10)

      query
      |> search_subjects(max_results, timeout)
      |> tap(fn
        {:error, reason} -> Logger.warning("ARES search failed: " <> inspect(reason))
        {:ok, _results} -> :ok
      end)
    end
  end

  def get_entity(entity_id, opts \\ []) do
    case AresApi.get(:subjects, entity_id, timeout: Keyword.get(opts, :timeout, @timeout)) do
      {:ok, subject} -> {:ok, format_ares_entity(subject)}
      {:error, :invalid_ico} -> {:error, "Invalid IČO: " <> inspect(entity_id)}
      {:error, reason} -> {:error, reason}
    end
  end

  def get_documents(_entity_id, _opts \\ []) do
    # ARES doesn't provide direct document access
    {:ok, []}
  end

  def get_relationships(_entity_id, _opts \\ []) do
    # ARES doesn't provide direct relationship data
    {:ok, []}
  end

  # An all-digit query is an IČO: 8 digits are looked up, any other length names no subject.
  # Anything else is a business name.
  defp search_subjects(query, max_results, timeout) do
    cond do
      AresApi.valid_ico?(query) ->
        case AresApi.get(:subjects, query, timeout: timeout) do
          {:ok, subject} -> {:ok, [format_ares_entity(subject)]}
          {:error, :not_found} -> {:ok, []}
          {:error, reason} -> {:error, reason}
        end

      Regex.match?(~r/^\d+$/, query) ->
        {:ok, []}

      true ->
        filter = %{obchodniJmeno: query, start: 0, pocet: max_results}

        with {:ok, body} <- AresApi.search(:subjects, filter, timeout: timeout) do
          {:ok, body |> Map.get("ekonomickeSubjekty", []) |> Enum.map(&format_ares_entity/1)}
        end
    end
  end

  defp format_ares_entity(entity) do
    ico = entity["ico"] || entity["icoId"]

    %{
      id: ico,
      name: entity["obchodniJmeno"],
      provider: @provider_id,
      ico: ico,
      dic: entity["dic"],
      address: extract_address(entity),
      legal_form: entity["pravniForma"],
      established: entity["datumVzniku"],
      dissolved: entity["datumZaniku"],
      source_url: AresApi.url(:subjects, ico || "")
    }
  end

  defp extract_address(%{"sidlo" => %{"textovaAdresa" => text}}) when is_binary(text), do: text

  defp extract_address(%{"sidlo" => %{} = sidlo}) do
    parts =
      [sidlo["nazevUlice"], sidlo["cisloDomovni"], sidlo["nazevObce"], sidlo["psc"]]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" ")

    if parts != "", do: parts, else: nil
  end

  defp extract_address(_entity), do: nil

  @impl true
  def get_by_id(id) do
    get_entity(id, [])
  end

  @doc """
  The provider's metadata as `Sig.OSINT.Providers` and `Sig.OSINT.ProviderRegistry` read
  it (the `Sig.OSINT.Provider` shape); results come from the ARES REST API (`Sig.OSINT.Providers.CzechRepublic.AresApi`).
  """
  def provider_info do
    %{
      id: @provider_id,
      name: "ARES",
      description: "Administrative Register of Economic Subjects - Czech business registry",
      country: "CZ",
      region: "Central Europe",
      category: :business_registry,
      url: @base_url,
      primary: true,
      priority: 9,
      reliability: 0.95,
      features: [:entity_search, :exact_match],
      authentication: :none,
      live: true
    }
  end

  @impl true
  def metadata do
    %{
      name: "ARES",
      url: @base_url,
      description: "Administrative Register of Economic Subjects - Czech business registry",
      fields: ["name", "ico", "address", "legal_form"],
      rate_limit: "No specific limits",
      supports: %{
        bulk_search: false,
        entity_details: true,
        documents: false,
        relationships: false,
        authentication: false
      },
      region: "Czech Republic",
      category: "business_registry"
    }
  end

  @impl true
  def validate_query(query) when is_map(query) do
    cond do
      map_size(query) == 0 ->
        {:error, "Query cannot be empty"}

      Map.has_key?(query, :name) and is_binary(query.name) and
          String.length(String.trim(query.name)) > 0 ->
        :ok

      Map.has_key?(query, :ico) and is_binary(query.ico) and
          String.length(String.trim(query.ico)) > 0 ->
        :ok

      true ->
        {:error, "Query must contain either 'name' or 'ico'"}
    end
  end

  def validate_query(_query) do
    {:error, "Query must be a map"}
  end
end
