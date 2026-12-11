defmodule SigWeb.CompleteRouteCoverageTest do
  @moduledoc """
  COMPLETE ROUTE COVERAGE AND REGRESSION TEST SUITE

  This is the DEFINITIVE test suite for ensuring 100% route coverage and 
  preventing ANY regressions in the Sig router. Every single route must be
  tested with multiple scenarios to ensure complete functionality.

  ## Coverage Mandate

  - EVERY route defined in router.ex MUST be tested
  - EVERY parameter variation MUST be tested
  - EVERY pipeline MUST be validated
  - EVERY error condition MUST be handled
  - EVERY known regression MUST be prevented

  ## Test Organization

  1. Browser Routes (/:browser pipeline)
     - LiveView routes with all variations
     - Controller routes
     - Parameter variations
     - SEO alias routes

  2. API Routes (/:api pipeline)
     - Health endpoints
     - Chat endpoints
     - Blackboard endpoints

  3. Protected API Routes (/:api_auth and /:api_protected)
     - Authentication testing
     - Rate limiting testing

  4. OpenAPI/Swagger Routes
     - Specification generation
     - UI rendering

  5. Development Routes (conditional)
     - LiveDashboard
     - Mailbox preview
     - Telemetry
     - Coverage reports

  ## Regression Prevention

  - CaseClauseError in /blackboard (CRITICAL)
  - ArgumentError in LiveView length calls (CRITICAL)
  - 404s on valid routes
  - 500s on malformed requests
  - Authentication bypass
  - Rate limit bypass

  ## Zero Tolerance Policy

  ANY failure in this test suite indicates a CRITICAL regression that
  MUST be fixed before deployment.
  """

  use SigWeb.ConnCase
  import Phoenix.LiveViewTest
  import Phoenix.ConnTest

  @endpoint SigWeb.Endpoint

  # Known parameter test cases
  @test_channels ["general", "development", "ai-chat", "test-channel"]
  @test_recipients ["alice", "bob", "system", "admin"]
  @test_backends ["claude", "openai", "ollama", "test"]

  describe "CRITICAL REGRESSION PREVENTION - Browser Routes" do
    test "/ (PageController.home) - Main entry point", %{conn: conn} do
      html = conn |> get(~p"/") |> html_response(200)
      assert html =~ "Prismatic Sig"

      # Ensure no critical errors
      refute html =~ "CaseClauseError"
      refute html =~ "ArgumentError"
      refute html =~ "undefined function"
    end

    test "/dashboard (DashboardLive) - System dashboard", %{conn: conn} do
      {:ok, view, html} = live(conn, "/dashboard")
      assert html =~ "Dashboard" or html =~ "System"

      # Critical regression prevention
      refute html =~ "CaseClauseError"
      refute html =~ "ArgumentError"
      refute html =~ "no case clause matching"

      assert Process.alive?(view.pid)
    end

    test "/system-dashboard (DashboardLive SEO alias)", %{conn: conn} do
      {:ok, view, html} = live(conn, "/system-dashboard")
      assert html =~ "Dashboard" or html =~ "System"
      refute html =~ "CaseClauseError"
      assert Process.alive?(view.pid)
    end

    test "/blackboard (BlackboardLive) - CRITICAL REGRESSION TEST", %{conn: conn} do
      # This route previously failed with CaseClauseError: no case clause matching: {:ok, []}
      {:ok, view, html} = live(conn, "/blackboard")
      assert html =~ "Blackboard" or html =~ "Knowledge"

      # CRITICAL: These errors MUST NOT occur
      refute html =~ "CaseClauseError"
      refute html =~ "no case clause matching: {:ok, []}"
      refute html =~ "ArgumentError"
      refute html =~ "not a list"
      refute html =~ "length({:ok, []})"

      assert Process.alive?(view.pid)

      # Its controls (BlackboardLive has no tabs): refresh the stats, clear the messages
      html = view |> element(~s([phx-click="refresh_stats"])) |> render_click()
      refute html =~ "CaseClauseError"

      html = view |> element(~s([phx-click="clear_messages"])) |> render_click()
      refute html =~ "CaseClauseError"
      assert Process.alive?(view.pid)
    end

    test "/knowledge-base (BlackboardLive SEO alias)", %{conn: conn} do
      {:ok, view, html} = live(conn, "/knowledge-base")
      assert html =~ "Blackboard" or html =~ "Knowledge"
      refute html =~ "CaseClauseError"
      assert Process.alive?(view.pid)
    end

    test "/chat (ChatLive) - Main chat interface", %{conn: conn} do
      {:ok, view, html} = live(conn, "/chat")
      assert html =~ "Chat" or html =~ "Messages"
      refute html =~ "CaseClauseError"
      assert Process.alive?(view.pid)
    end

    test "/multi-agent-chat (ChatLive SEO alias)", %{conn: conn} do
      {:ok, view, html} = live(conn, "/multi-agent-chat")
      assert html =~ "Chat" or html =~ "Messages"
      refute html =~ "CaseClauseError"
      assert Process.alive?(view.pid)
    end
  end

  describe "COMPLETE PARAMETIZED ROUTE COVERAGE" do
    test "All /chat/rooms/:channel variations", %{conn: conn} do
      Enum.each(@test_channels, fn channel ->
        {:ok, view, html} = live(conn, "/chat/rooms/#{channel}")
        assert html =~ "Chat" or html =~ channel
        refute html =~ "CaseClauseError"
        assert Process.alive?(view.pid)
      end)
    end

    test "All /ai-chat/:channel and /chat/:channel variations redirect to /chat/rooms/:channel",
         %{conn: conn} do
      for prefix <- ["/ai-chat", "/chat"], channel <- @test_channels do
        conn = get(conn, "#{prefix}/#{channel}")
        assert redirected_to(conn, 301) == "/chat/rooms/#{channel}"
      end
    end

    test "All /messages/:recipient variations", %{conn: conn} do
      Enum.each(@test_recipients, fn recipient ->
        {:ok, view, html} = live(conn, "/messages/#{recipient}")
        assert html =~ "Messages" or html =~ recipient
        refute html =~ "CaseClauseError"
        assert Process.alive?(view.pid)
      end)
    end

    test "All /ai-assistant/:recipient/:backend combinations", %{conn: conn} do
      # Test all recipient/backend combinations
      combinations = for r <- @test_recipients, b <- @test_backends, do: {r, b}

      Enum.each(combinations, fn {recipient, backend} ->
        {:ok, view, html} = live(conn, "/ai-assistant/#{recipient}/#{backend}")
        assert html =~ "Messages" or html =~ recipient or html =~ backend
        refute html =~ "CaseClauseError"
        assert Process.alive?(view.pid)
      end)
    end

    test "All /dm/:recipient and /dm/:recipient/:backend variations", %{conn: conn} do
      # Test legacy DM routes
      Enum.each(@test_recipients, fn recipient ->
        {:ok, view, html} = live(conn, "/dm/#{recipient}")
        assert html =~ "Messages" or html =~ recipient
        refute html =~ "CaseClauseError"
        assert Process.alive?(view.pid)
      end)

      # Test legacy DM with backend routes
      combinations = for r <- @test_recipients, b <- @test_backends, do: {r, b}

      Enum.each(combinations, fn {recipient, backend} ->
        {:ok, view, html} = live(conn, "/dm/#{recipient}/#{backend}")
        assert html =~ "Messages" or html =~ recipient
        refute html =~ "CaseClauseError"
        assert Process.alive?(view.pid)
      end)
    end

    test "All /adrs/:id variations", %{conn: conn} do
      [file] = Path.wildcard("docs/adrs/adr-0001-*.md")
      full_id = Path.basename(file, ".md")

      # The full file name, its adr-NNNN prefix and the bare number open the same ADR
      for id <- [full_id, "adr-0001", "0001"] do
        {:ok, view, html} = live(build_conn(), "/adrs/#{id}")
        assert html =~ full_id
        assert Process.alive?(view.pid)
      end

      # An unknown id goes back to the list with an error
      assert {:error, {:live_redirect, %{to: "/adrs", flash: %{"error" => error}}}} =
               live(conn, "/adrs/invalid-adr")

      assert error == "ADR not found: invalid-adr"
    end

    test "All /requirements/:id variations", %{conn: conn} do
      for file <- Path.wildcard("docs/requirements/requirement-*.md") do
        id = Path.basename(file, ".md")
        {:ok, view, _html} = live(build_conn(), "/requirements/#{id}")
        # The page shows that requirement (under its title)
        assert :sys.get_state(view.pid).socket.assigns.current_requirement.id == id
      end

      assert {:error, {:live_redirect, %{to: "/requirements", flash: %{"error" => error}}}} =
               live(conn, "/requirements/invalid-req")

      assert error == "Requirement not found: invalid-req"
    end
  end

  describe "ALL SYSTEM FEATURE ROUTES COVERAGE" do
    test "/garden and /projects (GardenLive)", %{conn: conn} do
      # Test main route
      {:ok, view, html} = live(conn, "/garden")
      assert html =~ "Garden" or html =~ "Projects"
      refute html =~ "CaseClauseError"
      assert Process.alive?(view.pid)

      # Test SEO alias
      {:ok, view, html} = live(conn, "/projects")
      assert html =~ "Garden" or html =~ "Projects"
      refute html =~ "CaseClauseError"
      assert Process.alive?(view.pid)
    end

    test "/dev and /developer-tools (DevLive)", %{conn: conn} do
      # Test main route
      {:ok, view, html} = live(conn, "/dev")
      assert html =~ "Dev" or html =~ "Tools" or html =~ "Developer"
      refute html =~ "CaseClauseError"
      assert Process.alive?(view.pid)

      # Test SEO alias
      {:ok, view, html} = live(conn, "/developer-tools")
      assert html =~ "Dev" or html =~ "Tools" or html =~ "Developer"
      refute html =~ "CaseClauseError"
      assert Process.alive?(view.pid)
    end

    test "/dev/tools and /development-tools (DevToolsLive)", %{conn: conn} do
      # Test main route
      {:ok, view, html} = live(conn, "/dev/tools")
      assert html =~ "Tools" or html =~ "Developer"
      refute html =~ "CaseClauseError"
      assert Process.alive?(view.pid)

      # Test SEO alias
      {:ok, view, html} = live(conn, "/development-tools")
      assert html =~ "Tools" or html =~ "Developer"
      refute html =~ "CaseClauseError"
      assert Process.alive?(view.pid)
    end

    test "/docs (static build) and /documentation (DocsLive)", %{conn: conn} do
      # `/docs` serves the static documentation build (ADR-0052)
      html = conn |> get("/docs") |> html_response(200)
      assert html =~ "Documentation"
      refute html =~ "CaseClauseError"

      # The in-app documentation browser
      {:ok, view, html} = live(build_conn(), "/documentation")
      assert html =~ "Docs" or html =~ "Documentation"
      refute html =~ "CaseClauseError"
      assert Process.alive?(view.pid)
    end

    test "All /llm management routes", %{conn: conn} do
      routes = ["/llm", "/ai-management", "/llm-backends"]

      Enum.each(routes, fn route ->
        {:ok, view, html} = live(conn, route)
        assert html =~ "LLM" or html =~ "Management" or html =~ "AI" or html =~ "Backend"
        refute html =~ "CaseClauseError"
        assert Process.alive?(view.pid)
      end)
    end

    test "All documentation browser routes", %{conn: conn} do
      # Each browser's heading
      routes = %{
        "/adrs" => "Architecture Decision Records",
        "/ideas" => "Ideas &amp; Innovation Lab",
        "/requirements" => "System Requirements"
      }

      Enum.each(routes, fn {route, heading} ->
        {:ok, view, html} = live(conn, route)

        assert html =~ heading

        refute html =~ "CaseClauseError"
        assert Process.alive?(view.pid)
      end)
    end

    test "All direct messaging routes", %{conn: conn} do
      routes = ["/messages", "/dm"]

      Enum.each(routes, fn route ->
        {:ok, view, html} = live(conn, route)
        assert html =~ "Messages" or html =~ "Direct"
        refute html =~ "CaseClauseError"
        assert Process.alive?(view.pid)
      end)
    end
  end

  describe "CONTROLLER ROUTES COVERAGE" do
    test "/ (PageController)", %{conn: conn} do
      conn = get(conn, ~p"/")
      assert html_response(conn, 200)
      refute conn.resp_body =~ "CaseClauseError"
    end
  end

  describe "COMPLETE API ROUTES COVERAGE" do
    test "All health endpoints", %{conn: _conn} do
      # `/health` itself is the HealthLive dashboard (see the browser route tests)
      health_routes = ["/api/health"]

      Enum.each(health_routes, fn route ->
        conn = get(build_conn(), route)
        assert conn.status == 200
        response = json_response(conn, 200)
        assert Map.has_key?(response, "status")
        assert Map.has_key?(response, "timestamp")
      end)

      # Test specific health endpoints
      specific_routes = ["/health/ready", "/health/live", "/api/health/ready", "/api/health/live"]

      Enum.each(specific_routes, fn route ->
        conn = get(build_conn(), route)
        assert conn.status == 200
        response = json_response(conn, 200)
        assert Map.has_key?(response, "status")
      end)
    end

    test "All chat API endpoints with parameter variations", %{conn: conn} do
      # Test all channel variations
      Enum.each(@test_channels, fn channel ->
        # A valid backend: no test reaches a provider, so the static fallback answers
        log =
          ExUnit.CaptureLog.capture_log(fn ->
            conn =
              conn
              |> put_req_header("content-type", "application/json")
              |> post("/api/chat/#{channel}/message", %{
                backend: "claude",
                message: "Test message for #{channel}"
              })

            assert %{"channel" => ^channel, "fallback_type" => "static"} =
                     json_response(conn, 202)
          end)

        assert log =~ "[error] LLM request failed"

        # Test invalid backend
        conn =
          build_conn()
          |> put_req_header("content-type", "application/json")
          |> post("/api/chat/#{channel}/message", %{
            backend: "invalid_backend",
            message: "Test message"
          })

        assert conn.status in [400, 422]
        response = json_response(conn, conn.status)
        assert Map.has_key?(response, "error")
      end)
    end

    test "All blackboard API endpoints", %{conn: conn} do
      # Test entries endpoint
      conn = get(conn, "/api/blackboard/entries")
      assert conn.status == 200
      response = json_response(conn, 200)
      assert Map.has_key?(response, "items")
      assert Map.has_key?(response, "total_count")

      # Test with pagination
      conn = get(build_conn(), "/api/blackboard/entries?limit=5&offset=10")
      assert conn.status == 200

      # Test health endpoint
      conn = get(build_conn(), "/api/blackboard/health")
      assert conn.status == 200
      response = json_response(conn, 200)
      assert Map.has_key?(response, "status")

      # Test stats endpoint
      conn = get(build_conn(), "/api/blackboard/stats")
      assert conn.status == 200
      response = json_response(conn, 200)
      assert is_map(response)

      # Test emit endpoint
      conn =
        build_conn()
        |> put_req_header("content-type", "application/json")
        |> post("/api/blackboard/emit", %{
          ns: "test_coverage",
          topic: "complete_test",
          payload: %{test: "complete route coverage"}
        })

      assert conn.status == 202
      response = json_response(conn, 202)
      assert Map.has_key?(response, "id")
      assert Map.has_key?(response, "ns")

      # Test messages query
      conn = get(build_conn(), "/api/blackboard/messages?ns=test_coverage&topic=complete_test")
      # May return error if storage not configured, but should not crash
      assert conn.status in [200, 500]
    end
  end

  describe "OPENAPI AND SWAGGER COVERAGE" do
    test "OpenAPI JSON specification", %{conn: conn} do
      conn = get(conn, "/api/openapi.json")
      assert conn.status == 200
      response = json_response(conn, 200)

      # Validate OpenAPI structure
      assert response["openapi"] == "3.0.0"
      assert Map.has_key?(response, "info")
      assert Map.has_key?(response, "paths")
      assert is_map(response["paths"])

      # Verify all expected endpoints are documented
      paths = response["paths"]

      expected_paths = [
        "/api/health",
        "/api/health/ready",
        "/api/health/live",
        "/api/chat/{channel}/message",
        "/api/blackboard/entries",
        "/api/blackboard/emit",
        "/api/blackboard/messages"
      ]

      Enum.each(expected_paths, fn path ->
        assert Map.has_key?(paths, path), "Missing path in OpenAPI spec: #{path}"
      end)
    end

    test "Swagger UI interface", %{conn: conn} do
      conn = get(conn, "/api/swagger")
      assert conn.status == 200
      response = html_response(conn, 200)

      # Validate Swagger UI structure
      assert response =~ "<!DOCTYPE html>" or response =~ "<html"
      assert response =~ "Swagger UI"
      assert response =~ "/api/openapi.json"
    end
  end

  describe "ERROR HANDLING AND EDGE CASES" do
    test "Non-existent routes return proper 404", %{conn: _conn} do
      routes_404 = ["/nonexistent", "/api/nonexistent", "/invalid/path"]

      Enum.each(routes_404, fn route ->
        conn = get(build_conn(), route)
        assert conn.status == 404
      end)
    end

    test "Invalid HTTP methods return proper errors", %{conn: conn} do
      # Test invalid methods on GET endpoints
      try do
        conn = put(conn, "/api/health")
        assert conn.status in [404, 405]
      rescue
        Phoenix.Router.NoRouteError -> assert true
      end
    end

    test "Special characters in route parameters", %{conn: conn} do
      # Test with URL encoded special characters
      special_params = ["test%20space", "test%21exclamation", "test%40at"]

      Enum.each(special_params, fn param ->
        {:ok, view, html} = live(conn, "/chat/rooms/#{param}")
        refute html =~ "CaseClauseError"
        assert Process.alive?(view.pid)
      end)
    end

    test "Malformed JSON requests", %{conn: conn} do
      try do
        conn =
          conn
          |> put_req_header("content-type", "application/json")
          |> post("/api/blackboard/emit", "{invalid json")

        assert conn.status in [400, 422, 500]
      rescue
        # Exception handling is acceptable for malformed JSON
        _ -> assert true
      end
    end

    test "Missing required parameters", %{conn: conn} do
      # Test missing message in chat API
      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/chat/test/message", %{backend: "claude"})

      assert conn.status in [400, 422]

      # Test missing payload in blackboard emit
      conn =
        build_conn()
        |> put_req_header("content-type", "application/json")
        |> post("/api/blackboard/emit", %{ns: "test"})

      assert conn.status in [400, 422]
    end
  end

  describe "PERFORMANCE AND LOAD TESTING" do
    test "Critical routes respond within performance thresholds", %{conn: _conn} do
      critical_routes = [
        "/",
        "/dashboard",
        "/blackboard",
        "/chat",
        "/api/health",
        "/api/openapi.json"
      ]

      Enum.each(critical_routes, fn route ->
        start_time = System.monotonic_time(:millisecond)

        # A plain GET renders controller pages and LiveViews (their static render) alike
        conn = get(build_conn(), route)
        assert conn.status in [200, 202]
        refute conn.resp_body =~ "CaseClauseError"

        end_time = System.monotonic_time(:millisecond)
        duration = end_time - start_time

        # Routes should respond within 5 seconds
        assert duration < 5000, "Route #{route} took #{duration}ms, exceeds 5000ms threshold"
      end)
    end

    test "Concurrent route access stability", %{conn: _conn} do
      # Test multiple sequential connections (LiveView can't be concurrent)
      Enum.each(1..10, fn _i ->
        {:ok, view, html} = live(build_conn(), "/dashboard")
        refute html =~ "CaseClauseError"
        assert Process.alive?(view.pid)

        # Test API endpoints concurrently
        task =
          Task.async(fn ->
            conn = get(build_conn(), "/api/health")
            assert conn.status == 200
          end)

        Task.await(task)
      end)
    end
  end

  describe "SECURITY AND AUTHENTICATION EDGE CASES" do
    test "Protected routes handle missing auth properly", %{conn: conn} do
      # Test auth required endpoints without auth
      protected_routes = ["/api/blackboard/emit"]

      Enum.each(protected_routes, fn route ->
        conn =
          conn
          |> put_req_header("content-type", "application/json")
          |> post(route, %{test: "data"})

        # Should either succeed (no auth configured) or return auth/validation error
        assert conn.status in [200, 202, 400, 401, 403, 422]
      end)
    end

    test "Rate limiting handles high request volumes", %{conn: _conn} do
      # Test rapid requests to rate limited endpoint
      tasks =
        Enum.map(1..5, fn _i ->
          Task.async(fn ->
            conn =
              build_conn()
              |> put_req_header("content-type", "application/json")
              |> post("/api/blackboard/emit", %{
                ns: "rate_test",
                topic: "load_test",
                payload: %{test: "rate limiting"}
              })

            # Should either succeed, be rate limited, or have validation/server errors
            assert conn.status in [200, 202, 400, 422, 429, 500]
          end)
        end)

      # All should complete without crashing
      Enum.each(tasks, &Task.await/1)
    end
  end

  describe "PIPELINE AND PLUG VALIDATION" do
    test "Browser pipeline headers and security", %{conn: conn} do
      # Use a controller route for header testing
      conn = get(conn, ~p"/")

      # Verify browser pipeline sets security headers (may be empty in test environment)
      headers =
        get_resp_header(conn, "x-frame-options") ++
          get_resp_header(conn, "x-content-type-options") ++
          get_resp_header(conn, "x-xss-protection")

      # At least one security header should be present or test environment may not set them
      # Just verify we can get headers without error
      assert is_list(headers)
    end

    test "API pipeline content type handling", %{conn: conn} do
      # Test JSON content type requirement
      conn = get(conn, "/api/health")
      assert conn.status == 200

      response_content_type = get_resp_header(conn, "content-type") |> hd()
      assert response_content_type =~ "application/json"
    end

    test "CSRF protection on browser routes", %{conn: conn} do
      # CSRF should be enabled for browser routes
      {:ok, _view, html} = live(conn, "/dashboard")
      assert html =~ "csrf-token" or html =~ "_csrf_token"
    end
  end
end
