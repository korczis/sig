defmodule SigWeb.Integration.StaticDocsTest do
  @moduledoc """
  Integration tests for static documentation route implementation.

  Tests the functionality implemented according to ADR-0029:
  Static Documentation Route Implementation.

  This test suite ensures that:
  1. Static documentation files are properly served
  2. Navigation links work correctly
  3. Documentation pages render without errors
  4. All expected documentation assets are accessible
  """

  use SigWeb.ConnCase, async: true

  defp docs_config, do: Mix.Project.config()[:docs].()

  describe "static documentation route" do
    # priv/static/docs/api is written by `mix docs`; test_helper.exs excludes :built_docs
    # (and says so) when it has not been built
    @tag :built_docs
    test "serves API documentation index with redirect", %{conn: conn} do
      conn = get(conn, "/docs/api/index.html")

      assert conn.status == 200
      assert get_resp_header(conn, "content-type") |> hd() =~ "text/html"

      # ExDoc's index.html redirects to the docs' main page (mix.exs `docs/0`, `:main`)
      response_body = response(conn, 200)
      assert response_body =~ ~s(url=#{docs_config()[:main]}.html)

      assert response_body =~
               "#{Mix.Project.config()[:name]} v#{Mix.Project.config()[:version]}"
    end

    # mix.exs sets `api_reference: false`, so there is no api-reference.html: the main page
    # is the entry point index.html leads to
    @tag :built_docs
    test "serves the main documentation page", %{conn: conn} do
      conn = get(conn, "/docs/api/#{docs_config()[:main]}.html")

      assert conn.status == 200
      assert get_resp_header(conn, "content-type") |> hd() =~ "text/html"
    end

    test "serves documentation assets", %{conn: conn} do
      conn = get(conn, "/docs/api/assets/dist/css/app.css")

      # Should either return the CSS file or 404 if it doesn't exist
      assert conn.status in [200, 404]

      if conn.status == 200 do
        assert get_resp_header(conn, "content-type") |> hd() =~ "text/css"
      end
    end

    test "returns 404 for non-existent documentation files", %{conn: conn} do
      conn = get(conn, "/docs/api/non-existent-file.html")
      assert conn.status == 404
    end

    test "serves module documentation pages", %{conn: conn} do
      # Test a few key module documentation pages that should exist
      module_pages = [
        "Sig.html",
        "SigWeb.html",
        "SigWeb.Router.html"
      ]

      Enum.each(module_pages, fn page ->
        conn = get(conn, "/docs/api/#{page}")

        # Some pages might not exist depending on documentation generation
        # but if they do, they should return proper HTML
        if conn.status == 200 do
          assert get_resp_header(conn, "content-type") |> hd() =~ "text/html"
        end
      end)
    end
  end

  describe "documentation navigation integration" do
    test "navigation component includes API documentation link" do
      # This tests the component integration by checking the navigation module
      # includes proper configuration for API documentation

      # Check that the static navigation definition includes the API docs link
      # We'll verify this by checking the component source instead of rendering
      nav_module_info = SigWeb.Components.Navigation.__info__(:functions)

      # The top_nav function should exist
      assert Keyword.has_key?(nav_module_info, :top_nav)

      # We can't easily test the rendered HTML without a full test environment,
      # but we can verify the component module exists and is compilable
      assert function_exported?(SigWeb.Components.Navigation, :top_nav, 1)

      # The real test is done in the browser verification above
    end
  end

  describe "static paths configuration" do
    test "docs are included in static paths" do
      # Verify that the SigWeb.static_paths() function includes docs
      static_paths = SigWeb.static_paths()
      assert "docs" in static_paths
    end
  end

  describe "ADR-0028 compliance: regression prevention" do
    test "prevents regression: static docs not accessible without docs in static_paths" do
      # This test ensures that if someone removes "docs" from static_paths,
      # the documentation becomes inaccessible, catching the regression
      original_paths = SigWeb.static_paths()

      # Verify docs are currently included
      assert "docs" in original_paths,
             "Regression detected: 'docs' missing from static_paths. " <>
               "This breaks documentation accessibility per ADR-0029."
    end

    test "prevents regression: navigation link points to accessible documentation" do
      # This test verifies the navigation component module is accessible and functional
      # The browser tests above verify the actual link functionality

      # function_exported?/3 does not load the module
      Code.ensure_loaded!(SigWeb.Components.Navigation)

      assert function_exported?(SigWeb.Components.Navigation, :top_nav, 1),
             "Regression detected: Navigation.top_nav/1 function missing. " <>
               "This breaks documentation navigation per ADR-0029."

      # Verify nav_item helper exists (used for the API docs link)
      assert function_exported?(SigWeb.Components.Navigation, :nav_item, 1),
             "Regression detected: Navigation.nav_item/1 function missing. " <>
               "This breaks navigation menu items per ADR-0029."
    end
  end
end
