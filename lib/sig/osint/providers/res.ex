defmodule Sig.OSINT.Providers.RES do
  @moduledoc """
  Provider for RES (Registry of Economic Subjects) data.

  RES is a public registry of economic subjects in the Czech Republic,
  maintained by the Czech Statistical Office. It is one of the primary
  official sources of information about companies and entrepreneurs: name, seat,
  legal form, dates, and business activities by CZ-NACE classification.

  ## Data source

  ARES publishes RES as its RES source (`GET /ekonomicke-subjekty-res/{ico}`, read
  through `Sig.OSINT.Providers.CzechRepublic.AresApi`). The `apl.czso.cz/res/api/v1`
  interface this provider used to call does not exist (it redirects to a web page), and
  its responses were never parsed.

  - An 8-digit IČO (or `%{id: ico}`) is looked up; an unknown IČO is no result, and
    `{:error, :not_found}` from `get_entity/2`.
  - Other text searches business names among the subjects ARES lists as active in RES
    (the RES source's own search filters by IČO only).

  RES records no relationships or documents: `get_documents/2` and
  `get_relationships/2` return `{:ok, []}`.

  ## Options

  - `:max_results`: maximum number of name search results (default: `50`)
  - `:timeout`: request timeout in milliseconds (default: `10000`)
  """

  @behaviour Sig.OSINT.Provider

  alias Sig.OSINT.Providers.CzechRepublic.AresApi

  @timeout 10_000

  @impl Sig.OSINT.Provider
  def search(query, opts \\ []) do
    timeout = Keyword.get(opts, :timeout, @timeout)
    max_results = Keyword.get(opts, :max_results, 50)

    case normalize_query(query) do
      {:ico, ico} -> lookup(ico, timeout)
      {:name, name} -> search_by_name(name, max_results, timeout)
      :none -> {:ok, []}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl Sig.OSINT.Provider
  def get_entity(entity_id, opts \\ []) do
    timeout = Keyword.get(opts, :timeout, @timeout)

    case normalize_query(entity_id) do
      {:ico, ico} ->
        case lookup(ico, timeout) do
          {:ok, [entity | _]} -> {:ok, entity}
          {:ok, []} -> {:error, :not_found}
          {:error, reason} -> {:error, reason}
        end

      _other ->
        {:error, "Invalid IČO: " <> inspect(entity_id)}
    end
  end

  @impl Sig.OSINT.Provider
  def get_documents(_entity_id, _opts \\ []), do: {:ok, []}

  @impl Sig.OSINT.Provider
  def get_relationships(_entity_id, _opts \\ []), do: {:ok, []}

  @impl Sig.OSINT.Provider
  def provider_info do
    %{
      id: :res,
      name: "RES",
      description: "Registry of Economic Subjects",
      url: "https://apl.czso.cz/res/",
      country: "CZ",
      language: "cs",
      data_types: [:entity],
      entity_types: [:company, :entrepreneur, :state_authority, :association],
      primary: true,
      priority: 8,
      reliability: 0.95,
      source_type: :official,
      last_updated: ~D[2025-09-01],
      rate_limits: %{
        max_requests_per_second: 2,
        max_requests_per_minute: 60,
        max_requests_per_day: 1000
      },
      features: [
        :basic_info,
        :address,
        :legal_form,
        :registration_date,
        :business_activities,
        :nace_codes
      ],
      live: true
    }
  end

  # Private functions

  defp normalize_query(%{} = query) do
    value = query[:id] || query[:ico] || query[:name]
    if is_binary(value), do: normalize_query(value), else: {:error, "Invalid query format"}
  end

  defp normalize_query(query) when is_binary(query) do
    query = String.trim(query)

    cond do
      query == "" -> {:error, "Empty query"}
      AresApi.valid_ico?(query) -> {:ico, query}
      Regex.match?(~r/^\d+$/, query) -> :none
      true -> {:name, query}
    end
  end

  defp normalize_query(_query), do: {:error, "Invalid query format"}

  defp lookup(ico, timeout) do
    case AresApi.get(:res, ico, timeout: timeout) do
      {:ok, %{"zaznamy" => records}} when is_list(records) ->
        {:ok, records |> Enum.sort_by(&(&1["primarniZaznam"] != true)) |> Enum.map(&format/1)}

      {:ok, _body} ->
        {:ok, []}

      {:error, :not_found} ->
        {:ok, []}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # The RES source searches by IČO only: names are searched among all subjects, keeping
  # those ARES lists as active in RES.
  defp search_by_name(name, max_results, timeout) do
    filter = %{obchodniJmeno: name, start: 0, pocet: min(max_results, 1000)}

    with {:ok, body} <- AresApi.search(:subjects, filter, timeout: timeout) do
      {:ok,
       body
       |> Map.get("ekonomickeSubjekty", [])
       |> Enum.filter(&(get_in(&1, ["seznamRegistraci", "stavZdrojeRes"]) == "AKTIVNI"))
       |> Enum.map(&format/1)}
    end
  end

  defp format(record) do
    ico = record["ico"]

    %{
      id: ico,
      ico: ico,
      name: record["obchodniJmeno"],
      address: get_in(record, ["sidlo", "textovaAdresa"]),
      legal_form: record["pravniForma"],
      established: record["datumVzniku"],
      dissolved: record["datumZaniku"],
      nace: record["czNace"],
      main_nace: record["czNacePrevazujici"],
      source: :res,
      source_url: AresApi.url(:res, ico || "")
    }
  end
end
