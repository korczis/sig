defmodule SigWeb.BlackboardLive.IndexTest do
  use SigWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  test "the system stats render from real values, without an error", %{conn: conn} do
    log =
      capture_log(fn ->
        {:ok, view, _html} = live(conn, "/blackboard")
        html = render(view)

        send(self(), {:html, html})
      end)

    assert_received {:html, html}
    refute log =~ "Failed to get system stats"

    # Uptime comes from :erlang.statistics(:wall_clock): the node has been up for a while
    assert [_, uptime] = Regex.run(~r/Uptime:<\/span>\s*<span[^>]*>([^<]+)</, html)
    refute String.trim(uptime) == "0h 0m 0s"
    assert html =~ ~r/Processes:<\/span>\s*<span[^>]*>[1-9]\d*</
  end
end
