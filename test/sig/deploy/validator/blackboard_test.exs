Code.require_file("../support/http_stub.exs", __DIR__)

defmodule Sig.Deploy.Validator.BlackboardTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Sig.Deploy.Validator.Blackboard
  alias Sig.Test.HTTPStub

  @valid_bodies %{
    "/api/blackboard/entries" => [%{"id" => 1, "content" => "c", "timestamp" => "t"}],
    "/api/blackboard/health" => %{"status" => "ok", "uptime" => 1, "memory" => 2},
    "/api/blackboard/stats" => %{"total_entries" => 1, "active_users" => 1, "response_time" => 3},
    "/api/blackboard/messages" => [
      %{"id" => 1, "text" => "t", "sender" => "s", "timestamp" => "t"}
    ]
  }

  defp serve(overrides \\ %{}, sleep_ms \\ 0) do
    bodies = Map.merge(@valid_bodies, overrides)

    HTTPStub.start!(fn conn ->
      Process.sleep(sleep_ms)

      case Map.fetch(bodies, conn.request_path) do
        {:ok, {status, body}} ->
          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.send_resp(status, Jason.encode!(body))

        {:ok, body} ->
          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.send_resp(200, Jason.encode!(body))
      end
    end)
  end

  defp validate(url, opts \\ []) do
    {result, _log} = with_log(fn -> Blackboard.validate(url, Keyword.merge([retry: 0], opts)) end)
    result
  end

  test "implements the Sig.Deploy.Validator behaviour" do
    behaviours =
      Blackboard.__info__(:attributes) |> Keyword.get_values(:behaviour) |> List.flatten()

    assert Sig.Deploy.Validator in behaviours

    assert Blackboard.endpoints() == [
             "/api/blackboard/entries",
             "/api/blackboard/health",
             "/api/blackboard/stats",
             "/api/blackboard/messages"
           ]
  end

  test "passes when every endpoint answers 2xx with a valid schema in time" do
    url = serve()

    assert {:ok, %{endpoint: "blackboard_endpoints", status: :pass, data: data}} = validate(url)
    assert length(data.results) == 4
    assert Enum.all?(data.results, &(&1.success and &1.schema_valid and &1.status_code == 200))
    assert data.performance_threshold == 2000
  end

  test "reports an unexpected status code" do
    url = serve(%{"/api/blackboard/stats" => {500, %{"error" => "boom"}}})

    assert {:error, %{status: :fail, error: %{type: :blackboard_check_failed}, data: data}} =
             validate(url)

    stats = Enum.find(data.results, &(&1.endpoint == "/api/blackboard/stats"))
    assert stats.error == "Unexpected status code: 500"
  end

  test "reports a schema violation" do
    url = serve(%{"/api/blackboard/health" => %{"status" => "ok"}})

    assert {:error, %{data: data}} = validate(url)
    health = Enum.find(data.results, &(&1.endpoint == "/api/blackboard/health"))
    assert health.error =~ "Schema validation failed: Health response missing required fields"
  end

  test "reports a response slower than the threshold" do
    url = serve(%{}, 30)

    # Any answer takes 30ms and exceeds the 1ms threshold; only a request that fails has no
    # `threshold_exceeded`, and under the full suite's load a 2s timeout once failed one
    assert {:error, %{data: data}} = validate(url, threshold: 1, timeout: 15_000)
    assert Enum.all?(data.results, &(&1.threshold_exceeded and &1.error =~ "exceeded threshold"))
  end

  test "reports a request that could not be made" do
    assert {:error, %{data: %{results: results}}} = validate(HTTPStub.closed_url!())
    assert Enum.all?(results, &(&1.error =~ "Request failed"))
  end

  describe "validate_schema/2" do
    test "accepts decoded bodies and raw JSON strings" do
      for {endpoint, body} <- @valid_bodies do
        assert {true, nil} = Blackboard.validate_schema(endpoint, body)
        assert {true, nil} = Blackboard.validate_schema(endpoint, Jason.encode!(body))
      end
    end

    test "rejects invalid JSON, wrong shapes and unknown endpoints" do
      assert {false, "Invalid JSON: " <> _} =
               Blackboard.validate_schema("/api/blackboard/entries", "{not json")

      assert {false, "Response body is not a list of entries"} =
               Blackboard.validate_schema("/api/blackboard/entries", %{})

      assert {false, "Entries missing required fields (id, content, timestamp)"} =
               Blackboard.validate_schema("/api/blackboard/entries", [%{"id" => 1}])

      assert {false, "Health response is not a valid object"} =
               Blackboard.validate_schema("/api/blackboard/health", [])

      assert {false, "Invalid JSON: " <> _} =
               Blackboard.validate_schema("/api/blackboard/health", "{")

      assert {false, "Stats response missing required fields" <> _} =
               Blackboard.validate_schema("/api/blackboard/stats", %{})

      assert {false, "Stats response is not a valid object"} =
               Blackboard.validate_schema("/api/blackboard/stats", [])

      assert {false, "Invalid JSON: " <> _} =
               Blackboard.validate_schema("/api/blackboard/stats", "{")

      assert {false, "Messages missing required fields" <> _} =
               Blackboard.validate_schema("/api/blackboard/messages", [%{}])

      assert {false, "Response body is not a list of messages"} =
               Blackboard.validate_schema("/api/blackboard/messages", %{})

      assert {false, "Invalid JSON: " <> _} =
               Blackboard.validate_schema("/api/blackboard/messages", "{")

      assert {false, "Unknown endpoint"} = Blackboard.validate_schema("/elsewhere", %{})
    end
  end
end
