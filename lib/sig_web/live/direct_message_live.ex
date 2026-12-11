defmodule SigWeb.DirectMessageLive do
  @moduledoc """
  LiveView component for direct messages interface.

  Provides private messaging functionality with users and AI assistants,
  including real-time updates and LLM integration.
  """

  use SigWeb, :live_view

  alias Sig.Chat

  @impl true
  def mount(params, _session, socket) do
    current_user = get_current_user(socket)

    if connected?(socket) do
      Chat.subscribe()
    end

    socket =
      socket
      |> assign(:current_user, current_user)
      |> assign(:message_input, "")
      |> assign(:page_title, "Direct Messages")
      |> handle_mount_params(params)

    {:ok, socket}
  end

  defp handle_mount_params(socket, %{"recipient" => recipient, "backend" => backend}) do
    # AI conversation with specific backend
    backend_atom =
      try do
        String.to_existing_atom(backend)
      rescue
        ArgumentError -> String.to_atom(backend)
      end

    dm_channel = "dm:#{socket.assigns.current_user}:#{recipient}"

    {:ok, messages} = Chat.get_direct_messages(socket.assigns.current_user, recipient)

    socket
    |> assign(:conversation_type, :ai_conversation)
    |> assign(:recipient, recipient)
    |> assign(:backend, backend_atom)
    |> assign(:dm_channel, dm_channel)
    |> assign(:messages, messages)
    |> assign(:page_title, "Chat with #{format_ai_name(recipient)}")
  end

  defp handle_mount_params(socket, %{"recipient" => recipient}) do
    # Regular user conversation
    {:ok, messages} = Chat.get_direct_messages(socket.assigns.current_user, recipient)
    dm_channel = "dm:#{socket.assigns.current_user}:#{recipient}"

    socket
    |> assign(:conversation_type, :user_conversation)
    |> assign(:recipient, recipient)
    |> assign(:backend, nil)
    |> assign(:dm_channel, dm_channel)
    |> assign(:messages, messages)
    |> assign(:page_title, "Chat with #{recipient}")
  end

  defp handle_mount_params(socket, _params) do
    # DM list view
    {:ok, conversations} = Chat.list_dm_conversations(socket.assigns.current_user)

    socket
    |> assign(:conversation_type, :list)
    |> assign(:conversations, conversations)
    |> assign(:recipient, nil)
    |> assign(:backend, nil)
    |> assign(:dm_channel, nil)
    |> assign(:messages, [])
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket = handle_mount_params(socket, params)
    {:noreply, socket}
  end

  @impl true
  def handle_event("send_message", %{"message" => content}, socket) do
    if String.trim(content) != "" do
      current_user = socket.assigns.current_user
      recipient = socket.assigns.recipient

      case socket.assigns.conversation_type do
        :ai_conversation ->
          backend = socket.assigns.backend

          spawn(fn ->
            case Chat.dm_with_llm(content, current_user, backend) do
              {:ok, _response} ->
                :ok

              {:error, reason} ->
                IO.puts("DM LLM chat failed: #{inspect(reason)}")
            end
          end)

        :user_conversation ->
          Chat.send_direct_message(current_user, recipient, content)

        _ ->
          :ok
      end
    end

    socket = assign(socket, :message_input, "")
    {:noreply, socket}
  end

  @impl true
  def handle_event("update_input", %{"_target" => ["message"], "message" => value}, socket) do
    socket = assign(socket, :message_input, value)
    {:noreply, socket}
  end

  @impl true
  def handle_event("start_ai_conversation", %{"backend" => backend_str}, socket) do
    _current_user = socket.assigns.current_user
    assistant_name = "#{backend_str}-assistant"

    socket = push_navigate(socket, to: ~p"/dm/#{assistant_name}/#{backend_str}")
    {:noreply, socket}
  end

  @impl true
  def handle_info({:chat_message, message}, socket) do
    # Only update if this message belongs to current conversation
    current_dm_channel = socket.assigns.dm_channel

    if message.channel == current_dm_channel do
      updated_messages = socket.assigns.messages ++ [message]
      socket = assign(socket, :messages, updated_messages)
      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  # Helper functions

  defp get_current_user(_socket) do
    # For now, generate a random user. In a real app, this would come from session/auth
    "user-#{:rand.uniform(1000)}"
  end

  defp format_ai_name(assistant_name) do
    assistant_name
    |> String.replace("-assistant", "")
    |> String.split("_")
    |> Enum.map(&String.capitalize/1)
    |> Enum.join(" ")
    |> Kernel.<>(" AI")
  end

  defp is_ai_assistant?(name) do
    String.ends_with?(name, "-assistant")
  end

  defp get_ai_backend_from_name(assistant_name) do
    backend_name = assistant_name |> String.replace("-assistant", "")

    case backend_name do
      "anthropic" -> :anthropic
      "claude" -> :anthropic
      "openai" -> :openai
      "gpt" -> :openai
      "ollama" -> :ollama
      "lm_studio" -> :lm_studio
      "test" -> :test
      _ -> :unknown
    end
  end

  defp format_timestamp(timestamp) do
    Calendar.strftime(timestamp, "%H:%M")
  end

  @impl true
  def render(assigns) do
    case assigns.conversation_type do
      :list -> render_conversation_list(assigns)
      :user_conversation -> render_user_conversation(assigns)
      :ai_conversation -> render_ai_conversation(assigns)
    end
  end

  defp render_conversation_list(assigns) do
    ~H"""
    <div class="min-h-screen bg-gradient-to-br from-gray-50 to-gray-100 dark:from-gray-900 dark:to-gray-800">
      <div class="max-w-4xl mx-auto py-8 px-4 sm:px-6 lg:px-8">
        <!-- Header -->
        <div class="bg-white dark:bg-gray-800 rounded-xl shadow-sm border border-gray-200 dark:border-gray-700 mb-8">
          <div class="px-8 py-6 border-b border-gray-200 dark:border-gray-700">
            <div class="flex items-center justify-between">
              <div>
                <h1 class="text-3xl font-black text-gray-900 dark:text-white">Direct Messages</h1>
                <p class="text-gray-600 dark:text-gray-400 mt-2">
                  Private conversations with users and AI assistants
                </p>
              </div>
              <div class="flex space-x-2">
                <button
                  phx-click="start_ai_conversation"
                  phx-value-backend="anthropic"
                  class="px-4 py-2 bg-purple-500 hover:bg-purple-600 text-white rounded-lg font-medium transition-colors"
                >
                  Chat with Claude
                </button>
                <button
                  phx-click="start_ai_conversation"
                  phx-value-backend="openai"
                  class="px-4 py-2 bg-green-500 hover:bg-green-600 text-white rounded-lg font-medium transition-colors"
                >
                  Chat with ChatGPT
                </button>
              </div>
            </div>
          </div>
        </div>
        
    <!-- Conversations List -->
        <div class="bg-white dark:bg-gray-800 rounded-xl shadow-sm border border-gray-200 dark:border-gray-700">
          <%= if Enum.empty?(@conversations) do %>
            <div class="flex flex-col items-center justify-center py-12 text-center">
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
                No conversations yet
              </h3>
              <p class="text-gray-500 dark:text-gray-400 max-w-sm mb-4">
                Start a conversation with an AI assistant or another user
              </p>
              <div class="flex space-x-2">
                <button
                  phx-click="start_ai_conversation"
                  phx-value-backend="anthropic"
                  class="px-4 py-2 bg-purple-500 hover:bg-purple-600 text-white rounded-lg font-medium transition-colors"
                >
                  Chat with Claude
                </button>
                <button
                  phx-click="start_ai_conversation"
                  phx-value-backend="openai"
                  class="px-4 py-2 bg-green-500 hover:bg-green-600 text-white rounded-lg font-medium transition-colors"
                >
                  Chat with ChatGPT
                </button>
              </div>
            </div>
          <% else %>
            <div class="divide-y divide-gray-200 dark:divide-gray-700">
              <%= for conversation <- @conversations do %>
                <a
                  href={
                    if is_ai_assistant?(conversation.other_participant) do
                      backend = get_ai_backend_from_name(conversation.other_participant)
                      ~p"/dm/#{conversation.other_participant}/#{backend}"
                    else
                      ~p"/dm/#{conversation.other_participant}"
                    end
                  }
                  class="block hover:bg-gray-50 dark:hover:bg-gray-700 p-6 transition-colors"
                >
                  <div class="flex items-center space-x-4">
                    <div class={[
                      "w-12 h-12 rounded-full flex items-center justify-center font-bold text-white",
                      if is_ai_assistant?(conversation.other_participant) do
                        get_ai_avatar_color(conversation.other_participant)
                      else
                        "bg-gray-500"
                      end
                    ]}>
                      {if is_ai_assistant?(conversation.other_participant) do
                        "🤖"
                      else
                        String.first(String.upcase(conversation.other_participant))
                      end}
                    </div>
                    <div class="flex-1 min-w-0">
                      <p class="text-sm font-medium text-gray-900 dark:text-white truncate">
                        {if is_ai_assistant?(conversation.other_participant) do
                          format_ai_name(conversation.other_participant)
                        else
                          conversation.other_participant
                        end}
                      </p>
                      <p class="text-sm text-gray-500 dark:text-gray-400 truncate">
                        {conversation.latest_message.content}
                      </p>
                    </div>
                    <div class="text-right">
                      <p class="text-xs text-gray-400">
                        {format_timestamp(conversation.latest_message.timestamp)}
                      </p>
                      <%= if conversation.unread_count > 0 do %>
                        <span class="inline-flex items-center justify-center px-2 py-1 text-xs font-bold leading-none text-white bg-red-500 rounded-full">
                          {conversation.unread_count}
                        </span>
                      <% end %>
                    </div>
                  </div>
                </a>
              <% end %>
            </div>
          <% end %>
        </div>
      </div>
    </div>
    """
  end

  defp render_user_conversation(assigns) do
    ~H"""
    <div class="min-h-screen bg-gradient-to-br from-gray-50 to-gray-100 dark:from-gray-900 dark:to-gray-800">
      <div class="max-w-4xl mx-auto py-8 px-4 sm:px-6 lg:px-8">
        <!-- Header -->
        <div class="bg-white dark:bg-gray-800 rounded-xl shadow-sm border border-gray-200 dark:border-gray-700 mb-8">
          <div class="px-8 py-6 border-b border-gray-200 dark:border-gray-700">
            <div class="flex items-center justify-between">
              <div class="flex items-center space-x-4">
                <a href="/dm" class="text-gray-500 hover:text-gray-700 dark:hover:text-gray-300">
                  <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M15 19l-7-7 7-7"
                    >
                    </path>
                  </svg>
                </a>
                <div>
                  <h1 class="text-2xl font-bold text-gray-900 dark:text-white">{@recipient}</h1>
                  <p class="text-sm text-gray-500 dark:text-gray-400">Direct Message</p>
                </div>
              </div>
            </div>
          </div>
        </div>
        
    <!-- Messages -->
        <div class="bg-white dark:bg-gray-800 rounded-xl shadow-sm border border-gray-200 dark:border-gray-700 mb-6">
          <div class="h-[400px] overflow-y-auto p-6 space-y-4">
            <%= if Enum.empty?(@messages) do %>
              <div class="flex items-center justify-center h-full text-gray-500 dark:text-gray-400">
                Start your conversation with {@recipient}
              </div>
            <% else %>
              <%= for message <- @messages do %>
                <div class={[
                  "flex",
                  if(message.sender == @current_user, do: "justify-end", else: "justify-start")
                ]}>
                  <div class={[
                    "max-w-xs lg:max-w-md px-4 py-2 rounded-lg",
                    if message.sender == @current_user do
                      "bg-blue-500 text-white"
                    else
                      "bg-gray-200 dark:bg-gray-700 text-gray-900 dark:text-white"
                    end
                  ]}>
                    <p class="text-sm">{message.content}</p>
                    <p class="text-xs opacity-70 mt-1">
                      {format_timestamp(message.timestamp)}
                    </p>
                  </div>
                </div>
              <% end %>
            <% end %>
          </div>
          
    <!-- Input -->
          <div class="border-t border-gray-200 dark:border-gray-700 p-4">
            <form phx-submit="send_message" class="flex space-x-4">
              <input
                name="message"
                value={@message_input}
                phx-change="update_input"
                placeholder={"Message #{@recipient}..."}
                class="flex-1 border border-gray-300 dark:border-gray-600 rounded-lg px-4 py-2 focus:ring-2 focus:ring-blue-500 focus:border-blue-500 text-sm bg-white dark:bg-gray-700 text-gray-900 dark:text-white"
                autocomplete="off"
              />
              <button
                type="submit"
                disabled={String.trim(@message_input) == ""}
                class="px-4 py-2 bg-blue-500 hover:bg-blue-600 disabled:bg-gray-400 disabled:cursor-not-allowed text-white rounded-lg font-medium transition-colors"
              >
                Send
              </button>
            </form>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_ai_conversation(assigns) do
    ~H"""
    <div class="min-h-screen bg-gradient-to-br from-gray-50 to-gray-100 dark:from-gray-900 dark:to-gray-800">
      <div class="max-w-4xl mx-auto py-8 px-4 sm:px-6 lg:px-8">
        <!-- Header -->
        <div class="bg-white dark:bg-gray-800 rounded-xl shadow-sm border border-gray-200 dark:border-gray-700 mb-8">
          <div class="px-8 py-6 border-b border-gray-200 dark:border-gray-700">
            <div class="flex items-center justify-between">
              <div class="flex items-center space-x-4">
                <a href="/dm" class="text-gray-500 hover:text-gray-700 dark:hover:text-gray-300">
                  <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M15 19l-7-7 7-7"
                    >
                    </path>
                  </svg>
                </a>
                <div class={[
                  "w-10 h-10 rounded-full flex items-center justify-center font-bold text-white",
                  get_ai_avatar_color(@recipient)
                ]}>
                  🤖
                </div>
                <div>
                  <h1 class="text-2xl font-bold text-gray-900 dark:text-white">
                    {format_ai_name(@recipient)}
                  </h1>
                  <p class="text-sm text-gray-500 dark:text-gray-400">AI Assistant • Private Chat</p>
                </div>
              </div>
            </div>
          </div>
        </div>
        
    <!-- Messages -->
        <div class="bg-white dark:bg-gray-800 rounded-xl shadow-sm border border-gray-200 dark:border-gray-700 mb-6">
          <div class="h-[500px] overflow-y-auto p-6 space-y-4">
            <%= if Enum.empty?(@messages) do %>
              <div class="flex flex-col items-center justify-center h-full text-center">
                <div class={[
                  "w-16 h-16 rounded-full flex items-center justify-center text-2xl mb-4",
                  get_ai_avatar_color(@recipient)
                ]}>
                  🤖
                </div>
                <h3 class="text-lg font-medium text-gray-900 dark:text-white mb-2">
                  Start chatting with {format_ai_name(@recipient)}
                </h3>
                <p class="text-gray-500 dark:text-gray-400">
                  This is a private conversation. Ask me anything!
                </p>
              </div>
            <% else %>
              <%= for message <- @messages do %>
                <div class={[
                  "flex",
                  if(message.sender == @current_user, do: "justify-end", else: "justify-start")
                ]}>
                  <div class={[
                    "max-w-xs lg:max-w-md px-4 py-2 rounded-lg",
                    if message.sender == @current_user do
                      "bg-blue-500 text-white"
                    else
                      get_ai_message_style(@recipient)
                    end
                  ]}>
                    <p class="text-sm">{message.content}</p>
                    <div class="flex items-center justify-between mt-2">
                      <p class="text-xs opacity-70">
                        {format_timestamp(message.timestamp)}
                      </p>
                      <%= if message.sender != @current_user && Map.has_key?(message, :metadata) && message.metadata.tokens_used do %>
                        <p class="text-xs opacity-70">
                          {message.metadata.tokens_used} tokens
                        </p>
                      <% end %>
                    </div>
                  </div>
                </div>
              <% end %>
            <% end %>
          </div>
          
    <!-- Input -->
          <div class="border-t border-gray-200 dark:border-gray-700 p-4">
            <form phx-submit="send_message" class="flex space-x-4">
              <input
                name="message"
                value={@message_input}
                phx-change="update_input"
                placeholder={"Ask #{format_ai_name(@recipient)} anything..."}
                class="flex-1 border border-gray-300 dark:border-gray-600 rounded-lg px-4 py-2 focus:ring-2 focus:ring-blue-500 focus:border-blue-500 text-sm bg-white dark:bg-gray-700 text-gray-900 dark:text-white"
                autocomplete="off"
              />
              <button
                type="submit"
                disabled={String.trim(@message_input) == ""}
                class={[
                  "px-4 py-2 hover:opacity-90 disabled:bg-gray-400 disabled:cursor-not-allowed text-white rounded-lg font-medium transition-all",
                  get_ai_button_color(@recipient)
                ]}
              >
                Send
              </button>
            </form>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # AI-specific styling helpers

  defp get_ai_avatar_color(assistant_name) do
    case get_ai_backend_from_name(assistant_name) do
      :anthropic -> "bg-gradient-to-br from-purple-500 to-purple-600"
      :openai -> "bg-gradient-to-br from-green-500 to-green-600"
      :ollama -> "bg-gradient-to-br from-orange-500 to-orange-600"
      :lm_studio -> "bg-gradient-to-br from-indigo-500 to-indigo-600"
      :test -> "bg-gradient-to-br from-gray-500 to-gray-600"
      :unknown -> "bg-gradient-to-br from-blue-500 to-blue-600"
      _ -> "bg-gradient-to-br from-blue-500 to-blue-600"
    end
  end

  defp get_ai_message_style(assistant_name) do
    case get_ai_backend_from_name(assistant_name) do
      :anthropic -> "bg-purple-100 dark:bg-purple-900/20 text-purple-900 dark:text-purple-100"
      :openai -> "bg-green-100 dark:bg-green-900/20 text-green-900 dark:text-green-100"
      :ollama -> "bg-orange-100 dark:bg-orange-900/20 text-orange-900 dark:text-orange-100"
      :lm_studio -> "bg-indigo-100 dark:bg-indigo-900/20 text-indigo-900 dark:text-indigo-100"
      :test -> "bg-gray-100 dark:bg-gray-800/20 text-gray-900 dark:text-gray-100"
      :unknown -> "bg-blue-100 dark:bg-blue-900/20 text-blue-900 dark:text-blue-100"
      _ -> "bg-gray-200 dark:bg-gray-700 text-gray-900 dark:text-white"
    end
  end

  defp get_ai_button_color(assistant_name) do
    case get_ai_backend_from_name(assistant_name) do
      :anthropic -> "bg-purple-500 hover:bg-purple-600"
      :openai -> "bg-green-500 hover:bg-green-600"
      :ollama -> "bg-orange-500 hover:bg-orange-600"
      :lm_studio -> "bg-indigo-500 hover:bg-indigo-600"
      :test -> "bg-gray-500 hover:bg-gray-600"
      :unknown -> "bg-blue-500 hover:bg-blue-600"
      _ -> "bg-blue-500 hover:bg-blue-600"
    end
  end
end
