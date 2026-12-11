Code.require_file("support/http_stub.exs", __DIR__)

defmodule Sig.Deploy.RunAllTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Sig.Test.HTTPStub

  @openapi %{
    "openapi" => "3.0.0",
    "info" => %{"title" => "Sig"},
    "paths" => %{"/api/health" => %{}},
    "components" => %{"schemas" => %{"Health" => %{}}}
  }

  defp serve(openapi) do
    HTTPStub.start!(fn conn ->
      body = if conn.request_path == "/api/openapi.json", do: openapi, else: %{"status" => "ok"}

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, Jason.encode!(body))
    end)
  end

  test "Validator.run_all/2 runs the real OpenAPI and Health validators by default" do
    url = serve(@openapi)

    # This test is about which validators run, not about speed: a loaded test host can take
    # well over the 500 ms default to answer even a local stub
    {results, _log} =
      with_log(fn ->
        Sig.Deploy.Validator.run_all(url, retry: 0, response_time_threshold: 30_000)
      end)

    assert Map.keys(results) |> Enum.sort() ==
             [Sig.Deploy.Validator.Health, Sig.Deploy.Validator.OpenAPI]

    assert {:ok, %{status: :pass}} = results[Sig.Deploy.Validator.Health]

    # The OpenAPI validator reads content-type from Req's header map
    assert {:ok, %{status: :pass, data: data}} = results[Sig.Deploy.Validator.OpenAPI]
    assert %{openapi_version: "3.0.0", endpoints_count: 1, schemas_count: 1} = data
  end

  test "the OpenAPI validator reports a document without the required keys" do
    url = serve(%{"openapi" => "3.0.0"})

    assert {:error, %{status: :fail, error: %{type: :invalid_openapi_schema}}} =
             Sig.Deploy.Validator.OpenAPI.validate(url, retry: 0)
  end

  test "Notifier.run_all/2 sends through Notifier.Webhook by default" do
    url = HTTPStub.start_recorder!()
    results = %{Sig.Deploy.Validator.Health => {:ok, %{status: :pass, data: %{}}}}

    assert :ok = Sig.Deploy.Notifier.run_all(results, webhook_url: url)
    assert_receive {:http_request, "POST", "/", _headers, _query, body}
    assert Jason.decode!(body)["status"] == "pass"

    assert {:error, %{Sig.Deploy.Notifier.Webhook => %{reason: :no_webhook_url}}} =
             Sig.Deploy.Notifier.run_all(results, [])
  end

  test "the Health validator fails an endpoint slower than its response-time threshold" do
    url =
      HTTPStub.start!(fn conn ->
        Process.sleep(50)

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(200, ~s({"status":"ok"}))
      end)

    {result, _log} =
      with_log(fn ->
        Sig.Deploy.Validator.Health.validate(url, retry: 0, response_time_threshold: 1)
      end)

    assert {:error, %{error: %{type: :health_check_failed, failed_endpoints: [failed | _]}}} =
             result

    assert %{error: %{type: :response_time_exceeded, details: details}} = failed
    assert details =~ "exceeds threshold of 1ms"
  end
end
