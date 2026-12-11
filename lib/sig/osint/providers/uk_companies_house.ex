defmodule Sig.OSINT.Providers.UkCompaniesHouse do
  @moduledoc """
  UK Companies House provider.

  This provider interfaces with the UK Companies House API to retrieve
  information about UK companies, officers, and filings.

  **Base URL**: https://api.company-information.service.gov.uk
  **Website**: https://www.gov.uk/government/organisations/companies-house
  **Category**: business_registry
  **Region**: united_kingdom
  **Authentication**: Required (API key)

  ## Setup

  To use this provider, you need to obtain an API key from Companies House:
  1. Register at https://developer.company-information.service.gov.uk/
  2. Create an application and get your API key
  3. Set the API key in your configuration or environment:

  ```elixir
  config :sig, :uk_companies_house_api_key, "your_api_key_here"
  ```

  Or set environment variable: `UK_COMPANIES_HOUSE_API_KEY`

  Without a key (unset or empty) every call returns `{:error, :api_key_missing}` and
  makes no request.

  ## Real Examples

  ```elixir
  # Search for companies
  {:ok, results} = UkCompaniesHouse.search("Google UK", [])

  # Search for a specific company number
  {:ok, results} = UkCompaniesHouse.search("08085233", [])

  # Get company details
  {:ok, company} = UkCompaniesHouse.get_entity("08085233", [])

  # Get company officers
  {:ok, documents} = UkCompaniesHouse.get_documents("08085233", [])

  # Without an API key, whatever the query
  {:error, :api_key_missing} = UkCompaniesHouse.search("Google UK", [])
  {:error, :api_key_missing} = UkCompaniesHouse.search("", [])

  # With a key, an empty query is refused before any request
  {:error, "Empty query"} = UkCompaniesHouse.search("", [])
  ```
  """

  @behaviour Sig.OSINT.Behaviour

  alias Sig.OSINT.HTTPClient
  alias Sig.OSINT.Providers.Support.Query
  require Logger

  @provider_id :uk_companies_house
  @base_url "https://api.company-information.service.gov.uk"
  @timeout 10_000

  @impl true
  def search(query, options \\ [], opts \\ [])

  # A query map (Sig.OSINT.Provider.search/2) searches by its identifier or name
  def search(query, options, opts) when is_map(query),
    do: search(Query.text(query), options, opts)

  def search(query, options, opts) do
    # Callers pass options second (Sig.OSINT.ProviderAdapter) or third
    opts = Keyword.merge(options, opts)

    # The key comes first: without one every call answers {:error, :api_key_missing}
    api_key = get_api_key()

    cond do
      is_nil(api_key) ->
        {:error, :api_key_missing}

      String.trim(query) == "" ->
        {:error, "Empty query"}

      true ->
        timeout = Keyword.get(opts, :timeout, @timeout)

        headers = [
          {"Authorization", "Basic " <> Base.encode64(api_key <> ":")},
          {"User-Agent", "Sig-OSINT-Client/1.0.0"},
          {"Accept", "application/json"}
        ]

        search_url = @base_url <> "/search/companies?q=" <> URI.encode(query)

        Logger.info("Searching UK Companies House for: " <> query)

        case HTTPClient.get(search_url, timeout: timeout, headers: headers, rate_limit: true) do
          {:ok, response} ->
            parse_search_response(response, query)

          {:error, reason} ->
            Logger.error("UK Companies House search failed: " <> inspect(reason))
            {:error, "Search failed: " <> inspect(reason)}
        end
    end
  end

  def get_entity(entity_id, opts \\ []) do
    api_key = get_api_key()

    if is_nil(api_key) do
      {:error, :api_key_missing}
    else
      timeout = Keyword.get(opts, :timeout, @timeout)

      headers = [
        {"Authorization", "Basic " <> Base.encode64(api_key <> ":")},
        {"User-Agent", "Sig-OSINT-Client/1.0.0"},
        {"Accept", "application/json"}
      ]

      detail_url = @base_url <> "/company/" <> entity_id

      Logger.info("Fetching UK Companies House entity: " <> entity_id)

      case HTTPClient.get(detail_url, timeout: timeout, headers: headers, rate_limit: true) do
        {:ok, response} ->
          parse_entity_response(response, entity_id)

        {:error, reason} ->
          Logger.error("UK Companies House entity fetch failed: " <> inspect(reason))
          {:error, "Entity fetch failed: " <> inspect(reason)}
      end
    end
  end

  def get_documents(entity_id, opts \\ []) do
    api_key = get_api_key()

    if is_nil(api_key) do
      {:error, :api_key_missing}
    else
      timeout = Keyword.get(opts, :timeout, @timeout)

      headers = [
        {"Authorization", "Basic " <> Base.encode64(api_key <> ":")},
        {"User-Agent", "Sig-OSINT-Client/1.0.0"},
        {"Accept", "application/json"}
      ]

      # Get company officers
      officers_url = @base_url <> "/company/" <> entity_id <> "/officers"

      case HTTPClient.get(officers_url, timeout: timeout, headers: headers, rate_limit: true) do
        {:ok, response} ->
          parse_officers_response(response, entity_id)

        {:error, reason} ->
          Logger.error("UK Companies House officers fetch failed: " <> inspect(reason))
          {:error, "Officers fetch failed: " <> inspect(reason)}
      end
    end
  end

  def get_relationships(entity_id, opts \\ []) do
    # Get PSCs (People with Significant Control) for relationship data
    api_key = get_api_key()

    if is_nil(api_key) do
      {:error, :api_key_missing}
    else
      timeout = Keyword.get(opts, :timeout, @timeout)

      headers = [
        {"Authorization", "Basic " <> Base.encode64(api_key <> ":")},
        {"User-Agent", "Sig-OSINT-Client/1.0.0"},
        {"Accept", "application/json"}
      ]

      psc_url = @base_url <> "/company/" <> entity_id <> "/persons-with-significant-control"

      case HTTPClient.get(psc_url, timeout: timeout, headers: headers, rate_limit: true) do
        {:ok, response} ->
          parse_psc_response(response, entity_id)

        {:error, reason} ->
          Logger.warning("UK Companies House PSC fetch failed: " <> inspect(reason))
          # PSC data may not always be available
          {:ok, []}
      end
    end
  end

  # Private implementation functions

  # An unset or empty key is missing
  defp get_api_key do
    case Application.get_env(:sig, :uk_companies_house_api_key) ||
           System.get_env("UK_COMPANIES_HOUSE_API_KEY") do
      key when is_binary(key) and key != "" -> key
      _missing -> nil
    end
  end

  defp parse_search_response(response, _query) do
    case response.status do
      200 ->
        case response.body do
          %{"items" => companies} when is_list(companies) ->
            entities = Enum.map(companies, &format_company_entity/1)
            {:ok, entities}

          %{"total_results" => 0} ->
            {:ok, []}

          body ->
            Logger.warning("Unexpected UK Companies House search response: " <> inspect(body))
            {:ok, []}
        end

      401 ->
        {:error, "Invalid API key"}

      403 ->
        {:error, "API access forbidden"}

      429 ->
        {:error, "Rate limit exceeded"}

      status when status >= 400 ->
        {:error, "HTTP error: " <> to_string(status)}

      _ ->
        {:error, "Unexpected response"}
    end
  end

  defp parse_entity_response(response, _entity_id) do
    case response.status do
      200 ->
        case response.body do
          company when is_map(company) ->
            entity = format_company_details(company)
            {:ok, entity}

          body ->
            Logger.warning("Unexpected UK Companies House entity response: " <> inspect(body))
            {:error, "Invalid entity response"}
        end

      404 ->
        {:error, "Company not found"}

      401 ->
        {:error, "Invalid API key"}

      403 ->
        {:error, "API access forbidden"}

      status when status >= 400 ->
        {:error, "HTTP error: " <> to_string(status)}

      _ ->
        {:error, "Unexpected response"}
    end
  end

  defp parse_officers_response(response, entity_id) do
    case response.status do
      200 ->
        case response.body do
          %{"items" => officers} when is_list(officers) ->
            documents =
              Enum.map(officers, fn officer ->
                %{
                  id:
                    "officer_" <> (officer["links"]["officer"]["appointments"] || generate_id()),
                  title: "Officer: " <> (officer["name"] || "Unknown"),
                  type: "officer",
                  provider: @provider_id,
                  entity_id: entity_id,
                  officer_role: officer["officer_role"],
                  appointed_on: officer["appointed_on"],
                  nationality: officer["nationality"],
                  country_of_residence: officer["country_of_residence"],
                  source_url: @base_url <> "/company/" <> entity_id <> "/officers"
                }
              end)

            {:ok, documents}

          %{"total_results" => 0} ->
            {:ok, []}

          body ->
            Logger.warning("Unexpected UK Companies House officers response: " <> inspect(body))
            {:ok, []}
        end

      404 ->
        # No officers data available
        {:ok, []}

      401 ->
        {:error, "Invalid API key"}

      403 ->
        {:error, "API access forbidden"}

      status when status >= 400 ->
        {:error, "HTTP error: " <> to_string(status)}

      _ ->
        {:ok, []}
    end
  end

  defp parse_psc_response(response, entity_id) do
    case response.status do
      200 ->
        case response.body do
          %{"items" => pscs} when is_list(pscs) ->
            relationships =
              Enum.map(pscs, fn psc ->
                %{
                  from: entity_id,
                  to:
                    psc["name"] ||
                      psc["name_elements"]["forename"] <> " " <> psc["name_elements"]["surname"],
                  type: "significant_control",
                  provider: @provider_id,
                  control_nature: psc["natures_of_control"] || [],
                  notified_on: psc["notified_on"],
                  source_url:
                    @base_url <> "/company/" <> entity_id <> "/persons-with-significant-control"
                }
              end)

            {:ok, relationships}

          %{"total_results" => 0} ->
            {:ok, []}

          body ->
            Logger.warning("Unexpected UK Companies House PSC response: " <> inspect(body))
            {:ok, []}
        end

      404 ->
        # No PSC data available
        {:ok, []}

      401 ->
        {:error, "Invalid API key"}

      403 ->
        {:error, "API access forbidden"}

      _ ->
        {:ok, []}
    end
  end

  defp format_company_entity(company) do
    %{
      id: company["company_number"],
      name: company["title"],
      provider: @provider_id,
      company_number: company["company_number"],
      company_status: company["company_status"],
      company_type: company["company_type"],
      date_of_creation: company["date_of_creation"],
      address: format_address(company["address"]),
      description: company["description"],
      source_url: @base_url <> "/company/" <> company["company_number"]
    }
  end

  defp format_company_details(company) do
    %{
      id: company["company_number"],
      name: company["company_name"],
      provider: @provider_id,
      company_number: company["company_number"],
      company_status: company["company_status"],
      company_type: company["company_type"],
      date_of_creation: company["date_of_creation"],
      date_of_cessation: company["date_of_cessation"],
      jurisdiction: company["jurisdiction"],
      sic_codes: company["sic_codes"] || [],
      registered_office_address: format_address(company["registered_office_address"]),
      accounts: company["accounts"],
      confirmation_statement: company["confirmation_statement"],
      has_been_liquidated: company["has_been_liquidated"],
      has_charges: company["has_charges"],
      has_insolvency_history: company["has_insolvency_history"],
      source_url: @base_url <> "/company/" <> company["company_number"]
    }
  end

  defp format_address(nil), do: nil

  defp format_address(address) when is_map(address) do
    parts =
      [
        address["care_of"],
        address["po_box"],
        address["premises"],
        address["address_line_1"],
        address["address_line_2"],
        address["locality"],
        address["region"],
        address["postal_code"],
        address["country"]
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.join(", ")

    if parts == "", do: nil, else: parts
  end

  defp generate_id do
    :crypto.strong_rand_bytes(4) |> Base.encode16(case: :lower)
  end

  @impl true
  def get_by_id(id) do
    get_entity(id, [])
  end

  @doc """
  The provider's metadata as `Sig.OSINT.Providers` and `Sig.OSINT.ProviderRegistry` read
  it (the `Sig.OSINT.Provider` shape); results come from the Companies House API, which needs an API key.
  """
  def provider_info do
    %{
      id: @provider_id,
      name: "UK Companies House",
      description: "UK Companies House API for company information, officers, and filings",
      country: "GB",
      region: "United Kingdom",
      category: :business_registry,
      url: @base_url,
      primary: true,
      priority: 9,
      reliability: 0.95,
      features: [:entity_search, :detailed_info, :document_search, :relationship_search],
      authentication: :api_key,
      live: true
    }
  end

  @impl true
  def metadata do
    %{
      name: "UK Companies House",
      url: @base_url,
      description: "UK Companies House API for company information, officers, and filings",
      fields: ["name", "company_number", "sic_codes", "company_status"],
      rate_limit: "600 requests per 5 minutes",
      supports: %{
        bulk_search: false,
        entity_details: true,
        documents: true,
        relationships: true,
        authentication: true
      },
      region: "United Kingdom",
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

      Map.has_key?(query, :company_number) and is_binary(query.company_number) and
          String.length(String.trim(query.company_number)) > 0 ->
        :ok

      true ->
        {:error, "Query must contain either 'name' or 'company_number'"}
    end
  end

  def validate_query(_query) do
    {:error, "Query must be a map"}
  end
end
