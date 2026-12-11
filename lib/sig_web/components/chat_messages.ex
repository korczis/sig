defmodule SigWeb.Components.ChatMessages do
  @moduledoc """
  Chat Messages Component - displays chat messages with streaming support
  """

  use Phoenix.LiveComponent

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex-1 p-4 overflow-y-auto bg-zinc-50 dark:bg-zinc-900 text-gray-800 dark:text-gray-100">
      <div id="messages" phx-update="stream" class="space-y-1">
        <div
          :for={{dom_id, message} <- @chat_messages}
          id={dom_id}
          class="flex items-start space-x-3 py-2 px-3 rounded-lg bg-white dark:bg-zinc-800 shadow-sm hover:bg-zinc-100 dark:hover:bg-zinc-700 transition-colors"
        >
          <div class="flex-shrink-0 w-10 h-10 rounded-full bg-gradient-to-br from-blue-600 to-green-500 flex items-center justify-center text-white font-bold uppercase">
            {String.first(message.sender || "?")}
          </div>
          <div class="flex-1">
            <div class="flex items-center justify-between">
              <span class="text-sm font-semibold text-blue-600 dark:text-blue-400">
                {message.sender}
              </span>
              <span class="text-xs text-zinc-500 dark:text-zinc-400">
                • {message.channel} • {format_time(message.timestamp)}
              </span>
            </div>
            <div class="mt-1 text-sm leading-snug">
              {format_message(message.content)}
            </div>
          </div>
        </div>
      </div>

      <%= if @loading do %>
        <div class="flex justify-center py-4">
          <div class="animate-spin rounded-full h-6 w-6 border-b-2 border-blue-600"></div>
        </div>
      <% end %>
    </div>
    """
  end

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(Map.delete(assigns, :streams))
      |> assign_new(:page, fn -> 1 end)
      |> assign_new(:loading, fn -> false end)

    # Handle streams separately if provided
    socket =
      if Map.has_key?(assigns, :streams) do
        assign(socket, :chat_messages, assigns.streams.chat_messages || [])
      else
        assign(socket, :chat_messages, [])
      end

    {:ok, socket}
  end

  defp format_time(timestamp) do
    timestamp
    |> DateTime.from_naive!("Etc/UTC")
    |> DateTime.to_time()
    |> Time.to_string()
    |> String.slice(0, 5)
  end

  defp format_message(content) when is_binary(content) do
    content
    |> String.replace(
      ~r/https?:\/\/[^\s]+/,
      "<a href=\"\\0\" class=\"text-blue-500 hover:underline\" target=\"_blank\">\\0</a>"
    )
    |> Phoenix.HTML.raw()
  end

  defp format_message(content), do: inspect(content)
end
