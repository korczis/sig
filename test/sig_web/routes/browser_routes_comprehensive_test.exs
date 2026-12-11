defmodule SigWeb.BrowserRoutesComprehensiveTest do
  @moduledoc """
  COMPREHENSIVE BROWSER ROUTES TEST SUITE

  This test suite ensures that all browser routes are working correctly and
  prevents any regression in LiveView functionality. Every route must be accessible
  and return the correct response without errors like CaseClauseError or crashes.

  ## Test Philosophy

  - Test all browser routes with actual HTTP requests
  - Validate LiveView mounting without crashes
  - Ensure no routes return 500 errors or LiveView mount failures
  - Test both main routes and SEO-friendly aliases
  - Verify proper response structure for each route

  ## Critical Routes Tested

  ### Main Application Routes
  - GET / - Landing page
  - GET /dashboard - Main dashboard 
  - GET /system-dashboard - SEO-friendly dashboard alias
  - GET /home - Home page controller

  ### Chat and Messaging Routes
  - GET /chat - Main chat interface
  - GET /multi-agent-chat - SEO-friendly chat alias
  - GET /chat/rooms/:channel - Channel-specific chat
  - GET /ai-chat/:channel - AI-specific chat
  - GET /messages - Direct messages
  - GET /messages/:recipient - Specific conversation
  - GET /ai-assistant/:recipient/:backend - AI assistant conversation
  - GET /dm - Legacy direct messages
  - GET /dm/:recipient - Legacy conversation
  - GET /dm/:recipient/:backend - Legacy AI conversation

  ### System Feature Routes
  - GET /blackboard - Blackboard system
  - GET /knowledge-base - SEO-friendly blackboard alias
  - GET /garden - Garden/projects view
  - GET /projects - SEO-friendly garden alias
  - GET /dev - Developer tools
  - GET /developer-tools - SEO-friendly dev alias
  - GET /dev/tools - Detailed dev tools
  - GET /development-tools - SEO-friendly detailed dev tools
  - GET /docs - Documentation
  - GET /documentation - SEO-friendly docs alias
  - GET /llm - LLM management
  - GET /ai-management - SEO-friendly LLM alias
  - GET /llm-backends - Alternative LLM alias

  ### Documentation Browser Routes
  - GET /adrs - Architecture Decision Records
  - GET /adrs/:id - Specific ADR
  - GET /ideas - Ideas browser
  - GET /requirements - Requirements browser
  - GET /requirements/:id - Specific requirement

  ## No Regression Policy

  If ANY test in this file fails, it indicates a regression that must be
  addressed immediately before any deployment or merge. Especially important
  are CaseClauseError and other LiveView mount failures.
  """

  use SigWeb.ConnCase
  import Phoenix.LiveViewTest

  @endpoint SigWeb.Endpoint

  describe "Main application routes" do
    test "GET / renders the landing page", %{conn: conn} do
      # The static landing page (PageController.home, owner commit fcadb06)
      html = conn |> get(~p"/") |> html_response(200)

      assert html =~ "<!DOCTYPE html>"
      assert html =~ "Prismatic Sig"
    end

    test "GET /dashboard renders dashboard without errors", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dashboard")
      assert html =~ "Dashboard"
      # Should not contain error indicators
      refute html =~ "CaseClauseError"
      refute html =~ "undefined function"
    end

    test "GET /system-dashboard renders dashboard (SEO alias)", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/system-dashboard")
      assert html =~ "Dashboard"
      refute html =~ "CaseClauseError"
    end

    test "GET /home is gone: the landing page is /", %{conn: conn} do
      assert conn |> get("/home") |> response(404)
    end
  end

  describe "Chat and messaging routes" do
    test "GET /chat renders chat interface", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/chat")
      assert html =~ "Chat" or html =~ "Messages"
      refute html =~ "CaseClauseError"
    end

    test "GET /multi-agent-chat renders chat (SEO alias)", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/multi-agent-chat")
      assert html =~ "Chat" or html =~ "Messages"
      refute html =~ "CaseClauseError"
    end

    test "GET /chat/rooms/:channel renders channel chat", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/chat/rooms/general")
      assert html =~ "Chat" or html =~ "general"
      refute html =~ "CaseClauseError"
    end

    test "GET /ai-chat/:channel and /chat/:channel redirect to the canonical room URL",
         %{conn: conn} do
      assert redirected_to(get(conn, "/ai-chat/general"), 301) == "/chat/rooms/general"
      assert redirected_to(get(conn, "/chat/debug"), 301) == "/chat/rooms/debug"

      # The channel stays URL-encoded on the way
      assert redirected_to(get(conn, "/chat/test%20channel"), 301) ==
               "/chat/rooms/test%20channel"

      {:ok, _view, html} = live(conn, redirected_to(get(conn, "/ai-chat/general"), 301))
      assert html =~ "general"
    end

    test "GET /messages renders direct messages", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/messages")
      assert html =~ "Messages" or html =~ "Direct"
      refute html =~ "CaseClauseError"
    end

    test "GET /messages/:recipient renders conversation", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/messages/alice")
      assert html =~ "Messages" or html =~ "alice"
      refute html =~ "CaseClauseError"
    end

    test "GET /ai-assistant/:recipient/:backend renders AI conversation", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/ai-assistant/alice/claude")
      assert html =~ "Messages" or html =~ "alice" or html =~ "claude"
      refute html =~ "CaseClauseError"
    end

    # Legacy route tests
    test "GET /dm renders direct messages (legacy)", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dm")
      assert html =~ "Messages" or html =~ "Direct"
      refute html =~ "CaseClauseError"
    end

    test "GET /dm/:recipient renders conversation (legacy)", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dm/alice")
      assert html =~ "Messages" or html =~ "alice"
      refute html =~ "CaseClauseError"
    end

    test "GET /dm/:recipient/:backend renders AI conversation (legacy)", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dm/alice/claude")
      assert html =~ "Messages" or html =~ "alice"
      refute html =~ "CaseClauseError"
    end
  end

  describe "System feature routes" do
    test "GET /blackboard renders blackboard without case clause errors", %{conn: conn} do
      # This route was specifically failing with CaseClauseError
      {:ok, _view, html} = live(conn, "/blackboard")
      assert html =~ "Blackboard" or html =~ "Knowledge"
      # Critical: ensure no case clause errors
      refute html =~ "CaseClauseError"
      refute html =~ "no case clause matching: {:ok, []}"
    end

    test "GET /knowledge-base renders blackboard (SEO alias)", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/knowledge-base")
      assert html =~ "Blackboard" or html =~ "Knowledge"
      refute html =~ "CaseClauseError"
    end

    test "GET /garden renders garden/projects view", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/garden")
      assert html =~ "Garden" or html =~ "Projects"
      refute html =~ "CaseClauseError"
    end

    test "GET /projects renders garden (SEO alias)", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/projects")
      assert html =~ "Garden" or html =~ "Projects"
      refute html =~ "CaseClauseError"
    end

    test "GET /dev renders developer tools", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev")
      assert html =~ "Dev" or html =~ "Tools" or html =~ "Developer"
      refute html =~ "CaseClauseError"
    end

    test "GET /developer-tools renders dev tools (SEO alias)", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/developer-tools")
      assert html =~ "Dev" or html =~ "Tools" or html =~ "Developer"
      refute html =~ "CaseClauseError"
    end

    test "GET /dev/tools renders detailed dev tools", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tools")
      assert html =~ "Tools" or html =~ "Developer"
      refute html =~ "CaseClauseError"
    end

    test "GET /development-tools renders dev tools (SEO alias)", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/development-tools")
      assert html =~ "Tools" or html =~ "Developer"
      refute html =~ "CaseClauseError"
    end

    test "GET /docs renders the static documentation index", %{conn: conn} do
      html = conn |> get("/docs") |> html_response(200)
      assert html =~ "Documentation"
      refute html =~ "CaseClauseError"
    end

    test "GET /documentation renders docs (SEO alias)", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/documentation")
      assert html =~ "Docs" or html =~ "Documentation"
      refute html =~ "CaseClauseError"
    end

    test "GET /llm renders LLM management", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/llm")
      assert html =~ "LLM" or html =~ "Management" or html =~ "AI"
      refute html =~ "CaseClauseError"
    end

    test "GET /ai-management renders LLM (SEO alias)", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/ai-management")
      assert html =~ "LLM" or html =~ "Management" or html =~ "AI"
      refute html =~ "CaseClauseError"
    end

    test "GET /llm-backends renders LLM (alternative alias)", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/llm-backends")
      assert html =~ "LLM" or html =~ "Backend" or html =~ "AI"
      refute html =~ "CaseClauseError"
    end
  end

  describe "Documentation browser routes" do
    test "GET /adrs renders ADR browser", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/adrs")
      assert html =~ "ADR" or html =~ "Architecture" or html =~ "Decision"
      refute html =~ "CaseClauseError"
    end

    test "GET /adrs/:id renders specific ADR", %{conn: conn} do
      [file] = Path.wildcard("docs/adrs/adr-0001-*.md")

      {:ok, _view, html} = live(conn, "/adrs/adr-0001")
      assert html =~ Path.basename(file, ".md")
      refute html =~ "CaseClauseError"
    end

    test "GET /ideas renders ideas browser", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/ideas")
      assert html =~ "Ideas" or html =~ "Idea"
      refute html =~ "CaseClauseError"
    end

    test "GET /requirements renders requirements browser", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/requirements")
      assert html =~ "Requirements" or html =~ "Requirement"
      refute html =~ "CaseClauseError"
    end

    test "GET /requirements/:id renders specific requirement", %{conn: conn} do
      [file | _] = Path.wildcard("docs/requirements/requirement-*.md") |> Enum.sort()
      id = Path.basename(file, ".md")

      {:ok, view, html} = live(conn, "/requirements/#{id}")
      # The page shows that requirement (under its title)
      assert :sys.get_state(view.pid).socket.assigns.current_requirement.id == id
      refute html =~ "CaseClauseError"
    end
  end

  describe "Route error handling and edge cases" do
    test "Non-existent LiveView routes handle gracefully" do
      conn = build_conn()

      try do
        conn = get(conn, "/nonexistent")
        assert conn.status == 404
      rescue
        Phoenix.Router.NoRouteError -> assert true
      end
    end

    test "LiveView routes with invalid parameters handle gracefully" do
      conn = build_conn()
      # Test with special characters that might cause issues
      {:ok, _view, html} = live(conn, "/chat/rooms/test%20channel")
      refute html =~ "CaseClauseError"
    end
  end

  describe "Performance regression test for browser routes" do
    test "Critical routes load within reasonable time" do
      critical_routes = [
        "/",
        "/dashboard",
        "/chat",
        "/blackboard",
        "/dev"
      ]

      # A plain GET renders controller pages and LiveViews (their first, static render) alike
      Enum.each(critical_routes, fn route ->
        start_time = System.monotonic_time(:millisecond)
        html = build_conn() |> get(route) |> html_response(200)
        end_time = System.monotonic_time(:millisecond)

        duration = end_time - start_time
        assert duration < 5000, "#{route} took #{duration}ms, should be < 5000ms"
        refute html =~ "CaseClauseError"
      end)
    end
  end

  describe "Concurrent browser route access" do
    test "Multiple simultaneous LiveView connections" do
      # Note: LiveView helpers cannot be used concurrently in tasks
      # Test sequential connections instead
      Enum.each(1..5, fn _i ->
        {:ok, _view, html} = live(build_conn(), "/dashboard")
        refute html =~ "CaseClauseError"
        assert html =~ "Dashboard"
      end)
    end
  end
end
