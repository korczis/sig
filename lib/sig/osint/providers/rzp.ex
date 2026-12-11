defmodule Sig.OSINT.Providers.Rzp do
  @moduledoc """
  RŽP - Registr živnostenského podnikání provider.

  This provider interfaces with the Czech Trade Registry (RZP) to retrieve
  information about trade license holders and business activities.

  **Base URL**: https://rzp.gov.cz
  **API URL**: https://ares.gov.cz/ekonomicke-subjekty-v-be/rest/ekonomicke-subjekty-rzp
  **Category**: trade_registry
  **Region**: czech_republic
  **Authentication**: Not required

  The register's own CGI interface (`www.rzp.cz/cgi-bin/aps_cacheWEB.sh`) is gone (HTTP
  404); ARES publishes the register as its RŽP source, read through
  `Sig.OSINT.Providers.CzechRepublic.AresApi`. An 8-digit query is looked up as an IČO
  (`GET /ekonomicke-subjekty-rzp/{ico}`, with the trade licences); other text searches
  business names among the subjects ARES lists as registered in RŽP (the source's own
  search filters by IČO only). An unknown IČO is no result, and `{:error, :not_found}`
  from `get_entity/2`.

  ## Real Examples

  ```elixir
  # Search by ICO number
  {:ok, results} = Rzp.search("27074358", [])

  # Search by business name
  {:ok, results} = Rzp.search("Google", [])

  # Get entity details
  {:ok, entity} = Rzp.get_entity("27074358", [])
  ```

  ## Doctests

      iex> alias Sig.OSINT.Providers.Rzp
      iex> Rzp.search("", [])
      {:error, "Empty query"}

      iex> alias Sig.OSINT.Providers.Rzp
      iex> {:ok, results} = Rzp.search("test", [])
      iex> is_list(results)
      true

  """

  @behaviour Sig.OSINT.Behaviour

  alias Sig.OSINT.Providers.CzechRepublic.AresApi
  alias Sig.OSINT.Providers.Support.Query
  require Logger

  @provider_id :rzp
  @base_url "https://rzp.gov.cz"
  @timeout 25_000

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

      Logger.info("Searching RZP for: " <> query)

      cond do
        AresApi.valid_ico?(query) ->
          case AresApi.get(:rzp, query, timeout: timeout) do
            {:ok, register} -> {:ok, register |> records() |> Enum.map(&format_record/1)}
            {:error, :not_found} -> {:ok, []}
            {:error, reason} -> {:error, reason}
          end

        Regex.match?(~r/^\d+$/, query) ->
          {:ok, []}

        true ->
          search_by_name(query, max_results, timeout)
      end
    end
  end

  @impl true
  def get_by_id(entity_id) do
    get_entity(entity_id)
  end

  @doc """
  The provider's metadata as `Sig.OSINT.Providers` and `Sig.OSINT.ProviderRegistry` read
  it (the `Sig.OSINT.Provider` shape); results come from the RŽP source of the ARES REST API.
  """
  def provider_info do
    %{
      id: @provider_id,
      name: "RŽP - Trade Registry",
      description: "Czech Trade Registry providing information about trade license holders",
      country: "CZ",
      region: "Central Europe",
      category: :business_registry,
      url: @base_url,
      primary: true,
      priority: 8,
      reliability: 0.95,
      features: [:entity_search, :trade_licenses],
      authentication: :none,
      live: true
    }
  end

  @impl true
  def metadata do
    %{
      name: "RŽP - Trade Registry",
      url: @base_url,
      description: "Czech Trade Registry providing information about trade license holders",
      fields: ["name", "ico", "address", "trade_license"],
      rate_limit: "No explicit limits",
      supports: %{bulk_search: false, exact_match: true}
    }
  end

  @impl true
  def validate_query(query) when is_map(query) do
    cond do
      map_size(query) == 0 -> {:error, "Empty query"}
      true -> :ok
    end
  end

  def validate_query(query) when is_binary(query) do
    if String.trim(query) == "", do: {:error, "Empty query"}, else: :ok
  end

  def get_documents(_entity_id, _opts \\ []) do
    # RZP doesn't provide direct document access through API
    {:ok, []}
  end

  def get_relationships(_entity_id, _opts \\ []) do
    # RZP doesn't provide relationship data through API
    {:ok, []}
  end

  def get_entity(entity_id, opts \\ []) do
    timeout = Keyword.get(opts, :timeout, @timeout)

    Logger.info("Fetching RZP entity: " <> inspect(entity_id))

    case AresApi.get(:rzp, entity_id, timeout: timeout) do
      {:ok, register} ->
        case records(register) do
          [record | _] -> {:ok, format_record(record)}
          [] -> {:error, :not_found}
        end

      {:error, :invalid_ico} ->
        {:error, "Invalid IČO: " <> inspect(entity_id)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Private implementation functions

  # The RŽP source searches by IČO only: names are searched among all subjects, keeping
  # those ARES lists as active in RŽP.
  defp search_by_name(name, max_results, timeout) do
    filter = %{obchodniJmeno: name, start: 0, pocet: min(max_results, 1000)}

    with {:ok, body} <- AresApi.search(:subjects, filter, timeout: timeout) do
      {:ok,
       body
       |> Map.get("ekonomickeSubjekty", [])
       |> Enum.filter(&(get_in(&1, ["seznamRegistraci", "stavZdrojeRzp"]) == "AKTIVNI"))
       |> Enum.map(&format_subject/1)}
    end
  end

  # The primary record first
  defp records(%{"zaznamy" => records}) when is_list(records),
    do: Enum.sort_by(records, &(&1["primarniZaznam"] != true))

  defp records(_register), do: []

  defp format_record(record) do
    ico = record["ico"]

    %{
      id: ico,
      name: record["obchodniJmeno"],
      provider: @provider_id,
      ico: ico,
      type: "trade_license_holder",
      trade_licenses: Enum.map(record["zivnosti"] || [], &format_license/1),
      source_url: AresApi.url(:rzp, ico || "")
    }
  end

  defp format_subject(subject) do
    ico = subject["ico"]

    %{
      id: ico,
      name: subject["obchodniJmeno"],
      provider: @provider_id,
      ico: ico,
      address: get_in(subject, ["sidlo", "textovaAdresa"]),
      type: "trade_license_holder",
      source_url: AresApi.url(:rzp, ico || "")
    }
  end

  defp format_license(license) do
    %{
      subject: license["predmetPodnikani"],
      kind: license["druhZivnosti"],
      since: license["datumVzniku"],
      until: license["datumZaniku"]
    }
  end
end
