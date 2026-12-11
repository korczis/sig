defmodule Sig.OSINT.HTTPClientTest do
  @moduledoc """
  Tests for `Sig.OSINT.HTTPClient`. Every request goes through the `Req.Test` stub that
  `config/test.exs` installs, so nothing reaches the network.
  """

  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Sig.OSINT.HTTPClient

  # Retries and failures are logged at warning and error level; the tests that care read
  # the log, and the rest keep it out of the test output, where a stubbed `:timeout` reads
  # like a real connect timeout
  @moduletag :capture_log

  @url "https://registry.example/api/entities"

  defp stub(fun), do: Req.Test.stub(HTTPClient, fun)

  defp read_body(conn) do
    {:ok, body, conn} = Plug.Conn.read_body(conn)
    {body, conn}
  end

  describe "get/2" do
    test "returns the decoded JSON body of a 2xx response" do
      stub(fn conn ->
        assert conn.method == "GET"
        assert conn.query_string == "ico=12345678"
        assert Plug.Conn.get_req_header(conn, "x-api-key") == ["secret"]
        Req.Test.json(conn, %{"name" => "Example Company"})
      end)

      assert {:ok, response} =
               HTTPClient.get(@url,
                 params: %{ico: "12345678"},
                 headers: [{"x-api-key", "secret"}]
               )

      assert response.status == 200
      assert response.body == %{"name" => "Example Company"}
      assert is_integer(response.duration_ms)
    end

    test "keeps the raw body when decode_json is false" do
      stub(&Req.Test.json(&1, %{"a" => 1}))

      assert {:ok, %{body: ~s({"a":1})}} = HTTPClient.get(@url, decode_json: false)
    end

    test "keeps a body that is not JSON" do
      stub(&Req.Test.html(&1, "<p>hello</p>"))

      assert {:ok, %{body: "<p>hello</p>"}} = HTTPClient.get(@url)
    end

    test "keeps an invalid JSON body as text" do
      stub(fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(200, "{not json")
      end)

      assert {:ok, %{body: "{not json"}} = HTTPClient.get(@url)
    end

    test "passes the timeout to Req as :receive_timeout" do
      stub(&Req.Test.json(&1, %{}))

      # Req rejects an unknown option such as :timeout, so this would raise before the fix
      assert {:ok, %{status: 200}} = HTTPClient.get(@url, timeout: 1_234)
    end

    test "returns a 4xx as {:http_status, status, body} without retrying it" do
      counter = :counters.new(1, [])

      stub(fn conn ->
        :counters.add(counter, 1, 1)
        Plug.Conn.send_resp(conn, 404, "missing")
      end)

      assert {:error, {:http_status, 404, "missing"}} =
               HTTPClient.get(@url, retries: 3, retry_delay: 0)

      assert :counters.get(counter, 1) == 1
    end

    test "decodes a JSON error body" do
      stub(fn conn ->
        conn |> Plug.Conn.put_status(400) |> Req.Test.json(%{"kod" => "CHYBA_VSTUPU"})
      end)

      assert {:error, {:http_status, 400, %{"kod" => "CHYBA_VSTUPU"}}} =
               HTTPClient.get(@url, retries: 0)
    end

    test "retries a 408, a 429 and a 5xx" do
      for status <- [408, 429, 500, 503] do
        counter = :counters.new(1, [])

        stub(fn conn ->
          :counters.add(counter, 1, 1)
          Plug.Conn.send_resp(conn, status, "busy")
        end)

        assert {:error, {:http_status, ^status, "busy"}} =
                 HTTPClient.get(@url, retries: 2, retry_delay: 0)

        assert :counters.get(counter, 1) == 3
      end
    end

    test "retries a failed request and returns the first success" do
      counter = :counters.new(1, [])

      stub(fn conn ->
        :counters.add(counter, 1, 1)

        if :counters.get(counter, 1) < 3,
          do: Req.Test.transport_error(conn, :econnrefused),
          else: Req.Test.json(conn, %{"ok" => true})
      end)

      assert {:ok, %{body: %{"ok" => true}}} = HTTPClient.get(@url, retries: 3, retry_delay: 0)
      assert :counters.get(counter, 1) == 3
    end

    test "gives up after the last retry" do
      counter = :counters.new(1, [])

      stub(fn conn ->
        :counters.add(counter, 1, 1)
        Req.Test.transport_error(conn, :timeout)
      end)

      {result, log} = with_log(fn -> HTTPClient.get(@url, retries: 2, retry_delay: 0) end)

      assert result == {:error, :timeout}
      assert :counters.get(counter, 1) == 3

      assert length(Regex.scan(~r/retrying in 0ms\. Reason: :timeout/, log)) == 2
      assert log =~ "HTTP request failed after all retries. Reason: :timeout"
    end
  end

  describe "post/3, put/3 and delete/2" do
    test "post sends a binary body as is" do
      stub(fn conn ->
        {body, conn} = read_body(conn)
        assert conn.method == "POST"
        Req.Test.json(conn, %{"received" => body})
      end)

      assert {:ok, %{body: %{"received" => "raw"}}} = HTTPClient.post(@url, "raw")
    end

    test "post sends a map as a URL-encoded form" do
      stub(fn conn ->
        {body, conn} = read_body(conn)

        assert Plug.Conn.get_req_header(conn, "content-type") == [
                 "application/x-www-form-urlencoded"
               ]

        Req.Test.text(conn, body)
      end)

      assert {:ok, %{body: "ico=12345678"}} =
               HTTPClient.post(@url, %{ico: "12345678"}, decode_json: false)
    end

    test "put sends a keyword list as a URL-encoded form" do
      stub(fn conn ->
        {body, conn} = read_body(conn)
        assert conn.method == "PUT"
        Req.Test.text(conn, body)
      end)

      assert {:ok, %{body: "name=Example"}} = HTTPClient.put(@url, name: "Example")
    end

    test "delete sends a DELETE request" do
      stub(fn conn ->
        assert conn.method == "DELETE"
        Plug.Conn.send_resp(conn, 204, "")
      end)

      assert {:ok, %{status: 204}} = HTTPClient.delete(@url)
    end

    test "a transport error comes back as {:error, reason}" do
      stub(&Req.Test.transport_error(&1, :nxdomain))

      assert {:error, :nxdomain} = HTTPClient.post(@url, "x", retries: 0)
    end
  end

  describe "build_url/2" do
    test "appends encoded parameters" do
      assert HTTPClient.build_url(@url, %{q: "a b"}) == @url <> "?q=a+b"
    end

    test "keeps the URL without parameters" do
      assert HTTPClient.build_url(@url, %{}) == @url
      assert HTTPClient.build_url(@url, nil) == @url
    end
  end

  describe "validate_url/2" do
    test "a 2xx answer to HEAD is reachable" do
      stub(fn conn ->
        assert conn.method == "HEAD"
        Plug.Conn.send_resp(conn, 200, "")
      end)

      assert {:ok, :reachable} = HTTPClient.validate_url(@url, timeout: 500)
    end

    test "a non-2xx answer is an error" do
      stub(&Plug.Conn.send_resp(&1, 503, ""))

      assert {:error, {:http_status, 503, ""}} = HTTPClient.validate_url(@url)
    end

    test "a transport error is unreachable" do
      stub(&Req.Test.transport_error(&1, :econnrefused))

      assert {:error, :econnrefused} = HTTPClient.validate_url(@url)
    end
  end
end

defmodule Sig.OSINT.HTTPClientOptionsTest do
  @moduledoc """
  The `Req` options of every `Sig.OSINT.HTTPClient` request. It replaces the client's
  configured `Req` options with a recording adapter, so it runs alone.
  """

  use ExUnit.Case, async: false

  alias Sig.OSINT.HTTPClient

  test "the caller's timeout bounds the pool checkout, the connect and every receive" do
    test_pid = self()
    original = Application.get_env(:sig, HTTPClient, [])
    on_exit(fn -> Application.put_env(:sig, HTTPClient, original) end)

    # The configuration is global while this test runs: only this process's request is
    # recorded, so a request another process makes meanwhile cannot stand in for it
    adapter = fn request ->
      if self() == test_pid, do: send(test_pid, {:options, request.options})
      {request, Req.Response.new(status: 200, body: "")}
    end

    Application.put_env(:sig, HTTPClient, req_options: [adapter: adapter])

    assert {:ok, %{status: 200}} = HTTPClient.get("https://registry.example/x", timeout: 1_234)
    assert_received {:options, options}

    assert {options.pool_timeout, options.connect_options, options.receive_timeout} ==
             {1_234, [timeout: 1_234], 1_234}
  end
end
