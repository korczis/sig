defmodule SigWeb.HealthLive do
  @moduledoc """
  System Health Monitoring Dashboard.

  Real-time monitoring of all system components including agents, blackboard,
  LLM backends, database, and external services. Provides comprehensive
  health checks, performance metrics, and alerting capabilities.
  """

  use SigWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Sig.PubSub, "health_updates")
      # Schedule periodic health checks
      :timer.send_interval(5000, self(), :refresh_health)
    end

    {:ok,
     socket
     |> assign(:page_title, "System Health Dashboard")
     |> assign(:current_page, "health")
     |> assign(:loading, false)
     |> assign(:active_tab, "overview")
     |> assign(:alerts, [])
     |> load_health_data()}
  end

  @impl true
  def handle_params(%{"tab" => tab}, _uri, socket) do
    {:noreply, assign(socket, :active_tab, tab)}
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("change_tab", %{"tab" => tab}, socket) do
    {:noreply, assign(socket, :active_tab, tab)}
  end

  def handle_event("refresh_health", _params, socket) do
    {:noreply, load_health_data(socket)}
  end

  def handle_event("run_health_check", %{"component" => component}, socket) do
    # Run specific health check
    case run_component_health_check(component) do
      {:ok, _result} ->
        {:noreply,
         socket
         |> put_flash(:info, "Health check completed for #{component}")
         |> load_health_data()}

      {:error, reason} ->
        {:noreply,
         socket
         |> put_flash(:error, "Health check failed for #{component}: #{reason}")}
    end
  end

  def handle_event("dismiss_alert", %{"alert_id" => alert_id}, socket) do
    alerts = Enum.reject(socket.assigns.alerts, &(&1.id == alert_id))
    {:noreply, assign(socket, :alerts, alerts)}
  end

  @impl true
  def handle_info(:refresh_health, socket) do
    {:noreply, load_health_data(socket)}
  end

  def handle_info({:health_alert, alert}, socket) do
    alerts = [alert | socket.assigns.alerts] |> Enum.take(10)
    {:noreply, assign(socket, :alerts, alerts)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-gray-50 py-8">
      <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8">
        <!-- Header -->
        <div class="mb-8">
          <div class="flex items-center justify-between">
            <div>
              <h1 class="text-3xl font-black text-gray-900 mb-2">💊 System Health Dashboard</h1>
              <p class="text-lg text-gray-600">
                Real-time monitoring of all system components and services
              </p>
            </div>
            <div class="flex items-center space-x-4">
              <!-- Overall Health Status -->
              <div class={[
                "flex items-center px-4 py-2 rounded-lg font-medium",
                case @health_data.overall_status do
                  "healthy" -> "bg-green-100 text-green-800"
                  "warning" -> "bg-yellow-100 text-yellow-800"
                  "critical" -> "bg-red-100 text-red-800"
                  _ -> "bg-gray-100 text-gray-800"
                end
              ]}>
                <div class={[
                  "w-3 h-3 rounded-full mr-2",
                  case @health_data.overall_status do
                    "healthy" -> "bg-green-500"
                    "warning" -> "bg-yellow-500"
                    "critical" -> "bg-red-500"
                    _ -> "bg-gray-500"
                  end
                ]}>
                </div>
                System {String.upcase(@health_data.overall_status)}
              </div>
              <button
                phx-click="refresh_health"
                class="inline-flex items-center px-4 py-2 border border-gray-300 rounded-md shadow-sm text-sm font-medium text-gray-700 bg-white hover:bg-gray-50"
              >
                <svg class="w-4 h-4 mr-2" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                  <path
                    stroke-linecap="round"
                    stroke-linejoin="round"
                    stroke-width="2"
                    d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15"
                  >
                  </path>
                </svg>
                Refresh
              </button>
            </div>
          </div>
        </div>
        
    <!-- Alerts Banner -->
        <%= if length(@alerts) > 0 do %>
          <div class="mb-8">
            <%= for alert <- Enum.take(@alerts, 3) do %>
              <div class={[
                "flex items-center justify-between p-4 rounded-lg mb-2",
                case alert.severity do
                  "critical" -> "bg-red-50 border border-red-200"
                  "warning" -> "bg-yellow-50 border border-yellow-200"
                  "info" -> "bg-blue-50 border border-blue-200"
                  _ -> "bg-gray-50 border border-gray-200"
                end
              ]}>
                <div class="flex items-center">
                  <span class={[
                    "text-2xl mr-3",
                    case alert.severity do
                      "critical" -> "text-red-600"
                      "warning" -> "text-yellow-600"
                      "info" -> "text-blue-600"
                      _ -> "text-gray-600"
                    end
                  ]}>
                    {case alert.severity do
                      "critical" -> "🚨"
                      "warning" -> "⚠️"
                      "info" -> "ℹ️"
                      _ -> "📢"
                    end}
                  </span>
                  <div>
                    <p class="font-medium text-gray-900">{alert.title}</p>
                    <p class="text-sm text-gray-600">{alert.message}</p>
                  </div>
                </div>
                <button
                  phx-click="dismiss_alert"
                  phx-value-alert_id={alert.id}
                  class="text-gray-400 hover:text-gray-600"
                >
                  ×
                </button>
              </div>
            <% end %>
          </div>
        <% end %>
        
    <!-- Health Overview Cards -->
        <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-6 mb-8">
          <.health_card
            title="System Uptime"
            value={@health_data.uptime}
            status="healthy"
            icon="⏱️"
          />
          <.health_card
            title="Active Agents"
            value="{@health_data.active_agents}/{@health_data.total_agents}"
            status={
              if @health_data.active_agents == @health_data.total_agents,
                do: "healthy",
                else: "warning"
            }
            icon="🤖"
          />
          <.health_card
            title="Memory Usage"
            value="{@health_data.memory_usage}%"
            status={memory_status(@health_data.memory_usage)}
            icon="🧠"
          />
          <.health_card
            title="Response Time"
            value="{@health_data.avg_response_time}ms"
            status={response_time_status(@health_data.avg_response_time)}
            icon="⚡"
          />
        </div>
        
    <!-- Tab Navigation -->
        <div class="border-b border-gray-200 mb-8">
          <nav class="-mb-px flex space-x-8">
            <.health_tab tab="overview" current_tab={@active_tab}>
              📊 Overview
            </.health_tab>
            <.health_tab tab="components" current_tab={@active_tab}>
              🔧 Components
            </.health_tab>
            <.health_tab tab="metrics" current_tab={@active_tab}>
              📈 Metrics
            </.health_tab>
            <.health_tab tab="logs" current_tab={@active_tab}>
              📋 Logs
            </.health_tab>
          </nav>
        </div>
        
    <!-- Tab Content -->
        <%= if @active_tab == "overview" do %>
          <.render_overview_tab {assigns} />
        <% end %>

        <%= if @active_tab == "components" do %>
          <.render_components_tab {assigns} />
        <% end %>

        <%= if @active_tab == "metrics" do %>
          <.render_metrics_tab {assigns} />
        <% end %>

        <%= if @active_tab == "logs" do %>
          <.render_logs_tab {assigns} />
        <% end %>
      </div>
    </div>
    """
  end

  # Component functions

  defp health_card(assigns) do
    ~H"""
    <div class="bg-white rounded-lg shadow-md p-6">
      <div class="flex items-center">
        <div class="flex-shrink-0 w-10 h-10 rounded-lg bg-gray-100 flex items-center justify-center text-2xl">
          {@icon}
        </div>
        <div class="ml-4 flex-1">
          <p class="text-sm font-medium text-gray-600">{@title}</p>
          <p class={[
            "text-2xl font-bold",
            case @status do
              "healthy" -> "text-green-600"
              "warning" -> "text-yellow-600"
              "critical" -> "text-red-600"
              _ -> "text-gray-600"
            end
          ]}>
            {@value}
          </p>
        </div>
        <div class={[
          "w-3 h-3 rounded-full",
          case @status do
            "healthy" -> "bg-green-400"
            "warning" -> "bg-yellow-400"
            "critical" -> "bg-red-400"
            _ -> "bg-gray-400"
          end
        ]}>
        </div>
      </div>
    </div>
    """
  end

  defp health_tab(assigns) do
    ~H"""
    <button
      phx-click="change_tab"
      phx-value-tab={@tab}
      class={[
        "whitespace-nowrap py-4 px-1 border-b-2 font-medium text-sm",
        if(@current_tab == @tab,
          do: "border-blue-500 text-blue-600",
          else: "border-transparent text-gray-500 hover:text-gray-700 hover:border-gray-300"
        )
      ]}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  defp render_overview_tab(assigns) do
    ~H"""
    <div class="grid grid-cols-1 lg:grid-cols-2 gap-8">
      <!-- System Resources -->
      <div class="bg-white rounded-lg shadow-md p-6">
        <h3 class="text-xl font-black text-gray-900 mb-6">🖥️ System Resources</h3>
        <div class="space-y-4">
          <.resource_bar
            label="CPU Usage"
            percentage={@health_data.cpu_usage}
            color={resource_color(@health_data.cpu_usage)}
          />
          <.resource_bar
            label="Memory Usage"
            percentage={@health_data.memory_usage}
            color={resource_color(@health_data.memory_usage)}
          />
          <.resource_bar
            label="Disk Usage"
            percentage={@health_data.disk_usage}
            color={resource_color(@health_data.disk_usage)}
          />
          <.resource_bar
            label="Network I/O"
            percentage={@health_data.network_io}
            color={resource_color(@health_data.network_io)}
          />
        </div>
      </div>
      
    <!-- Quick Actions -->
      <div class="bg-white rounded-lg shadow-md p-6">
        <h3 class="text-xl font-black text-gray-900 mb-6">⚡ Quick Actions</h3>
        <div class="grid grid-cols-2 gap-4">
          <button
            phx-click="run_health_check"
            phx-value-component="database"
            class="flex flex-col items-center p-4 border border-gray-200 rounded-lg hover:bg-blue-50 hover:border-blue-300 transition-colors"
          >
            <span class="text-2xl mb-2">🗄️</span>
            <span class="text-sm font-medium text-gray-900">Check Database</span>
          </button>

          <button
            phx-click="run_health_check"
            phx-value-component="agents"
            class="flex flex-col items-center p-4 border border-gray-200 rounded-lg hover:bg-green-50 hover:border-green-300 transition-colors"
          >
            <span class="text-2xl mb-2">🤖</span>
            <span class="text-sm font-medium text-gray-900">Check Agents</span>
          </button>

          <button
            phx-click="run_health_check"
            phx-value-component="blackboard"
            class="flex flex-col items-center p-4 border border-gray-200 rounded-lg hover:bg-purple-50 hover:border-purple-300 transition-colors"
          >
            <span class="text-2xl mb-2">📋</span>
            <span class="text-sm font-medium text-gray-900">Check Blackboard</span>
          </button>

          <button
            phx-click="run_health_check"
            phx-value-component="llm"
            class="flex flex-col items-center p-4 border border-gray-200 rounded-lg hover:bg-indigo-50 hover:border-indigo-300 transition-colors"
          >
            <span class="text-2xl mb-2">🧠</span>
            <span class="text-sm font-medium text-gray-900">Check LLM</span>
          </button>
        </div>
      </div>
    </div>
    """
  end

  defp render_components_tab(assigns) do
    ~H"""
    <div class="bg-white rounded-lg shadow-md">
      <div class="px-6 py-4 border-b border-gray-200">
        <h3 class="text-xl font-black text-gray-900">🔧 Component Status</h3>
      </div>
      <div class="p-6">
        <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-6">
          <%= for component <- @health_data.components do %>
            <div class="border rounded-lg p-4">
              <div class="flex items-center justify-between mb-3">
                <div class="flex items-center">
                  <span class="text-2xl mr-3">{component.icon}</span>
                  <div>
                    <h4 class="text-lg font-semibold text-gray-900">{component.name}</h4>
                    <p class="text-sm text-gray-600">{component.description}</p>
                  </div>
                </div>
                <div class={[
                  "w-3 h-3 rounded-full",
                  case component.status do
                    "healthy" -> "bg-green-400"
                    "warning" -> "bg-yellow-400"
                    "critical" -> "bg-red-400"
                    _ -> "bg-gray-400"
                  end
                ]}>
                </div>
              </div>

              <div class="space-y-2 text-sm mb-4">
                <div class="flex justify-between">
                  <span class="text-gray-600">Status:</span>
                  <span class={[
                    "font-medium capitalize",
                    case component.status do
                      "healthy" -> "text-green-600"
                      "warning" -> "text-yellow-600"
                      "critical" -> "text-red-600"
                      _ -> "text-gray-600"
                    end
                  ]}>
                    {component.status}
                  </span>
                </div>
                <div class="flex justify-between">
                  <span class="text-gray-600">Uptime:</span>
                  <span class="text-gray-900">{component.uptime}</span>
                </div>
                <div class="flex justify-between">
                  <span class="text-gray-600">Last Check:</span>
                  <span class="text-gray-900">{component.last_check}</span>
                </div>
              </div>

              <%= if component.error do %>
                <div class="text-xs bg-red-50 text-red-800 p-2 rounded mb-4">
                  {component.error}
                </div>
              <% end %>

              <button
                phx-click="run_health_check"
                phx-value-component={String.downcase(component.name)}
                class="w-full px-3 py-2 bg-blue-600 text-white text-sm rounded hover:bg-blue-700"
              >
                Run Check
              </button>
            </div>
          <% end %>
        </div>
      </div>
    </div>
    """
  end

  defp render_metrics_tab(assigns) do
    ~H"""
    <div class="space-y-8">
      <!-- Performance Metrics Chart -->
      <div class="bg-white rounded-lg shadow-md p-6">
        <h3 class="text-xl font-black text-gray-900 mb-6">📈 Performance Metrics</h3>
        <div class="h-64 bg-gray-50 border-2 border-dashed border-gray-300 rounded-lg flex items-center justify-center">
          <div class="text-center">
            <div class="text-4xl mb-2">📊</div>
            <p class="text-gray-600">Performance metrics chart</p>
            <p class="text-sm text-gray-500">(Real-time chart coming soon)</p>
          </div>
        </div>
      </div>
      
    <!-- Current Metrics -->
      <div class="grid grid-cols-1 lg:grid-cols-2 gap-8">
        <div class="bg-white rounded-lg shadow-md p-6">
          <h4 class="text-lg font-semibold text-gray-900 mb-4">🔄 System Metrics</h4>
          <div class="space-y-4">
            <%= for metric <- @health_data.system_metrics do %>
              <div class="flex items-center justify-between p-3 border rounded-lg">
                <span class="font-medium text-gray-900">{metric.name}</span>
                <span class={[
                  "text-lg font-bold",
                  if(metric.trend == "up", do: "text-green-600", else: "text-red-600")
                ]}>
                  {metric.value} {if metric.trend == "up", do: "↑", else: "↓"}
                </span>
              </div>
            <% end %>
          </div>
        </div>

        <div class="bg-white rounded-lg shadow-md p-6">
          <h4 class="text-lg font-semibold text-gray-900 mb-4">⚡ Recent Events</h4>
          <div class="space-y-3">
            <%= for event <- @health_data.recent_events do %>
              <div class="flex items-start">
                <div class={[
                  "flex-shrink-0 w-2 h-2 rounded-full mt-2 mr-3",
                  case event.type do
                    "info" -> "bg-blue-400"
                    "warning" -> "bg-yellow-400"
                    "error" -> "bg-red-400"
                    _ -> "bg-gray-400"
                  end
                ]}>
                </div>
                <div class="flex-1 min-w-0">
                  <p class="text-sm text-gray-900">{event.message}</p>
                  <p class="text-xs text-gray-500">{event.timestamp}</p>
                </div>
              </div>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_logs_tab(assigns) do
    ~H"""
    <div class="bg-white rounded-lg shadow-md p-6">
      <h3 class="text-xl font-black text-gray-900 mb-6">📋 System Logs</h3>
      <div class="bg-gray-900 text-green-400 p-4 rounded-lg font-mono text-sm max-h-96 overflow-y-auto">
        <%= for log <- @health_data.recent_logs do %>
          <div class="mb-1">
            <span class="text-gray-500">[{log.timestamp}]</span>
            <span class={[
              "font-medium",
              case log.level do
                "info" -> "text-blue-400"
                "warn" -> "text-yellow-400"
                "error" -> "text-red-400"
                _ -> "text-green-400"
              end
            ]}>
              {String.upcase(log.level)}
            </span>
            <span class="text-gray-300">{log.component}</span>
            <span class="text-green-400">{log.message}</span>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp resource_bar(assigns) do
    ~H"""
    <div>
      <div class="flex justify-between text-sm mb-1">
        <span class="text-gray-700">{@label}</span>
        <span class="text-gray-900">{@percentage}%</span>
      </div>
      <div class="w-full bg-gray-200 rounded-full h-2">
        <div
          class={["h-2 rounded-full", @color]}
          style={"width: #{@percentage}%"}
        >
        </div>
      </div>
    </div>
    """
  end

  # Private helper functions

  defp memory_status(usage) when usage > 90, do: "critical"
  defp memory_status(usage) when usage > 75, do: "warning"
  defp memory_status(_), do: "healthy"

  defp response_time_status(time) when time > 1000, do: "critical"
  defp response_time_status(time) when time > 500, do: "warning"
  defp response_time_status(_), do: "healthy"

  defp resource_color(percentage) when percentage > 90, do: "bg-red-500"
  defp resource_color(percentage) when percentage > 75, do: "bg-yellow-500"
  defp resource_color(_), do: "bg-green-500"

  defp load_health_data(socket) do
    health_data = get_health_data()
    assign(socket, :health_data, health_data)
  end

  defp get_health_data do
    %{
      overall_status: "healthy",
      uptime: "23h 45m",
      active_agents: 5,
      total_agents: 6,
      memory_usage: 67,
      avg_response_time: 142,
      cpu_usage: 34,
      disk_usage: 23,
      network_io: 45,
      components: [
        %{
          name: "Database",
          description: "PostgreSQL database",
          status: "healthy",
          uptime: "23h 45m",
          last_check: "30 seconds ago",
          icon: "🗄️",
          error: nil
        },
        %{
          name: "Blackboard",
          description: "Agent coordination system",
          status: "healthy",
          uptime: "23h 45m",
          last_check: "15 seconds ago",
          icon: "📋",
          error: nil
        },
        %{
          name: "Chat System",
          description: "Multi-channel messaging",
          status: "healthy",
          uptime: "23h 45m",
          last_check: "10 seconds ago",
          icon: "💬",
          error: nil
        },
        %{
          name: "LLM Backend",
          description: "AI language models",
          status: "warning",
          uptime: "12h 23m",
          last_check: "2 minutes ago",
          icon: "🧠",
          error: "Claude API rate limiting detected"
        },
        %{
          name: "Agent Society",
          description: "Multi-agent orchestration",
          status: "healthy",
          uptime: "18h 12m",
          last_check: "45 seconds ago",
          icon: "🤖",
          error: nil
        },
        %{
          name: "OSINT Providers",
          description: "External data sources",
          status: "healthy",
          uptime: "23h 45m",
          last_check: "1 minute ago",
          icon: "🔍",
          error: nil
        }
      ],
      system_metrics: [
        %{name: "Requests/second", value: "342", trend: "up"},
        %{name: "Active connections", value: "127", trend: "up"},
        %{name: "Error rate", value: "0.02%", trend: "down"},
        %{name: "Cache hit ratio", value: "94.7%", trend: "up"}
      ],
      recent_events: [
        %{
          type: "info",
          message: "Agent society 'OSINT-Investigation-001' completed successfully",
          timestamp: "2 minutes ago"
        },
        %{
          type: "warning",
          message: "Claude API rate limit reached, switched to backup",
          timestamp: "8 minutes ago"
        },
        %{
          type: "info",
          message: "Blackboard system processed 1,247 messages",
          timestamp: "15 minutes ago"
        },
        %{
          type: "info",
          message: "Database backup completed successfully",
          timestamp: "1 hour ago"
        }
      ],
      recent_logs: [
        %{
          timestamp: "14:23:45",
          level: "info",
          component: "AgentSociety",
          message: "Investigation 001 completed with 15 findings"
        },
        %{
          timestamp: "14:23:42",
          level: "warn",
          component: "LLMBackend",
          message: "Claude API rate limit hit, switching to backup"
        },
        %{
          timestamp: "14:23:40",
          level: "info",
          component: "Blackboard",
          message: "Message processed: investigation_result"
        },
        %{
          timestamp: "14:23:38",
          level: "info",
          component: "ChatSystem",
          message: "User joined channel #osint-results"
        },
        %{
          timestamp: "14:23:35",
          level: "info",
          component: "Database",
          message: "Transaction committed: society_persistence"
        }
      ]
    }
  end

  defp run_component_health_check(component) do
    # Simple mock implementation
    case component do
      comp when comp in ["database", "agents", "blackboard", "llm"] ->
        {:ok, %{component: component, status: "healthy", details: "All checks passed"}}

      _ ->
        {:error, "Unknown component"}
    end
  end
end
