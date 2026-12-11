defmodule SigWeb.Components.ModalRouter do
  @moduledoc """
  Modal Router Component - handles dynamic modal content
  """

  use Phoenix.LiveComponent
  use SigWeb, :html

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id}>
      <div
        :if={@show_modal}
        id="modal-backdrop"
        class="fixed inset-0 z-50 overflow-y-auto"
        phx-click-away="close_modal"
        phx-target={@myself}
        phx-window-keydown="handle_keydown"
        phx-key="escape"
      >
        <div class="flex min-h-screen items-end justify-center px-4 pt-4 pb-20 text-center sm:block sm:p-0">
          <div class="fixed inset-0 bg-zinc-500 bg-opacity-75 transition-opacity" aria-hidden="true">
          </div>
          <span class="hidden sm:inline-block sm:h-screen sm:align-middle" aria-hidden="true">
            &#8203;
          </span>

          <div class="fixed bottom-0 right-0 max-w-lg w-full transform overflow-hidden rounded-md bg-white dark:bg-zinc-900 p-5 text-left shadow-md transition-all sm:my-8 sm:align-middle">
            <div class="flex items-center justify-between mb-4">
              <h3 class="text-lg font-medium text-zinc-900 dark:text-zinc-100">
                {@modal_title}
              </h3>
              <button
                type="button"
                phx-click="close_modal"
                phx-target={@myself}
                class="rounded-md text-zinc-400 hover:text-zinc-500 focus:outline-none focus:ring-2 focus:ring-blue-500"
              >
                <span class="sr-only">Close</span>
                <.icon name="hero-x-mark" class="w-5 h-5" />
              </button>
            </div>

            <div class="modal-content">
              <%= case @modal_type do %>
                <% :user_profile -> %>
                  {render_user_profile(assigns)}
                <% :channel_info -> %>
                  {render_channel_info(assigns)}
                <% :settings -> %>
                  {render_settings(assigns)}
                <% :agent_details -> %>
                  {render_agent_details(assigns)}
                <% _ -> %>
                  <p class="text-zinc-600 dark:text-zinc-400">Unknown modal type: {@modal_type}</p>
              <% end %>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:show_modal, fn -> false end)
      |> assign_new(:modal_type, fn -> :default end)
      |> assign_new(:modal_title, fn -> "Modal" end)
      |> assign_new(:modal_data, fn -> %{} end)

    {:ok, socket}
  end

  @impl true
  def handle_event("close_modal", _, socket) do
    send(self(), :close_modal)
    {:noreply, socket}
  end

  @impl true
  def handle_event("handle_keydown", %{"key" => "Escape"}, socket) do
    send(self(), :close_modal)
    {:noreply, socket}
  end

  defp render_user_profile(assigns) do
    ~H"""
    <div class="space-y-4">
      <div class="flex items-center space-x-4">
        <div class="w-16 h-16 rounded-full bg-gradient-to-r from-blue-500 to-purple-600 flex items-center justify-center text-white font-bold text-xl uppercase">
          {String.first(@modal_data[:name] || "?")}
        </div>
        <div>
          <h4 class="text-lg font-medium text-zinc-900 dark:text-zinc-100">{@modal_data[:name]}</h4>
          <p class="text-sm text-zinc-500 dark:text-zinc-400">
            Status: <span class="text-green-500">Online</span>
          </p>
        </div>
      </div>

      <div class="grid grid-cols-2 gap-4 text-sm">
        <div>
          <span class="font-medium text-zinc-700 dark:text-zinc-300">Messages:</span>
          <span class="text-zinc-600 dark:text-zinc-400">{@modal_data[:message_count] || 0}</span>
        </div>
        <div>
          <span class="font-medium text-zinc-700 dark:text-zinc-300">Joined:</span>
          <span class="text-zinc-600 dark:text-zinc-400">{@modal_data[:joined_at] || "Unknown"}</span>
        </div>
      </div>

      <div class="flex justify-end space-x-2 mt-4">
        <button class="flex-1 px-4 py-2 bg-blue-500 text-white font-medium rounded-md hover:bg-blue-600 focus:outline-none focus:ring-2 focus:ring-offset-2 focus:ring-blue-400 transition ease-in-out duration-150">
          Send Message
        </button>
        <button class="flex-1 px-4 py-2 border border-zinc-300 dark:border-zinc-700 rounded-md hover:bg-zinc-200 dark:hover:bg-zinc-800 transition-colors focus:outline-none focus:ring-2 focus:ring-offset-2 focus:ring-blue-400">
          View Profile
        </button>
      </div>
    </div>
    """
  end

  defp render_channel_info(assigns) do
    ~H"""
    <div class="space-y-4">
      <div>
        <h4 class="text-lg font-medium text-zinc-900 dark:text-zinc-100">{@modal_data[:channel]}</h4>
        <p class="text-sm text-zinc-500 dark:text-zinc-400">
          {@modal_data[:description] || "No description"}
        </p>
      </div>

      <div class="grid grid-cols-2 gap-4 text-sm">
        <div>
          <span class="font-medium text-zinc-700 dark:text-zinc-300">Members:</span>
          <span class="text-zinc-600 dark:text-zinc-400">{length(@modal_data[:members] || [])}</span>
        </div>
        <div>
          <span class="font-medium text-zinc-700 dark:text-zinc-300">Messages:</span>
          <span class="text-zinc-600 dark:text-zinc-400">{@modal_data[:message_count] || 0}</span>
        </div>
      </div>

      <div class="max-h-32 overflow-y-auto">
        <h5 class="text-sm font-medium text-zinc-700 dark:text-zinc-300 mb-2">Members:</h5>
        <div class="space-y-1">
          <div
            :for={member <- @modal_data[:members] || []}
            class="flex items-center space-x-2 text-sm"
          >
            <div class="w-4 h-4 rounded-full bg-green-500"></div>
            <span class="text-zinc-600 dark:text-zinc-400">{member}</span>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_settings(assigns) do
    ~H"""
    <div class="space-y-4">
      <div class="space-y-3">
        <div>
          <label class="block text-sm font-medium text-zinc-700 dark:text-zinc-300 mb-1">
            Display Name
          </label>
          <input
            type="text"
            value={@modal_data[:user_name] || ""}
            class="block w-full rounded-lg border-zinc-300 dark:border-zinc-600 shadow-sm focus:border-blue-500 focus:ring-blue-500 dark:bg-zinc-700 dark:text-zinc-100 text-sm"
            phx-change="update_setting"
            phx-value-setting="user_name"
          />
        </div>

        <div>
          <label class="block text-sm font-medium text-zinc-700 dark:text-zinc-300 mb-1">
            Theme
          </label>
          <select class="block w-full rounded-lg border-zinc-300 dark:border-zinc-600 shadow-sm focus:border-blue-500 focus:ring-blue-500 dark:bg-zinc-700 dark:text-zinc-100 text-sm">
            <option value="system">System</option>
            <option value="light">Light</option>
            <option value="dark">Dark</option>
          </select>
        </div>

        <div class="flex items-center">
          <input
            type="checkbox"
            id="notifications"
            checked={@modal_data[:notifications] || true}
            class="rounded border-zinc-300 text-blue-600 shadow-sm focus:border-blue-300 focus:ring focus:ring-blue-200 focus:ring-opacity-50"
          />
          <label for="notifications" class="ml-2 block text-sm text-zinc-700 dark:text-zinc-300">
            Enable notifications
          </label>
        </div>
      </div>

      <div class="flex space-x-2">
        <button
          phx-click="save_settings"
          phx-target={@myself}
          class="flex-1 px-3 py-2 bg-blue-600 text-white rounded-lg hover:bg-blue-700 transition-colors"
        >
          Save Settings
        </button>
        <button
          phx-click="close_modal"
          phx-target={@myself}
          class="flex-1 px-3 py-2 border border-zinc-300 dark:border-zinc-600 rounded-lg hover:bg-zinc-50 dark:hover:bg-zinc-700 transition-colors"
        >
          Cancel
        </button>
      </div>
    </div>
    """
  end

  defp render_agent_details(assigns) do
    ~H"""
    <div class="space-y-4">
      <div class="flex items-center space-x-4">
        <div class="w-16 h-16 rounded-full bg-gradient-to-r from-green-500 to-blue-500 flex items-center justify-center text-white font-bold text-xl">
          🤖
        </div>
        <div>
          <h4 class="text-lg font-medium text-zinc-900 dark:text-zinc-100">{@modal_data[:name]}</h4>
          <p class="text-sm text-zinc-500 dark:text-zinc-400">AI Agent</p>
        </div>
      </div>

      <div class="grid grid-cols-2 gap-4 text-sm">
        <div>
          <span class="font-medium text-zinc-700 dark:text-zinc-300">Status:</span>
          <span class="text-green-500">{@modal_data[:status] || "Active"}</span>
        </div>
        <div>
          <span class="font-medium text-zinc-700 dark:text-zinc-300">Type:</span>
          <span class="text-zinc-600 dark:text-zinc-400">{@modal_data[:type] || "Assistant"}</span>
        </div>
        <div>
          <span class="font-medium text-zinc-700 dark:text-zinc-300">Messages:</span>
          <span class="text-zinc-600 dark:text-zinc-400">{@modal_data[:message_count] || 0}</span>
        </div>
        <div>
          <span class="font-medium text-zinc-700 dark:text-zinc-300">Uptime:</span>
          <span class="text-zinc-600 dark:text-zinc-400">{@modal_data[:uptime] || "Unknown"}</span>
        </div>
      </div>

      <div>
        <h5 class="text-sm font-medium text-zinc-700 dark:text-zinc-300 mb-2">Capabilities:</h5>
        <div class="flex flex-wrap gap-2">
          <span
            :for={capability <- @modal_data[:capabilities] || ["Chat", "Analysis"]}
            class="px-2 py-1 bg-blue-100 dark:bg-blue-900 text-blue-800 dark:text-blue-200 text-xs rounded"
          >
            {capability}
          </span>
        </div>
      </div>
    </div>
    """
  end
end
