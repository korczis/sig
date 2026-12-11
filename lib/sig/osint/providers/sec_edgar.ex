defmodule Sig.OSINT.Providers.SecEdgar do
  @moduledoc """
  SEC EDGAR (Electronic Data Gathering, Analysis, and Retrieval) provider.

  This provider interfaces with the US Securities and Exchange Commission's
  EDGAR database to retrieve information about public companies, filings,
  and financial statements.

  **Base URL**: https://data.sec.gov
  **Website**: https://www.sec.gov/edgar
  **Category**: financial_regulatory
  **Region**: united_states
  **Authentication**: Not required (but User-Agent header is mandatory)

  ## Data sources

  - Names and tickers: `https://www.sec.gov/files/company_tickers.json`, the SEC's
    "ticker, CIK, EDGAR conformed company name associations" (Accessing EDGAR Data),
    fetched once per six hours. A name matches when it is contained in a company's
    conformed name, ignoring case and punctuation; a ticker matches exactly. Only
    companies with a ticker are listed there.
  - A CIK: `data.sec.gov/api/xbrl/companyfacts/CIK##########.json`.
  - Filings: `data.sec.gov/submissions/CIK##########.json` (EDGAR Application
    Programming Interfaces).

  The `cgi-bin/browse-edgar` company search this provider used to call is not one of
  these interfaces and answers `output=xml` with an HTML page. Every request is made
  once: a 404 is an answer, and the caller's timeout bounds the call.

  ## Setup

  SEC requires a proper User-Agent header for all requests. The provider
  automatically includes a compliant User-Agent, but you can customize it:

  ```elixir
  config :sig, :sec_user_agent, "Your Company Name yourname@company.com"
  ```

  ## Real Examples

  ```elixir
  # Search by company name
  {:ok, results} = SecEdgar.search("Apple Inc", [])

  # Search by ticker symbol
  {:ok, results} = SecEdgar.search("AAPL", [])

  # Search by CIK (Central Index Key)
  {:ok, results} = SecEdgar.search("320193", [])

  # Get company details
  {:ok, company} = SecEdgar.get_entity("320193", [])

  # Get recent filings
  {:ok, filings} = SecEdgar.get_documents("320193", [])
  ```

  ## Doctests

      iex> alias Sig.OSINT.Providers.SecEdgar
      iex> SecEdgar.search("", [])
      {:error, "Empty query"}

      iex> alias Sig.OSINT.Providers.SecEdgar
      iex> {:ok, results} = SecEdgar.search("test", [])
      iex> is_list(results)
      true

  """

  @behaviour Sig.OSINT.Behaviour

  alias Sig.OSINT.HTTPClient
  alias Sig.OSINT.Providers.Support.Query
  require Logger

  @provider_id :sec_edgar
  @base_url "https://data.sec.gov"
  @tickers_url "https://www.sec.gov/files/company_tickers.json"
  @tickers_ttl_ms :timer.hours(6)
  @timeout 15_000

  @doc """
  Provider metadata (`Sig.OSINT.Provider`): SEC EDGAR is a live data source.
  """
  def provider_info do
    %{
      id: @provider_id,
      name: "SEC EDGAR",
      description: "SEC EDGAR database for US company filings and financial information",
      country: "US",
      region: "United States",
      category: :financial_registry,
      url: @base_url,
      primary: true,
      priority: 8,
      reliability: 0.95,
      features: [:entity_search, :detailed_info, :document_search, :relationship_search],
      authentication: :none,
      live: true
    }
  end

  @impl true
  def search(query, options \\ [], opts \\ [])

  # A query map (Sig.OSINT.Provider.search/2) searches by its CIK or ticker, the keys
  # validate_query/1 names, else by its identifier or name (Query.text/1)
  def search(query, options, opts) when is_map(query),
    do: search(sec_text(query) || Query.text(query), options, opts)

  def search(query, options, opts) do
    # Callers pass options second (Sig.OSINT.ProviderAdapter) or third
    opts = Keyword.merge(options, opts)

    if String.trim(query) == "" do
      {:error, "Empty query"}
    else
      timeout = Keyword.get(opts, :timeout, @timeout)
      headers = build_headers()

      if is_potential_cik(query) do
        {:ok, search_by_cik(query, timeout, headers)}
      else
        search_companies(query, Keyword.get(opts, :max_results, 10), timeout, headers)
      end
    end
  end

  def get_entity(entity_id, opts \\ []) do
    timeout = Keyword.get(opts, :timeout, @timeout)
    headers = build_headers()

    # Normalize CIK
    cik = normalize_cik(entity_id)

    # Get company facts
    facts_url = @base_url <> "/api/xbrl/companyfacts/CIK" <> cik <> ".json"

    Logger.info("Fetching SEC EDGAR entity: " <> entity_id)

    # SEC rate limiting - wait 100ms between requests
    Process.sleep(100)

    case HTTPClient.get(facts_url, timeout: timeout, headers: headers, retries: 0) do
      {:ok, response} ->
        parse_entity_response(response, entity_id)

      {:error, {:http_status, 404, _body}} ->
        {:error, :not_found}

      {:error, reason} ->
        Logger.error("SEC EDGAR entity fetch failed: " <> inspect(reason))
        {:error, "Entity fetch failed: " <> inspect(reason)}
    end
  end

  def get_documents(entity_id, opts \\ []) do
    timeout = Keyword.get(opts, :timeout, @timeout)
    headers = build_headers()

    # Normalize CIK
    cik = normalize_cik(entity_id)

    # Get recent submissions
    submissions_url = @base_url <> "/submissions/CIK" <> cik <> ".json"

    # SEC rate limiting - wait 100ms between requests
    Process.sleep(100)

    case HTTPClient.get(submissions_url, timeout: timeout, headers: headers, retries: 0) do
      {:ok, response} ->
        parse_submissions_response(response, entity_id, Keyword.get(opts, :max_results, 20))

      {:error, {:http_status, 404, _body}} ->
        {:error, :not_found}

      {:error, reason} ->
        Logger.error("SEC EDGAR submissions fetch failed: " <> inspect(reason))
        {:error, "Submissions fetch failed: " <> inspect(reason)}
    end
  end

  def get_relationships(entity_id, opts \\ []) do
    # SEC EDGAR relationships come from ownership filings and affiliations
    timeout = Keyword.get(opts, :timeout, @timeout)
    headers = build_headers()

    # Get company facts which may include subsidiaries
    cik = normalize_cik(entity_id)
    facts_url = @base_url <> "/api/xbrl/companyfacts/CIK" <> cik <> ".json"

    # SEC rate limiting - wait 100ms between requests
    Process.sleep(100)

    case HTTPClient.get(facts_url, timeout: timeout, headers: headers, retries: 0) do
      {:ok, response} ->
        parse_relationships_response(response, entity_id)

      {:error, reason} ->
        Logger.warning("SEC EDGAR relationships fetch failed: " <> inspect(reason))
        # Relationships may not always be available
        {:ok, []}
    end
  end

  # Private implementation functions

  defp build_headers do
    user_agent =
      Application.get_env(:sig, :sec_user_agent, "Sig-OSINT-Client/1.0.0 contact@sig-osint.com")

    [
      {"User-Agent", user_agent},
      {"Accept", "application/json,text/html"},
      {"Accept-Encoding", "gzip, deflate"}
    ]
  end

  defp sec_text(query) do
    Enum.find_value([:cik, :ticker], fn key ->
      case Map.get(query, key, Map.get(query, Atom.to_string(key))) do
        value when is_binary(value) and value != "" -> value
        _other -> nil
      end
    end)
  end

  defp search_companies(query, max_results, timeout, headers) do
    Logger.info("Searching SEC EDGAR for: " <> query)
    needle = normalize_name(query)
    ticker = String.upcase(String.trim(query))

    with {:ok, companies} <- company_tickers(timeout, headers) do
      {:ok,
       companies
       |> Enum.filter(fn company ->
         company["ticker"] == ticker or
           String.contains?(normalize_name(company["title"] || ""), needle)
       end)
       |> Enum.take(max_results)
       |> Enum.map(&format_ticker_company/1)}
    end
  end

  # company_tickers.json maps "0", "1", ... to %{"cik_str", "ticker", "title"}
  defp company_tickers(timeout, headers) do
    now = System.monotonic_time(:millisecond)

    case :persistent_term.get({__MODULE__, :company_tickers}, nil) do
      {fetched_at, companies} when now - fetched_at < @tickers_ttl_ms ->
        {:ok, companies}

      _stale ->
        case HTTPClient.get(@tickers_url, timeout: timeout, headers: headers, retries: 0) do
          {:ok, %{body: %{} = by_rank}} ->
            companies =
              by_rank
              |> Enum.sort_by(fn {rank, _company} -> String.to_integer(rank) end)
              |> Enum.map(fn {_rank, company} -> company end)

            :persistent_term.put({__MODULE__, :company_tickers}, {now, companies})
            {:ok, companies}

          {:ok, %{body: body}} ->
            {:error, {:unexpected_body, body}}

          {:error, reason} ->
            Logger.warning("SEC EDGAR company tickers failed: " <> inspect(reason))
            {:error, "Company search failed: " <> inspect(reason)}
        end
    end
  end

  defp normalize_name(name) do
    name
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\p{N}]+/u, " ")
    |> String.trim()
  end

  defp format_ticker_company(company) do
    cik = to_string(company["cik_str"])

    %{
      id: cik,
      name: company["title"],
      provider: @provider_id,
      cik: company["cik_str"],
      ticker: company["ticker"],
      type: "public_company",
      source_url: @base_url <> "/api/xbrl/companyfacts/CIK" <> normalize_cik(cik) <> ".json"
    }
  end

  defp search_by_cik(cik, timeout, headers) do
    # Search by Central Index Key
    normalized_cik = normalize_cik(cik)
    facts_url = @base_url <> "/api/xbrl/companyfacts/CIK" <> normalized_cik <> ".json"

    # SEC rate limiting - wait 100ms between requests
    Process.sleep(100)

    case HTTPClient.get(facts_url, timeout: timeout, headers: headers, retries: 0) do
      {:ok, response} ->
        case response.status do
          200 ->
            case response.body do
              %{"entityName" => name, "cik" => company_cik} ->
                [
                  %{
                    id: to_string(company_cik),
                    name: name,
                    provider: @provider_id,
                    cik: company_cik,
                    type: "public_company",
                    source_url:
                      @base_url <> "/api/xbrl/companyfacts/CIK" <> normalized_cik <> ".json"
                  }
                ]

              _ ->
                []
            end

          _ ->
            []
        end

      {:error, _reason} ->
        []
    end
  end

  defp is_potential_cik(query) do
    # CIK is typically 1-10 digit number
    Regex.match?(~r/^\d{1,10}$/, String.trim(query))
  end

  defp normalize_cik(cik) when is_binary(cik) do
    # CIK must be 10 digits, left-padded with zeros
    cik
    |> String.trim()
    |> String.pad_leading(10, "0")
  end

  defp normalize_cik(cik) when is_integer(cik) do
    normalize_cik(to_string(cik))
  end

  defp parse_entity_response(response, entity_id) do
    case response.status do
      200 ->
        case response.body do
          %{"entityName" => _name, "cik" => _cik} = facts ->
            entity = format_company_entity(facts, entity_id)
            {:ok, entity}

          body ->
            Logger.warning("Unexpected SEC EDGAR entity response: " <> inspect(body))
            {:error, "Invalid entity response"}
        end

      404 ->
        {:error, "Company not found"}

      429 ->
        {:error, "Rate limit exceeded"}

      status when status >= 400 ->
        {:error, "HTTP error: " <> to_string(status)}

      _ ->
        {:error, "Unexpected response"}
    end
  end

  defp parse_submissions_response(response, entity_id, max_results) do
    case response.status do
      200 ->
        case response.body do
          %{"filings" => %{"recent" => filings}} when is_map(filings) ->
            documents = filings |> format_filings(entity_id) |> Enum.take(max_results)
            {:ok, documents}

          %{"filings" => _} ->
            {:ok, []}

          body ->
            Logger.warning("Unexpected SEC EDGAR submissions response: " <> inspect(body))
            {:ok, []}
        end

      404 ->
        {:ok, []}

      status when status >= 400 ->
        {:error, "HTTP error: " <> to_string(status)}

      _ ->
        {:ok, []}
    end
  end

  defp parse_relationships_response(response, entity_id) do
    case response.status do
      200 ->
        case response.body do
          %{"facts" => facts} when is_map(facts) ->
            relationships = extract_relationships_from_facts(facts, entity_id)
            {:ok, relationships}

          _ ->
            {:ok, []}
        end

      _ ->
        {:ok, []}
    end
  end

  defp format_company_entity(facts, entity_id) do
    %{
      id: entity_id,
      name: facts["entityName"],
      provider: @provider_id,
      cik: facts["cik"],
      tickers: facts["tickers"] || [],
      exchanges: facts["exchanges"] || [],
      sic_code: facts["sic"],
      sic_description: facts["sicDescription"],
      insider_transaction_for_owner_exists: facts["insiderTransactionForOwnerExists"],
      insider_transaction_for_issuer_exists: facts["insiderTransactionForIssuerExists"],
      entity_type: facts["entityType"],
      fiscal_year_end: facts["fiscalYearEnd"],
      category: facts["category"],
      type: "public_company",
      source_url: @base_url <> "/api/xbrl/companyfacts/CIK" <> normalize_cik(entity_id) <> ".json"
    }
  end

  defp format_filings(filings, entity_id) when is_map(filings) do
    form_list = filings["form"] || []
    filing_date_list = filings["filingDate"] || []
    accession_number_list = filings["accessionNumber"] || []
    acceptance_datetime_list = filings["acceptanceDateTime"] || []
    primary_document_list = filings["primaryDocument"] || []

    # Zip all lists together and create filing documents
    [
      form_list,
      filing_date_list,
      accession_number_list,
      acceptance_datetime_list,
      primary_document_list
    ]
    |> Enum.zip()
    |> Enum.with_index()
    |> Enum.map(fn {{form, filing_date, accession_number, acceptance_datetime, primary_document},
                    index} ->
      %{
        id: "filing_" <> to_string(index) <> "_" <> entity_id,
        title: "SEC Filing: " <> form <> " - " <> filing_date,
        type: "sec_filing",
        provider: @provider_id,
        entity_id: entity_id,
        form_type: form,
        filing_date: filing_date,
        accession_number: accession_number,
        acceptance_datetime: acceptance_datetime,
        primary_document: primary_document,
        source_url:
          "https://www.sec.gov/Archives/edgar/data/" <>
            normalize_cik(entity_id) <>
            "/" <> String.replace(accession_number, "-", "") <> "/" <> primary_document
      }
    end)
  end

  defp format_filings(_filings, _entity_id), do: []

  defp extract_relationships_from_facts(facts, entity_id) do
    # Extract subsidiary and related entity information from facts
    # This is a simplified implementation - real relationships would require
    # parsing specific XBRL taxonomies
    relationships = []

    # Look for common relationship indicators in facts
    us_gaap_facts = facts["us-gaap"] || %{}
    _dei_facts = facts["dei"] || %{}

    # Extract subsidiary information if available
    subsidiary_keys = ["SubsidiaryOrEquityMethodInvestee", "Subsidiaries"]

    subsidiary_relationships =
      subsidiary_keys
      |> Enum.flat_map(fn key ->
        case us_gaap_facts[key] do
          %{"units" => units} when is_map(units) ->
            units
            |> Map.values()
            |> List.flatten()
            |> Enum.map(fn unit ->
              %{
                from: entity_id,
                to: unit["val"] || "Unknown Subsidiary",
                type: "subsidiary",
                provider: @provider_id,
                filing_date: unit["end"],
                source_url:
                  @base_url <> "/api/xbrl/companyfacts/CIK" <> normalize_cik(entity_id) <> ".json"
              }
            end)

          _ ->
            []
        end
      end)

    relationships ++ subsidiary_relationships
  end

  @impl true
  def get_by_id(id) do
    get_entity(id, [])
  end

  @impl true
  def metadata do
    %{
      name: "SEC EDGAR",
      url: @base_url,
      description: "SEC EDGAR database for US company filings and financial information",
      fields: ["name", "cik", "sic", "ticker"],
      rate_limit: "10 requests per second",
      supports: %{
        bulk_search: false,
        entity_details: true,
        documents: true,
        relationships: true,
        authentication: false
      },
      region: "United States",
      category: "financial_registry"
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

      Map.has_key?(query, :cik) and is_binary(query.cik) and
          String.length(String.trim(query.cik)) > 0 ->
        :ok

      Map.has_key?(query, :ticker) and is_binary(query.ticker) and
          String.length(String.trim(query.ticker)) > 0 ->
        :ok

      true ->
        {:error, "Query must contain either 'name', 'cik', or 'ticker'"}
    end
  end

  def validate_query(_query) do
    {:error, "Query must be a map"}
  end
end
