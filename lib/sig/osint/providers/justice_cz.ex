defmodule Sig.OSINT.Providers.JusticeCz do
  @moduledoc """
  Justice.cz - Obchodní rejstřík provider.

  This provider interfaces with the Czech Justice.cz commercial register
  to retrieve business entity information.

  **Base URL**: https://or.justice.cz
  **Category**: business_registry
  **Region**: czech_republic
  **Authentication**: Not required

  ## Data source

  The public register search page (`/ias/ui/rejstrik-$firma`; Justice.cz offers no search
  API): an 8-digit query searches by IČO (`?ico=`), other text by name (`?nazev=`), and
  each result (`li.result`) gives the name, IČO, file number, seat and the register's
  `subjektId`. `get_entity/2` takes an IČO: a subject the register does not list is
  `{:error, :not_found}`. The `/ias/ui/rejstrik?nazev=` page and the
  `/ias/ui/rejstrik-firma/detail/` pages this provider used to read do not exist.

  ## Examples

      iex> alias Sig.OSINT.Providers.JusticeCz
      iex> JusticeCz.search("", [])
      {:error, "Empty query"}

  """

  @behaviour Sig.OSINT.Behaviour

  alias Sig.OSINT.HTTPClient
  alias Sig.OSINT.Providers.Support.Query
  require Logger

  @provider_id :justice_cz
  @base_url "https://or.justice.cz"
  @timeout 20_000

  @doc """
  The provider's metadata as `Sig.OSINT.Providers` and `Sig.OSINT.ProviderRegistry` read
  it (the `Sig.OSINT.Provider` shape); results come from the or.justice.cz search page.
  """
  def provider_info do
    %{
      id: @provider_id,
      name: "Obchodní rejstřík (Justice.cz)",
      description: "Czech commercial register at or.justice.cz",
      country: "CZ",
      region: "Central Europe",
      category: :business_registry,
      url: @base_url,
      primary: true,
      priority: 9,
      reliability: 0.9,
      features: [:entity_search],
      authentication: :none,
      live: true
    }
  end

  @impl true
  def metadata do
    %{
      id: @provider_id,
      name: "Obchodní rejstřík (Justice.cz)",
      description: "Czech commercial register at or.justice.cz",
      base_url: @base_url,
      category: :business_registry,
      region: :czech_republic,
      auth_required: false
    }
  end

  @impl true
  def get_by_id(id) when is_binary(id) do
    get_entity(id, [])
  end

  @impl true
  def search(query, options \\ [], opts \\ [])

  # A query map (Sig.OSINT.Provider.search/2) searches by its identifier or name
  def search(query, options, opts) when is_map(query),
    do: search(Query.text(query), options, opts)

  def search(query, options, opts) do
    # Callers pass options second (Sig.OSINT.ProviderAdapter) or third
    opts = Keyword.merge(options, opts)
    query = String.trim(query)

    if query == "" do
      {:error, "Empty query"}
    else
      search_register(query, Keyword.get(opts, :timeout, @timeout))
    end
  end

  def get_entity(entity_id, opts \\ []) do
    if is_binary(entity_id) and Regex.match?(~r/^\d{8}$/, entity_id) do
      case search_register(entity_id, Keyword.get(opts, :timeout, @timeout)) do
        {:ok, results} ->
          case Enum.find(results, &(&1.ico == entity_id)) do
            nil -> {:error, :not_found}
            entity -> {:ok, Map.put(entity, :id, entity_id)}
          end

        {:error, reason} ->
          {:error, reason}
      end
    else
      {:error, "Invalid IČO: " <> inspect(entity_id)}
    end
  end

  # Justice.cz requires complex navigation for documents
  def get_documents(_entity_id, _opts \\ []) do
    {:ok, []}
  end

  # Relationship data not directly available
  def get_relationships(_entity_id, _opts \\ []) do
    {:ok, []}
  end

  defp search_register(query, timeout) do
    param = if Regex.match?(~r/^\d{8}$/, query), do: "ico", else: "nazev"
    url = @base_url <> "/ias/ui/rejstrik-$firma?" <> URI.encode_query(%{param => query})

    headers = [
      {"User-Agent", "Sig-OSINT-Client/1.0.0"},
      {"Accept", "text/html,application/xhtml+xml"}
    ]

    case HTTPClient.get(url, timeout: timeout, headers: headers, retries: 0) do
      {:ok, %{body: html}} when is_binary(html) ->
        {:ok, extract_companies_from_html(html)}

      {:ok, %{body: body}} ->
        {:error, {:unexpected_body, body}}

      {:error, reason} ->
        Logger.error("Justice.cz search failed: " <> inspect(reason))
        {:error, "Search failed: " <> inspect(reason)}
    end
  end

  defp extract_companies_from_html(html) do
    case Floki.parse_document(html) do
      {:ok, document} ->
        document
        |> Floki.find(".search-results li.result")
        |> Enum.map(&extract_company/1)
        |> Enum.reject(&is_nil/1)

      {:error, _reason} ->
        []
    end
  end

  # A result's table: "Název subjektu" (name), "IČO", "Spisová značka" (file number),
  # "Sídlo" (seat); its links carry the register's subjektId
  defp extract_company(result) do
    name = result |> Floki.find("td strong.left") |> Floki.text() |> String.trim()
    cells = result |> Floki.find("td") |> Enum.map(&(&1 |> Floki.text() |> squish()))
    ico = Enum.find_value(cells, &ico_from_cell/1)

    subject_id =
      result
      |> Floki.find("a")
      |> Floki.attribute("href")
      |> Enum.find_value(&subject_id_from_href/1)

    if name != "" do
      %{
        id: ico || subject_id,
        name: name,
        ico: ico,
        file_number: Enum.at(cells, 2),
        address: result |> Floki.find("td[colspan] span span") |> Floki.text() |> squish(),
        subject_id: subject_id,
        provider: @provider_id,
        source_url:
          if(subject_id,
            do: @base_url <> "/ias/ui/rejstrik-firma.vysledky?subjektId=" <> subject_id,
            else: @base_url
          )
      }
    end
  end

  # The IČO cell spaces its digit groups ("001 77 041")
  defp ico_from_cell(text) do
    digits = String.replace(text, ~r/\s/u, "")
    if Regex.match?(~r/^\d{8}$/, digits), do: digits
  end

  defp subject_id_from_href(href) do
    case Regex.run(~r/subjektId=(\d+)/, href) do
      [_, id] -> id
      _ -> nil
    end
  end

  defp squish(text), do: text |> String.replace(~r/\s+/u, " ") |> String.trim()
end
