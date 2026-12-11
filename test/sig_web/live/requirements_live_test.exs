defmodule SigWeb.RequirementsLiveTest do
  use SigWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "lists requirements", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/requirements")

    assert html =~ "Search Requirements"
  end

  test "the search form filters by its query", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/requirements")

    view |> form("#search", query: "zzz-no-requirement-matches") |> render_change()

    assert :sys.get_state(view.pid).socket.assigns.search_query == "zzz-no-requirement-matches"
  end
end
