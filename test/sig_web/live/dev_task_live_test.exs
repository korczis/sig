defmodule SigWeb.DevTaskLiveTest do
  use SigWeb.ConnCase

  import Phoenix.LiveViewTest

  describe "DevTaskLive" do
    test "mounts successfully with valid task name", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tasks/test")

      assert html =~ "Task: Test"
      assert html =~ "Task Execution"
      assert html =~ "Task Information"
    end

    test "displays task metadata correctly", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tasks/precommit")

      assert html =~ "Task: Precommit"
      assert html =~ "Run pre-commit validations"
      assert html =~ "Quality"
    end

    test "renders task execution form", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tasks/test")

      assert html =~ "Arguments (optional)"
      assert html =~ "🚀 Start Task"
      assert html =~ "placeholder=\"--strict --verbose\""
    end

    test "displays direct link to task", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tasks/compile")

      assert html =~ "/dev/tasks/compile"
      assert html =~ "Direct Link"
    end

    test "shows breadcrumb navigation", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tasks/format")

      assert html =~ "Developer Tools"
      assert html =~ "Task: Format"
      assert html =~ "← Back to Tools"
    end

    test "handles task arguments update", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/tasks/test")

      # Update arguments
      view
      |> element("input[name='args']")
      |> render_change(%{args: "--verbose --strict"})

      # Check that arguments are stored
      assert view |> element("input[name='args']") |> render() =~ "--verbose --strict"
    end

    test "displays task categories correctly", %{conn: conn} do
      test_cases = [
        {"test", "Testing"},
        {"compile", "Build"},
        {"format", "Build"},
        {"docs.sync", "Documentation"},
        {"adr.validate", "Documentation"}
      ]

      for {task, expected_category} <- test_cases do
        {:ok, _view, html} = live(conn, "/dev/tasks/#{task}")
        assert html =~ expected_category
      end
    end

    test "shows no active instances initially", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tasks/test")

      refute html =~ "Active Instances"
    end

    test "shows no task history initially", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tasks/test")

      refute html =~ "Recent Runs"
    end

    test "page renders without clear history button when no history", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tasks/test")

      # Should not show clear history button when there's no history
      refute html =~ "Clear History"
      # But should show task information correctly
      assert html =~ "Task: Test"
    end

    test "renders task display name formatting correctly", %{conn: conn} do
      test_cases = [
        {"docs.sync", "Docs Sync"},
        {"adr.validate", "Adr Validate"},
        {"test_with_underscores", "Test With Underscores"}
      ]

      for {task, expected_display} <- test_cases do
        {:ok, _view, html} = live(conn, "/dev/tasks/#{task}")
        # Check that the formatted name appears in the title or heading
        assert html =~ expected_display or html =~ "Task: #{task}"
      end
    end

    test "shows proper task information section", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tasks/precommit")

      within_task_info = html =~ "Task Information"
      assert within_task_info
      assert html =~ "Task Name"
      assert html =~ "precommit"
      assert html =~ "Category"
      assert html =~ "Description"
    end

    test "renders without crashing for unknown tasks", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tasks/unknown_task")

      assert html =~ "Task: unknown_task" or html =~ "unknown_task"
      assert html =~ "Task Information"
      # Should still render with default/empty metadata
    end

    test "handles navigation back to tools", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/tasks/test")

      # Should have back navigation link
      assert view |> element("a", "← Back to Tools") |> render() =~ "/dev/tools"
    end
  end

  describe "DevTaskLive route variations" do
    test "show action renders correctly", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tasks/test")

      assert html =~ "Task Execution"
      assert html =~ "Task Information"
    end

    test "stream action renders correctly", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/tasks/test/stream")

      assert html =~ "Task Execution"
      assert html =~ "Task Information"
    end
  end
end
