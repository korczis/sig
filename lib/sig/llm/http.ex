defmodule Sig.LLM.HTTP do
  @moduledoc """
  The one HTTP path of the LLM backends (`Sig.LLM.Impl.*`).

  `request/2` sends a `Req` request to the backend's `:base_url`, with its `:timeout` as the
  receive timeout, and answers `{:ok, status, body}` or `{:error, reason}`:

  - `Req` decodes a JSON body, so a backend reads maps, not strings. A body that is not
    JSON (an NDJSON stream, an HTML error page) stays a binary.
  - A connection that fails answers `{:error, {:network_error, reason}}`, where `reason`
    is the transport's (`:econnrefused`, `:timeout`, ...).
  - A response that cannot be read (a JSON content type with a body that is not JSON)
    answers `{:error, {:invalid_response, message}}`.

  `Req`'s own retries are off: `Sig.LLM.Client` and `Sig.LLM.Backend` decide about retries
  and circuit breaking.

  Extra `Req` options come from the application environment. Tests answer every LLM
  request with a `Req.Test` stub (`config/test.exs`), so no test reaches a provider:

      config :sig, Sig.LLM.HTTP, req_options: [plug: {Sig.ReqStub, Sig.LLM.HTTP}]

      Req.Test.stub(Sig.LLM.HTTP, fn conn -> Req.Test.json(conn, %{"choices" => []}) end)
  """

  @type result :: {:ok, pos_integer(), term()} | {:error, term()}

  @doc """
  Sends one request for a backend `config` (`:base_url`, `:timeout`).

  `options` are `Req` options: `:method`, `:url` (relative to the base URL), `:json`,
  `:headers`, and so on.
  """
  @spec request(map(), keyword()) :: result()
  def request(config, options) do
    [base_url: config.base_url, receive_timeout: config.timeout, retry: false]
    |> Keyword.merge(options)
    |> Keyword.merge(req_options())
    |> Req.request()
    |> case do
      {:ok, %Req.Response{status: status, body: body}} -> {:ok, status, body}
      {:error, %Req.TransportError{reason: reason}} -> {:error, {:network_error, reason}}
      {:error, exception} -> {:error, {:invalid_response, Exception.message(exception)}}
    end
  end

  defp req_options do
    :sig |> Application.get_env(__MODULE__, []) |> Keyword.get(:req_options, [])
  end
end
