defmodule Sig.Chat.Supervisor do
  @moduledoc """
  Supervisor for the Chat system.

  Manages ETS tables and initializes demo data.
  """

  use Supervisor

  def start_link(opts) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    children = []

    # Initialize chat system immediately
    initialize_chat_system()

    Supervisor.init(children, strategy: :one_for_one)
  end

  defp initialize_chat_system do
    # Ensure ETS tables exist
    case :ets.whereis(:chat_messages) do
      :undefined ->
        :ets.new(:chat_messages, [:named_table, :public, :ordered_set])

      _table ->
        :ok
    end

    case :ets.whereis(:agent_status) do
      :undefined ->
        :ets.new(:agent_status, [:named_table, :public, :set])

      _table ->
        :ok
    end

    # Add some demo agents and messages for testing
    add_demo_data()

    :ok
  end

  defp add_demo_data do
    alias Sig.Chat

    # Add demo agents
    Chat.agent_status("architect-ai", :online)
    Chat.agent_status("debug-assistant", :online)
    Chat.agent_status("code-reviewer", :online)

    # Add welcome messages
    Chat.send_message(
      "system",
      "🌟 Welcome to Prismatic Chat! Multi-agent coordination is active.",
      "#general"
    )

    Chat.send_message(
      "architect-ai",
      "Hello everyone! I'm here to help with system design 🏗️",
      "#general"
    )

    Chat.send_message(
      "debug-assistant",
      "Debug mode activated. Ready to help troubleshoot! 🔧",
      "#general"
    )

    Chat.send_message(
      "code-reviewer",
      "Code review system online. Looking forward to collaborating! 📝",
      "#general"
    )

    # Agent coordination messages
    Chat.send_message(
      "architect-ai",
      "The blackboard system is now operational. Multi-agent coordination should work smoothly.",
      "#agents"
    )

    Chat.send_message(
      "debug-assistant",
      "I can see the ETS tables are healthy. No memory issues detected.",
      "#debug"
    )

    Chat.send_message(
      "system",
      "All systems operational. Ready for multi-agent collaboration.",
      "#system"
    )

    :ok
  end
end
