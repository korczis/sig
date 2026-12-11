defmodule SigWeb.ChatLive.Regression.HandleInfoTest do
  @moduledoc """
  Regression tests for handle_info function clause matching in ChatLive.

  These tests prevent regressions of bugs related to function clause matching
  failures in handle_info callbacks, specifically the agent_status message format.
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

  describe "regression tests for ChatLive handle_info function clause matching" do
    test "prevents agent_status message function clause error (bug: 3-tuple vs 2-tuple pattern)",
         %{conn: conn} do
      # REGRESSION TEST: ChatLive crashed on agent_status messages with 3-tuple format
      # Original failure: FunctionClauseError - no function clause matching in SigWeb.ChatLive.handle_info/2
      #   Expected: {:agent_status, _}
      #   Received: {:agent_status, "user-XXX", :online}
      # Prevention: Validates handle_info correctly matches 3-tuple agent_status messages

      {:ok, view, _html} = live(conn, "/chat")

      # Verify the LiveView is running
      assert Process.alive?(view.pid)

      # Send the exact message format that caused the original crash
      # This simulates what happens when Chat.agent_status/2 broadcasts agent status changes
      send(view.pid, {:agent_status, "test-user-123", :online})

      # Allow message processing
      Process.sleep(50)

      # Verify the LiveView process is still alive (didn't crash)
      assert Process.alive?(view.pid),
             "ChatLive should handle 3-tuple agent_status messages without crashing"

      # Verify the view still renders correctly
      html = render(view)
      assert html =~ "Multi-Agent Chat"

      # Test different status values to ensure robustness
      send(view.pid, {:agent_status, "test-user-456", :offline})
      Process.sleep(50)
      assert Process.alive?(view.pid)

      send(view.pid, {:agent_status, "test-agent-789", :busy})
      Process.sleep(50)
      assert Process.alive?(view.pid)

      # Verify final render works
      final_html = render(view)
      assert final_html =~ "Multi-Agent Chat"
    end

    test "handles agent_status messages during active chat session", %{conn: conn} do
      # REGRESSION TEST: Function clause error occurred during active chat with agent status updates
      # Original failure: ChatLive crashed when users were actively chatting and agents went online/offline
      # Prevention: Validates agent status updates work correctly during active chat operations

      {:ok, view, _html} = live(conn, "/chat")

      # Start an active chat session with messages
      Chat.send_message("user1", "Hello everyone", "#general")
      Chat.send_message("user2", "How is everyone doing?", "#general")

      # Switch to a channel to trigger state changes
      view
      |> form("#channel-form", channel: "debug")
      |> render_change()

      # Now send agent status updates that previously caused crashes
      send(view.pid, {:agent_status, "agent-coordinator", :online})
      send(view.pid, {:agent_status, "user-active-123", :online})
      send(view.pid, {:agent_status, "agent-researcher", :busy})

      # Allow all messages to process
      Process.sleep(100)

      # Verify no crashes occurred
      assert Process.alive?(view.pid)

      # Verify the view still functions correctly
      html = render(view)
      assert html =~ "Multi-Agent Chat"
      # The messages sent straight to the view change nothing in Sig.Chat: the view reloads
      # the agents and counts the viewer alone
      assert html =~ "1 agent online"

      # Verify agent status is properly updated in assigns
      agents = :sys.get_state(view.pid).socket.assigns.agents
      assert is_list(agents), "Agents should be a list after status updates"
    end

    test "handles rapid agent status message bursts without function clause errors", %{conn: conn} do
      # REGRESSION TEST: Multiple rapid agent status messages could cause function clause crashes
      # Original failure: Race conditions with rapid status updates led to pattern matching failures
      # Prevention: Validates handle_info can process multiple agent status messages rapidly

      {:ok, view, _html} = live(conn, "/chat")

      # Simulate a burst of agent status updates (like many users joining at once)
      agent_status_messages = [
        {:agent_status, "user-001", :online},
        {:agent_status, "user-002", :online},
        {:agent_status, "agent-architect", :online},
        {:agent_status, "user-003", :busy},
        {:agent_status, "user-004", :offline},
        {:agent_status, "agent-coordinator", :online},
        {:agent_status, "user-005", :online},
        {:agent_status, "user-006", :offline},
        {:agent_status, "agent-researcher", :busy},
        {:agent_status, "user-007", :online}
      ]

      # Send all messages rapidly
      Enum.each(agent_status_messages, fn message ->
        send(view.pid, message)
      end)

      # Allow all messages to process
      Process.sleep(200)

      # Verify the LiveView survived the message burst
      assert Process.alive?(view.pid), "ChatLive should handle rapid agent_status message bursts"

      # Verify the view still renders correctly
      html = render(view)
      assert html =~ "Multi-Agent Chat"

      # Verify agents list is properly maintained
      agents = :sys.get_state(view.pid).socket.assigns.agents
      assert is_list(agents)
      assert length(agents) > 0, "Should have agents after status updates"
    end

    test "handles malformed agent_status messages gracefully", %{conn: conn} do
      # REGRESSION TEST: Unexpected message formats should not crash the LiveView
      # Original failure: Any deviation from expected pattern caused function clause errors
      # Prevention: Validates robust error handling for unexpected message formats

      {:ok, view, _html} = live(conn, "/chat")

      # Test various malformed messages that could occur
      malformed_messages = [
        # Missing arguments
        {:agent_status},
        # Nil agent name
        {:agent_status, nil, :online},
        # Empty agent name
        {:agent_status, "", :online},
        # Nil status
        {:agent_status, "user-test", nil},
        # Invalid status
        {:agent_status, "user-test", :invalid_status},
        # Non-string agent name
        {:agent_status, 123, :online}
      ]

      # Send malformed messages
      Enum.each(malformed_messages, fn message ->
        send(view.pid, message)
        # Small delay between messages
        Process.sleep(10)
      end)

      # Allow processing
      Process.sleep(100)

      # Verify the LiveView is still alive despite malformed messages
      assert Process.alive?(view.pid), "ChatLive should survive malformed agent_status messages"

      # Verify it still functions normally
      html = render(view)
      assert html =~ "Multi-Agent Chat"

      # Send a valid message to ensure normal operation continues
      send(view.pid, {:agent_status, "user-recovery-test", :online})
      Process.sleep(50)

      assert Process.alive?(view.pid)
      final_html = render(view)
      assert final_html =~ "Multi-Agent Chat"
    end
  end

  describe "regression tests for other handle_info patterns" do
    test "validates chat_message handle_info continues to work correctly", %{conn: conn} do
      # REGRESSION TEST: Ensure the fix for agent_status doesn't break chat_message handling
      # Original functionality: chat_message should continue working as before
      # Prevention: Validates all handle_info patterns work correctly after the fix

      {:ok, view, _html} = live(conn, "/chat")

      # Send a chat message to the current channel
      message = %{
        id: "test-msg-1",
        content: "Test message content",
        sender: "test-user",
        channel: "#general",
        timestamp: DateTime.utc_now(),
        type: "message"
      }

      send(view.pid, {:chat_message, message})
      Process.sleep(50)

      # Verify the LiveView handled the chat message correctly
      assert Process.alive?(view.pid)

      # Verify the message appears in the view
      html = render(view)
      assert html =~ "Test message content"
    end

    test "handles unknown message types without crashes", %{conn: conn} do
      # REGRESSION TEST: Unknown message types should not cause crashes
      # Original risk: Adding new handle_info clauses could break existing patterns
      # Prevention: Validates fallback handling for unknown messages

      {:ok, view, _html} = live(conn, "/chat")

      # Send unknown message types
      unknown_messages = [
        {:unknown_message, "some_data"},
        {:system_update, %{version: "1.0"}},
        {:broadcast, "random_data"},
        :some_atom_message,
        "string_message"
      ]

      Enum.each(unknown_messages, fn message ->
        send(view.pid, message)
        Process.sleep(10)
      end)

      Process.sleep(100)

      # Should still be alive and functional
      assert Process.alive?(view.pid)
      html = render(view)
      assert html =~ "Multi-Agent Chat"
    end
  end
end
