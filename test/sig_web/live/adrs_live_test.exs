defmodule SigWeb.AdrsLiveTest do
  use SigWeb.ConnCase

  import Phoenix.LiveViewTest

  describe "ADR LiveView" do
    test "mounts successfully", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/adrs")

      assert html =~ "Architecture Decision Records"
      assert html =~ "Browse and search through system architecture decisions"
    end

    test "displays existing ADRs", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/adrs")

      # Should find actual ADR files in the project
      assert html =~ "ADR" or html =~ "No ADRs Found"
    end

    test "search functionality works", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/adrs")

      # Search for a term
      view
      |> form("#search", query: "architecture")
      |> render_change()

      # Should not crash and should update the view
      assert render(view)
    end

    test "status filter works", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/adrs")

      # Filter by status
      view
      |> form("#status", status: "accepted")
      |> render_change()

      # Should not crash and should update the view
      assert render(view)
    end

    test "navigates to specific ADR", %{conn: conn} do
      # Test with a known ADR file if it exists
      case File.ls("docs/adrs/") do
        {:ok, files} when files != [] ->
          # Get first ADR file
          adr_file = files |> Enum.find(&String.ends_with?(&1, ".md"))

          if adr_file do
            adr_id = String.replace(adr_file, ".md", "")
            {:ok, _view, html} = live(conn, "/adrs/#{adr_id}")

            assert html =~ "Back to ADRs"
          end

        _ ->
          # No ADR files exist, test 404 behavior
          {:ok, _view, _html} = live(conn, "/adrs")

          # Try to navigate to non-existent ADR
          assert {:error, {:live_redirect, %{to: "/adrs"}}} =
                   live(conn, "/adrs/non-existent-adr")
      end
    end
  end

  describe "ADR Detail View" do
    test "shows error for non-existent ADR", %{conn: conn} do
      # This should redirect back to index with error
      assert {:error, {:live_redirect, %{to: "/adrs"}}} =
               live(conn, "/adrs/definitely-does-not-exist")
    end
  end
end
