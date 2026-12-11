defmodule Sig.Chat.Regression.GenServerHandlingTest do
  @moduledoc """
  Regression tests for GenServer message handling in Chat module.

  These tests prevent regressions of bugs related to missing GenServer callbacks
  and improper async message handling.
  """
  use ExUnit.Case, async: false

  alias Sig.Chat

  setup do
    # Chat runs under the application supervisor. Stopping it here counted as a restart
    # each time and took the whole application down past the supervisor's intensity.
    assert Process.whereis(Chat), "Sig.Chat is started by Sig.Application"

    # Clean ETS tables
    :ets.delete_all_objects(:chat_messages)
    :ets.delete_all_objects(:chat_agents)
    # :chat_channels keeps the default channels Chat seeds at start, which other tests use

    :ok
  end

  describe "regression tests for GenServer handle_cast missing clauses" do
    test "prevents agent_status cast crash (bug: no handle_cast clause)" do
      # REGRESSION TEST: Chat GenServer crashed on agent_status cast
      # Original failure: RuntimeError - attempted to cast but no handle_cast/2 clause
      # Prevention: Validates agent_status calls don't crash GenServer

      # This should not crash the GenServer
      assert :ok = Chat.agent_status("test-agent", :online, %{role: "tester"})

      # Verify GenServer is still alive
      assert Process.alive?(Process.whereis(Chat))

      # Verify the agent status was recorded
      {:ok, agents} = Chat.get_online_agents()
      assert length(agents) == 1
      assert List.first(agents).name == "test-agent"
      assert List.first(agents).status == :online
    end

    test "prevents join_channel cast crash (bug: no handle_cast clause)" do
      # REGRESSION TEST: Chat GenServer crashed on join_channel cast
      # Original failure: RuntimeError - attempted to cast but no handle_cast/2 clause
      # Prevention: Validates join_channel calls don't crash GenServer

      # This should not crash the GenServer
      assert :ok = Chat.join_channel("test-user", "#test-channel")

      # Verify GenServer is still alive
      assert Process.alive?(Process.whereis(Chat))

      # Verify channels list includes the new channel
      {:ok, channels} = Chat.list_channels()
      assert "#test-channel" in channels
    end

    test "handles multiple concurrent cast operations without crashes" do
      # REGRESSION TEST: Concurrent casts could cause GenServer crashes
      # Original failure: GenServer termination under load
      # Prevention: Validates concurrent cast operations are handled safely

      # Spawn multiple tasks that send casts concurrently
      tasks =
        1..10
        |> Enum.map(fn i ->
          Task.async(fn ->
            Chat.agent_status("agent-#{i}", :online, %{id: i})
            Chat.join_channel("user-#{i}", "#channel-#{i}")
          end)
        end)

      # Wait for all tasks to complete
      Enum.each(tasks, &Task.await/1)

      # Verify GenServer is still alive
      assert Process.alive?(Process.whereis(Chat))

      # Verify data was recorded correctly
      {:ok, agents} = Chat.get_online_agents()
      assert length(agents) == 10

      {:ok, channels} = Chat.list_channels()
      # Including default channels
      assert length(channels) >= 10
    end

    test "handles unknown cast messages gracefully" do
      # REGRESSION TEST: Unknown cast messages should not crash GenServer
      # Original failure: Pattern match failures on unexpected messages
      # Prevention: Validates catch-all handle_cast clause works

      pid = Process.whereis(Chat)

      # Send an unknown cast message directly
      GenServer.cast(Chat, {:unknown_message, "test"})
      GenServer.cast(Chat, :unknown_atom)
      GenServer.cast(Chat, %{unknown: "map"})

      # Give time for message processing
      Process.sleep(10)

      # Verify GenServer is still alive
      assert Process.alive?(pid)
      assert Process.whereis(Chat) == pid

      # Verify normal operations still work
      assert :ok = Chat.agent_status("recovery-test", :online)
      {:ok, agents} = Chat.get_online_agents()
      assert length(agents) == 1
    end
  end

  describe "regression tests for GenServer call/cast interaction" do
    test "prevents deadlock between calls and casts" do
      # REGRESSION TEST: Mixing calls and casts could cause GenServer deadlock
      # Original failure: GenServer becoming unresponsive
      # Prevention: Validates proper async/sync operation mix

      # Start with some cast operations (async)
      Chat.agent_status("async-agent-1", :online)
      Chat.agent_status("async-agent-2", :online)

      # Mix in call operations (sync)
      {:ok, agents} = Chat.get_online_agents()
      assert length(agents) == 2

      # More async operations
      Chat.join_channel("user1", "#mixed-test")

      # More sync operations
      {:ok, channels} = Chat.list_channels()
      assert "#mixed-test" in channels

      # Verify GenServer remains responsive
      assert Process.alive?(Process.whereis(Chat))

      # Final verification that all operations worked
      {:ok, final_agents} = Chat.get_online_agents()
      {:ok, final_channels} = Chat.list_channels()

      assert length(final_agents) == 2
      assert "#mixed-test" in final_channels
    end
  end
end
