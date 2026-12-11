defmodule SigWeb.NavigationTest do
  use SigWeb.ConnCase, async: true

  @moduledoc """
  Automated tests to ensure all navigation links from the landing page work correctly.

  This enforces that users can navigate left-to-right, top-to-bottom through all 
  landing page links without encountering broken pages or errors.

  Critical for maintaining a professional user experience.
  """

  describe "Landing Page Navigation" do
    test "root landing page loads successfully", %{conn: conn} do
      conn = get(conn, "/")
      assert html_response(conn, 200)
    end

    test "hero section navigation links work", %{conn: conn} do
      # Hero primary button: Start Chatting
      conn = get(conn, "/chat")
      assert html_response(conn, 200)

      # Hero secondary button: System Dashboard  
      conn = get(conn, "/dashboard")
      assert html_response(conn, 200)
    end

    test "feature cards navigation links work (left-to-right, top-to-bottom)", %{conn: conn} do
      # Row 1: Chat, Blackboard, Architecture 
      conn = get(conn, "/chat")
      assert html_response(conn, 200)

      conn = get(conn, "/blackboard")
      assert html_response(conn, 200)

      conn = get(conn, "/adrs")
      assert html_response(conn, 200)

      # Row 2: Ideas, Garden, Developer Tools
      conn = get(conn, "/ideas")
      assert html_response(conn, 200)

      conn = get(conn, "/garden")
      assert html_response(conn, 200)

      conn = get(conn, "/dev")
      assert html_response(conn, 200)
    end

    test "bottom CTA navigation works", %{conn: conn} do
      # Launch Dashboard button
      conn = get(conn, "/dashboard")
      assert html_response(conn, 200)
    end
  end

  describe "SEO-Friendly Alias Routes" do
    test "all SEO aliases redirect or load correctly", %{conn: conn} do
      seo_routes = [
        "/system-dashboard",
        "/multi-agent-chat",
        "/knowledge-base",
        "/projects",
        "/developer-tools",
        "/development-tools",
        "/documentation",
        "/ai-management",
        "/llm-backends"
      ]

      for route <- seo_routes do
        conn = get(conn, route)
        assert html_response(conn, 200), "SEO route #{route} should return 200"
      end
    end
  end

  describe "Second-Level Navigation" do
    test "developer tools sub-routes work", %{conn: conn} do
      # Main dev tools page
      conn = get(conn, "/dev")
      assert html_response(conn, 200)

      # Dev tools advanced page
      conn = get(conn, "/dev/tools")
      assert html_response(conn, 200)
    end

    test "LLM management routes work", %{conn: conn} do
      conn = get(conn, "/llm")
      assert html_response(conn, 200)
    end

    test "documentation routes work", %{conn: conn} do
      conn = get(conn, "/docs")
      assert html_response(conn, 200)
    end
  end

  describe "API Health Checks" do
    test "health endpoints are accessible", %{conn: conn} do
      # `/health` is the HealthLive dashboard; the probes and `/api/health` answer JSON
      assert html_response(get(conn, "/health"), 200) =~ "System Health"

      assert %{"status" => "ok"} = json_response(get(build_conn(), "/api/health"), 200)
      assert %{"status" => "ready"} = json_response(get(build_conn(), "/health/ready"), 200)
      assert %{"status" => "alive"} = json_response(get(build_conn(), "/health/live"), 200)
    end

    test "blackboard API health works", %{conn: conn} do
      conn = get(conn, "/api/blackboard/health")
      assert json_response(conn, 200)
    end
  end

  describe "Error Handling" do
    test "non-existent routes return 404", %{conn: conn} do
      conn = get(conn, "/this-route-does-not-exist")
      assert html_response(conn, 404)
    end
  end

  describe "Meta Tags and SEO" do
    test "all main pages have proper meta tags", %{conn: conn} do
      main_routes = [
        "/",
        "/chat",
        "/dashboard",
        "/blackboard",
        "/adrs",
        "/ideas",
        "/garden",
        "/dev"
      ]

      for route <- main_routes do
        conn = get(conn, route)
        response = html_response(conn, 200)

        # Check for essential meta tags
        # live_title renders <title data-default=... data-suffix=...>
        assert response =~ ~r/<title[^>]*>[^<]+<\/title>/i,
               "Route #{route} should have a title tag"

        assert response =~ ~r/<meta name="description"/i,
               "Route #{route} should have a meta description"
      end
    end
  end
end
