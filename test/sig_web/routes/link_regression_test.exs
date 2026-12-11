defmodule SigWeb.LinkRegressionTest do
  @moduledoc """
  Focused link regression test suite ensuring critical navigation works in deployment.

  This test prevents regressions in primary application navigation and ensures
  all main routes are accessible without 500 errors when deployed.
  """

  use SigWeb.ConnCase

  import Phoenix.LiveViewTest
  import Phoenix.ConnTest

  @endpoint SigWeb.Endpoint

  describe "Critical Navigation Links (Production Ready)" do
    test "root path renders successfully", %{conn: conn} do
      # `/` is the static landing page (PageController.home), not a LiveView
      html = conn |> get(~p"/") |> html_response(200)

      # Should not have server errors
      refute html =~ "500 Internal Server Error"
      refute html =~ "Internal Server Error"
      refute html =~ "CaseClauseError"
      refute html =~ "ArgumentError"

      # Should have basic page structure
      assert html =~ "<html" or html =~ "<!DOCTYPE"
    end

    test "dashboard route works correctly", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dashboard")

      refute html =~ "500 Internal Server Error"
      refute html =~ "Internal Server Error"
      refute html =~ "CaseClauseError"

      # Should have dashboard content
      assert html =~ "Dashboard" or html =~ "System"
    end

    test "developer tools route works correctly - CRITICAL REGRESSION", %{conn: conn} do
      # This was failing with 500 errors in production
      {:ok, _view, html} = live(conn, "/dev/tools")

      # CRITICAL: Must not have server errors
      refute html =~ "500 Internal Server Error"
      refute html =~ "Internal Server Error"
      refute html =~ "CaseClauseError"
      refute html =~ "ArgumentError"

      # Should show developer tools
      assert html =~ "Tools" or html =~ "Developer" or html =~ "Mix"
    end

    test "blackboard route works correctly - CRITICAL REGRESSION", %{conn: conn} do
      # This previously failed with CaseClauseError: no case clause matching: {:ok, []}
      {:ok, _view, html} = live(conn, "/blackboard")

      # CRITICAL: These errors must never occur again
      refute html =~ "CaseClauseError"
      refute html =~ "no case clause matching: {:ok, []}"
      refute html =~ "ArgumentError"
      refute html =~ "500 Internal Server Error"
      refute html =~ "Internal Server Error"

      assert html =~ "Blackboard" or html =~ "Knowledge"
    end

    test "chat route works correctly", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/multi-agent-chat")

      refute html =~ "500 Internal Server Error"
      refute html =~ "Internal Server Error"
      refute html =~ "CaseClauseError"

      assert html =~ "Chat" or html =~ "Messages" or html =~ "Multi-Agent"
    end

    test "documentation routes work correctly", %{conn: conn} do
      routes = ["/adrs", "/ideas", "/requirements"]

      for route <- routes do
        {:ok, _view, html} = live(conn, route)

        refute html =~ "500 Internal Server Error"
        refute html =~ "Internal Server Error"
        refute html =~ "CaseClauseError"
        refute html =~ "ArgumentError"

        # Should show some relevant content
        assert String.contains?(html, [
                 "ADR",
                 "Architecture",
                 "Ideas",
                 "Idea",
                 "Requirements",
                 "Requirement"
               ])
      end
    end
  end

  describe "Individual Task Routes Regression" do
    test "common task routes work without errors", %{conn: conn} do
      common_tasks = ["test", "compile", "format", "docs.sync"]

      for task <- common_tasks do
        {:ok, _view, html} = live(conn, "/dev/tasks/#{task}")

        refute html =~ "500 Internal Server Error"
        refute html =~ "Internal Server Error"
        refute html =~ "CaseClauseError"
        refute html =~ "ArgumentError"

        # Should show task execution interface
        assert html =~ "Task" or html =~ "Execution"
      end
    end

    test "unknown task routes handle gracefully", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tasks/unknown_task_name")

      # Should not crash, even for unknown tasks
      refute html =~ "500 Internal Server Error"
      refute html =~ "Internal Server Error"
      refute html =~ "CaseClauseError"

      # Should show task interface anyway
      assert html =~ "Task" or html =~ "unknown_task_name"
    end
  end

  describe "API Health Check Regression" do
    test "health endpoint always responds", %{conn: _conn} do
      conn = get(build_conn(), "/health")

      # Must always respond successfully for deployment health checks
      assert conn.status in [200, 204]
      refute conn.status == 500
    end

    test "API health endpoints respond", %{conn: _conn} do
      endpoints = ["/api/health", "/api/health/ready", "/api/health/live"]

      for endpoint <- endpoints do
        conn = get(build_conn(), endpoint)

        assert conn.status in [200, 204]
        refute conn.status == 500

        response = json_response(conn, conn.status)
        assert is_map(response)
      end
    end
  end

  describe "Static Asset Accessibility" do
    test "CSS assets return proper response codes", %{conn: _conn} do
      # Test main CSS file
      conn = get(build_conn(), "/assets/css/app.css")

      # Should be accessible or properly handled, not crash with 500
      assert conn.status in [200, 301, 302, 304, 404]
      refute conn.status == 500
    end

    test "JS assets return proper response codes", %{conn: _conn} do
      # Test main JS file
      conn = get(build_conn(), "/assets/js/app.js")

      # Should be accessible or properly handled, not crash with 500
      assert conn.status in [200, 301, 302, 304, 404]
      refute conn.status == 500
    end
  end

  describe "Error Handling Regression" do
    test "404 routes handle gracefully", %{conn: _conn} do
      conn = get(build_conn(), "/this-route-does-not-exist")

      assert conn.status == 404
      # Should not crash with 500
      refute conn.status == 500
    end

    test "API 404 routes handle gracefully", %{conn: _conn} do
      conn = get(build_conn(), "/api/this-endpoint-does-not-exist")

      assert conn.status == 404
      # Should not crash with 500
      refute conn.status == 500
    end
  end

  describe "Real-time Features Stability" do
    test "LiveView processes remain stable", %{conn: conn} do
      critical_routes = ["/dashboard", "/blackboard", "/dev/tools"]

      for route <- critical_routes do
        {:ok, view, _html} = live(conn, route)

        # LiveView process should remain alive
        assert Process.alive?(view.pid)

        # Should handle basic navigation without crashing
        render(view)
        assert Process.alive?(view.pid)
      end
    end
  end

  describe "Authentication and Security" do
    test "protected API endpoints handle requests properly", %{conn: _conn} do
      # Test blackboard emit endpoint
      conn =
        build_conn()
        |> put_req_header("content-type", "application/json")
        |> post("/api/blackboard/emit", %{
          ns: "test",
          topic: "regression_test",
          payload: %{test: "link regression"}
        })

      # Should handle request properly, not crash with 500
      assert conn.status in [200, 202, 400, 401, 403, 422]
      refute conn.status == 500
    end
  end
end
