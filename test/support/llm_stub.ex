defmodule Sig.LLMStub do
  @moduledoc """
  A stand-in LLM provider for tests: a `Req.Test` stub of `Sig.LLM.HTTP`.

  `stub/1` registers a function that receives each request the backend sends (method,
  path, query, headers and the decoded JSON body) and answers it:

    - `{status, map_or_list}` - a JSON response
    - `{status, binary}` - a raw `text/plain` response
    - `{:raw, status, content_type, binary}` - a raw response with that content type
    - `{:transport_error, reason}` - a failed connection (`:timeout`, `:econnrefused`, ...)

  Every request is also sent to the test process as `{:llm_request, request}`, and
  `next_request/0` takes them in the order they were sent, so a test asserts what went
  over the wire. The stub belongs to the test process and the processes it starts
  (`$callers`), so `async: true` tests do not see each other's stubs.
  """

  @type request :: %{
          method: String.t(),
          path: String.t(),
          query: map(),
          headers: %{String.t() => String.t()},
          body: term()
        }

  @doc "Answer every request with `responder.(request)`."
  @spec stub((request() -> term())) :: :ok
  def stub(responder) when is_function(responder, 1) do
    test_pid = self()

    Req.Test.stub(Sig.LLM.HTTP, fn conn ->
      {:ok, raw_body, conn} = Plug.Conn.read_body(conn)

      request = %{
        method: conn.method,
        path: conn.request_path,
        query: URI.decode_query(conn.query_string),
        headers: Map.new(conn.req_headers),
        body: decode(raw_body)
      }

      send(test_pid, {:llm_request, request})
      send_response(conn, responder.(request))
    end)
  end

  @doc "Answer every request with `status` and `body`."
  @spec respond(pos_integer(), term()) :: :ok
  def respond(status, body), do: stub(fn _request -> {status, body} end)

  @doc "Fail every request as a connection failing with `reason` would."
  @spec transport_error(atom()) :: :ok
  def transport_error(reason), do: stub(fn _request -> {:transport_error, reason} end)

  @doc "The next request the backend sent, in order; fails the test when it sent none."
  @spec next_request() :: request()
  def next_request do
    receive do
      {:llm_request, request} -> request
    after
      0 -> ExUnit.Assertions.flunk("the backend sent no (further) request")
    end
  end

  @doc "Fails the test when the backend sent a request that no `next_request/0` took."
  @spec refute_request() :: :ok
  def refute_request do
    receive do
      {:llm_request, request} ->
        ExUnit.Assertions.flunk("unexpected request: #{inspect(request)}")
    after
      0 -> :ok
    end
  end

  defp send_response(conn, {:transport_error, reason}), do: Req.Test.transport_error(conn, reason)

  defp send_response(conn, {:raw, status, content_type, body}) do
    conn
    |> Plug.Conn.put_resp_content_type(content_type, nil)
    |> Plug.Conn.send_resp(status, body)
  end

  defp send_response(conn, {status, body}) when is_binary(body),
    do: send_response(conn, {:raw, status, "text/plain", body})

  defp send_response(conn, {status, body}) do
    conn
    |> Plug.Conn.put_status(status)
    |> Req.Test.json(body)
  end

  defp decode(""), do: nil
  defp decode(raw_body), do: Jason.decode!(raw_body)
end
