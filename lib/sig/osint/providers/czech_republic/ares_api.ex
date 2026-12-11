defmodule Sig.OSINT.Providers.CzechRepublic.AresApi do
  @moduledoc """
  Client for the ARES REST API of the Czech Ministry of Finance, the public successor of
  the retired `wwwinfo.mfcr.cz` XML interface. It is not a provider itself; the ARES, RŽP,
  RES and DPH providers read their sources through it.

  * OpenAPI: https://ares.gov.cz/ekonomicke-subjekty-v-be/rest/v3/api-docs
  * Swagger UI: https://ares.gov.cz/swagger-ui/

  Every source has `GET /<source>/{ico}` and `POST /<source>/vyhledat`, whose body is the
  source's filter (`obchodniJmeno`, `ico`, `sidlo`, `start`, `pocet`, ...). The sources
  used here:

  * `:subjects`: `ekonomicke-subjekty`, the consolidated record of an economic subject
    (name, seat, legal form, VAT number, registration state per source);
  * `:vr`: `ekonomicke-subjekty-vr`, the public register (statutory bodies, shareholders);
  * `:res`: `ekonomicke-subjekty-res`, the Statistical Office's register of economic subjects;
  * `:rzp`: `ekonomicke-subjekty-rzp`, the trade licensing register.

  An IČO is 8 digits. ARES answers a lookup of an unknown IČO with HTTP 404 (here
  `{:error, :not_found}`), and refuses a search matching more than 1,000 subjects with
  HTTP 400 (here `{:error, :too_many_results}`).
  """

  alias Sig.OSINT.HTTPClient

  @base_url "https://ares.gov.cz/ekonomicke-subjekty-v-be/rest"
  @sources %{
    subjects: "ekonomicke-subjekty",
    vr: "ekonomicke-subjekty-vr",
    res: "ekonomicke-subjekty-res",
    rzp: "ekonomicke-subjekty-rzp"
  }
  @timeout 15_000

  @typedoc "An ARES source, see the moduledoc."
  @type source :: :subjects | :vr | :res | :rzp

  @type error ::
          :not_found | :invalid_ico | :too_many_results | {:bad_request, term()} | term()

  @doc """
  Whether `ico` is a well-formed IČO (8 digits).

      iex> Sig.OSINT.Providers.CzechRepublic.AresApi.valid_ico?("00177041")
      true

      iex> Sig.OSINT.Providers.CzechRepublic.AresApi.valid_ico?("invalid")
      false
  """
  @spec valid_ico?(term()) :: boolean()
  def valid_ico?(ico), do: is_binary(ico) and Regex.match?(~r/^\d{8}$/, ico)

  @doc """
  The URL of `path` in `source`.

      iex> Sig.OSINT.Providers.CzechRepublic.AresApi.url(:subjects, "00177041")
      "https://ares.gov.cz/ekonomicke-subjekty-v-be/rest/ekonomicke-subjekty/00177041"
  """
  @spec url(source(), String.t()) :: String.t()
  def url(source, path), do: Enum.join([@base_url, Map.fetch!(@sources, source), path], "/")

  @doc """
  The record of the subject with IČO `ico` in `source`. Option: `:timeout` (ms).
  """
  @spec get(source(), String.t(), keyword()) :: {:ok, map()} | {:error, error()}
  def get(source, ico, opts \\ []) do
    if valid_ico?(ico) do
      request(:get, url(source, ico), nil, opts)
    else
      {:error, :invalid_ico}
    end
  end

  @doc """
  The subjects of `source` matching `filter` (a map of the source's filter fields).
  An empty result is `{:ok, %{"pocetCelkem" => 0, ...}}`. Option: `:timeout` (ms).
  """
  @spec search(source(), map(), keyword()) :: {:ok, map()} | {:error, error()}
  def search(source, filter, opts \\ []) when is_map(filter) do
    request(:post, url(source, "vyhledat"), filter, opts)
  end

  # One attempt: a 404 or 400 is ARES's answer, not a transient failure, and the caller's
  # timeout bounds the whole call.
  defp request(method, url, body, opts) do
    http_opts = [
      timeout: Keyword.get(opts, :timeout, @timeout),
      retries: 0,
      headers: [
        {"accept", "application/json"},
        {"content-type", "application/json"},
        {"user-agent", "Sig-OSINT-Client/1.0.0"}
      ]
    ]

    result =
      case method do
        :get -> HTTPClient.get(url, http_opts)
        :post -> HTTPClient.post(url, Jason.encode!(body), http_opts)
      end

    case result do
      {:ok, %{body: %{} = decoded}} ->
        {:ok, decoded}

      {:ok, %{body: other}} ->
        {:error, {:unexpected_body, other}}

      # Sig.OSINT.HTTPClient reports a non-2xx status with ARES's decoded error body
      {:error, {:http_status, 404, _body}} ->
        {:error, :not_found}

      {:error, {:http_status, 400, %{"subKod" => "VYSTUP_PRILIS_MNOHO_VYSLEDKU"}}} ->
        {:error, :too_many_results}

      {:error, {:http_status, 400, body}} ->
        {:error, {:bad_request, body}}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
