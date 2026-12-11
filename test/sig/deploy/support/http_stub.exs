defmodule Sig.Test.HTTPStub do
  @moduledoc """
  Real HTTP endpoints for tests: a Bandit server on an ephemeral loopback port that answers
  every request with a function, and a TCP listener that answers with bytes that are not
  HTTP. Both run under the calling test's supervisor (`start_supervised!/1`).
  """

  import ExUnit.Callbacks, only: [on_exit: 1, start_supervised!: 1]

  defmodule FunPlug do
    @moduledoc false
    @behaviour Plug

    @impl true
    def init(fun), do: fun

    @impl true
    def call(conn, fun), do: fun.(conn)
  end

  @doc "Starts a server whose plug is `fun.(conn)`; returns its base URL."
  def start!(fun) when is_function(fun, 1) do
    spec =
      Supervisor.child_spec(
        {Bandit, plug: {FunPlug, fun}, port: 0, ip: :loopback, startup_log: false},
        id: make_ref()
      )

    pid = start_supervised!(spec)
    {:ok, {_ip, port}} = ThousandIsland.listener_info(pid)
    "http://127.0.0.1:#{port}"
  end

  @doc """
  Starts a server that forwards every request to the test process as
  `{:http_request, method, path, headers, query, body}` and replies with `status`/`body`.
  """
  def start_recorder!(status \\ 200, body \\ "{}") do
    test_pid = self()

    start!(fn conn ->
      {:ok, req_body, conn} = Plug.Conn.read_body(conn)

      send(
        test_pid,
        {:http_request, conn.method, conn.request_path, conn.req_headers, conn.query_string,
         req_body}
      )

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(status, body)
    end)
  end

  @doc """
  A URL nothing listens on. Port 1 (tcpmux) is never served here and lies outside the
  ephemeral range, so no other test's listener can take it, as it could a port just closed.
  """
  def closed_url!, do: "http://127.0.0.1:1"

  @doc "Starts a TCP listener that never accepts, so a request to it is never answered."
  def start_silent!() do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, ip: {127, 0, 0, 1}, active: false])
    {:ok, port} = :inet.port(socket)
    on_exit(fn -> :gen_tcp.close(socket) end)
    "http://127.0.0.1:#{port}"
  end

  @doc "Starts a TCP server that answers every connection with a non-HTTP line."
  def start_garbage!() do
    {:ok, socket} =
      :gen_tcp.listen(0, [:binary, ip: {127, 0, 0, 1}, active: false, reuseaddr: true])

    {:ok, port} = :inet.port(socket)

    start_supervised!(%{
      id: make_ref(),
      start: {Task, :start_link, [fn -> garbage_loop(socket) end]}
    })

    "http://127.0.0.1:#{port}"
  end

  defp garbage_loop(socket) do
    {:ok, client} = :gen_tcp.accept(socket)
    _ = :gen_tcp.recv(client, 0, 1_000)
    :ok = :gen_tcp.send(client, "THIS IS NOT HTTP\r\n\r\n")
    :gen_tcp.close(client)
    garbage_loop(socket)
  end
end
