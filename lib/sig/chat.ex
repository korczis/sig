defmodule Sig.Chat do
  @moduledoc """
  Multi-agent chat system with IRC-style commands and real-time messaging.

  Provides stateful chat capabilities with:
  - Channel-based organization (#general, #agents, #debug)
  - IRC-style commands (/join, /nick, /me, /help)
  - Agent presence tracking and status updates
  - ETS-based message persistence
  - Phoenix PubSub integration for real-time updates

  ## Usage

      # Send a message
      Sig.Chat.send_message("human-user", "Hello agents!", "#general")

      # Join a channel
      Sig.Chat.join_channel("agent-alice", "#agents")

      # Update agent status
      Sig.Chat.agent_status("agent-alice", :online)

      # Get recent messages
      Sig.Chat.get_messages("#general", 50)

  """

  use GenServer
  require Logger

  alias Phoenix.PubSub
  alias Sig.LLM.Client

  @table_name :chat_messages
  @agents_table :chat_agents
  @channels_table :chat_channels

  @default_channels [
    "#general",
    "#agents",
    "#debug",
    "#system",
    "#claude",
    "#chatgpt",
    "#ollama",
    "#lm-studio"
  ]

  ## Public API

  @doc """
  Starts the chat system.
  """
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Sends a message to a channel with optional LLM backend integration.

  Options:
  - `:llm_backend` - Backend to use for LLM-powered responses (nil for human messages)
  - `:prompt_user` - When true, sends user message and gets LLM response
  - `:direct_llm` - When true, sends directly to LLM without storing user message
  """
  @spec send_message(String.t(), String.t(), String.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def send_message(sender, content, channel \\ "#general", opts \\ []) do
    GenServer.call(__MODULE__, {:send_message, sender, content, channel, opts})
  end

  @doc """
  Retrieves recent messages from a channel.
  """
  @spec get_messages(String.t(), pos_integer()) :: {:ok, [map()]}
  def get_messages(channel \\ "#general", limit \\ 50) do
    {:ok, GenServer.call(__MODULE__, {:get_messages, channel, limit})}
  end

  @doc """
  Process a chat message with optional LLM integration.
  """
  def process_message(sender, content, channel, opts) do
    base_message = %{
      id: :crypto.strong_rand_bytes(16) |> Base.encode64(),
      sender: sender,
      content: content,
      channel: channel,
      timestamp: DateTime.utc_now(),
      opts: opts,
      type: determine_message_type(content, opts),
      llm_backend: Keyword.get(opts, :llm_backend)
    }

    # Add LLM-specific metadata if this is an LLM message
    if Keyword.get(opts, :llm_backend) do
      Map.put(base_message, :metadata, %{
        backend: Keyword.get(opts, :llm_backend),
        model: Keyword.get(opts, :model),
        processing_time: Keyword.get(opts, :processing_time),
        tokens_used: Keyword.get(opts, :tokens_used)
      })
    else
      base_message
    end
  end

  @spec list_channels() :: {:ok, [String.t()]}
  def list_channels do
    {:ok, GenServer.call(__MODULE__, :list_channels)}
  end

  @doc """
  Updates agent online status.

  When `meta` carries a `:pid`, the agent's presence is tied to that process: when it
  exits, the agent is marked `:offline`. A LiveView passes `self()` so that a closed tab
  does not leave its user online. A later call with the same pid and another name (a
  `/nick`) moves the tie to the new name and marks the previous one `:offline`. The pid is
  not stored in the agent's `meta`.
  """
  @spec agent_status(String.t(), atom(), map()) :: :ok
  def agent_status(agent_name, status, meta \\ %{}) do
    GenServer.cast(__MODULE__, {:agent_status, agent_name, status, meta})
  end

  @doc """
  Joins a channel, creating it if it does not exist. Joining an existing channel leaves it
  as it is; membership is not tracked. Sending a message to a channel does not create it.
  """
  @spec join_channel(String.t(), String.t()) :: :ok
  def join_channel(user, channel) do
    GenServer.cast(__MODULE__, {:join_channel, user, channel})
  end

  @doc """
  Subscribes to chat events for real-time updates.
  """
  @spec subscribe() :: :ok
  def subscribe do
    PubSub.subscribe(Sig.PubSub, "chat:messages")
    PubSub.subscribe(Sig.PubSub, "agents:status")
  end

  @doc """
  Returns the list of online agents.
  """
  def get_online_agents do
    {:ok, GenServer.call(__MODULE__, :get_online_agents)}
  end

  @doc """
  Lists online agents with their status.
  """
  @spec list_agents() :: {:ok, [map()]}
  def list_agents do
    {:ok, GenServer.call(__MODULE__, :list_agents)}
  end

  @doc """
  Send a message to an LLM and get a response in the same channel.

  Posts the user's message, then the LLM's reply, or an error message when the request
  fails, to the channel. The request runs outside the chat process, so other users are not
  held up while the caller waits for the answer (at most 60 seconds).
  """
  @spec chat_with_llm(String.t(), String.t(), atom(), String.t()) ::
          {:ok, map()} | {:error, term()}
  def chat_with_llm(user_message, channel, llm_backend, user_name \\ "user") do
    GenServer.call(
      __MODULE__,
      {:chat_with_llm, user_message, channel, llm_backend, user_name},
      60_000
    )
  end

  @doc """
  Send a direct message to another user or AI assistant.

  Direct messages use a special channel format: "dm:user1:user2" where users are sorted alphabetically.
  For AI conversations, the format is: "dm:user:backend-assistant"
  """
  @spec send_direct_message(String.t(), String.t(), String.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def send_direct_message(sender, recipient, content, opts \\ []) do
    dm_channel = create_dm_channel_id(sender, recipient)
    enhanced_opts = Keyword.merge(opts, type: :direct_message, recipient: recipient)
    send_message(sender, content, dm_channel, enhanced_opts)
  end

  @doc """
  Send a direct message to an AI assistant and get a response.
  """
  @spec dm_with_llm(String.t(), String.t(), atom(), String.t()) ::
          {:ok, map()} | {:error, term()}
  def dm_with_llm(user_message, user_name, llm_backend, opts \\ []) do
    recipient = "#{llm_backend}-assistant"
    dm_channel = create_dm_channel_id(user_name, recipient)

    enhanced_opts =
      Keyword.merge(opts,
        type: :direct_message_llm,
        recipient: recipient,
        dm_channel: dm_channel
      )

    GenServer.call(
      __MODULE__,
      {:dm_with_llm, user_message, dm_channel, llm_backend, user_name, enhanced_opts},
      60_000
    )
  end

  @doc """
  Get direct messages between two users.
  """
  @spec get_direct_messages(String.t(), String.t(), pos_integer()) :: {:ok, [map()]}
  def get_direct_messages(user1, user2, limit \\ 50) do
    dm_channel = create_dm_channel_id(user1, user2)
    get_messages(dm_channel, limit)
  end

  @doc """
  List all direct message conversations for a user.
  """
  @spec list_dm_conversations(String.t()) :: {:ok, [map()]}
  def list_dm_conversations(user_name) do
    GenServer.call(__MODULE__, {:list_dm_conversations, user_name})
  end

  ## Helper Functions

  defp determine_message_type(content, opts) do
    cond do
      # Explicit type specified in options (for IRC commands like /me, system messages, etc.)
      Keyword.get(opts, :type) -> Keyword.get(opts, :type)
      Keyword.get(opts, :llm_backend) -> :llm_response
      String.starts_with?(content, "/") -> :command
      String.contains?(content, "@") -> :mention
      true -> :message
    end
  end

  defp get_channel_llm_backend(channel) do
    case channel do
      "#claude" -> :anthropic
      "#chatgpt" -> :openai
      "#ollama" -> :ollama
      "#lm-studio" -> :lm_studio
      _ -> nil
    end
  end

  defp format_llm_context(channel, recent_messages, user_message) do
    context_prompt = """
    You are participating in a chat room: #{channel}

    Recent conversation history:
    #{format_message_history(recent_messages)}

    Current user message: #{user_message}

    Please respond as a helpful AI assistant. Keep responses conversational and appropriate for the chat context.
    """

    context_prompt
  end

  defp format_message_history(messages) do
    messages
    # Last 5 messages for context
    |> Enum.take(-5)
    |> Enum.map(fn msg ->
      timestamp = Calendar.strftime(msg.timestamp, "%H:%M")
      "[#{timestamp}] #{msg.sender}: #{msg.content}"
    end)
    |> Enum.join("\n")
  end

  defp should_trigger_llm_response?(channel, sender, opts) do
    # Auto-respond in dedicated LLM channels if it's not already an LLM message
    # and not from an LLM assistant
    get_channel_llm_backend(channel) != nil &&
      !String.ends_with?(sender, "-assistant") &&
      !Keyword.get(opts, :llm_backend)
  end

  defp handle_llm_response(content, channel, llm_backend, original_sender) do
    case chat_with_llm(content, channel, llm_backend, original_sender) do
      {:ok, _response} ->
        Logger.debug("Auto LLM response sent to #{channel}")

      {:error, reason} ->
        Logger.warning("Auto LLM response failed", channel: channel, reason: inspect(reason))
    end
  end

  defp get_recent_messages_for_context(channel, limit) do
    @table_name
    |> :ets.tab2list()
    |> Enum.map(fn {_id, msg} -> msg end)
    |> Enum.filter(fn msg -> msg.channel == channel end)
    |> Enum.sort_by(& &1.timestamp, DateTime)
    |> Enum.take(-limit)
  end

  # Direct message helper functions

  defp create_dm_channel_id(user1, user2) do
    # Sort users alphabetically to ensure consistent channel IDs
    sorted_users = [user1, user2] |> Enum.sort()
    "dm:" <> Enum.join(sorted_users, ":")
  end

  defp is_dm_channel?(channel) do
    String.starts_with?(channel, "dm:")
  end

  defp extract_dm_participants(dm_channel) do
    dm_channel
    |> String.replace_prefix("dm:", "")
    |> String.split(":")
  end

  defp user_in_dm_channel?(user_name, dm_channel) do
    participants = extract_dm_participants(dm_channel)
    user_name in participants
  end

  defp format_dm_llm_context(recent_messages, user_message, user_name) do
    context_prompt = """
    You are having a private conversation with #{user_name}.

    Recent conversation history:
    #{format_message_history(recent_messages)}

    Current user message: #{user_message}

    Please respond as a helpful AI assistant. Keep responses conversational and personal since this is a direct message conversation.
    """

    context_prompt
  end

  defp count_unread_messages(_messages, _user_name) do
    # For now, just return 0. In a real app, you'd track read/unread status
    # This could be enhanced with a separate read_status table
    0
  end

  ## GenServer Implementation

  @impl true
  def init(_opts) do
    # Create ETS tables for message and agent storage
    :ets.new(@table_name, [:ordered_set, :public, :named_table])
    :ets.new(@agents_table, [:set, :public, :named_table])
    :ets.new(@channels_table, [:set, :public, :named_table])

    # Initialize default channels
    Enum.each(@default_channels, fn channel ->
      :ets.insert(@channels_table, {channel, DateTime.utc_now()})
    end)

    Logger.info("Chat system started with channels: #{inspect(@default_channels)}")

    # LLM requests run under this supervisor, unlinked from this process
    {:ok, tasks} = Task.Supervisor.start_link()

    # presences: the process each tracked agent's presence is tied to, pid => agent name
    # llm_calls: the LLM requests under way, task ref => what their answer completes
    {:ok, %{presences: %{}, llm_calls: %{}, tasks: tasks}}
  end

  @impl true
  def handle_call({:send_message, sender, content, channel, opts}, _from, state) do
    message = publish(process_message(sender, content, channel, opts))

    # Log for debugging
    Logger.debug("Chat message sent", %{
      sender: sender,
      channel: channel,
      content: String.slice(content, 0, 50),
      type: message.type,
      llm_backend: message.llm_backend
    })

    # Check if this should trigger an LLM response (for dedicated LLM channels)
    if should_trigger_llm_response?(channel, sender, opts) do
      spawn(fn ->
        handle_llm_response(content, channel, get_channel_llm_backend(channel), sender)
      end)
    end

    {:reply, {:ok, message}, state}
  end

  # The LLM answers outside this process (see start_llm_call/4): the caller waits, every
  # other user does not
  @impl true
  def handle_call({:chat_with_llm, user_message, channel, llm_backend, user_name}, from, state) do
    publish(process_message(user_name, user_message, channel, type: :user_message))

    recent_messages = get_recent_messages_for_context(channel, 10)

    context = %{
      backend: llm_backend,
      agent_id: "chat_#{channel}_#{llm_backend}",
      max_tokens: 1000,
      temperature: 0.8,
      timeout: 30_000
    }

    call = %{
      from: from,
      channel: channel,
      backend: llm_backend,
      opts: [],
      reply_type: :llm_response,
      error_type: :error
    }

    prompt = format_llm_context(channel, recent_messages, user_message)
    {:noreply, start_llm_call(state, prompt, context, call)}
  end

  @impl true
  def handle_call({:get_messages, channel, limit}, _from, state) do
    messages =
      @table_name
      |> :ets.tab2list()
      |> Enum.map(fn {_id, msg} -> msg end)
      |> Enum.filter(fn msg -> msg.channel == channel end)
      |> Enum.sort_by(& &1.timestamp, DateTime)
      |> Enum.take(-limit)

    {:reply, messages, state}
  end

  @impl true
  def handle_call(:list_channels, _from, state) do
    channels =
      @channels_table
      |> :ets.tab2list()
      |> Enum.map(fn {channel, _} -> channel end)
      |> Enum.sort()

    {:reply, channels, state}
  end

  @impl true
  def handle_call(:list_agents, _from, state) do
    agents =
      @agents_table
      |> :ets.tab2list()
      |> Enum.map(fn {name, data} -> Map.put(data, :name, name) end)
      |> Enum.sort_by(& &1.name)

    {:reply, agents, state}
  end

  @impl true
  def handle_call(
        {:dm_with_llm, user_message, dm_channel, llm_backend, user_name, opts},
        from,
        state
      ) do
    publish(
      process_message(
        user_name,
        user_message,
        dm_channel,
        Keyword.merge(opts, type: :direct_message)
      )
    )

    recent_messages = get_recent_messages_for_context(dm_channel, 10)

    context = %{
      backend: llm_backend,
      agent_id: "dm_#{llm_backend}_#{user_name}",
      max_tokens: 1000,
      temperature: 0.8,
      timeout: 30_000
    }

    call = %{
      from: from,
      channel: dm_channel,
      backend: llm_backend,
      opts: opts,
      reply_type: :direct_message_llm_response,
      error_type: :direct_message_error
    }

    prompt = format_dm_llm_context(recent_messages, user_message, user_name)
    {:noreply, start_llm_call(state, prompt, context, call)}
  end

  @impl true
  def handle_call({:list_dm_conversations, user_name}, _from, state) do
    conversations =
      @table_name
      |> :ets.tab2list()
      |> Enum.map(fn {_id, msg} -> msg end)
      |> Enum.filter(fn msg ->
        is_dm_channel?(msg.channel) && user_in_dm_channel?(user_name, msg.channel)
      end)
      |> Enum.group_by(& &1.channel)
      |> Enum.map(fn {channel, messages} ->
        latest_message = Enum.max_by(messages, & &1.timestamp, DateTime)
        participants = extract_dm_participants(channel)
        other_participant = Enum.find(participants, &(&1 != user_name))

        %{
          channel: channel,
          participants: participants,
          other_participant: other_participant,
          latest_message: latest_message,
          message_count: length(messages),
          unread_count: count_unread_messages(messages, user_name)
        }
      end)
      |> Enum.sort_by(& &1.latest_message.timestamp, {:desc, DateTime})

    {:reply, {:ok, conversations}, state}
  end

  def handle_call(:get_online_agents, _from, state) do
    online_agents =
      @agents_table
      |> :ets.tab2list()
      |> Enum.filter(fn {_name, data} -> data.status == :online end)
      |> Enum.map(fn {name, data} -> Map.put(data, :name, name) end)
      |> Enum.sort_by(& &1.name)

    {:reply, online_agents, state}
  end

  @impl true
  def handle_cast({:agent_status, agent_name, status, meta}, state) do
    {pid, meta} = Map.pop(meta, :pid)
    put_agent_status(agent_name, status, meta)

    {:noreply, track_presence(state, pid, agent_name)}
  end

  def handle_cast({:join_channel, _user, channel}, state) do
    :ets.insert_new(@channels_table, {channel, DateTime.utc_now()})

    {:noreply, state}
  end

  def handle_cast(_msg, state) do
    {:noreply, state}
  end

  @impl true
  def handle_info({ref, result}, %{llm_calls: calls} = state) when is_map_key(calls, ref) do
    Process.demonitor(ref, [:flush])
    {call, calls} = Map.pop(calls, ref)
    finish_llm_call(call, result)

    {:noreply, %{state | llm_calls: calls}}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{llm_calls: calls} = state)
      when is_map_key(calls, ref) do
    {call, calls} = Map.pop(calls, ref)
    finish_llm_call(call, {:error, {:llm_call_failed, reason}})

    {:noreply, %{state | llm_calls: calls}}
  end

  def handle_info({:DOWN, _ref, :process, pid, _reason}, %{presences: presences} = state)
      when is_map_key(presences, pid) do
    {agent_name, presences} = Map.pop(presences, pid)
    put_agent_status(agent_name, :offline, %{})

    {:noreply, %{state | presences: presences}}
  end

  def handle_info(message, state) do
    Logger.debug("Sig.Chat ignored an unexpected message: #{inspect(message)}")
    {:noreply, state}
  end

  # Stores a message and tells every subscriber
  defp publish(message) do
    :ets.insert(@table_name, {message.id, message})
    PubSub.broadcast(Sig.PubSub, "chat:messages", {:chat_message, message})
    message
  end

  defp start_llm_call(state, prompt, context, call) do
    call = Map.put(call, :started_at, System.monotonic_time(:millisecond))
    task = Task.Supervisor.async_nolink(state.tasks, fn -> Client.generate(prompt, context) end)

    put_in(state.llm_calls[task.ref], call)
  end

  # Posts the LLM's answer, or the failure, to the channel and answers the caller
  defp finish_llm_call(call, {:ok, response}) do
    processing_time = System.monotonic_time(:millisecond) - call.started_at

    llm_opts =
      Keyword.merge(call.opts,
        llm_backend: call.backend,
        model: response.metadata.model,
        processing_time: processing_time,
        tokens_used: response.metadata.tokens_used,
        type: call.reply_type
      )

    message =
      publish(
        process_message("#{call.backend}-assistant", response.content, call.channel, llm_opts)
      )

    Logger.info(
      "LLM response generated by #{call.backend} for #{call.channel} in #{processing_time} ms, #{response.metadata.tokens_used} tokens"
    )

    GenServer.reply(call.from, {:ok, message})
  end

  defp finish_llm_call(call, {:error, reason}) do
    Logger.error("LLM request failed", %{
      backend: call.backend,
      channel: call.channel,
      reason: inspect(reason)
    })

    error_opts = Keyword.merge(call.opts, llm_backend: call.backend, type: call.error_type)

    publish(
      process_message(
        "#{call.backend}-assistant",
        "Sorry, I encountered an error: #{inspect(reason)}",
        call.channel,
        error_opts
      )
    )

    GenServer.reply(call.from, {:error, reason})
  end

  defp put_agent_status(agent_name, status, meta) do
    data = %{status: status, meta: meta, last_seen: DateTime.utc_now()}
    :ets.insert(@agents_table, {agent_name, data})

    PubSub.broadcast(Sig.PubSub, "agents:status", {:agent_status, agent_name, status})
  end

  defp track_presence(state, pid, agent_name) when is_pid(pid) do
    case state.presences do
      %{^pid => ^agent_name} ->
        state

      # A process renamed: its previous name goes offline with the move
      %{^pid => previous_name} ->
        put_agent_status(previous_name, :offline, %{})
        put_in(state.presences[pid], agent_name)

      _untracked ->
        Process.monitor(pid)
        put_in(state.presences[pid], agent_name)
    end
  end

  defp track_presence(state, nil, _agent_name), do: state
end
