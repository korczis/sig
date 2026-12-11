defmodule Sig.OSINT.Providers.DPH do
  @moduledoc """
  Provider for DPH (Daň z přidané hodnoty) Registry data.

  The DPH Registry is the Czech Value Added Tax (VAT) registry maintained by
  the Financial Administration of the Czech Republic. It records who is registered
  for VAT in the Czech Republic and under which VAT number (DIČ).

  ## Data source

  ARES publishes the VAT registration of every economic subject: its consolidated
  record (`GET /ekonomicke-subjekty/{ico}`, read through
  `Sig.OSINT.Providers.CzechRepublic.AresApi`) carries the DIČ and the state of the DPH
  source (`seznamRegistraci.stavZdrojeDph`). The `adisreg.mfcr.cz` pages this provider
  used to request are HTML forms, not an API, and their responses were never parsed.

  - A VAT number `CZ` + 8 digits (a legal person's DIČ is its IČO) or an 8-digit IČO is
    looked up; it is a result when ARES records that subject as an active VAT payer.
  - Other text searches business names among the subjects ARES lists as VAT payers.
  - A natural person's DIČ (`CZ` + birth number) cannot be looked up in ARES: no result.

  Unreliable payer status and published bank accounts are served by the Financial
  Administration's `rozhraniCRPDPH` SOAP service, which this provider does not read.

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
      {:lookup, ico} -> lookup(ico, timeout)
      {:name, name} -> search_by_name(name, max_results, timeout)
      :none -> {:ok, []}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl Sig.OSINT.Provider
  def get_entity(entity_id, opts \\ []) do
    timeout = Keyword.get(opts, :timeout, @timeout)

    case normalize_query(entity_id) do
      {:lookup, ico} ->
        case lookup(ico, timeout) do
          {:ok, [entity]} -> {:ok, entity}
          {:ok, []} -> {:error, :not_found}
          {:error, reason} -> {:error, reason}
        end

      _other ->
        {:error, "Invalid VAT number or IČO: " <> inspect(entity_id)}
    end
  end

  @impl Sig.OSINT.Provider
  def get_documents(_entity_id, _opts \\ []), do: {:ok, []}

  @impl Sig.OSINT.Provider
  def get_relationships(_entity_id, _opts \\ []), do: {:ok, []}

  @impl Sig.OSINT.Provider
  def provider_info do
    %{
      id: :dph,
      name: "DPH Registry",
      description: "Czech Value Added Tax (VAT) Registry",
      url: "https://adisreg.mfcr.cz/",
      country: "CZ",
      language: "cs",
      data_types: [:entity],
      entity_types: [:company, :individual, :vat_group],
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
      features: [:vat_status],
      live: true
    }
  end

  # Private functions

  defp normalize_query(%{} = query) do
    value = query[:vat_number] || query[:id] || query[:ico] || query[:name]
    if is_binary(value), do: normalize_query(value), else: {:error, "Invalid query format"}
  end

  defp normalize_query(query) when is_binary(query) do
    query = String.trim(query)
    id = String.upcase(query)

    cond do
      query == "" -> {:error, "Empty query"}
      Regex.match?(~r/^CZ\d{8}$/, id) -> {:lookup, String.slice(id, 2, 8)}
      Regex.match?(~r/^\d{8}$/, id) -> {:lookup, id}
      Regex.match?(~r/^(CZ)?\d+$/, id) -> :none
      true -> {:name, query}
    end
  end

  defp normalize_query(_query), do: {:error, "Invalid query format"}

  defp lookup(ico, timeout) do
    case AresApi.get(:subjects, ico, timeout: timeout) do
      {:ok, subject} -> {:ok, vat_entities([subject])}
      {:error, :not_found} -> {:ok, []}
      {:error, reason} -> {:error, reason}
    end
  end

  defp search_by_name(name, max_results, timeout) do
    filter = %{obchodniJmeno: name, start: 0, pocet: min(max_results, 1000)}

    with {:ok, body} <- AresApi.search(:subjects, filter, timeout: timeout) do
      {:ok, body |> Map.get("ekonomickeSubjekty", []) |> vat_entities()}
    end
  end

  # The subjects ARES records with a DIČ and an active DPH source
  defp vat_entities(subjects) do
    for subject <- subjects,
        dic = subject["dic"],
        is_binary(dic),
        get_in(subject, ["seznamRegistraci", "stavZdrojeDph"]) == "AKTIVNI" do
      %{
        id: dic,
        vat_number: dic,
        ico: subject["ico"],
        name: subject["obchodniJmeno"],
        address: get_in(subject, ["sidlo", "textovaAdresa"]),
        tax_office: subject["financniUrad"],
        vat_group_number: subject["dicSkDph"],
        status: :registered,
        source: :dph,
        source_url: AresApi.url(:subjects, subject["ico"] || "")
      }
    end
  end
end
