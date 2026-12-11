defmodule SigWeb.DashboardLive do
  @moduledoc """
  System Dashboard - Refactored with Components
  """

  use SigWeb, :live_view
  on_mount SigWeb.LiveHelpers

  alias Sig.Chat
  alias Phoenix.PubSub

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      # Subscribe to system events for real-time updates
      PubSub.subscribe(Sig.PubSub, "system:status")
      PubSub.subscribe(Sig.PubSub, "agents:status")
      Chat.subscribe()
    end

    # Get current system status
    {:ok, recent_messages} = Chat.get_messages("#general", 5)
    {:ok, channels} = Chat.list_channels()

    online_agents =
      case Chat.get_online_agents() do
        {:ok, agents} -> agents
        agents when is_list(agents) -> agents
        _ -> []
      end

    # Initialize demo agents if none exist
    online_agents =
      if Enum.empty?(online_agents) do
        initialize_demo_agents()

        case Chat.get_online_agents() do
          {:ok, updated_agents} -> updated_agents
          updated_agents when is_list(updated_agents) -> updated_agents
          _ -> online_agents
        end
      else
        online_agents
      end

    system_stats = %{
      agents_online: length(online_agents),
      messages_today: length(recent_messages),
      channels_active: length(channels),
      blackboard_health: "healthy",
      uptime: format_uptime(System.monotonic_time(:second))
    }

    {:ok,
     socket
     |> assign(:page_title, "Dashboard")
     |> assign(:current_page, "dashboard")
     |> assign(:system_stats, system_stats)
     |> assign(:recent_messages, recent_messages)
     |> assign(:online_agents, online_agents)
     |> assign(:feature_cards, get_feature_cards(length(online_agents)))}
  end

  @impl true
  def handle_info({:agent_status, _agent, _status}, socket) do
    # Update agent count when agents come online/offline
    online_agents =
      case Chat.get_online_agents() do
        {:ok, agents} -> agents
        agents when is_list(agents) -> agents
        _ -> []
      end

    updated_stats = %{socket.assigns.system_stats | agents_online: length(online_agents)}

    {:noreply,
     socket
     |> assign(:system_stats, updated_stats)
     |> assign(:online_agents, online_agents)
     |> assign(:feature_cards, get_feature_cards(length(online_agents)))}
  end

  def handle_info({:new_message, _message}, socket) do
    # Update recent messages when new messages arrive
    {:ok, recent_messages} = Chat.get_messages("#general", 5)
    updated_stats = %{socket.assigns.system_stats | messages_today: length(recent_messages)}

    {:noreply,
     socket
     |> assign(:system_stats, updated_stats)
     |> assign(:recent_messages, recent_messages)}
  end

  def handle_info(_msg, socket) do
    # Handle other messages
    {:noreply, socket}
  end

  defp initialize_demo_agents do
    demo_agents = [
      "agent-architect",
      "agent-researcher",
      "agent-coordinator"
    ]

    Enum.each(demo_agents, fn agent_name ->
      Chat.agent_status(agent_name, :online)
    end)
  end

  defp get_feature_cards(agents_count) do
    [
      %{
        title: "Multi-Agent Chat",
        description: "IRC-style real-time communication hub for agent coordination",
        icon: "🧠",
        status: "active",
        navigate: "/chat",
        stats: "#{agents_count} agents online",
        color: "blue"
      },
      %{
        title: "Blackboard System",
        description: "Distributed coordination backbone for multi-agent systems",
        icon: "📋",
        status: "development",
        navigate: "/chat",
        stats: "ETS + PubSub ready",
        color: "green"
      },
      %{
        title: "Garden Projects",
        description: "Legacy project analysis and feature adoption pipeline",
        icon: "🌱",
        status: "documented",
        navigate: "/adrs",
        stats: "Read-only analysis",
        color: "emerald"
      },
      %{
        title: "Ideas System",
        description: "Innovation management and structured idea development",
        icon: "💡",
        status: "active",
        navigate: "/ideas",
        stats: "Innovation pipeline",
        color: "yellow"
      },
      %{
        title: "Architecture (ADRs)",
        description: "Architecture Decision Records and system documentation",
        icon: "🏗️",
        status: "documented",
        navigate: "/adrs",
        stats: "16+ ADRs",
        color: "purple"
      },
      %{
        title: "Developer Tools",
        description: "Development utilities, debugging, and system diagnostics",
        icon: "🔧",
        status: "ready",
        navigate: "/chat",
        stats: "25+ Mix tasks",
        color: "gray"
      }
    ]
  end

  defp format_uptime(seconds) when is_integer(seconds) and seconds >= 0 do
    cond do
      seconds < 60 -> "#{seconds}s"
      seconds < 3600 -> "#{div(seconds, 60)}m #{rem(seconds, 60)}s"
      seconds < 86_400 -> "#{div(seconds, 3600)}h #{div(rem(seconds, 3600), 60)}m"
      true -> "#{div(seconds, 86400)}d #{div(rem(seconds, 86400), 3600)}h"
    end
  end

  defp format_uptime(_), do: "0s"

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-gradient-to-br from-gray-50 to-gray-100 dark:from-gray-900 dark:to-gray-800 py-8">
      <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8">
        <!-- Header -->
        <div class="text-center mb-12">
          <div class="bg-white dark:bg-gray-800 rounded-2xl shadow-sm border border-gray-200 dark:border-gray-700 p-12">
            <h1 class="text-5xl sm:text-6xl font-black text-gray-900 dark:text-white mb-6 bg-gradient-to-r from-blue-600 via-purple-600 to-indigo-600 bg-clip-text text-transparent">
              🌌 Prismatic Sig Dashboard
            </h1>
            <p class="text-xl sm:text-2xl text-gray-600 dark:text-gray-400 font-medium max-w-4xl mx-auto leading-relaxed">
              Multi-Agent Cognitive Architecture System Overview
            </p>
            
    <!-- Quick Actions -->
            <div class="flex flex-col sm:flex-row justify-center gap-4 mt-10">
              <.link
                navigate="/chat"
                class="group inline-flex items-center justify-center px-8 py-4 bg-gradient-to-r from-blue-600 to-blue-700 hover:from-blue-700 hover:to-blue-800 text-white text-base font-bold rounded-xl shadow-lg hover:shadow-xl transform hover:-translate-y-1 transition-all duration-200"
              >
                <span class="text-xl mr-3">🧠</span>
                Open Multi-Agent Chat
                <svg
                  class="w-5 h-5 ml-2 group-hover:translate-x-1 transition-transform"
                  fill="none"
                  stroke="currentColor"
                  viewBox="0 0 24 24"
                >
                  <path
                    stroke-linecap="round"
                    stroke-linejoin="round"
                    stroke-width="2"
                    d="M13 7l5 5m0 0l-5 5m5-5H6"
                  >
                  </path>
                </svg>
              </.link>
              <.link
                navigate="/docs"
                class="group inline-flex items-center justify-center px-8 py-4 bg-gradient-to-r from-gray-600 to-gray-700 hover:from-gray-700 hover:to-gray-800 text-white text-base font-bold rounded-xl shadow-lg hover:shadow-xl transform hover:-translate-y-1 transition-all duration-200"
              >
                <span class="text-xl mr-3">📚</span>
                Documentation Hub
                <svg
                  class="w-5 h-5 ml-2 group-hover:translate-x-1 transition-transform"
                  fill="none"
                  stroke="currentColor"
                  viewBox="0 0 24 24"
                >
                  <path
                    stroke-linecap="round"
                    stroke-linejoin="round"
                    stroke-width="2"
                    d="M13 7l5 5m0 0l-5 5m5-5H6"
                  >
                  </path>
                </svg>
              </.link>
            </div>
          </div>
        </div>
        
    <!-- System Status Cards -->
        <div class="mb-12">
          <div class="text-center mb-8">
            <h2 class="text-3xl sm:text-4xl font-black text-gray-900 dark:text-white mb-3">
              System Status
            </h2>
            <p class="text-lg text-gray-600 dark:text-gray-400">
              Real-time metrics and system health indicators
            </p>
          </div>
          <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-6">
            <.status_card
              title="Agents Online"
              value={@system_stats.agents_online}
              icon="🤖"
              color="blue"
              navigate="/chat"
            />
            <.status_card
              title="Messages Today"
              value={@system_stats.messages_today}
              icon="💬"
              color="green"
              navigate="/chat"
            />
            <.status_card
              title="Active Channels"
              value={@system_stats.channels_active}
              icon="📡"
              color="purple"
              navigate="/chat"
            />
            <.status_card
              title="System Uptime"
              value={@system_stats.uptime}
              icon="⏱️"
              color="gray"
              navigate="/blackboard"
            />
          </div>
        </div>

        <div class="grid grid-cols-1 xl:grid-cols-3 gap-8">
          <!-- Feature Cards -->
          <div class="xl:col-span-2">
            <div class="text-center mb-8">
              <h2 class="text-3xl sm:text-4xl font-black text-gray-900 dark:text-white mb-3">
                System Features
              </h2>
              <p class="text-lg text-gray-600 dark:text-gray-400">
                Explore all available system capabilities and tools
              </p>
            </div>
            <div class="grid grid-cols-1 lg:grid-cols-2 gap-6">
              <.feature_card :for={card <- @feature_cards} {card} />
            </div>
          </div>
          
    <!-- Recent Activity -->
          <div class="xl:col-span-1">
            <div class="text-center mb-8">
              <h2 class="text-3xl sm:text-4xl font-black text-gray-900 dark:text-white mb-3">
                Recent Activity
              </h2>
              <p class="text-lg text-gray-600 dark:text-gray-400">
                Latest messages and system events
              </p>
            </div>
            <div class="bg-white dark:bg-gray-800 rounded-xl shadow-sm border border-gray-200 dark:border-gray-700 p-8 h-fit">
              <%= if @recent_messages == [] do %>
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
                        d="M8 12h.01M12 12h.01M16 12h.01M21 12c0 4.418-4.03 8-9 8a9.863 9.863 0 01-4.255-.949L3 20l1.395-3.72C3.512 15.042 3 13.574 3 12c0-4.418 4.03-8 9-8s9 3.582 9 8z"
                      >
                      </path>
                    </svg>
                  </div>
                  <p class="text-gray-500 dark:text-gray-400 font-medium">No recent messages</p>
                  <p class="text-gray-400 dark:text-gray-500 text-sm mt-1">
                    Activity will appear here when users start chatting
                  </p>
                </div>
              <% else %>
                <div class="space-y-4">
                  <%= for message <- @recent_messages do %>
                    <div class="group p-4 rounded-lg bg-gray-50 dark:bg-gray-700/50 border border-gray-100 dark:border-gray-600 hover:bg-gray-100 dark:hover:bg-gray-700 transition-colors">
                      <div class="flex items-start space-x-3">
                        <div class={[
                          "w-10 h-10 rounded-full flex items-center justify-center text-sm font-bold text-white shadow-sm",
                          if String.starts_with?(message.sender, "agent-") do
                            "bg-gradient-to-br from-blue-500 to-blue-600"
                          else
                            "bg-gradient-to-br from-green-500 to-green-600"
                          end
                        ]}>
                          {String.first(String.upcase(message.sender))}
                        </div>
                        <div class="flex-1 min-w-0">
                          <div class="flex items-center justify-between mb-1">
                            <p class="text-sm font-bold text-gray-900 dark:text-white truncate">
                              {message.sender}
                            </p>
                            <p class="text-xs text-gray-500 dark:text-gray-400 font-mono bg-white dark:bg-gray-600 px-2 py-1 rounded">
                              {Calendar.strftime(message.timestamp, "%H:%M")}
                            </p>
                          </div>
                          <p class="text-sm text-gray-700 dark:text-gray-300 leading-relaxed line-clamp-2">
                            {message.content}
                          </p>
                          <p class="text-xs text-gray-500 dark:text-gray-400 mt-2 flex items-center">
                            <span class="w-2 h-2 bg-blue-400 rounded-full mr-2"></span>
                            {message.channel}
                          </p>
                        </div>
                      </div>
                    </div>
                  <% end %>
                </div>
              <% end %>

              <div class="mt-6 pt-6 border-t border-gray-200 dark:border-gray-700">
                <.link
                  navigate="/chat"
                  class="group inline-flex items-center justify-center w-full px-4 py-3 bg-gradient-to-r from-blue-50 to-blue-100 dark:from-blue-900/30 dark:to-blue-800/30 text-blue-700 dark:text-blue-300 hover:from-blue-100 hover:to-blue-200 dark:hover:from-blue-800/40 dark:hover:to-blue-700/40 rounded-lg font-semibold transition-all duration-200 border border-blue-200 dark:border-blue-700"
                >
                  View all messages in chat
                  <svg
                    class="w-4 h-4 ml-2 group-hover:translate-x-1 transition-transform"
                    fill="none"
                    stroke="currentColor"
                    viewBox="0 0 24 24"
                  >
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M13 7l5 5m0 0l-5 5m5-5H6"
                    >
                    </path>
                  </svg>
                </.link>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # Helper components

  attr :title, :string, required: true
  attr :value, :any, required: true
  attr :icon, :string, required: true
  attr :color, :string, default: "gray"
  attr :navigate, :string, default: nil

  def status_card(assigns) do
    ~H"""
    <div class={[
      "bg-white dark:bg-gray-800 rounded-xl shadow-sm border border-gray-200 dark:border-gray-700 transition-all duration-200 group",
      @navigate && "hover:shadow-lg hover:-translate-y-1 cursor-pointer"
    ]}>
      <.link :if={@navigate} navigate={@navigate} class="block p-8">
        <div class="text-center">
          <h3 class="text-xl font-black text-gray-900 dark:text-white mb-4 uppercase tracking-wide">
            {@title}
          </h3>
          <div class="text-6xl font-black text-gray-900 dark:text-white mb-6 font-sans">
            {@value}
          </div>
          <div
            class={[
              "w-4/5 mx-auto rounded-lg flex items-center justify-center transition-all duration-200 group-hover:scale-110 group-hover:border-4 group-hover:shadow-lg border-2 flex-shrink-0",
              @color == "blue" &&
                "border-blue-600 text-blue-600 dark:border-blue-400 dark:text-blue-400 group-hover:shadow-blue-500/50",
              @color == "green" &&
                "border-green-600 text-green-600 dark:border-green-400 dark:text-green-400 group-hover:shadow-green-500/50",
              @color == "purple" &&
                "border-purple-600 text-purple-600 dark:border-purple-400 dark:text-purple-400 group-hover:shadow-purple-500/50",
              @color == "gray" &&
                "border-gray-600 text-gray-600 dark:border-gray-400 dark:text-gray-400 group-hover:shadow-gray-500/50"
            ]}
            style="aspect-ratio: 1/1; font-size: 6rem;"
          >
            {@icon}
          </div>
        </div>
      </.link>

      <div :if={!@navigate} class="p-8">
        <div class="text-center">
          <h3 class="text-xl font-black text-gray-900 dark:text-white mb-4 uppercase tracking-wide">
            {@title}
          </h3>
          <div class="text-6xl font-black text-gray-900 dark:text-white mb-6 font-sans">
            {@value}
          </div>
          <div
            class={[
              "w-4/5 mx-auto rounded-lg flex items-center justify-center transition-all duration-200 hover:border-4 hover:shadow-lg border-2 flex-shrink-0",
              @color == "blue" &&
                "border-blue-600 text-blue-600 dark:border-blue-400 dark:text-blue-400 hover:shadow-blue-500/50",
              @color == "green" &&
                "border-green-600 text-green-600 dark:border-green-400 dark:text-green-400 hover:shadow-green-500/50",
              @color == "purple" &&
                "border-purple-600 text-purple-600 dark:border-purple-400 dark:text-purple-400 hover:shadow-purple-500/50",
              @color == "gray" &&
                "border-gray-600 text-gray-600 dark:border-gray-400 dark:text-gray-400 hover:shadow-gray-500/50"
            ]}
            style="aspect-ratio: 1/1; font-size: 6rem;"
          >
            {@icon}
          </div>
        </div>
      </div>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :icon, :string, required: true
  attr :status, :string, required: true
  attr :navigate, :string, required: true
  attr :stats, :string, required: true
  attr :color, :string, default: "gray"

  def feature_card(assigns) do
    ~H"""
    <.link
      navigate={@navigate}
      class="block bg-white dark:bg-gray-800 rounded-xl shadow-sm border border-gray-200 dark:border-gray-700 p-6 hover:shadow-lg hover:-translate-y-1 transition-all duration-200 group"
    >
      <div class="flex items-center justify-between mb-6">
        <div class={[
          "w-16 h-16 rounded-2xl flex items-center justify-center text-3xl group-hover:scale-110 transition-all duration-200",
          @color == "blue" && "bg-blue-50 text-blue-600 dark:bg-blue-900/30 dark:text-blue-400",
          @color == "green" && "bg-green-50 text-green-600 dark:bg-green-900/30 dark:text-green-400",
          @color == "emerald" &&
            "bg-emerald-50 text-emerald-600 dark:bg-emerald-900/30 dark:text-emerald-400",
          @color == "yellow" &&
            "bg-yellow-50 text-yellow-600 dark:bg-yellow-900/30 dark:text-yellow-400",
          @color == "purple" &&
            "bg-purple-50 text-purple-600 dark:bg-purple-900/30 dark:text-purple-400",
          @color == "gray" && "bg-gray-50 text-gray-600 dark:bg-gray-700 dark:text-gray-400"
        ]}>
          {@icon}
        </div>
        <div class={[
          "px-3 py-1.5 rounded-full text-xs font-semibold uppercase tracking-wide transition-colors duration-200",
          @status == "active" &&
            "bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400 group-hover:bg-green-200 dark:group-hover:bg-green-900/50",
          @status == "healthy" &&
            "bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400 group-hover:bg-green-200 dark:group-hover:bg-green-900/50",
          @status == "analyzing" &&
            "bg-yellow-100 text-yellow-700 dark:bg-yellow-900/30 dark:text-yellow-400 group-hover:bg-yellow-200 dark:group-hover:bg-yellow-900/50",
          @status == "documented" &&
            "bg-purple-100 text-purple-700 dark:bg-purple-900/30 dark:text-purple-400 group-hover:bg-purple-200 dark:group-hover:bg-purple-900/50",
          @status == "ready" &&
            "bg-blue-100 text-blue-700 dark:bg-blue-900/30 dark:text-blue-400 group-hover:bg-blue-200 dark:group-hover:bg-blue-900/50"
        ]}>
          {@status}
        </div>
      </div>

      <div class="space-y-3">
        <h3 class="text-xl font-bold text-gray-900 dark:text-white group-hover:text-blue-600 dark:group-hover:text-blue-400 transition-colors duration-200">
          {@title}
        </h3>

        <p class="text-gray-600 dark:text-gray-400 text-sm leading-relaxed">
          {@description}
        </p>

        <div class="flex items-center justify-between pt-2">
          <p class="text-sm font-medium text-gray-900 dark:text-white">
            {@stats}
          </p>
          <svg
            class="w-5 h-5 text-gray-400 group-hover:text-blue-600 dark:group-hover:text-blue-400 group-hover:translate-x-1 transition-all duration-200"
            fill="none"
            stroke="currentColor"
            viewBox="0 0 24 24"
          >
            <path
              stroke-linecap="round"
              stroke-linejoin="round"
              stroke-width="2"
              d="M13 7l5 5m0 0l-5 5m5-5H6"
            >
            </path>
          </svg>
        </div>
      </div>
    </.link>
    """
  end
end
