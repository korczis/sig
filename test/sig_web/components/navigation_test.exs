defmodule SigWeb.Components.NavigationTest do
  use SigWeb.ConnCase

  import Phoenix.LiveViewTest
  import SigWeb.Components.Navigation

  describe "Navigation components" do
    test "top_nav renders correctly" do
      assigns = %{
        current_page: "dashboard",
        user: %{name: "Test User"},
        system_status: %{agents_count: 3}
      }

      html =
        assigns
        |> top_nav()
        |> Phoenix.HTML.Safe.to_iodata()
        |> IO.iodata_to_binary()

      assert html =~ "Test User"
      assert html =~ "3"
      assert html =~ "Features"
      assert html =~ "Tools"
    end

    test "breadcrumbs renders correctly" do
      assigns = %{
        items: [
          %{label: "Home", navigate: "/"},
          %{label: "Current Page", current: true}
        ]
      }

      html =
        assigns
        |> breadcrumbs()
        |> Phoenix.HTML.Safe.to_iodata()
        |> IO.iodata_to_binary()

      assert html =~ "Home"
      assert html =~ "Current Page"
    end

    test "status_indicators renders correctly" do
      assigns = %{
        status: %{agents_count: 5}
      }

      html =
        assigns
        |> status_indicators()
        |> Phoenix.HTML.Safe.to_iodata()
        |> IO.iodata_to_binary()

      assert html =~ "5"
    end
  end

  describe "Navigation integration" do
    test "navigation appears on chat page", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/chat")

      assert html =~ "Features"
      assert html =~ "Tools"
      # The status indicators count the agents
      assert html =~ ~r/font-mono">\d+<\/span>\s*<span[^>]*>Agents</
    end

    test "navigation appears on dashboard page", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/dashboard")

      assert html =~ "Features"
      assert html =~ "Tools"
    end
  end
end
