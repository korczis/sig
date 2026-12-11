defmodule SigWeb.ChatChannelRoutingTest do
  # Sig.Chat is the application's process and its ETS tables are shared, so these tests
  # run alone
  use SigWeb.ConnCase
  import Phoenix.LiveViewTest

  setup do
    # An empty channel greets the visitor with its name
    :ets.delete_all_objects(:chat_messages)
    :ok
  end

  defp assert_on_channel(view, html, channel) do
    assert html =~ "Welcome to #{channel}"
    assert has_element?(view, "#channel-form option[selected]", channel)
  end

  describe "Channel URL routing" do
    test "GET /chat shows #general", %{conn: conn} do
      {:ok, view, html} = live(conn, "/chat")

      assert_on_channel(view, html, "#general")
    end

    test "GET /chat/rooms/:channel shows the channel", %{conn: conn} do
      {:ok, view, html} = live(conn, "/chat/rooms/debug")

      assert_on_channel(view, html, "#debug")
    end

    test "the former /chat/:channel and /ai-chat/:channel redirect to it", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/chat/rooms/debug"}}} = live(conn, "/chat/debug")
      assert {:error, {:redirect, %{to: "/chat/rooms/debug"}}} = live(conn, "/ai-chat/debug")
    end

    test "a former URL keeps the channel name, and the room normalises its case", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/chat/rooms/DEBUG" = to}}} = live(conn, "/chat/DEBUG")

      {:ok, view, html} = live(conn, to)
      assert_on_channel(view, html, "#debug")
    end

    test "selecting a channel patches the URL", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat/rooms/general")

      view
      |> form("#channel-form", channel: "debug")
      |> render_change()

      assert_patch(view, "/chat/rooms/debug")
      assert_on_channel(view, render(view), "#debug")
    end

    test "selecting the previous channel returns to it", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat/rooms/general")

      view |> form("#channel-form", channel: "debug") |> render_change()
      assert_patch(view, "/chat/rooms/debug")

      view |> form("#channel-form", channel: "general") |> render_change()
      assert_patch(view, "/chat/rooms/general")
      assert_on_channel(view, render(view), "#general")
    end

    test "an unknown channel opens empty and is not created", %{conn: conn} do
      {:ok, view, html} = live(conn, "/chat/rooms/Never-Joined")

      assert_on_channel(view, html, "#never-joined")
      assert {:ok, channels} = Sig.Chat.list_channels()
      refute "#never-joined" in channels
    end

    test "channel names are matched case-insensitively", %{conn: conn} do
      {:ok, view, html} = live(conn, "/chat/rooms/DEBUG")

      assert_on_channel(view, html, "#debug")
    end

    test "/join patches the URL to the channel it creates", %{conn: conn} do
      on_exit(fn -> :ets.delete(:chat_channels, "#newchannel") end)
      {:ok, view, _html} = live(conn, "/chat/rooms/general")

      view
      |> form("#message-form", message: "/join newchannel")
      |> render_submit()

      assert_patch(view, "/chat/rooms/newchannel")
      assert_on_channel(view, render(view), "#newchannel")

      # The channel now exists, so its URL opens it
      {:ok, view, html} = live(conn, "/chat/rooms/newchannel")
      assert_on_channel(view, html, "#newchannel")
    end

    test "a patch to an unknown channel opens it empty", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat/rooms/general")

      view
      |> form("#channel-form", channel: "general")
      |> render_change(%{channel: "never-joined"})

      assert_patch(view, "/chat/rooms/never-joined")
      assert_on_channel(view, render(view), "#never-joined")
    end
  end

  describe "URL normalization" do
    test "a hyphenated channel opens", %{conn: conn} do
      {:ok, view, html} = live(conn, "/chat/rooms/lm-studio")

      assert_on_channel(view, html, "#lm-studio")
    end

    test "uppercase channels are normalized to lowercase", %{conn: conn} do
      {:ok, view, html} = live(conn, "/chat/rooms/GENERAL")

      assert_on_channel(view, html, "#general")
    end
  end

  describe "Channel validation" do
    test "the default channels open", %{conn: conn} do
      for channel <- ["general", "debug", "agents", "system"] do
        {:ok, view, html} = live(conn, "/chat/rooms/#{channel}")
        assert_on_channel(view, html, "##{channel}")
      end
    end

    test "names with characters no channel has open escaped, and are not created", %{
      conn: conn
    } do
      # "#", "%", " " and "<" percent-encoded, as a browser sends them in a path
      for {path, channel, shown} <- [
            {"general@", "#general@", "#general@"},
            {"agents%23", "#agents#", "#agents#"},
            {"a%20b", "#a b", "#a b"},
            {"%3Cb%3E", "#<b>", "#&lt;b&gt;"}
          ] do
        {:ok, _view, html} = live(conn, "/chat/rooms/#{path}")

        assert html =~ "Welcome to #{shown}"
        assert {:ok, channels} = Sig.Chat.list_channels()
        refute channel in channels
      end
    end
  end
end
