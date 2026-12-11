defmodule SigWeb.DevToolsLiveTest do
  @moduledoc """
  Tests for the DevTools LiveView component.

  Ensures the development tools interface works correctly and prevents
  regression of component crashes and functionality issues.
  """

  use SigWeb.ConnCase
  import Phoenix.LiveViewTest

  describe "DevToolsLive" do
    test "mounts successfully", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tools")
      assert html =~ "Development Tools"
      assert html =~ "Git Workflow"
      assert html =~ "Mix Tasks"
    end

    test "renders git workflow tab by default", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tools")
      assert html =~ "Git Status"
      assert html =~ "Automated Workflow"
    end

    test "switches between tabs", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/tools")

      # Switch to mix tasks tab
      view
      |> element("button[phx-value-tab='mix-tasks']")
      |> render_click()

      html = render(view)
      assert html =~ "Mix Tasks"
      assert html =~ "Quality &amp; Testing"
      assert html =~ "Run all precommit checks"

      # Switch to system status tab
      view
      |> element("button[phx-value-tab='system-status']")
      |> render_click()

      html = render(view)
      assert html =~ "Repository Status"
      assert has_element?(view, "a[href='/health']")
      refute html =~ "coming soon"
    end

    test "handles git status without crashing", %{conn: conn} do
      # This test specifically prevents the KeyError regression
      {:ok, view, _html} = live(conn, "/dev/tools")

      # Trigger git status refresh
      view
      |> element("button[phx-click='refresh_git_status']")
      |> render_click()

      # Should not crash and should still render the page
      html = render(view)
      assert html =~ "Git Status"
    end

    test "renders git workflow actions", %{conn: conn} do
      {:ok, view, html} = live(conn, "/dev/tools")

      # Each git workflow action is a button bound to its event and argument
      for {event, key, values} <- [
            {"git_commit", "mode", ["automatic", "interactive", "dry_run"]},
            {"git_push_tag", "env", ["dev", "rc", "prod", ""]},
            {"git_install_hooks", "type", ["all", "pre-commit", "uninstall"]}
          ],
          value <- values do
        assert has_element?(view, "button[phx-click='#{event}'][phx-value-#{key}='#{value}']"),
               "missing #{event} button for #{key}=#{inspect(value)}"
      end

      assert html =~ "Automatic Commit"
    end

    test "renders development environment route", %{conn: conn} do
      # Test SEO-friendly alias
      {:ok, _view, html} = live(conn, "/development-tools")
      assert html =~ "Development Tools"
      assert html =~ "Git Workflow"
    end
  end
end
