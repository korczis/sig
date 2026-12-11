defmodule SigWeb.DocsLiveTest do
  use SigWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  @moduledoc """
  Regression tests for DocsLive component.

  This test suite prevents regression of bugs that were fixed during development:

  ## Bug History and Regression Tests

  ### Issue: LiveView crash on mount due to Task guard clause failure
  - **Problem**: handle_info guard clause `socket.assigns.data_task.ref == ref` 
    crashed when data_task was nil
  - **Root Cause**: Race condition between mount and Task completion messages
  - **Fix**: Changed to safe pattern matching with `socket.assigns[:data_task]`
  - **Regression Test**: `test "mounts without crashing when connected"`

  ### Issue: BadMapError in health status rendering
  - **Problem**: Code tried to access `:healthy` atom as a map with `Map.get(:healthy, :link_integrity_score, 0)`
  - **Root Cause**: health_status was an atom but template expected a map structure
  - **Fix**: Changed health_status to map with status and score fields
  - **Regression Test**: `test "renders health metrics correctly"`

  ### Issue: ArgumentError in tab navigation
  - **Problem**: push_patch used wrong URL path `~p"/?tab=\#{tab}"` instead of `~p"/documentation?tab=\#{tab}"`
  - **Root Cause**: Incorrect route generation in handle_event
  - **Fix**: Updated to use correct docs route path
  - **Regression Test**: `test "tab navigation works without crashes"`

  ### Issue: Missing fields in stubbed data structures
  - **Problem**: Template accessed fields like @inventory.total_links, @validation_report.suggestions 
    that didn't exist in stubbed data
  - **Root Cause**: Incomplete data structure stubbing in load_initial_data
  - **Fix**: Added all required fields to stubbed data structures
  - **Regression Test**: `test "all template fields are available in data structures"`
  """

  describe "DocsLive mount and basic rendering" do
    test "mounts without crashing when connected", %{conn: conn} do
      # This test prevents regression of Task guard clause crash
      # Bug: handle_info crashed when socket.assigns.data_task was nil
      {:ok, view, html} = live(conn, "/documentation")

      assert html =~ "Documentation Ecosystem Dashboard"
      assert html =~ "Monitor and manage documentation health"

      # The layout always carries the connection-error banners; they must stay hidden
      assert has_element?(view, "#server-error[hidden]")
      assert has_element?(view, "#client-error[hidden]")
    end

    test "renders health metrics correctly", %{conn: conn} do
      # This test prevents regression of BadMapError in health status rendering  
      # Bug: Map.get(:healthy, :link_integrity_score, 0) crashed because :healthy is atom, not map
      {:ok, _view, html} = live(conn, "/documentation")

      assert html =~ "Overall Health"
      assert html =~ "healthy"
      assert html =~ "Link Integrity"
      # Should show score from health_status map
      assert html =~ "95%"
      assert html =~ "Organization"
      assert html =~ "90%"
    end

    test "shows loading state initially then loads data", %{conn: conn} do
      # Verify the loading mechanism works without hanging
      {:ok, view, html} = live(conn, "/documentation")

      # Should not be stuck in loading state
      refute html =~ "Loading documentation data..."

      # Should show actual data
      assert has_element?(view, "[data-testid='metric-card']") ||
               (html =~ "Total Files" && html =~ "Total Links")
    end
  end

  describe "DocsLive tab navigation" do
    test "tab navigation works without crashes", %{conn: conn} do
      # This test prevents regression of ArgumentError in push_patch
      # Bug: push_patch(to: ~p"/?tab=#{tab}") used wrong URL path
      {:ok, view, _html} = live(conn, "/documentation")

      # Test switching to validation tab
      view
      |> element("button[phx-value-tab='validation']")
      |> render_click()

      assert_patch(view, "/documentation?tab=validation")

      # Verify validation tab content loads
      assert has_element?(view, "h3", "Link Validation")

      # Test switching to organization tab  
      view
      |> element("button[phx-value-tab='organization']")
      |> render_click()

      assert_patch(view, "/documentation?tab=organization")

      # Test switching back to overview
      view
      |> element("button[phx-value-tab='overview']")
      |> render_click()

      assert_patch(view, "/documentation?tab=overview")
    end

    test "handles unknown tab gracefully", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/documentation?tab=nonexistent")

      # Should default to overview tab and not crash
      assert html =~ "Documentation Ecosystem Dashboard"
    end
  end

  describe "DocsLive data structure integrity" do
    test "all template fields are available in data structures", %{conn: conn} do
      # This test prevents regression of missing fields in stubbed data
      # Bug: Templates accessed fields like @inventory.total_links that didn't exist
      {:ok, _view, html} = live(conn, "/documentation")

      # Inventory fields that template accesses
      assert html =~ "Total Files"
      assert html =~ "Total Links"
      # Should not show fallback values
      refute html =~ "—"

      # Validation report fields  
      assert html =~ "Broken Links"
      refute html =~ "undefined"

      # Health status should be properly structured
      assert html =~ "Overall Health"
      assert html =~ "healthy"
    end

    test "validation tab renders without field access errors", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/documentation?tab=validation")

      # Should render validation metrics without crashes
      assert has_element?(view, "h3", "Link Validation")
      assert render(view) =~ "Links Checked"
      assert render(view) =~ "Broken Links"
      assert render(view) =~ "Pattern Issues"
    end

    test "organization tab renders without field access errors", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/documentation?tab=organization")

      # Should render organization content without crashes
      assert render(view) =~ "Migration Recommendations"
      assert render(view) =~ "File Type Distribution"
    end
  end

  describe "DocsLive event handling" do
    test "refresh_data event works", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/documentation")

      # Should not crash on refresh
      view
      |> element("button[phx-click='refresh_data']")
      |> render_click()

      # Page should still be functional
      assert render(view) =~ "Documentation Ecosystem Dashboard"
    end

    test "trigger_validation event works", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/documentation?tab=validation")

      # Should handle validation trigger without crashes
      view
      |> element("button[phx-click='trigger_validation']")
      |> render_click()

      # Should show success message
      assert render(view) =~ "Validation completed successfully"
    end
  end
end
