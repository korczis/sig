Code.require_file("../support/http_stub.exs", __DIR__)

defmodule Sig.Deploy.Validator.BaseTest do
  use ExUnit.Case, async: true

  alias Sig.Deploy.Validator.Base
  alias Sig.Test.HTTPStub

  defp json(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.send_resp(status, Jason.encode!(body))
  end

  defp counter do
    {:ok, agent} = Agent.start_link(fn -> 0 end)
    agent
  end

  defp hit(agent), do: Agent.get_and_update(agent, &{&1 + 1, &1 + 1})

  describe "request/2 response decoding" do
    test "decodes JSON bodies for the default :json response type" do
      url = HTTPStub.start!(&json(&1, 200, %{"status" => "ok"}))

      assert {:ok, %{status_code: 200, body: %{"status" => "ok"}, request_url: request_url}} =
               Base.request(url <> "/health", retry: 0)

      assert request_url == url <> "/health"
    end

    test "returns the raw body for :html and :text response types" do
      url = HTTPStub.start!(&json(&1, 200, %{"status" => "ok"}))

      assert {:ok, %{body: ~s({"status":"ok"})}} =
               Base.request(url, response_type: :html, retry: 0)

      assert {:ok, %{body: ~s({"status":"ok"})}} =
               Base.request(url, response_type: :text, retry: 0)
    end
  end

  describe "request/2 retry options" do
    test "retry: 0 disables Req's retries" do
      hits = counter()
      url = HTTPStub.start!(fn conn -> hit(hits) && Plug.Conn.send_resp(conn, 503, "") end)

      assert {:ok, %{status_code: 503}} = Base.request(url, retry: 0)
      assert Agent.get(hits, & &1) == 1
    end

    test "a positive retry count with retry_delay retries transient failures" do
      hits = counter()

      url =
        HTTPStub.start!(fn conn ->
          if hit(hits) == 1,
            do: Plug.Conn.send_resp(conn, 503, ""),
            else: json(conn, 200, %{"ok" => true})
        end)

      started = System.monotonic_time(:millisecond)

      # Req logs each retry at warning level
      {result, log} =
        ExUnit.CaptureLog.with_log(fn -> Base.request(url, retry: 2, retry_delay: 5) end)

      assert {:ok, %{status_code: 200}} = result
      assert log =~ "retry: got response with status 503, will retry in 5ms, 2 attempts left"
      assert Agent.get(hits, & &1) == 2
      # Req's own backoff would wait a second; retry_delay was used
      assert System.monotonic_time(:millisecond) - started < 900
    end

    test "without a retry option Req's own policy applies" do
      url = HTTPStub.start!(&json(&1, 200, %{"ok" => true}))
      assert {:ok, %{status_code: 200, body: %{"ok" => true}}} = Base.request(url)
    end

    test "an unsupported retry value leaves Req's policy in place" do
      url = HTTPStub.start!(&json(&1, 200, %{}))
      assert {:ok, %{status_code: 200}} = Base.request(url, retry: :sometimes)
    end
  end

  describe "request/2 errors" do
    test "maps a refused connection to :request_failed" do
      url = HTTPStub.closed_url!()

      assert {:error, %{reason: :request_failed, message: message, url: ^url}} =
               Base.request(url, retry: 0)

      assert message =~ "refused"
    end

    test "maps a receive timeout to :timeout" do
      url =
        HTTPStub.start!(fn conn ->
          Process.sleep(300)
          Plug.Conn.send_resp(conn, 200, "")
        end)

      assert {:error, %{reason: :timeout, message: "Request timed out after 50ms"}} =
               Base.request(url, timeout: 50, retry: 0)
    end

    test "maps an HTTP protocol error to :request_failed" do
      url = HTTPStub.start_garbage!()

      assert {:error, %{reason: :request_failed, url: ^url}} = Base.request(url, retry: 0)
    end
  end
end
