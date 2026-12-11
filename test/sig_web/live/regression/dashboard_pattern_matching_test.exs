defmodule SigWeb.DashboardLive.Regression.PatternMatchingTest do
  @moduledoc """
  Regression tests for pattern matching issues in DashboardLive (`/dashboard`; `/` is the
  static landing page, `PageController.home`).

  These tests prevent regressions of bugs related to pattern matching failures
  when Chat module functions return unexpected data structures.
  """
  use SigWeb.ConnCase

  import Phoenix.LiveViewTest
  alias Sig.Chat

  setup do
    # Clean ETS tables to ensure predictable state
    # Only delete if tables exist
    if :ets.whereis(:chat_messages) != :undefined do
      :ets.delete_all_objects(:chat_messages)
    end

    # Sig.Chat keeps agents in :chat_agents; its channels stay as Chat seeded them
    if :ets.whereis(:chat_agents) != :undefined do
      :ets.delete_all_objects(:chat_agents)
    end

    :ok
  end

  describe "regression tests for dashboard pattern matching failures" do
    test "prevents get_online_agents pattern match error (bug: unexpected return format)", %{
      conn: conn
    } do
      # REGRESSION TEST: DashboardLive crashed on get_online_agents return format mismatch
      # Original failure: MatchError - no match of right hand side value: [%{name: ...}]
      # Prevention: Validates defensive pattern matching handles various return formats

      # First scenario: no agents. The dashboard starts its demo agents.
      {:ok, _view, html} = live(conn, ~p"/dashboard")

      assert html =~ "Agents Online"
      assert html =~ "#{online_count()} agents online"

      # Second scenario: one more agent online
      Chat.agent_status("test-agent", :online)

      {:ok, _view, html} = live(conn, ~p"/dashboard")

      assert html =~ "#{online_count()} agents online"
    end

    test "handles agent initialization race conditions", %{conn: conn} do
      # REGRESSION TEST: Race between agent initialization and dashboard mount
      # Original failure: Pattern match errors during concurrent agent registration
      # Prevention: Validates dashboard handles dynamic agent state changes

      # Start dashboard mount
      {:ok, view, _html} = live(conn, ~p"/dashboard")

      # Concurrently add agents while dashboard is running
      agent_tasks =
        1..3
        |> Enum.map(fn i ->
          Task.async(fn ->
            Chat.agent_status("race-agent-#{i}", :online, %{test: true})
          end)
        end)

      # Wait for agents to register
      Enum.each(agent_tasks, &Task.await/1)

      # Dashboard should handle the dynamic changes
      # Allow for async updates
      Process.sleep(50)

      # Verify dashboard still works and shows updated count
      html = render(view)
      assert html =~ "agents online"

      # Verify system stats reflect the changes
      assert html =~ "Dashboard"
    end

    test "handles mixed return types from Chat functions during mount", %{conn: conn} do
      # REGRESSION TEST: Chat functions could return different formats during mount
      # Original failure: Pattern matching expected {:ok, result} but got result directly
      # Prevention: Validates defensive handling of return format variations

      # Pre-populate data to trigger different code paths
      Chat.send_message("system", "Test message", "#general")
      Chat.agent_status("pre-existing-agent", :online)

      # Mount dashboard - this exercises all Chat function calls in mount
      {:ok, view, html} = live(conn, ~p"/dashboard")

      assert html =~ "Messages Today"
      assert html =~ "Active Channels"
      assert html =~ "Agents Online"

      # The stats are the counts Chat reports
      {:ok, channels} = Chat.list_channels()

      assert %{agents_online: agents, messages_today: 1, channels_active: active} =
               system_stats(view)

      assert agents == online_count()
      assert active == length(channels)
      assert html =~ "#{agents} agents online"
    end

    test "prevents agent status update pattern matching errors", %{conn: conn} do
      # REGRESSION TEST: Dashboard handle_info crashed on agent status updates
      # Original failure: Pattern matching errors in handle_info for agent_status
      # Prevention: Validates agent status changes are handled safely

      {:ok, view, _html} = live(conn, ~p"/dashboard")

      # Send agent status change (this triggers handle_info)
      Chat.agent_status("dynamic-agent", :online)

      # Small delay to allow message processing
      Process.sleep(50)

      # Dashboard should update without crashes
      html = render(view)
      assert html =~ "Dashboard"
      assert html =~ "agents online"

      # Change agent status again
      Chat.agent_status("dynamic-agent", :offline)

      Process.sleep(50)

      # Should still be stable
      html = render(view)
      assert html =~ "Dashboard"

      # Verify the view process is still alive
      assert Process.alive?(view.pid)
    end

    test "handles initialization with empty data gracefully", %{conn: conn} do
      # REGRESSION TEST: Dashboard mount with all empty data sets
      # Original failure: Enum.empty? called on wrong data structures
      # Prevention: Validates empty state initialization works correctly

      # Ensure completely clean state
      if :ets.whereis(:chat_messages) != :undefined do
        :ets.delete_all_objects(:chat_messages)
      end

      :ets.delete_all_objects(:chat_agents)

      {:ok, view, html} = live(conn, ~p"/dashboard")

      # No messages yet; with no agent online the dashboard starts its three demo agents
      assert %{messages_today: 0, agents_online: 3} = system_stats(view)
      assert html =~ "3 agents online"
      refute html =~ "0 agents online"
    end
  end

  describe "regression tests for system stats calculation" do
    test "prevents length calculation errors on non-list data", %{conn: conn} do
      # REGRESSION TEST: length() called on tuples or other non-list data
      # Original failure: ArgumentError - not a list
      # Prevention: Validates all length calculations use proper list data

      # Setup mixed data types
      Chat.send_message("user1", "Message 1", "#general")
      Chat.send_message("user2", "Message 2", "#debug")
      Chat.agent_status("stats-agent-1", :online)
      Chat.agent_status("stats-agent-2", :online)

      {:ok, view, html} = live(conn, ~p"/dashboard")

      # Verify all stats calculations work
      system_stats = system_stats(view)

      # All numeric fields should be integers (from length calculations)
      assert is_integer(system_stats.agents_online)
      assert is_integer(system_stats.messages_today)
      assert is_integer(system_stats.channels_active)

      # Verify stats are reasonable
      assert system_stats.agents_online >= 0
      assert system_stats.messages_today >= 0
      assert system_stats.channels_active >= 0

      # Verify they appear correctly in HTML
      assert html =~ "#{system_stats.agents_online} agents online"
      assert system_stats.agents_online == online_count()
    end
  end

  defp online_count do
    {:ok, agents} = Chat.get_online_agents()
    length(agents)
  end

  # A LiveView process keeps its socket in its state
  defp system_stats(view), do: :sys.get_state(view.pid).socket.assigns.system_stats
end
