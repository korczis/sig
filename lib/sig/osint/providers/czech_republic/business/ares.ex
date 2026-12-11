defmodule Sig.OSINT.Providers.CzechRepublic.Business.ARES do
  @moduledoc """
  ARES (Administrative Register of Economic Subjects) provider.

  ARES is the official Czech Republic registry of economic subjects maintained
  by the Ministry of Finance. It provides comprehensive data about companies,
  entrepreneurs, and other economic entities in the Czech Republic.

  ## Data source

  The ARES REST API, read through `Sig.OSINT.Providers.CzechRepublic.AresApi` (the
  `wwwinfo.mfcr.cz` XML interface this provider used to call is retired):

  - `search/2`: an 8-digit string is looked up as an IČO, other text searches business
    names, and a map may combine `:ico`, `:name`, `:address` and `:legal_form`
    (`POST /ekonomicke-subjekty/vyhledat`). ARES refuses a search matching more than
    1,000 subjects: `{:error, :too_many_results}`.
  - `get_entity/2`: the consolidated subject (`GET /ekonomicke-subjekty/{ico}`). ARES holds
    no financial statements: `include_financial: true` (the default) adds the subject's
    tax registration as `:financial` (VAT number, tax office, VAT payer state).
  - `get_relationships/2`: the current statutory body members (`:manager`) and
    shareholders (`:owner`) from the public register (`GET /ekonomicke-subjekty-vr/{ico}`).
  - `get_documents/2`: a reference to the subject's public register search on Justice.cz,
    where the Collection of Documents is; ARES serves no documents itself.

  API documentation: https://ares.gov.cz/ekonomicke-subjekty-v-be/rest/v3/api-docs
  """

  @behaviour Sig.OSINT.Provider

  require Logger
  alias Sig.OSINT.Providers.CzechRepublic.AresApi

  @timeout 15_000

  @impl true
  def provider_info do
    %{
      id: :ares_business,
      name: "ARES - Administrative Register of Economic Subjects",
      description: "Official Czech Republic business registry",
      country: "CZ",
      region: "Central Europe",
      category: :business_registry,
      subcategory: :government_official,
      url: "https://ares.gov.cz/",
      api_url: AresApi.url(:subjects, ""),
      language: "cs",
      data_types: [:entity, :relationship],
      entity_types: [:company, :entrepreneur, :branch, :subsidiary],
      primary: true,
      priority: 10,
      reliability: 0.98,
      source_type: :official,
      last_updated: ~D[2025-01-13],
      rate_limits: %{
        max_requests_per_second: 2,
        max_requests_per_hour: 3600,
        burst_limit: 10
      },
      features: [
        :entity_search,
        :exact_match,
        :relationship_mapping,
        :address_search,
        :legal_form_filter
      ],
      authentication: :none,
      cost: :free,
      live: true
    }
  end

  @impl true
  def search(query, opts \\ []) do
    Logger.info("Searching ARES with query: #{inspect(query)}")

    max_results = Keyword.get(opts, :max_results, 100)
    search_type = Keyword.get(opts, :search_type, :all)
    timeout = Keyword.get(opts, :timeout, @timeout)

    with {:ok, normalized_query} <- normalize_query(query) do
      # Only proceed with entity searches
      if search_type in [:all, :entity] do
        do_search(normalized_query, max_results, timeout)
      else
        {:ok, []}
      end
    end
  end

  @impl true
  def get_entity(entity_id, opts \\ []) do
    Logger.info("Getting ARES entity with ID: #{inspect(entity_id)}")

    include_financial = Keyword.get(opts, :include_financial, true)
    timeout = Keyword.get(opts, :timeout, @timeout)

    case AresApi.get(:subjects, entity_id, timeout: timeout) do
      {:ok, subject} ->
        entity = format_entity(subject)

        {:ok,
         if(include_financial,
           do: Map.put(entity, :financial, tax_registration(subject)),
           else: entity
         )}

      {:error, :invalid_ico} ->
        {:error, "Invalid IČO format: #{inspect(entity_id)}"}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @impl true
  def get_documents(entity_id, _opts \\ []) do
    Logger.info("Getting ARES documents for entity: #{inspect(entity_id)}")

    if AresApi.valid_ico?(entity_id) do
      {:ok,
       [
         %{
           id: "ares_doc_ref_#{entity_id}",
           entity_id: entity_id,
           type: "external_reference",
           title: "Public register and Collection of Documents (Justice.cz)",
           url: "https://or.justice.cz/ias/ui/rejstrik-$firma?ico=#{entity_id}",
           provider: "justice.cz",
           confidence: 0.95
         }
       ]}
    else
      {:ok, []}
    end
  end

  @impl true
  def get_relationships(entity_id, opts \\ []) do
    Logger.info("Getting ARES relationships for entity: #{inspect(entity_id)}")

    relationship_types = Keyword.get(opts, :relationship_types, :all)
    timeout = Keyword.get(opts, :timeout, @timeout)

    case AresApi.get(:vr, entity_id, timeout: timeout) do
      {:ok, register} ->
        {:ok, register |> relationships(entity_id) |> filter_types(relationship_types)}

      # A subject outside the public register (a sole trader, say) has no recorded bodies
      {:error, :not_found} ->
        {:ok, []}

      {:error, :invalid_ico} ->
        {:error, "Invalid IČO format: #{inspect(entity_id)}"}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Private implementation functions

  defp normalize_query(query) when is_binary(query) do
    query = String.trim(query)

    cond do
      query == "" -> {:error, "Empty query"}
      AresApi.valid_ico?(query) -> {:ok, %{ico: query}}
      Regex.match?(~r/^\d+$/, query) -> {:error, "Invalid IČO format: #{inspect(query)}"}
      String.length(query) < 3 -> {:error, "Query too short"}
      true -> {:ok, %{name: query}}
    end
  end

  defp normalize_query(%{} = query) do
    normalized =
      query
      |> Map.new(fn {k, v} -> {to_string(k), to_string(v)} end)
      |> normalize_query_fields()

    if normalized == %{}, do: {:error, "Invalid search parameters"}, else: {:ok, normalized}
  end

  defp normalize_query(_query), do: {:error, "Invalid query format"}

  defp normalize_query_fields(query) do
    %{}
    |> add_if_present(query, "ico", :ico)
    |> add_if_present(query, "name", :name)
    |> add_if_present(query, "company_name", :name)
    |> add_if_present(query, "address", :address)
    |> add_if_present(query, "legal_form", :legal_form)
  end

  defp add_if_present(result, source, key, target_key) do
    if Map.has_key?(source, key) and source[key] != "" do
      Map.put(result, target_key, source[key])
    else
      result
    end
  end

  # An IČO alone is a lookup; anything else is a search with the ARES filter
  defp do_search(%{ico: ico} = query, _max_results, timeout) when map_size(query) == 1 do
    case AresApi.get(:subjects, ico, timeout: timeout) do
      {:ok, subject} -> {:ok, [format_entity(subject)]}
      {:error, :not_found} -> {:ok, []}
      {:error, :invalid_ico} -> {:error, "Invalid IČO format: #{inspect(ico)}"}
      {:error, reason} -> {:error, reason}
    end
  end

  defp do_search(query, max_results, timeout) do
    filter =
      Enum.reduce(query, %{start: 0, pocet: min(max_results, 1000)}, fn
        {:ico, ico}, acc -> Map.put(acc, :ico, [ico])
        {:name, name}, acc -> Map.put(acc, :obchodniJmeno, name)
        {:address, address}, acc -> Map.put(acc, :sidlo, %{textovaAdresa: address})
        {:legal_form, code}, acc -> Map.put(acc, :pravniForma, [code])
      end)

    case AresApi.search(:subjects, filter, timeout: timeout) do
      {:ok, body} ->
        {:ok, body |> Map.get("ekonomickeSubjekty", []) |> Enum.map(&format_entity/1)}

      {:error, reason} ->
        Logger.warning("ARES search failed: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp format_entity(subject) do
    ico = subject["ico"] || subject["icoId"]

    %{
      id: ico,
      name: subject["obchodniJmeno"],
      type: entity_type(subject["pravniForma"]),
      legal_form: subject["pravniForma"],
      ico: ico,
      dic: subject["dic"],
      address: address(subject["sidlo"]),
      status: if(subject["datumZaniku"], do: :dissolved, else: :active),
      founded: date(subject["datumVzniku"]),
      confidence: 0.98,
      source: "ARES",
      last_updated: updated_at(subject["datumAktualizace"]),
      source_url: AresApi.url(:subjects, ico || "")
    }
  end

  # Legal form codes 10x (codebook PravniForma) are natural persons in business
  defp entity_type("10" <> _), do: :entrepreneur
  defp entity_type(_code), do: :company

  defp address(%{} = sidlo) do
    %{
      street:
        [sidlo["nazevUlice"], sidlo["cisloDomovni"]] |> Enum.reject(&is_nil/1) |> Enum.join(" "),
      city: sidlo["nazevObce"],
      postal_code: sidlo["psc"] && to_string(sidlo["psc"]),
      country: sidlo["kodStatu"],
      text: sidlo["textovaAdresa"]
    }
  end

  defp address(_sidlo), do: nil

  defp tax_registration(subject) do
    %{
      vat_number: subject["dic"],
      tax_office: subject["financniUrad"],
      vat_payer: get_in(subject, ["seznamRegistraci", "stavZdrojeDph"]) == "AKTIVNI"
    }
  end

  defp date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      {:error, _reason} -> nil
    end
  end

  defp date(_value), do: nil

  defp updated_at(value) do
    case date(value) do
      nil -> nil
      date -> DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
    end
  end

  # The current (not deleted) members of the statutory bodies and the shareholders
  defp relationships(%{"zaznamy" => records}, ico) when is_list(records) do
    record = Enum.find(records, List.first(records), & &1["primarniZaznam"])

    managers =
      for body <- current(record["statutarniOrgany"]),
          member <- current(body["clenoveOrganu"]),
          do: relationship(ico, member, :manager)

    owners =
      for body <- current(record["spolecnici"]) ++ current(record["akcionari"]),
          member <- current(body["clenoveOrganu"] || body["spolecnik"] || []),
          do: relationship(ico, member, :owner)

    Enum.reject(managers ++ owners, &is_nil/1)
  end

  defp relationships(_register, _ico), do: []

  defp current(entries) when is_list(entries), do: Enum.reject(entries, & &1["datumVymazu"])
  defp current(_entries), do: []

  defp relationship(ico, member, type) do
    case party(member) do
      nil ->
        nil

      {party_id, name} ->
        %{
          id: "rel_#{ico}_#{type}_#{party_id}",
          from_entity: ico,
          to_entity: party_id,
          to_name: name,
          relationship_type: type,
          role: member["nazevAngazma"],
          strength: 1.0,
          confidence: 0.95,
          source: "ARES",
          established_date: date(member["datumZapisu"])
        }
    end
  end

  defp party(%{"pravnickaOsoba" => %{} = company}) do
    name = company["obchodniJmeno"]
    if company["ico"] || name, do: {company["ico"] || name, name}
  end

  defp party(%{"fyzickaOsoba" => %{} = person}) do
    name = [person["jmeno"], person["prijmeni"]] |> Enum.reject(&is_nil/1) |> Enum.join(" ")
    if name != "", do: {name, name}
  end

  defp party(_member), do: nil

  defp filter_types(relationships, :all), do: relationships

  defp filter_types(relationships, types) when is_list(types),
    do: Enum.filter(relationships, &(&1.relationship_type in types))

  defp filter_types(relationships, type),
    do: Enum.filter(relationships, &(&1.relationship_type == type))
end
