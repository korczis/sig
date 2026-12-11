defmodule SigWeb.IRCCommandsTest do
  use SigWeb.ConnCase

  import Phoenix.LiveViewTest
  alias Sig.Chat

  # Sig.Chat is the application's process and its ETS tables are shared, so these tests
  # run alone
  setup do
    :ets.delete_all_objects(:chat_messages)
    :ets.delete_all_objects(:chat_agents)

    :ok
  end

  defp submit(view, message) do
    view
    |> form("#message-form", message: message)
    |> render_submit()

    render(view)
  end

  describe "IRC Commands in ChatLive" do
    test "/help command displays available commands", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#message-form", message: "/help")
      |> render_submit()

      assert has_element?(view, "#irc-help h3", "Available IRC Commands")

      for usage <-
            ~w(/help /agents /clear /channels) ++
              ["/join <channel>", "/nick <nickname>", "/me <action>"] do
        assert has_element?(view, "#irc-help dt code", usage)
      end

      assert has_element?(view, "#irc-help dd", "Join or create a channel, e.g. /join debug")
      # Plain text: no Markdown markers reach the page
      refute view |> element("#irc-help") |> render() =~ ~r/\*\*|`/
    end

    test "the help closes", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")
      refute has_element?(view, "#irc-help")

      view
      |> form("#message-form", message: "/help")
      |> render_submit()

      view |> element("#irc-help button[aria-label='Close help']") |> render_click()

      refute has_element?(view, "#irc-help")
    end

    test "/join command switches channels", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#message-form", message: "/join debug")
      |> render_submit()

      # Should redirect to debug channel
      assert_patch(view, "/chat/rooms/debug")
    end

    test "/join command shows error for invalid usage", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#message-form", message: "/join")
      |> render_submit()

      # The page escapes "<" and ">"
      assert view |> element("#flash-error") |> render() =~ "Usage: /join &lt;channel&gt;"
    end

    test "/nick command changes user nickname", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#message-form", message: "/nick alice")
      |> render_submit()

      # Should show success message
      html = render(view)
      assert html =~ "Nickname changed to alice"
    end

    test "/nick command shows error for invalid usage", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#message-form", message: "/nick")
      |> render_submit()

      assert render(view) =~ "Usage: /nick &lt;new_nickname&gt;"
    end

    test "/me command sends action message", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#message-form", message: "/me waves hello")
      |> render_submit()

      # Check that the input is cleared after command
      assert view |> element("input[name='message']") |> render() =~ "value=\"\""
    end

    test "/me command shows error for empty action", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#message-form", message: "/me")
      |> render_submit()

      assert render(view) =~ "Usage: /me &lt;action&gt;"
    end

    test "/agents command lists the agents online, not the offline ones", %{conn: conn} do
      Chat.agent_status("test-agent", :online)
      Chat.agent_status("another-agent", :online)
      Chat.agent_status("gone-agent", :offline)

      {:ok, view, _html} = live(conn, "/chat")
      submit(view, "/agents")

      flash = view |> element("#flash-info") |> render()
      assert flash =~ ~r/Online Agents: another-agent, test-agent, user-\d+/
      refute flash =~ "gone-agent"
    end

    test "/agents command says so when nobody is online", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")
      # As after a restart of Sig.Chat, which forgets who was online
      Chat.list_agents()
      :ets.delete_all_objects(:chat_agents)

      assert submit(view, "/agents") =~ "No agents currently online."
    end

    test "/clear command clears local chat history", %{conn: conn} do
      # Send some messages first
      Chat.send_message("user1", "Test message 1", "#general")
      Chat.send_message("user2", "Test message 2", "#general")

      {:ok, view, _html} = live(conn, "/chat")

      # Should initially show messages
      html = render(view)
      assert html =~ "Test message 1"
      assert html =~ "Test message 2"

      # Clear chat history
      view
      |> form("#message-form", message: "/clear")
      |> render_submit()

      # Messages should be gone from local view
      html = render(view)
      refute html =~ "Test message 1"
      refute html =~ "Test message 2"
      assert html =~ "Chat history cleared locally"
    end

    test "/channels command lists available channels", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#message-form", message: "/channels")
      |> render_submit()

      # Other tests may have joined channels too: the defaults are listed, sorted
      [listed] = Regex.run(~r/Available Channels: ([^<]+)/, render(view), capture: :all_but_first)
      channels = listed |> String.trim() |> String.split(", ")

      assert channels == Enum.sort(channels)
      assert Enum.all?(~w(#general #agents #debug #system #lm-studio), &(&1 in channels))
    end

    test "unknown command shows error message", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#message-form", message: "/unknown")
      |> render_submit()

      html = render(view)
      assert html =~ "Unknown command: /unknown"
      assert html =~ "Type /help for available commands"
    end

    test "regular messages are not treated as commands", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      # Send a regular message that starts with / but isn't a command
      view
      |> form("#message-form", message: "This is /not a command")
      |> render_submit()

      # Should be processed as a regular message, not as a command
      # Input should be cleared
      assert view |> element("input[name='message']") |> render() =~ "value=\"\""
    end

    test "IRC commands clear input field after execution", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      commands_to_test = [
        "/help",
        "/agents",
        "/channels",
        "/clear",
        "/me waves"
      ]

      for command <- commands_to_test do
        view
        |> form("#message-form", message: command)
        |> render_submit()

        # Input should be cleared after command execution
        assert view |> element("input[name='message']") |> render() =~ "value=\"\""
      end
    end

    test "IRC commands work in different channels", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat/rooms/debug")

      view
      |> form("#message-form", message: "/help")
      |> render_submit()

      html = render(view)
      assert html =~ "Available IRC Commands"
    end

    test "/nick command with spaces in nickname", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      # Try nickname with space (should take only first part)
      view
      |> form("#message-form", message: "/nick alice cooper")
      |> render_submit()

      html = render(view)
      assert html =~ "Nickname changed to alice"
      refute html =~ "Nickname changed to alice cooper"
    end

    test "/nick command refuses a nickname in use", %{conn: conn} do
      Chat.agent_status("taken", :online)
      {:ok, view, _html} = live(conn, "/chat")

      assert submit(view, "/nick taken") =~ "Nickname taken is already in use"

      {:ok, agents} = Chat.list_agents()
      assert Enum.count(agents, &(&1.name == "taken")) == 1
    end

    test "/nick command moves the viewer's presence to the new name", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")
      [old_name] = for %{name: "user-" <> _ = name} <- elem(Chat.list_agents(), 1), do: name

      html = submit(view, "/nick alice")
      Chat.list_agents()

      assert html =~ "#{old_name} is now known as alice"
      assert has_element?(view, "#online-agents li", "alice")
      refute has_element?(view, "#online-agents li", old_name)

      # The presence follows the view: when it goes away, alice goes offline
      GenServer.stop(view.pid)
      {:ok, agents} = Chat.list_agents()
      assert %{status: :offline} = Enum.find(agents, &(&1.name == "alice"))
    end

    test "/me command shows the action with its badge", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      assert submit(view, "/me waves hello") =~ "waves hello"
      assert has_element?(view, "#messages-area span.rounded-full", "action")
    end

    test "a lone slash is an unknown command", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      assert submit(view, "/") =~ "Unknown command: /."
    end

    test "/join command creates a channel and lists it", %{conn: conn} do
      on_exit(fn -> :ets.delete(:chat_channels, "#irc-test") end)
      {:ok, view, _html} = live(conn, "/chat")

      submit(view, "/join IRC-test")

      assert_patch(view, "/chat/rooms/irc-test")
      assert has_element?(view, "#channel-form option[selected]", "#irc-test")
      assert {:ok, channels} = Chat.list_channels()
      assert "#irc-test" in channels
    end

    test "/join command opens an existing channel whatever its case", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      submit(view, "/join DEBUG")

      assert_patch(view, "/chat/rooms/debug")
    end

    test "/join command refuses a name a channel cannot have", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      html = submit(view, "/join bad!name")

      assert html =~ "Invalid channel name: bad!name"
      assert {:ok, channels} = Chat.list_channels()
      refute "#bad!name" in channels
    end

    test "/me command with multi-word actions", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#message-form",
        message: "/me is typing a long message with multiple words"
      )
      |> render_submit()

      # Should not crash and should clear input
      assert view |> element("input[name='message']") |> render() =~ "value=\"\""
    end

    test "/join command with channel prefix variations", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      # Test with # prefix
      view
      |> form("#message-form", message: "/join #system")
      |> render_submit()

      assert_patch(view, "/chat/rooms/system")
    end
  end

  describe "IRC Command Integration" do
    test "commands integrate properly with existing chat functionality", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      # Send regular message first
      view
      |> form("#message-form", message: "Hello world")
      |> render_submit()

      # Then use IRC command
      view
      |> form("#message-form", message: "/agents")
      |> render_submit()

      # Both should work without interfering
      html = render(view)
      assert html =~ "Hello world"
    end

    test "IRC commands preserve channel context", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat/rooms/debug")

      # Use command in debug channel
      view
      |> form("#message-form", message: "/help")
      |> render_submit()

      # Should still be in debug channel
      html = render(view)
      assert html =~ "#debug"
    end
  end
end
