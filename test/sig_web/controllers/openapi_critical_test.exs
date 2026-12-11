defmodule SigWeb.OpenAPICriticalTest do
  @moduledoc """
  CRITICAL TEST SUITE - OpenAPI/Swagger Endpoints

  This test suite ensures that critical OpenAPI functionality never regresses.
  These endpoints are fundamental to the API experience and MUST always work.

  ## Critical Endpoints Tested

  1. `/api/openapi.json` - OpenAPI specification JSON
  2. `/api/swagger` - Swagger UI interface
  3. All documented API endpoints must be accessible

  ## Test Philosophy

  - Test real HTTP endpoints, not just controller functions
  - Validate actual JSON responses match OpenAPI specs
  - Ensure Swagger UI loads completely
  - Test error conditions and fallbacks
  - Validate schema compliance

  ## No Regression Policy

  If ANY test in this file fails, the deployment MUST be blocked.
  These tests represent core functionality that users depend on.
  """

  use SigWeb.ConnCase
  import Phoenix.ConnTest

  @endpoint SigWeb.Endpoint

  describe "OpenAPI JSON endpoint" do
    test "GET /api/openapi.json returns valid JSON", %{conn: conn} do
      conn = get(conn, "/api/openapi.json")

      response = json_response(conn, 200)

      # Validate OpenAPI version
      assert response["openapi"] == "3.0.0"

      # Validate info section
      info = response["info"]
      assert info["title"] == "Sig API - Blackboard & LLM Integration"
      assert info["version"] == "1.0.0"
    end

    test "OpenAPI JSON contains all required sections", %{conn: conn} do
      conn = get(conn, "/api/openapi.json")
      response = json_response(conn, 200)

      # Required OpenAPI 3.1.0 fields
      assert Map.has_key?(response, "openapi")
      assert Map.has_key?(response, "info")
      assert Map.has_key?(response, "paths")

      # Our specific sections
      assert Map.has_key?(response, "tags")
      assert Map.has_key?(response, "components")
    end

    test "OpenAPI JSON includes expected API endpoints", %{conn: conn} do
      conn = get(conn, "/api/openapi.json")
      response = json_response(conn, 200)

      paths = response["paths"]

      # Health endpoint
      assert Map.has_key?(paths, "/api/health")
      assert Map.has_key?(paths["/api/health"], "get")

      # Blackboard entries endpoint
      assert Map.has_key?(paths, "/api/blackboard/entries")
      assert Map.has_key?(paths["/api/blackboard/entries"], "get")

      # Chat endpoint
      assert Map.has_key?(paths, "/api/chat/{channel}/message")
      assert Map.has_key?(paths["/api/chat/{channel}/message"], "post")
    end

    test "OpenAPI JSON includes expected tags", %{conn: conn} do
      conn = get(conn, "/api/openapi.json")
      response = json_response(conn, 200)

      tags = response["tags"] |> Enum.map(& &1["name"])

      assert "health" in tags
      assert "blackboard" in tags
      assert "chat" in tags
    end

    test "OpenAPI JSON includes component schemas", %{conn: conn} do
      conn = get(conn, "/api/openapi.json")
      response = json_response(conn, 200)

      schemas = response["components"]["schemas"]

      # Health schemas (schemas are keyed by their module name without full path)
      assert Map.has_key?(schemas, "HealthResponse")

      # Chat schemas
      assert Map.has_key?(schemas, "ChatRequest")
      assert Map.has_key?(schemas, "ChatResponse")
    end

    test "OpenAPI JSON names current Claude models, no retired ones", %{conn: conn} do
      conn = get(conn, "/api/openapi.json")
      spec = json_response(conn, 200)

      refute response(conn, 200) =~ "claude-3-"

      chat_response = spec["components"]["schemas"]["ChatResponse"]

      assert chat_response["properties"]["metadata"]["properties"]["model"]["example"] ==
               "claude-sonnet-5-5"

      assert chat_response["example"]["metadata"]["model"] == "claude-sonnet-5-5"
      # 28 input and 314 output tokens at Sonnet 5.5's $2 / $10 per million
      assert chat_response["example"]["metadata"]["estimated_cost_usd"] == 0.003196

      chat_request = spec["components"]["schemas"]["ChatRequest"]
      model = chat_request["properties"]["opts"]["properties"]["model"]
      assert model["example"] == "claude-sonnet-5-5"

      assert %{"value" => %{"metadata" => %{"model" => "claude-sonnet-5-5"}}} =
               spec["paths"]["/api/chat/{channel}/message"]["post"]["responses"]["200"][
                 "content"
               ]["application/json"]["examples"]["claude_success"]
    end

    test "OpenAPI JSON is valid according to OpenAPI 3.1.0 schema", %{conn: conn} do
      conn = get(conn, "/api/openapi.json")
      response = json_response(conn, 200)

      # Basic structure validation - in a real app you'd use a proper JSON Schema validator
      assert is_binary(response["openapi"])
      assert is_map(response["info"])
      assert is_map(response["paths"])
      assert is_list(response["tags"])

      # Info section validation
      info = response["info"]
      assert is_binary(info["title"])
      assert is_binary(info["version"])
      assert is_binary(info["description"])
    end
  end

  describe "Swagger UI endpoint" do
    test "GET /api/swagger returns HTML page", %{conn: conn} do
      conn = get(conn, "/api/swagger")

      assert html_response(conn, 200)
      response_body = conn.resp_body

      # Basic HTML validation
      assert response_body =~ "<!DOCTYPE html>"
      assert response_body =~ "<html"
      assert response_body =~ "Swagger UI"
    end

    test "Swagger UI HTML includes OpenAPI spec reference", %{conn: conn} do
      conn = get(conn, "/api/swagger")
      response_body = html_response(conn, 200)

      # Should reference our OpenAPI JSON endpoint
      assert response_body =~ "/api/openapi.json"
    end

    test "Swagger UI returns correct content type", %{conn: conn} do
      conn = get(conn, "/api/swagger")

      assert get_resp_header(conn, "content-type") |> hd() =~ "text/html"
    end
  end

  describe "API endpoint availability" do
    test "GET /api/health is accessible", %{conn: conn} do
      conn = get(conn, "/api/health")

      assert json_response(conn, 200)
    end

    test "GET /api/health/ready is accessible", %{conn: conn} do
      conn = get(conn, "/api/health/ready")

      response = json_response(conn, 200)
      assert Map.has_key?(response, "status")
      assert response["status"] in ["ready", "not_ready"]
    end

    test "GET /api/health/live is accessible", %{conn: conn} do
      conn = get(conn, "/api/health/live")

      response = json_response(conn, 200)
      assert Map.has_key?(response, "status")
      assert response["status"] == "alive"
    end

    test "GET /api/blackboard/entries is accessible", %{conn: conn} do
      conn = get(conn, "/api/blackboard/entries")

      response = json_response(conn, 200)
      assert Map.has_key?(response, "items")
      assert Map.has_key?(response, "next_seq")
      assert Map.has_key?(response, "total_count")
      assert Map.has_key?(response, "has_more")
    end

    test "POST /api/chat/:channel/message is accessible", %{conn: conn} do
      # No test reaches a provider, so the request fails and the fallback answers
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          conn =
            conn
            |> put_req_header("content-type", "application/json")
            |> post("/api/chat/test/message", %{
              backend: "claude",
              message: "test message"
            })

          assert %{"fallback_type" => "static", "channel" => "test", "backend" => "claude"} =
                   json_response(conn, 202)
        end)

      assert log =~ "[warning] LLM request failed"
      assert log =~ "[error] LLM request failed"
    end

    test "All documented API endpoints are reachable", %{conn: _conn} do
      # Test that all documented endpoints return non-404 responses
      endpoints_to_test = [
        {"/api/openapi.json", :get, 200},
        {"/api/swagger", :get, 200},
        {"/api/health", :get, 200},
        {"/api/health/ready", :get, 200},
        {"/api/health/live", :get, 200},
        {"/api/blackboard/entries", :get, 200},
        {"/api/blackboard/health", :get, 200},
        {"/api/blackboard/stats", :get, 200},
        {"/api/blackboard/messages?ns=test&topic=test", :get, [200, 500]}
      ]

      Enum.each(endpoints_to_test, fn {path, method, expected_status} ->
        conn =
          case method do
            :get -> get(build_conn(), path)
            :post -> post(build_conn(), path, %{})
          end

        expected_statuses =
          if is_list(expected_status), do: expected_status, else: [expected_status]

        assert conn.status in expected_statuses,
               "Expected #{method} #{path} to return one of #{inspect(expected_statuses)}, got #{conn.status}"
      end)
    end
  end

  describe "OpenAPI validation" do
    test "health endpoint response matches schema", %{conn: conn} do
      conn = get(conn, "/api/health")
      response = json_response(conn, 200)

      # Validate against our health response schema structure
      assert Map.has_key?(response, "status")
      assert Map.has_key?(response, "timestamp")
      assert Map.has_key?(response, "version")
      assert Map.has_key?(response, "environment")
      assert Map.has_key?(response, "uptime")
      assert Map.has_key?(response, "checks")

      assert response["status"] in ["ok", "degraded", "critical"]
      assert is_binary(response["timestamp"])
      assert is_map(response["checks"])
    end

    test "blackboard entries response matches schema", %{conn: conn} do
      conn = get(conn, "/api/blackboard/entries")
      response = json_response(conn, 200)

      # Validate against our schema
      assert is_list(response["items"])
      assert is_integer(response["next_seq"])
      assert is_integer(response["total_count"])
      assert is_boolean(response["has_more"])
    end

    test "chat endpoint error response matches schema", %{conn: conn} do
      # Send invalid request to get error response
      conn =
        conn
        |> put_req_header("content-type", "application/json")
        # Missing required fields
        |> post("/api/chat/test/message", %{})

      response = json_response(conn, 400)

      # Validate error response structure
      assert Map.has_key?(response, "error")
      error = response["error"]
      assert Map.has_key?(error, "code")
      assert Map.has_key?(error, "message")
      assert is_binary(error["code"])
      assert is_binary(error["message"])
    end
  end

  describe "Performance and reliability" do
    test "OpenAPI JSON endpoint responds quickly", %{conn: conn} do
      start_time = System.monotonic_time(:millisecond)
      conn = get(conn, "/api/openapi.json")
      end_time = System.monotonic_time(:millisecond)

      assert json_response(conn, 200)

      # Should respond within 1 second
      duration = end_time - start_time
      assert duration < 1000, "OpenAPI JSON took #{duration}ms, should be < 1000ms"
    end

    test "Swagger UI endpoint responds quickly", %{conn: conn} do
      start_time = System.monotonic_time(:millisecond)
      conn = get(conn, "/api/swagger")
      end_time = System.monotonic_time(:millisecond)

      assert html_response(conn, 200)

      # Should respond within 2 seconds
      duration = end_time - start_time
      assert duration < 2000, "Swagger UI took #{duration}ms, should be < 2000ms"
    end

    test "API endpoints handle concurrent requests", %{conn: _conn} do
      # Test concurrent access to critical endpoints
      tasks =
        1..10
        |> Enum.map(fn _i ->
          Task.async(fn ->
            conn = build_conn()
            conn = get(conn, "/api/openapi.json")
            assert json_response(conn, 200)
          end)
        end)

      # All should complete successfully
      Enum.each(tasks, &Task.await/1)
    end
  end
end
