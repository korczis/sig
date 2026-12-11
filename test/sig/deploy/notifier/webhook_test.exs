Code.require_file("../support/http_stub.exs", __DIR__)

defmodule Sig.Deploy.Notifier.WebhookTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Sig.Deploy.Notifier.Webhook
  alias Sig.Test.HTTPStub

  @results %{
    Sig.Deploy.Validator.Health => {:ok, %{status: :pass, data: %{}}},
    Sig.Deploy.Validator.OpenAPI =>
      {:error, %{data: %{}, error: %{type: :invalid, details: "bad spec"}}}
  }

  defp notify(url, opts) do
    Webhook.notify(@results, Keyword.merge([webhook_url: url, webhook_max_retries: 0], opts))
  end

  defp header(headers, name), do: headers |> List.keyfind(name, 0) |> elem(1)

  test "implements the Sig.Deploy.Notifier behaviour" do
    behaviours = Webhook.__info__(:attributes) |> Keyword.get_values(:behaviour) |> List.flatten()
    assert Sig.Deploy.Notifier in behaviours
  end

  test "requires a webhook URL" do
    assert {:error, %{reason: :no_webhook_url}} = Webhook.notify(@results, [])
  end

  test "sends the API key in a header by default" do
    url = HTTPStub.start_recorder!()
    assert :ok = notify(url, webhook_key: "secret")

    assert_receive {:http_request, "POST", "/", headers, "", body}
    assert header(headers, "x-api-key") == "secret"

    payload = Jason.decode!(body)
    assert payload["event"] == "deploy_validation"
    assert payload["status"] == "fail"
    assert payload["validation"]["failed_validators"] == ["OpenAPI"]
  end

  test "sends the API key as a query parameter" do
    url = HTTPStub.start_recorder!()
    assert :ok = notify(url, webhook_key: "secret", webhook_key_location: "query")
    assert_receive {:http_request, "POST", "/", _headers, "X-API-Key=secret", _body}
  end

  test "adds the API key to the JSON body and keeps the payload" do
    url = HTTPStub.start_recorder!()

    assert :ok =
             notify(url,
               webhook_key: "secret",
               webhook_key_name: "api_key",
               webhook_key_location: "body"
             )

    assert_receive {:http_request, "POST", "/", _headers, "", body}
    payload = Jason.decode!(body)
    assert payload["api_key"] == "secret"
    assert payload["event"] == "deploy_validation"
    assert length(payload["results"]) == 2
  end

  test "uses basic auth from a user:password key" do
    url = HTTPStub.start_recorder!()
    assert :ok = notify(url, webhook_auth: "basic", webhook_key: "user:pass")

    assert_receive {:http_request, "POST", "/", headers, "", _body}
    assert header(headers, "authorization") == "Basic " <> Base.encode64("user:pass")
  end

  test "sends a JWT as a bearer token" do
    url = HTTPStub.start_recorder!()
    assert :ok = notify(url, webhook_auth: "jwt", webhook_key: "tok")

    assert_receive {:http_request, "POST", "/", headers, "", _body}
    assert header(headers, "authorization") == "Bearer tok"
  end

  test "logs each retry through Logger and gives up after the last attempt" do
    url = HTTPStub.start_recorder!(503)

    log =
      capture_log(fn ->
        assert {:error, %{reason: :non_success_status, status: 503}} =
                 notify(url, webhook_max_retries: 1)
      end)

    assert log =~ "Webhook attempt 1 failed (non_success_status). Retrying in"
    assert_receive {:http_request, "POST", _, _, _, _}
    assert_receive {:http_request, "POST", _, _, _, _}
  end

  test "reports a timeout" do
    url =
      HTTPStub.start!(fn conn ->
        Process.sleep(300)
        Plug.Conn.send_resp(conn, 200, "")
      end)

    assert {:error, %{reason: :timeout, message: "Webhook request timed out: " <> _}} =
             notify(url, webhook_timeout: 50)
  end

  test "reports a refused connection and an HTTP protocol error as request failures" do
    assert {:error, %{reason: :request_failed, message: message}} =
             notify(HTTPStub.closed_url!(), [])

    assert message =~ "refused"

    assert {:error, %{reason: :request_failed}} = notify(HTTPStub.start_garbage!(), [])
  end
end
