defmodule SigWeb.ChatLive do
  @moduledoc """
  LiveView component for the chat interface.

  Provides real-time messaging functionality with channel-based organization
  and integration with the Chat system.

  ## Channels and URLs

  `/chat` shows `#general`; `/chat/rooms/:channel` shows the named channel (the former
  `/chat/:channel` and `/ai-chat/:channel` redirect there). Channel names are matched without the leading `#` and case-insensitively, so
  `/chat/rooms/DEBUG` opens `#debug`. A channel that does not exist opens empty and is
  not created: channels are created with `/join`, which accepts names of letters, digits,
  `_` and `-` (at most 50), and by `Sig.Chat.join_channel/2`.

  ## Presence

  Each connected view is a user (`user-<n>`, renamed with `/nick`) whose presence
  `Sig.Chat` ties to the view's process, so closing the tab takes the user offline. The
  header counts the agents and users online and lists them. `/help` opens a panel listing
  the commands.
  """

  use SigWeb, :live_view

  require Logger

  alias Sig.Chat

  @default_channel "#general"
  @message_limit 50
  @new_channel_name ~r/\A[a-z0-9][a-z0-9_-]{0,49}\z/

  # What /help lists: usage and description
  @irc_commands [
    {"/help", "Show this help"},
    {"/join <channel>", "Join or create a channel, e.g. /join debug"},
    {"/nick <nickname>", "Change your nickname"},
    {"/me <action>", "Send an action message, e.g. /me waves hello"},
    {"/agents", "List the agents online"},
    {"/clear", "Clear the chat history in this view"},
    {"/channels", "List the channels"}
  ]

  # The backends the "Ask AI" buttons name
  @ask_backends %{
    "anthropic" => :anthropic,
    "openai" => :openai,
    "ollama" => :ollama,
    "lm_studio" => :lm_studio
  }

  @impl true
  def mount(_params, _session, socket) do
    user_name = "user-#{System.unique_integer([:positive])}"

    if connected?(socket) do
      Chat.subscribe()
      Chat.agent_status(user_name, :online, %{pid: self()})
    end

    {:ok, agents} = Chat.list_agents()

    socket =
      socket
      |> assign(:user_name, user_name)
      |> assign(:agents, agents)
      |> assign(:message_input, "")
      |> assign(:show_help, false)
      |> assign(:irc_commands, @irc_commands)

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:ok, channels} = Chat.list_channels()
    requested = Map.get(params, "channel", @default_channel)
    channel = find_channel(channels, requested) || channel_name(requested)
    {:ok, messages} = Chat.get_messages(channel, @message_limit)

    socket =
      socket
      |> assign(:channels, channels)
      |> assign(:current_channel, channel)
      |> assign(:messages, messages)
      |> assign(:page_title, "Chat - #{channel}")

    {:noreply, socket}
  end

  @impl true
  def handle_event("send_message", %{"message" => content}, socket) do
    socket =
      if String.trim(content) != "" do
        current_channel = socket.assigns.current_channel
        user_name = socket.assigns.user_name

        # Check if this is an IRC command
        socket =
          case handle_irc_command(content, socket) do
            {:command, updated_socket} ->
              updated_socket

            :not_command ->
              # Check if this is an LLM-dedicated channel
              case get_channel_llm_backend(current_channel) do
                nil ->
                  # Regular channel - just send the message
                  Chat.send_message(user_name, content, current_channel)
                  socket

                llm_backend ->
                  # LLM channel - the LLM answers the message
                  ask_llm(socket, content, llm_backend)
              end
          end

        assign(socket, :message_input, "")
      else
        socket
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("hide_help", _params, socket) do
    {:noreply, assign(socket, :show_help, false)}
  end

  @impl true
  def handle_event("change_channel", %{"channel" => channel}, socket) do
    {:noreply, push_patch(socket, to: channel_path(channel))}
  end

  @impl true
  def handle_event("update_input", %{"_target" => ["message"], "message" => value}, socket) do
    socket = assign(socket, :message_input, value)
    {:noreply, socket}
  end

  @impl true
  def handle_event("ask_llm", %{"backend" => backend, "message" => message}, socket) do
    llm_backend = Map.get(@ask_backends, backend)

    socket =
      if llm_backend && String.trim(message) != "",
        do: ask_llm(socket, message, llm_backend),
        else: socket

    {:noreply, assign(socket, :message_input, "")}
  end

  # Sig.Chat posts the user's message and the LLM's reply (or the error) to the channel;
  # the view hears of the call's end only to report a failure
  defp ask_llm(socket, message, llm_backend) do
    %{current_channel: channel, user_name: user_name} = socket.assigns

    start_async(socket, {:llm_reply, make_ref()}, fn ->
      Chat.chat_with_llm(message, channel, llm_backend, user_name)
    end)
  end

  @impl true
  def handle_async({:llm_reply, _ref}, {:ok, {:ok, _reply}}, socket), do: {:noreply, socket}

  def handle_async({:llm_reply, _ref}, failure, socket) do
    Logger.warning("LLM chat failed: #{inspect(failure)}")
    {:noreply, put_flash(socket, :error, "The assistant could not answer")}
  end

  @impl true
  def handle_info(
        {:chat_message, %{channel: channel} = message},
        %{assigns: %{current_channel: channel}} = socket
      ) do
    messages = socket.assigns.messages

    # A message sent between subscribing and loading the history arrives twice
    messages =
      if Enum.any?(messages, &(&1.id == message.id)),
        do: messages,
        else: Enum.take(messages ++ [message], -@message_limit)

    {:noreply, assign(socket, :messages, messages)}
  end

  def handle_info({:agent_status, _agent_name, _status}, socket) do
    {:ok, agents} = Chat.list_agents()
    {:noreply, assign(socket, :agents, agents)}
  end

  # Chat messages for other channels, and anything else published on the topics this view
  # subscribes to, need no update
  def handle_info(_message, socket), do: {:noreply, socket}

  # IRC Command Handling

  defp handle_irc_command("/" <> command_str, socket) do
    # A lone "/" is a command with an empty name, reported as unknown
    {command, args} =
      case String.split(command_str, " ", trim: true) do
        [command | args] -> {command, args}
        [] -> {"", []}
      end

    case String.downcase(command) do
      "help" ->
        {:command, assign(socket, :show_help, true)}

      "join" ->
        case args do
          [channel_name] ->
            {:command, join_channel(socket, channel_name)}

          _ ->
            socket = put_flash(socket, :error, "Usage: /join <channel>")
            {:command, socket}
        end

      "nick" ->
        case args do
          # As in IRC, the first word is the nickname
          [new_nick | _] ->
            {:command, change_nick(socket, new_nick)}

          [] ->
            socket = put_flash(socket, :error, "Usage: /nick <new_nickname>")
            {:command, socket}
        end

      "me" ->
        case args do
          [] ->
            socket = put_flash(socket, :error, "Usage: /me <action>")
            {:command, socket}

          action_words ->
            action_text = Enum.join(action_words, " ")
            user_name = socket.assigns.user_name
            current_channel = socket.assigns.current_channel

            # Send as action message
            Chat.send_message(user_name, action_text, current_channel, type: :action)
            {:command, socket}
        end

      "agents" ->
        {:ok, agents} = Chat.list_agents()

        message =
          case online_agent_names(agents) do
            [] -> "No agents currently online."
            names -> "Online Agents: #{Enum.join(names, ", ")}"
          end

        {:command, put_flash(socket, :info, message)}

      "clear" ->
        # Clear local chat history - this would need to be implemented in the UI
        socket =
          socket
          |> assign(:messages, [])
          |> put_flash(:info, "Chat history cleared locally")

        {:command, socket}

      "channels" ->
        # Sig.Chat always holds its default channels, so the list is never empty
        {:ok, channels} = Chat.list_channels()
        message = "Available Channels: #{Enum.join(channels, ", ")}"

        {:command, put_flash(socket, :info, message)}

      unknown ->
        socket =
          put_flash(
            socket,
            :error,
            "Unknown command: /#{unknown}. Type /help for available commands."
          )

        {:command, socket}
    end
  end

  defp handle_irc_command(_content, _socket) do
    :not_command
  end

  defp join_channel(socket, channel_name) do
    case find_channel(socket.assigns.channels, channel_name) || new_channel(channel_name) do
      nil ->
        put_flash(
          socket,
          :error,
          "Invalid channel name: #{channel_name}. Use letters, digits, _ and - (at most 50)."
        )

      channel ->
        Chat.join_channel(socket.assigns.user_name, channel)

        socket
        |> put_flash(:info, "Joined #{channel}")
        |> push_patch(to: channel_path(channel))
    end
  end

  defp change_nick(socket, new_nick) do
    old_name = socket.assigns.user_name
    {:ok, agents} = Chat.list_agents()

    if new_nick != old_name and new_nick in online_agent_names(agents) do
      put_flash(socket, :error, "Nickname #{new_nick} is already in use")
    else
      # The view's process carries the presence over: Sig.Chat takes the old name offline
      Chat.agent_status(new_nick, :online, %{pid: self()})

      Chat.send_message(
        "system",
        "#{old_name} is now known as #{new_nick}",
        socket.assigns.current_channel,
        type: :system
      )

      socket
      |> assign(:user_name, new_nick)
      |> put_flash(:info, "Nickname changed to #{new_nick}")
    end
  end

  # Channel names are compared without their leading "#" and case-insensitively; the
  # channel's own spelling is kept
  defp find_channel(channels, name) do
    wanted = channel_name(name)
    Enum.find(channels, &(channel_name(&1) == wanted))
  end

  defp new_channel(name) do
    channel = channel_name(name)
    if Regex.match?(@new_channel_name, String.trim_leading(channel, "#")), do: channel
  end

  defp channel_name(name), do: "#" <> (name |> String.trim_leading("#") |> String.downcase())

  defp channel_path(channel), do: ~p"/chat/rooms/#{String.trim_leading(channel, "#")}"

  defp online_agent_names(agents), do: for(%{status: :online, name: name} <- agents, do: name)

  # Channel Helper Functions

  defp get_channel_llm_backend(channel) do
    case channel do
      "#claude" -> :anthropic
      "#chatgpt" -> :openai
      "#ollama" -> :ollama
      "#lm-studio" -> :lm_studio
      _ -> nil
    end
  end

  # Helper function to get channel-specific styling
  defp get_channel_styling(channel) do
    case channel do
      "#claude" -> "bg-gradient-to-r from-purple-500 to-purple-600"
      "#chatgpt" -> "bg-gradient-to-r from-green-500 to-green-600"
      "#ollama" -> "bg-gradient-to-r from-orange-500 to-orange-600"
      "#lm-studio" -> "bg-gradient-to-r from-indigo-500 to-indigo-600"
      _ -> "bg-gradient-to-r from-blue-500 to-blue-600"
    end
  end

  # Helper function to determine if message is from an LLM
  defp is_llm_message?(message) do
    String.ends_with?(message.sender, "-assistant") ||
      (Map.has_key?(message, :llm_backend) && message.llm_backend != nil)
  end

  # Helper function to get LLM-specific styling for messages
  defp get_llm_message_styling(message) do
    if is_llm_message?(message) do
      backend = message.llm_backend || extract_backend_from_sender(message.sender)

      case backend do
        :anthropic ->
          "bg-purple-50 dark:bg-purple-900/20 border-purple-200 dark:border-purple-800"

        :openai ->
          "bg-green-50 dark:bg-green-900/20 border-green-200 dark:border-green-800"

        :ollama ->
          "bg-orange-50 dark:bg-orange-900/20 border-orange-200 dark:border-orange-800"

        :lm_studio ->
          "bg-indigo-50 dark:bg-indigo-900/20 border-indigo-200 dark:border-indigo-800"

        _ ->
          "bg-blue-50 dark:bg-blue-900/20 border-blue-200 dark:border-blue-800"
      end
    else
      "bg-gray-50 dark:bg-gray-900/20 border-gray-200 dark:border-gray-800"
    end
  end

  # Helper function to extract backend from sender name
  defp extract_backend_from_sender(sender) do
    cond do
      String.starts_with?(sender, "anthropic-") -> :anthropic
      String.starts_with?(sender, "openai-") -> :openai
      String.starts_with?(sender, "ollama-") -> :ollama
      String.starts_with?(sender, "lm_studio-") -> :lm_studio
      true -> nil
    end
  end

  # Helper function to get avatar styling
  defp get_avatar_styling(message) do
    if is_llm_message?(message) do
      backend = message.llm_backend || extract_backend_from_sender(message.sender)

      case backend do
        :anthropic -> "bg-gradient-to-br from-purple-500 to-purple-600"
        :openai -> "bg-gradient-to-br from-green-500 to-green-600"
        :ollama -> "bg-gradient-to-br from-orange-500 to-orange-600"
        :lm_studio -> "bg-gradient-to-br from-indigo-500 to-indigo-600"
        _ -> "bg-gradient-to-br from-blue-500 to-blue-600"
      end
    else
      "bg-gradient-to-br from-gray-500 to-gray-600"
    end
  end

  # Helper function to get avatar text
  defp get_avatar_text(message) do
    if is_llm_message?(message) do
      "🤖"
    else
      String.first(String.upcase(message.sender))
    end
  end

  # Helper function to format sender name
  defp format_sender_name(sender) do
    if String.ends_with?(sender, "-assistant") do
      sender
      |> String.replace("-assistant", "")
      |> String.replace("_", " ")
      |> String.split("-")
      |> Enum.map(&String.capitalize/1)
      |> Enum.join(" ")
      |> Kernel.<>(" AI")
    else
      sender
    end
  end

  # Helper function to get sender text styling
  defp get_sender_text_styling(message) do
    if is_llm_message?(message) do
      backend = message.llm_backend || extract_backend_from_sender(message.sender)

      case backend do
        :anthropic -> "text-purple-800 dark:text-purple-200"
        :openai -> "text-green-800 dark:text-green-200"
        :ollama -> "text-orange-800 dark:text-orange-200"
        :lm_studio -> "text-indigo-800 dark:text-indigo-200"
        _ -> "text-blue-800 dark:text-blue-200"
      end
    else
      "text-gray-800 dark:text-gray-200"
    end
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :online_agents, online_agent_names(assigns.agents))

    ~H"""
    <div class="min-h-screen bg-gradient-to-br from-gray-50 to-gray-100 dark:from-gray-900 dark:to-gray-800">
      <div class="max-w-7xl mx-auto py-8 px-4 sm:px-6 lg:px-8">
        <!-- Header -->
        <div class="bg-white dark:bg-gray-800 rounded-xl shadow-sm border border-gray-200 dark:border-gray-700 mb-8">
          <div class="px-8 py-6 border-b border-gray-200 dark:border-gray-700">
            <div class="flex items-center justify-between">
              <div>
                <h1 class="text-3xl font-black text-gray-900 dark:text-white">Multi-Agent Chat</h1>
                <p class="text-gray-600 dark:text-gray-400 mt-2">
                  Real-time communication for the Prismatic Framework
                </p>
              </div>
              <span
                id="online-count"
                class="inline-flex items-center bg-green-100 text-green-800 text-xs font-medium px-2.5 py-0.5 rounded-sm dark:bg-green-900 dark:text-green-300"
              >
                <span class="w-2 h-2 me-1 bg-green-500 rounded-full"></span>
                {length(@online_agents)} {if length(@online_agents) == 1,
                  do: "agent",
                  else: "agents"} online
              </span>
            </div>
            <ul id="online-agents" class="flex flex-wrap gap-2 mt-4">
              <li
                :for={name <- @online_agents}
                class="bg-gray-100 text-gray-800 text-xs font-medium px-2.5 py-0.5 rounded-sm dark:bg-gray-700 dark:text-gray-300"
              >
                {name}
              </li>
            </ul>
          </div>
          
    <!-- Channel Selector -->
          <div class="px-8 py-4 bg-gray-50 dark:bg-gray-700/50">
            <div class="flex items-center space-x-4">
              <span class="text-sm font-semibold text-gray-700 dark:text-gray-300">Channel:</span>
              <form id="channel-form" phx-change="change_channel" class="flex items-center space-x-3">
                <select
                  name="channel"
                  class="border border-gray-300 dark:border-gray-600 rounded-lg px-4 py-2 bg-white dark:bg-gray-800 text-sm font-medium text-gray-900 dark:text-white focus:ring-2 focus:ring-blue-500 focus:border-blue-500"
                >
                  <option
                    :if={@current_channel not in @channels}
                    value={String.trim_leading(@current_channel, "#")}
                    selected
                  >
                    {@current_channel}
                  </option>
                  <%= for channel <- @channels do %>
                    <option
                      value={String.replace(channel, "#", "")}
                      selected={channel == @current_channel}
                    >
                      {channel}
                    </option>
                  <% end %>
                </select>
              </form>
              <span class={[
                "inline-flex items-center px-4 py-2 text-white rounded-lg text-sm font-semibold shadow-sm",
                get_channel_styling(@current_channel)
              ]}>
                {@current_channel}
                <%= if get_channel_llm_backend(@current_channel) do %>
                  <span class="ml-2 text-xs opacity-80">🤖 AI Powered</span>
                <% end %>
              </span>
            </div>
          </div>
        </div>
        
    <!-- Chat Container -->
        <div class="bg-white dark:bg-gray-800 rounded-xl shadow-sm border border-gray-200 dark:border-gray-700 overflow-hidden">
          <!-- Messages Area -->
          <div
            class="h-[32rem] overflow-y-auto p-6 space-y-4 bg-gradient-to-b from-gray-50/50 to-white dark:from-gray-800 dark:to-gray-800"
            id="messages-area"
          >
            <%= if Enum.empty?(@messages) do %>
              <div class="flex flex-col items-center justify-center h-full text-center">
                <div class="w-20 h-20 bg-gradient-to-br from-blue-100 to-blue-200 dark:from-blue-900 dark:to-blue-800 rounded-full flex items-center justify-center mb-6 shadow-lg">
                  <svg
                    class="w-10 h-10 text-blue-600 dark:text-blue-400"
                    fill="none"
                    stroke="currentColor"
                    viewBox="0 0 24 24"
                  >
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M8 12h.01M12 12h.01M16 12h.01M21 12c0 4.418-4.03 8-9 8a9.863 9.863 0 01-4.255-.949L3 20l1.395-3.72C3.512 15.042 3 13.574 3 12c0-4.418 4.03-8 9-8s9 3.582 9 8z"
                    >
                    </path>
                  </svg>
                </div>
                <h3 class="text-xl font-bold text-gray-900 dark:text-white mb-3">
                  Welcome to {@current_channel}
                </h3>
                <p class="text-gray-500 dark:text-gray-400 max-w-sm">
                  Start a conversation or try commands like
                  <code class="bg-gray-200 dark:bg-gray-700 px-2 py-1 rounded text-xs">/help</code>
                </p>
              </div>
            <% else %>
              <%= for message <- @messages do %>
                <div class="group">
                  <div class={[
                    "p-4 rounded-xl border transition-all duration-200 hover:shadow-md",
                    get_llm_message_styling(message),
                    if is_llm_message?(message) do
                      "ml-0 mr-8"
                    else
                      "ml-8 mr-0"
                    end
                  ]}>
                    <div class="flex items-center justify-between mb-3">
                      <div class="flex items-center space-x-3">
                        <div class={[
                          "w-8 h-8 rounded-full flex items-center justify-center text-sm font-bold text-white",
                          get_avatar_styling(message)
                        ]}>
                          {get_avatar_text(message)}
                        </div>
                        <span class={[
                          "text-sm font-bold",
                          get_sender_text_styling(message)
                        ]}>
                          {format_sender_name(message.sender)}
                        </span>
                        <%= if to_string(message.type) != "message" do %>
                          <span class="text-xs px-2 py-1 bg-gray-200 dark:bg-gray-600 text-gray-700 dark:text-gray-300 rounded-full font-medium">
                            {message.type}
                          </span>
                        <% end %>
                        <%= if is_llm_message?(message) && Map.has_key?(message, :metadata) && message.metadata do %>
                          <span class="text-xs px-2 py-1 bg-blue-100 dark:bg-blue-900 text-blue-800 dark:text-blue-200 rounded-full font-medium">
                            {message.metadata.model}
                          </span>
                          <%= if message.metadata.tokens_used do %>
                            <span class="text-xs px-2 py-1 bg-green-100 dark:bg-green-900 text-green-800 dark:text-green-200 rounded-full font-medium">
                              {message.metadata.tokens_used} tokens
                            </span>
                          <% end %>
                        <% end %>
                      </div>
                      <span class="text-xs text-gray-500 dark:text-gray-400 font-mono bg-white dark:bg-gray-700 px-2 py-1 rounded shadow-sm">
                        {Calendar.strftime(message.timestamp, "%H:%M:%S")}
                      </span>
                    </div>
                    <div class="text-gray-900 dark:text-white leading-relaxed pl-11">
                      {message.content}
                    </div>
                  </div>
                </div>
              <% end %>
            <% end %>
          </div>
          
    <!-- Input Area -->
          <div class="border-t border-gray-200 dark:border-gray-700 bg-white dark:bg-gray-800 p-6">
            <!-- Backend Selector for non-LLM channels -->
            <%= if get_channel_llm_backend(@current_channel) == nil do %>
              <div class="mb-4 flex items-center space-x-4">
                <span class="text-sm font-medium text-gray-700 dark:text-gray-300">Ask AI:</span>
                <div class="flex space-x-2">
                  <button
                    phx-click="ask_llm"
                    phx-value-backend="anthropic"
                    phx-value-message={@message_input}
                    type="button"
                    disabled={String.trim(@message_input) == ""}
                    class="px-3 py-2 bg-purple-500 hover:bg-purple-600 disabled:bg-gray-300 disabled:cursor-not-allowed text-white text-xs rounded-lg font-medium transition-colors"
                  >
                    Claude
                  </button>
                  <button
                    phx-click="ask_llm"
                    phx-value-backend="openai"
                    phx-value-message={@message_input}
                    type="button"
                    disabled={String.trim(@message_input) == ""}
                    class="px-3 py-2 bg-green-500 hover:bg-green-600 disabled:bg-gray-300 disabled:cursor-not-allowed text-white text-xs rounded-lg font-medium transition-colors"
                  >
                    ChatGPT
                  </button>
                  <button
                    phx-click="ask_llm"
                    phx-value-backend="ollama"
                    phx-value-message={@message_input}
                    type="button"
                    disabled={String.trim(@message_input) == ""}
                    class="px-3 py-2 bg-orange-500 hover:bg-orange-600 disabled:bg-gray-300 disabled:cursor-not-allowed text-white text-xs rounded-lg font-medium transition-colors"
                  >
                    Ollama
                  </button>
                  <button
                    phx-click="ask_llm"
                    phx-value-backend="lm_studio"
                    phx-value-message={@message_input}
                    type="button"
                    disabled={String.trim(@message_input) == ""}
                    class="px-3 py-2 bg-indigo-500 hover:bg-indigo-600 disabled:bg-gray-300 disabled:cursor-not-allowed text-white text-xs rounded-lg font-medium transition-colors"
                  >
                    LM Studio
                  </button>
                </div>
              </div>
            <% end %>
            <div
              :if={@show_help}
              id="irc-help"
              class="mb-4 p-4 border border-gray-200 rounded-lg bg-gray-50 dark:bg-gray-700 dark:border-gray-600"
            >
              <div class="flex items-center justify-between mb-2">
                <h3 class="text-sm font-semibold text-gray-900 dark:text-white">
                  Available IRC Commands
                </h3>
                <button
                  type="button"
                  phx-click="hide_help"
                  aria-label="Close help"
                  class="text-gray-400 hover:bg-gray-200 hover:text-gray-900 rounded-lg text-sm p-1.5 dark:hover:bg-gray-600 dark:hover:text-white"
                >
                  <.icon name="hero-x-mark" class="size-4" />
                </button>
              </div>
              <dl class="grid grid-cols-1 sm:grid-cols-2 gap-x-6 gap-y-1 text-sm">
                <div :for={{usage, description} <- @irc_commands} class="flex gap-2">
                  <dt>
                    <code class="bg-gray-200 dark:bg-gray-600 px-1.5 py-0.5 rounded text-xs">
                      {usage}
                    </code>
                  </dt>
                  <dd class="text-gray-600 dark:text-gray-300">{description}</dd>
                </div>
              </dl>
            </div>
            <form id="message-form" phx-submit="send_message" class="flex space-x-4">
              <div class="flex-1 relative">
                <input
                  name="message"
                  value={@message_input}
                  phx-change="update_input"
                  placeholder={"Type a message for #{@current_channel}..."}
                  class="w-full border border-gray-300 dark:border-gray-600 rounded-xl px-6 py-4 focus:ring-2 focus:ring-blue-500 focus:border-blue-500 text-sm bg-gray-50 dark:bg-gray-700 text-gray-900 dark:text-white placeholder-gray-500 dark:placeholder-gray-400 transition-colors"
                  autocomplete="off"
                />
              </div>
              <button
                type="submit"
                disabled={String.trim(@message_input) == ""}
                class="bg-gradient-to-r from-blue-600 to-blue-700 hover:from-blue-700 hover:to-blue-800 disabled:from-gray-400 disabled:to-gray-400 disabled:cursor-not-allowed text-white px-8 py-4 rounded-xl font-semibold transition-all duration-200 shadow-lg hover:shadow-xl disabled:shadow-none transform hover:-translate-y-0.5 disabled:transform-none"
              >
                <span class="flex items-center space-x-2">
                  <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M12 19l9 2-9-18-9 18 9-2zm0 0v-8"
                    >
                    </path>
                  </svg>
                  <span>Send</span>
                </span>
              </button>
            </form>

            <div class="mt-4 text-xs text-gray-500 dark:text-gray-400 flex items-center space-x-4">
              <span>💡 Try IRC commands:</span>
              <code class="bg-gray-200 dark:bg-gray-700 px-2 py-1 rounded font-mono">/help</code>
              <code class="bg-gray-200 dark:bg-gray-700 px-2 py-1 rounded font-mono">/agents</code>
              <span class="text-gray-400 dark:text-gray-500">or type a normal message</span>
            </div>
          </div>
        </div>
        
    <!-- Agent Status Panel -->
        <div class="bg-white dark:bg-gray-800 rounded-xl shadow-sm border border-gray-200 dark:border-gray-700 mt-8 p-8">
          <div class="flex items-center justify-between mb-6">
            <h3 class="text-xl font-bold text-gray-900 dark:text-white flex items-center space-x-3">
              <span>🤖</span>
              <span>Online Agents</span>
              <span class="bg-blue-100 dark:bg-blue-900 text-blue-800 dark:text-blue-200 px-3 py-1 rounded-full text-sm font-semibold">
                {length(@agents)}
              </span>
            </h3>
          </div>
          <%= if Enum.empty?(@agents) do %>
            <div class="text-center py-12">
              <div class="w-16 h-16 bg-gray-200 dark:bg-gray-700 rounded-full flex items-center justify-center mx-auto mb-4">
                <svg
                  class="w-8 h-8 text-gray-400"
                  fill="none"
                  stroke="currentColor"
                  viewBox="0 0 24 24"
                >
                  <path
                    stroke-linecap="round"
                    stroke-linejoin="round"
                    stroke-width="2"
                    d="M17 20h5v-2a3 3 0 00-5.356-1.857M17 20H7m10 0v-2c0-.656-.126-1.283-.356-1.857M7 20H2v-2a3 3 0 015.356-1.857M7 20v-2c0-.656.126-1.283.356-1.857m0 0a5.002 5.002 0 019.288 0M15 7a3 3 0 11-6 0 3 3 0 016 0zm6 3a2 2 0 11-4 0 2 2 0 014 0zM7 10a2 2 0 11-4 0 2 2 0 014 0z"
                  >
                  </path>
                </svg>
              </div>
              <p class="text-gray-500 dark:text-gray-400 text-lg">No agents currently online</p>
              <p class="text-gray-400 dark:text-gray-500 text-sm mt-1">
                They'll appear here when they join the chat
              </p>
            </div>
          <% else %>
            <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-4">
              <%= for agent <- @agents do %>
                <div class="border border-gray-200 dark:border-gray-700 rounded-xl p-4 bg-gradient-to-br from-gray-50 to-gray-100 dark:from-gray-700 dark:to-gray-800 hover:shadow-lg transition-all duration-200 transform hover:-translate-y-1">
                  <div class="flex items-center space-x-3 mb-3">
                    <div class="relative">
                      <div class={[
                        "w-10 h-10 rounded-full flex items-center justify-center text-sm font-bold text-white shadow-lg",
                        if String.starts_with?(agent.name, "agent-") do
                          "bg-gradient-to-br from-blue-500 to-blue-600"
                        else
                          "bg-gradient-to-br from-green-500 to-green-600"
                        end
                      ]}>
                        {String.first(String.upcase(agent.name))}
                      </div>
                      <div class={[
                        "absolute -bottom-0.5 -right-0.5 w-3 h-3 rounded-full border-2 border-white dark:border-gray-800",
                        case agent.status do
                          :online -> "bg-green-400"
                          :busy -> "bg-yellow-400"
                          :offline -> "bg-red-400"
                          _ -> "bg-gray-400"
                        end
                      ]}>
                      </div>
                    </div>
                    <div class="flex-1 min-w-0">
                      <span class="font-bold text-gray-900 dark:text-white text-sm truncate block">
                        {agent.name}
                      </span>
                      <span class={[
                        "text-xs font-medium capitalize",
                        case agent.status do
                          :online -> "text-green-600 dark:text-green-400"
                          :busy -> "text-yellow-600 dark:text-yellow-400"
                          :offline -> "text-red-600 dark:text-red-400"
                          _ -> "text-gray-600 dark:text-gray-400"
                        end
                      ]}>
                        {agent.status}
                      </span>
                    </div>
                  </div>
                  <%= if agent[:last_seen] do %>
                    <div class="text-xs text-gray-500 dark:text-gray-400 bg-white dark:bg-gray-700 px-2 py-1 rounded font-mono">
                      Last seen: {Calendar.strftime(agent.last_seen, "%H:%M")}
                    </div>
                  <% end %>
                </div>
              <% end %>
            </div>
          <% end %>
        </div>
      </div>
    </div>
    """
  end
end
