defmodule Sig.OSINT.Providers.Cuzk do
  @moduledoc """
  ČÚZK - Český úřad zeměměřický a katastrální provider.

  This provider interfaces with the Czech Office for Surveying, Mapping and Cadastre
  to retrieve information about land registry, cadastral data, and property records.

  **Base URL**: https://www.cuzk.cz
  **WMS URL**: https://services.cuzk.cz/wms/wms.asp
  **Category**: land_registry
  **Region**: czech_republic
  **Authentication**: Not required

  ## Data source

  The ČÚZK WMS service: a search returns the WMS layers whose name contains the query,
  and `get_entity("wms_capabilities")` returns the service's capabilities. The cadastral
  search page (`/kataster/parcely/vyhledavani`) and the ISUI public web service it used to
  read are gone (HTTP 404, and an HTML page instead of a service), so other IDs are not
  found. A body that is not XML is `{:error, {:parse, reason}}`.

  ```elixir
  {:ok, layers} = Cuzk.search("KN", [])
  {:ok, entity} = Cuzk.get_entity("wms_capabilities", [])
  ```

  ## Doctests

      iex> alias Sig.OSINT.Providers.Cuzk
      iex> Cuzk.search("", [])
      {:error, "Empty query"}

      iex> alias Sig.OSINT.Providers.Cuzk
      iex> {:ok, results} = Cuzk.search("Praha", [])
      iex> is_list(results)
      true

  """

  @behaviour Sig.OSINT.Behaviour

  alias Sig.OSINT.HTTPClient
  alias Sig.OSINT.Providers.Support.Query
  require Logger
  import SweetXml

  @provider_id :cuzk
  @base_url "https://www.cuzk.cz"
  @wms_url "https://services.cuzk.cz/wms/wms.asp"
  @timeout 15_000

  @doc """
  The provider's metadata as `Sig.OSINT.Providers` and `Sig.OSINT.ProviderRegistry` read
  it (the `Sig.OSINT.Provider` shape); results come from the ČÚZK WMS capabilities document.
  """
  def provider_info do
    %{
      id: @provider_id,
      name: "Český úřad zeměměřický a katastrální",
      description: "Czech Office for Surveying, Mapping and Cadastre (WMS service layers)",
      country: "CZ",
      region: "Central Europe",
      category: :land_registry,
      url: @base_url,
      primary: false,
      priority: 5,
      reliability: 0.9,
      features: [:geospatial_data],
      authentication: :none,
      live: true
    }
  end

  @impl true
  def metadata do
    %{
      id: @provider_id,
      name: "Český úřad zeměměřický a katastrální",
      description: "Czech Office for Surveying, Mapping and Cadastre",
      base_url: @base_url,
      category: :land_registry,
      region: :czech_republic,
      auth_required: false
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

  def search(query, options, opts) do
    # Callers pass options second (Sig.OSINT.ProviderAdapter) or third
    opts = Keyword.merge(options, opts)

    if String.trim(query) == "" do
      {:error, "Empty query"}
    else
      timeout = Keyword.get(opts, :timeout, @timeout)

      with {:ok, capabilities} <- fetch_wms_capabilities(timeout) do
        {:ok, matching_layers(capabilities.layers, query)}
      end
    end
  end

  def get_entity(entity_id, opts \\ [])

  def get_entity("wms_capabilities", opts) do
    timeout = Keyword.get(opts, :timeout, @timeout)

    with {:ok, capabilities} <- fetch_wms_capabilities(timeout) do
      {:ok,
       %{
         id: "wms_capabilities",
         name: "ČÚZK WMS Capabilities",
         provider: @provider_id,
         type: "wms_service",
         capabilities: capabilities,
         source_url: capabilities_url()
       }}
    end
  end

  def get_entity(_entity_id, _opts), do: {:error, :not_found}

  def get_documents(entity_id, _opts \\ []) do
    # CUZK provides map services and cadastral documents
    case entity_id do
      "wms_capabilities" ->
        {:ok,
         [
           %{
             id: "wms_service",
             entity_id: "wms_capabilities",
             title: "ČÚZK WMS Service",
             type: "wms",
             url: @wms_url,
             provider: @provider_id
           }
         ]}

      _ ->
        {:ok, []}
    end
  end

  def get_relationships(_entity_id, _opts \\ []) do
    # CUZK data relationships are primarily geographical
    {:ok, []}
  end

  # Private implementation functions

  defp capabilities_url, do: @wms_url <> "?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetCapabilities"

  defp fetch_wms_capabilities(timeout) do
    headers = [
      {"User-Agent", "Sig-OSINT-Client/1.0.0"},
      {"Accept", "text/xml,application/xml"}
    ]

    case HTTPClient.get(capabilities_url(), timeout: timeout, headers: headers) do
      {:ok, %{body: body}} when is_binary(body) ->
        parse_wms_capabilities(body)

      {:ok, %{body: body}} ->
        {:error, {:parse, {:not_xml, body}}}

      {:error, reason} ->
        Logger.warning("CUZK WMS capabilities failed: " <> inspect(reason))
        {:error, "WMS capabilities failed: " <> inspect(reason)}
    end
  end

  defp parse_wms_capabilities(xml_body) do
    with {:ok, doc} <- parse_xml(xml_body) do
      layers = SweetXml.xpath(doc, ~x"//Layer/Name/text()"sl)

      {:ok,
       %{
         title: SweetXml.xpath(doc, ~x"//Service/Title/text()"s),
         abstract: SweetXml.xpath(doc, ~x"//Service/Abstract/text()"s),
         layers: layers,
         layer_count: length(layers)
       }}
    end
  end

  # SweetXml.parse/2 exits (an xmerl {:fatal, ...}) on a body that is not XML
  defp parse_xml(body) do
    {:ok, SweetXml.parse(body, quiet: true)}
  catch
    :exit, reason ->
      Logger.warning("CUZK returned a body that is not XML: " <> inspect(reason))
      {:error, {:parse, reason}}
  end

  defp matching_layers(layers, query) do
    needle = String.downcase(query)

    layers
    |> Enum.filter(&String.contains?(String.downcase(&1), needle))
    |> Enum.map(fn layer ->
      %{
        id: "wms_layer_" <> String.replace(layer, " ", "_"),
        name: "WMS Layer: " <> layer,
        provider: @provider_id,
        type: "wms_layer",
        layer_name: layer,
        source_url: @wms_url
      }
    end)
  end
end
