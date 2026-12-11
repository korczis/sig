defmodule SigWeb.Components.MetricsChip do
  @moduledoc """
  Metrics Chip Component - displays system metrics as chips
  """

  use Phoenix.Component

  attr :title, :string, required: true
  attr :value, :any, required: true
  attr :icon, :string, required: true
  attr :color, :string, default: "blue"
  attr :link, :string, default: nil
  attr :class, :string, default: ""

  def metrics_chip(assigns) do
    ~H"""
    <div class={[
      "relative overflow-hidden rounded-xl p-4 transition-all duration-200 hover:scale-105",
      color_classes(@color),
      @class
    ]}>
      <%= if @link do %>
        <.link navigate={@link} class="block h-full">
          <div class="flex items-center justify-between">
            <div class="flex-1">
              <div class="text-sm font-medium opacity-90">{@title}</div>
              <div class="text-2xl font-bold mt-1">{format_value(@value)}</div>
            </div>
            <div class="text-3xl opacity-80">
              {@icon}
            </div>
          </div>
        </.link>
      <% else %>
        <div class="flex items-center justify-between">
          <div class="flex-1">
            <div class="text-sm font-medium opacity-90">{@title}</div>
            <div class="text-2xl font-bold mt-1">{format_value(@value)}</div>
          </div>
          <div class="text-3xl opacity-80">
            {@icon}
          </div>
        </div>
      <% end %>
    </div>
    """
  end

  defp color_classes("blue"), do: "bg-gradient-to-br from-blue-500 to-blue-600 text-white"
  defp color_classes("green"), do: "bg-gradient-to-br from-green-500 to-green-600 text-white"
  defp color_classes("purple"), do: "bg-gradient-to-br from-purple-500 to-purple-600 text-white"
  defp color_classes("orange"), do: "bg-gradient-to-br from-orange-500 to-orange-600 text-white"
  defp color_classes("red"), do: "bg-gradient-to-br from-red-500 to-red-600 text-white"
  defp color_classes("gray"), do: "bg-gradient-to-br from-gray-500 to-gray-600 text-white"
  defp color_classes(_), do: "bg-gradient-to-br from-blue-500 to-blue-600 text-white"

  defp format_value(value) when is_integer(value) do
    cond do
      value >= 1_000_000 -> "#{Float.round(value / 1_000_000, 1)}M"
      value >= 1_000 -> "#{Float.round(value / 1_000, 1)}K"
      true -> Integer.to_string(value)
    end
  end

  defp format_value(value) when is_float(value) do
    Float.round(value, 1) |> Float.to_string()
  end

  defp format_value(value) when is_binary(value), do: value
  defp format_value(value), do: inspect(value)
end
