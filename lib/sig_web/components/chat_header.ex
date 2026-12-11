defmodule SigWeb.Components.ChatHeader do
  @moduledoc """
  Chat Header Component - displays current channel info and controls
  """

  use Phoenix.LiveComponent
  use SigWeb, :html

  attr :current_channel, :string, required: true
  attr :online_agents_count, :integer, required: true

  @impl true
  def render(assigns) do
    ~H"""
    <header class="bg-gray-800 border-b border-gray-700 px-4 py-3 h-16 flex items-center flex-shrink-0">
      <div class="flex items-center justify-between w-full">
        <div class="flex items-center gap-3">
          <button
            phx-click="toggle_sidebar"
            class="p-2 text-gray-400 hover:text-white hover:bg-gray-700 rounded-md transition-colors"
          >
            <.icon name="hero-bars-3" class="w-5 h-5" />
          </button>
          <div>
            <h1 class="text-lg font-semibold text-white">
              {String.replace(@current_channel, "#", "")}
            </h1>
            <p class="text-sm text-gray-400">Multi-Agent Communication Hub</p>
          </div>
        </div>

        <div class="flex items-center gap-2">
          <div class="flex items-center gap-1 text-sm text-gray-400">
            <div class="w-2 h-2 bg-green-400 rounded-full"></div>
            <span>{@online_agents_count} agents online</span>
          </div>
        </div>
      </div>
    </header>
    """
  end
end
