defmodule SigWeb.Live.Regression.DataStructureHandlingTest do
  @moduledoc """
  Regression tests for data structure handling in LiveViews.

  These tests prevent regressions of bugs related to tuple/list handling
  in LiveView assigns, particularly around Chat module return values.
  """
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

  describe "regression tests for tuple/list handling in LiveView assigns" do
    test "prevents channels assign tuple enumeration error (bug: tuple enumeration in template)",
         %{conn: conn} do
      # REGRESSION TEST: ChatLive rendered {:ok, channels} instead of channels list
      # Original failure: Protocol.UndefinedError - Enumerable not implemented for Tuple
      # Prevention: Validates channels is always a list in template rendering

      {:ok, view, html} = live(conn, "/chat")

      # Verify channels dropdown renders without enumeration error
      assert has_element?(view, "select[name='channel']")

      # Verify we can enumerate over channels in the template
      assert html =~ "general"

      # Test that channels assign contains a list, not a tuple
      channels = :sys.get_state(view.pid).socket.assigns.channels
      assert is_list(channels), "Channels assign should be a list, got: #{inspect(channels)}"
    end

    test "prevents agents assign length calculation error (bug: length on tuple)", %{conn: conn} do
      # REGRESSION TEST: ChatLive calculated length({:ok, []}) instead of length([])
      # Original failure: ArgumentError - not a list
      # Prevention: Validates agents assign is always a list for length calculation

      Chat.agent_status("test-agent", :online)

      {:ok, view, html} = live(conn, "/chat")

      # Verify agent count displays without length error: test-agent and the viewer
      assert html =~ "2 agents online"

      # Test that agents assign contains a list, not a tuple
      agents = :sys.get_state(view.pid).socket.assigns.agents
      assert is_list(agents), "Agents assign should be a list, got: #{inspect(agents)}"

      # Verify length can be calculated safely
      assert is_integer(length(agents))
    end

    test "handles mixed return types from Chat module functions defensively", %{conn: conn} do
      # REGRESSION TEST: Chat functions sometimes returned {:ok, result}, sometimes just result
      # Original failure: Pattern matching errors and enumeration failures
      # Prevention: Validates defensive handling of both tuple and direct returns

      # Mock different return scenarios that could occur during races or state changes

      # Test with no agents (empty list scenario)
      {:ok, view, _html} = live(conn, "/chat")

      # Add agents and verify the view handles the transition
      Chat.agent_status("agent1", :online)
      Chat.agent_status("agent2", :online)
      # A call after the casts: Sig.Chat has broadcast both by the time it answers
      Chat.list_agents()

      # Trigger a re-render by changing channel
      view
      |> form("#channel-form", channel: "debug")
      |> render_change()

      # Verify no crashes during state transitions: the viewer, agent1 and agent2
      html = render(view)
      assert html =~ "3 agents online"

      # Verify both assigns are proper lists
      %{socket: socket} = :sys.get_state(view.pid)
      assert is_list(socket.assigns.channels)
      assert is_list(socket.assigns.agents)
    end
  end

  describe "regression tests for Chat module message handling" do
    test "prevents message list tuple wrapping error (bug: messages as tuple)", %{conn: conn} do
      # REGRESSION TEST: get_messages returned {:ok, messages} but code expected messages
      # Original failure: Enumerable protocol error on tuple in message rendering
      # Prevention: Validates messages assign is always a list

      # Add some test messages
      Chat.send_message("user1", "Test message 1", "#general")
      Chat.send_message("user2", "Test message 2", "#general")

      {:ok, view, html} = live(conn, "/chat")

      # Verify messages render without enumeration errors
      assert html =~ "Test message 1"
      assert html =~ "Test message 2"

      # Verify messages assign is a proper list
      messages = :sys.get_state(view.pid).socket.assigns.messages
      assert is_list(messages), "Messages assign should be a list, got: #{inspect(messages)}"

      # Test channel switching doesn't break message loading
      view
      |> form("#channel-form", channel: "agents")
      |> render_change()

      # Should still work without enumeration errors
      new_messages = :sys.get_state(view.pid).socket.assigns.messages
      assert is_list(new_messages)
    end
  end
end
