defmodule SigWeb.Components.StatusCard do
  @moduledoc """
  Status Card Component - displays feature/system status cards
  """

  use SigWeb, :html

  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :icon, :string, required: true
  # :active, :development, :documented, :ready
  attr :status, :atom, required: true
  attr :link, :string, required: true
  attr :details, :string, required: true
  attr :class, :string, default: ""

  def status_card(assigns) do
    ~H"""
    <.link
      navigate={@link}
      class={[
        "block group relative overflow-hidden rounded-xl bg-white dark:bg-zinc-800 border border-zinc-200 dark:border-zinc-700 hover:border-zinc-300 dark:hover:border-zinc-600 transition-all duration-200 hover:shadow-lg hover:scale-[1.02]",
        @class
      ]}
    >
      <div class="p-6">
        <div class="flex items-start justify-between mb-4">
          <div class="flex items-center space-x-3">
            <div class="text-2xl">{@icon}</div>
            <div class={[
              "px-2 py-1 text-xs font-medium rounded-full",
              status_badge_classes(@status)
            ]}>
              {status_text(@status)}
            </div>
          </div>
        </div>

        <div class="mb-3">
          <h3 class="text-lg font-semibold text-zinc-900 dark:text-zinc-100 group-hover:text-blue-600 dark:group-hover:text-blue-400 transition-colors">
            {@title}
          </h3>
          <p class="text-sm text-zinc-600 dark:text-zinc-400 mt-1">
            {@description}
          </p>
        </div>

        <div class="flex items-center justify-between text-sm">
          <span class="text-zinc-500 dark:text-zinc-500">{@details}</span>
          <div class="flex items-center text-blue-600 dark:text-blue-400 group-hover:translate-x-1 transition-transform">
            <span class="mr-1">View</span>
            <.icon name="hero-arrow-right" class="w-4 h-4" />
          </div>
        </div>
      </div>
      
    <!-- Status indicator bar -->
      <div class={[
        "absolute bottom-0 left-0 right-0 h-1",
        status_bar_classes(@status)
      ]}>
      </div>
    </.link>
    """
  end

  defp status_badge_classes(:active),
    do: "bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-300"

  defp status_badge_classes(:development),
    do: "bg-orange-100 text-orange-800 dark:bg-orange-900 dark:text-orange-300"

  defp status_badge_classes(:documented),
    do: "bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-300"

  defp status_badge_classes(:ready),
    do: "bg-purple-100 text-purple-800 dark:bg-purple-900 dark:text-purple-300"

  defp status_badge_classes(_),
    do: "bg-gray-100 text-gray-800 dark:bg-gray-900 dark:text-gray-300"

  defp status_bar_classes(:active), do: "bg-gradient-to-r from-green-500 to-green-600"
  defp status_bar_classes(:development), do: "bg-gradient-to-r from-orange-500 to-orange-600"
  defp status_bar_classes(:documented), do: "bg-gradient-to-r from-blue-500 to-blue-600"
  defp status_bar_classes(:ready), do: "bg-gradient-to-r from-purple-500 to-purple-600"
  defp status_bar_classes(_), do: "bg-gradient-to-r from-gray-500 to-gray-600"

  defp status_text(:active), do: "active"
  defp status_text(:development), do: "development"
  defp status_text(:documented), do: "documented"
  defp status_text(:ready), do: "ready"
  defp status_text(status), do: Atom.to_string(status)
end
