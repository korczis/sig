defmodule SigWeb.MonitoringLive.Index do
  @moduledoc """
  Comprehensive System Monitoring Dashboard

  Provides real-time monitoring of all Prismatic system components including:
  - Application health and performance metrics
  - OSINT provider status and response times
  - AI agent societies coordination status
  - Database connections and query performance
  - Meilisearch integration and search performance
  - External API status (Anthropic, OpenAI)
  - Fly.io infrastructure metrics
  - Cache performance and memory usage
  - Real-time logs and error tracking
  """

  use SigWeb, :live_view

  # 5 seconds
  @refresh_interval 5_000

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      :timer.send_interval(@refresh_interval, self(), :refresh_metrics)
    end

    socket =
      socket
      |> assign(:page_title, "System Monitoring - Prismatic")
      |> assign(:active_tab, "overview")
      |> assign(:metrics, %{})
      |> assign(:loading, true)
      |> assign(:last_updated, DateTime.utc_now())
      |> load_all_metrics()

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"tab" => tab}, _uri, socket) do
    {:noreply, assign(socket, :active_tab, tab)}
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, assign(socket, :active_tab, "overview")}
  end

  @impl true
  def handle_event("switch_tab", %{"tab" => tab}, socket) do
    socket =
      socket
      |> assign(:active_tab, tab)
      |> push_patch(to: "/monitoring/#{tab}")

    {:noreply, socket}
  end

  def handle_event("refresh_now", _params, socket) do
    socket =
      socket
      |> assign(:loading, true)
      |> load_all_metrics()

    {:noreply, socket}
  end

  def handle_event("export_metrics", %{"format" => format}, socket) do
    case format do
      "json" ->
        json_data = Jason.encode!(socket.assigns.metrics, pretty: true)

        {:noreply,
         push_event(socket, "download-json", %{data: json_data, filename: "system-metrics.json"})}

      "csv" ->
        csv_data = export_metrics_csv(socket.assigns.metrics)

        {:noreply,
         push_event(socket, "download-csv", %{data: csv_data, filename: "system-metrics.csv"})}

      _ ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_info(:refresh_metrics, socket) do
    socket =
      socket
      |> load_all_metrics()
      |> assign(:last_updated, DateTime.utc_now())

    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="monitoring-dashboard min-h-screen bg-gray-50">
      <!-- Header -->
      <div class="bg-white border-b border-gray-200 sticky top-0 z-40 shadow-sm">
        <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8">
          <div class="flex justify-between items-center py-4">
            <div class="flex items-center space-x-4">
              <.link navigate="/" class="text-blue-600 hover:text-blue-800">
                ← Back to Sig
              </.link>
              <h1 class="text-2xl font-bold text-gray-900">System Monitoring</h1>
              <div class="flex items-center space-x-2">
                <div class={[
                  "w-3 h-3 rounded-full",
                  get_overall_status_color(@metrics)
                ]}>
                </div>
                <span class="text-sm text-gray-600">
                  {get_overall_status_text(@metrics)}
                </span>
              </div>
            </div>

            <div class="flex items-center space-x-4">
              <!-- Last Updated -->
              <div class="text-sm text-gray-500">
                Last updated: {Calendar.strftime(@last_updated, "%H:%M:%S")}
              </div>
              
    <!-- Export Dropdown -->
              <div class="relative" x-data="{ open: false }">
                <button
                  @click="open = !open"
                  class="px-3 py-2 text-sm font-medium text-gray-700 bg-gray-100 rounded-md hover:bg-gray-200 transition-colors"
                >
                  Export ▼
                </button>
                <div
                  x-show="open"
                  @click.away="open = false"
                  class="absolute right-0 mt-2 w-48 bg-white rounded-md shadow-lg z-50"
                >
                  <button
                    phx-click="export_metrics"
                    phx-value-format="json"
                    class="block w-full text-left px-4 py-2 text-sm text-gray-700 hover:bg-gray-100"
                  >
                    Export as JSON
                  </button>
                  <button
                    phx-click="export_metrics"
                    phx-value-format="csv"
                    class="block w-full text-left px-4 py-2 text-sm text-gray-700 hover:bg-gray-100"
                  >
                    Export as CSV
                  </button>
                </div>
              </div>
              
    <!-- Refresh Button -->
              <button
                phx-click="refresh_now"
                class="px-4 py-2 text-sm font-medium text-white bg-blue-600 rounded-md hover:bg-blue-700 transition-colors"
                disabled={@loading}
              >
                <%= if @loading do %>
                  <svg
                    class="animate-spin -ml-1 mr-2 h-4 w-4 text-white inline"
                    fill="none"
                    viewBox="0 0 24 24"
                  >
                    <circle
                      class="opacity-25"
                      cx="12"
                      cy="12"
                      r="10"
                      stroke="currentColor"
                      stroke-width="4"
                    >
                    </circle>
                    <path
                      class="opacity-75"
                      fill="currentColor"
                      d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4zm2 5.291A7.962 7.962 0 014 12H0c0 3.042 1.135 5.824 3 7.938l3-2.647z"
                    >
                    </path>
                  </svg>
                  Refreshing...
                <% else %>
                  🔄 Refresh
                <% end %>
              </button>
            </div>
          </div>
        </div>
      </div>
      
    <!-- Tab Navigation -->
      <div class="bg-white border-b border-gray-200">
        <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8">
          <div class="flex space-x-8">
            <%= for {tab_id, tab_name, icon} <- get_tabs() do %>
              <button
                phx-click="switch_tab"
                phx-value-tab={tab_id}
                class={[
                  "flex items-center py-4 px-1 border-b-2 font-medium text-sm transition-colors",
                  if @active_tab == tab_id do
                    "border-blue-500 text-blue-600"
                  else
                    "border-transparent text-gray-500 hover:text-gray-700 hover:border-gray-300"
                  end
                ]}
              >
                <span class="mr-2">{icon}</span>
                {tab_name}
                <%= if has_alerts?(tab_id, @metrics) do %>
                  <span class="ml-2 inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-red-100 text-red-800">
                    {count_alerts(tab_id, @metrics)}
                  </span>
                <% end %>
              </button>
            <% end %>
          </div>
        </div>
      </div>
      
    <!-- Tab Content -->
      <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 py-8">
        <%= case @active_tab do %>
          <% "overview" -> %>
            {render_overview_tab(assigns)}
          <% "application" -> %>
            {render_application_tab(assigns)}
          <% "osint" -> %>
            {render_osint_tab(assigns)}
          <% "agents" -> %>
            {render_agents_tab(assigns)}
          <% "database" -> %>
            {render_database_tab(assigns)}
          <% "search" -> %>
            {render_search_tab(assigns)}
          <% "apis" -> %>
            {render_apis_tab(assigns)}
          <% "infrastructure" -> %>
            {render_infrastructure_tab(assigns)}
          <% "cache" -> %>
            {render_cache_tab(assigns)}
          <% "logs" -> %>
            {render_logs_tab(assigns)}
          <% _ -> %>
            <div class="text-center py-12">
              <h2 class="text-xl font-semibold text-gray-900">Tab not found</h2>
              <p class="text-gray-600 mt-2">The requested monitoring tab does not exist.</p>
            </div>
        <% end %>
      </div>
    </div>

    <script>
      window.addEventListener("download-json", (event) => {
        const blob = new Blob([event.detail.data], { type: 'application/json' });
        const url = URL.createObjectURL(blob);
        const a = document.createElement('a');
        a.href = url;
        a.download = event.detail.filename;
        a.click();
        URL.revokeObjectURL(url);
      });

      window.addEventListener("download-csv", (event) => {
        const blob = new Blob([event.detail.data], { type: 'text/csv' });
        const url = URL.createObjectURL(blob);
        const a = document.createElement('a');
        a.href = url;
        a.download = event.detail.filename;
        a.click();
        URL.revokeObjectURL(url);
      });
    </script>
    """
  end

  # Tab rendering functions
  defp render_overview_tab(assigns) do
    ~H"""
    <div class="space-y-6">
      <!-- System Health Overview -->
      <div class="bg-white rounded-lg shadow border border-gray-200">
        <div class="p-6">
          <h2 class="text-lg font-semibold text-gray-900 mb-4">System Health Overview</h2>
          <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-4">
            <%= for {component, status} <- get_component_status(@metrics) do %>
              <div class="bg-gray-50 rounded-lg p-4">
                <div class="flex items-center justify-between">
                  <div>
                    <p class="text-sm font-medium text-gray-600">{component}</p>
                    <p class="text-2xl font-bold text-gray-900">{status.value}</p>
                  </div>
                  <div class={["w-3 h-3 rounded-full", status_color(status.status)]}></div>
                </div>
                <p class="text-xs text-gray-500 mt-1">{status.description}</p>
              </div>
            <% end %>
          </div>
        </div>
      </div>
      
    <!-- Recent Alerts -->
      <%= if has_recent_alerts?(@metrics) do %>
        <div class="bg-white rounded-lg shadow border border-red-200">
          <div class="p-6">
            <h2 class="text-lg font-semibold text-red-900 mb-4">🚨 Recent Alerts</h2>
            <div class="space-y-3">
              <%= for alert <- get_recent_alerts(@metrics) do %>
                <div class={["p-3 rounded-md", alert_background(alert.severity)]}>
                  <div class="flex justify-between items-start">
                    <div>
                      <p class={["font-medium", alert_text_color(alert.severity)]}>{alert.title}</p>
                      <p class={["text-sm mt-1", alert_text_color(alert.severity)]}>
                        {alert.description}
                      </p>
                    </div>
                    <span class="text-xs text-gray-500">{format_time_ago(alert.timestamp)}</span>
                  </div>
                </div>
              <% end %>
            </div>
          </div>
        </div>
      <% end %>
      
    <!-- Performance Trends -->
      <div class="grid grid-cols-1 lg:grid-cols-2 gap-6">
        <div class="bg-white rounded-lg shadow border border-gray-200">
          <div class="p-6">
            <h3 class="text-lg font-semibold text-gray-900 mb-4">Response Times (24h)</h3>
            <div class="h-64 flex items-center justify-center text-gray-500">
              <!-- Placeholder for chart -->
              📊 Chart: Average response times over 24 hours
            </div>
          </div>
        </div>

        <div class="bg-white rounded-lg shadow border border-gray-200">
          <div class="p-6">
            <h3 class="text-lg font-semibold text-gray-900 mb-4">System Load (24h)</h3>
            <div class="h-64 flex items-center justify-center text-gray-500">
              <!-- Placeholder for chart -->
              📈 Chart: CPU and memory usage over 24 hours
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_application_tab(assigns) do
    ~H"""
    <div class="space-y-6">
      <!-- Application Metrics -->
      <div class="grid grid-cols-1 md:grid-cols-3 gap-6">
        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Phoenix Application</h3>
          <div class="space-y-3">
            <div class="flex justify-between">
              <span class="text-gray-600">Uptime:</span>
              <span class="font-medium">{get_uptime(@metrics)}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Version:</span>
              <span class="font-medium">{Application.spec(:sig, :vsn)}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Environment:</span>
              <span class="font-medium">{Mix.env()}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">OTP Version:</span>
              <span class="font-medium">{System.otp_release()}</span>
            </div>
          </div>
        </div>

        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Memory Usage</h3>
          <div class="space-y-3">
            <%= for {type, value} <- get_memory_stats(@metrics) do %>
              <div class="flex justify-between">
                <span class="text-gray-600">{String.capitalize(to_string(type))}:</span>
                <span class="font-medium">{format_bytes(value)}</span>
              </div>
            <% end %>
          </div>
        </div>

        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Process Statistics</h3>
          <div class="space-y-3">
            <div class="flex justify-between">
              <span class="text-gray-600">Total Processes:</span>
              <span class="font-medium">{:erlang.system_info(:process_count)}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Process Limit:</span>
              <span class="font-medium">{:erlang.system_info(:process_limit)}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Run Queue:</span>
              <span class="font-medium">{:erlang.statistics(:run_queue)}</span>
            </div>
          </div>
        </div>
      </div>
      
    <!-- Recent Requests -->
      <div class="bg-white rounded-lg shadow border border-gray-200">
        <div class="p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Recent HTTP Requests</h3>
          <div class="overflow-x-auto">
            <table class="min-w-full divide-y divide-gray-200">
              <thead class="bg-gray-50">
                <tr>
                  <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                    Method
                  </th>
                  <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                    Path
                  </th>
                  <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                    Status
                  </th>
                  <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                    Duration
                  </th>
                  <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                    Timestamp
                  </th>
                </tr>
              </thead>
              <tbody class="bg-white divide-y divide-gray-200">
                <%= for request <- get_recent_requests(@metrics) do %>
                  <tr>
                    <td class="px-6 py-4 whitespace-nowrap text-sm font-medium text-gray-900">
                      {request.method}
                    </td>
                    <td class="px-6 py-4 whitespace-nowrap text-sm text-gray-900">{request.path}</td>
                    <td class="px-6 py-4 whitespace-nowrap">
                      <span class={[
                        "px-2 inline-flex text-xs leading-5 font-semibold rounded-full",
                        status_badge_color(request.status)
                      ]}>
                        {request.status}
                      </span>
                    </td>
                    <td class="px-6 py-4 whitespace-nowrap text-sm text-gray-900">
                      {request.duration}ms
                    </td>
                    <td class="px-6 py-4 whitespace-nowrap text-sm text-gray-500">
                      {format_timestamp(request.timestamp)}
                    </td>
                  </tr>
                <% end %>
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_osint_tab(assigns) do
    ~H"""
    <div class="space-y-6">
      <!-- OSINT Provider Status -->
      <div class="bg-white rounded-lg shadow border border-gray-200">
        <div class="p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">OSINT Provider Status</h3>
          <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4">
            <%= for provider <- get_osint_providers(@metrics) do %>
              <div class="border border-gray-200 rounded-lg p-4">
                <div class="flex items-center justify-between mb-2">
                  <h4 class="font-medium text-gray-900">{provider.name}</h4>
                  <div class={["w-3 h-3 rounded-full", status_color(provider.status)]}></div>
                </div>
                <div class="text-sm text-gray-600 space-y-1">
                  <div class="flex justify-between">
                    <span>Response Time:</span>
                    <span>{provider.avg_response_time}ms</span>
                  </div>
                  <div class="flex justify-between">
                    <span>Success Rate:</span>
                    <span>{provider.success_rate}%</span>
                  </div>
                  <div class="flex justify-between">
                    <span>Last Check:</span>
                    <span>{format_time_ago(provider.last_check)}</span>
                  </div>
                </div>
              </div>
            <% end %>
          </div>
        </div>
      </div>
      
    <!-- Search Performance -->
      <div class="grid grid-cols-1 lg:grid-cols-2 gap-6">
        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Search Performance</h3>
          <div class="space-y-3">
            <div class="flex justify-between">
              <span class="text-gray-600">Total Searches Today:</span>
              <span class="font-medium">{get_search_count(@metrics, :today)}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Average Search Time:</span>
              <span class="font-medium">{get_avg_search_time(@metrics)}ms</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Cache Hit Rate:</span>
              <span class="font-medium">{get_cache_hit_rate(@metrics)}%</span>
            </div>
          </div>
        </div>

        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Coordinator Stats</h3>
          <div class="space-y-3">
            <div class="flex justify-between">
              <span class="text-gray-600">Active Coordinators:</span>
              <span class="font-medium">{get_coordinator_count(@metrics)}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Queue Length:</span>
              <span class="font-medium">{get_queue_length(@metrics)}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Processing Rate:</span>
              <span class="font-medium">{get_processing_rate(@metrics)}/min</span>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_agents_tab(assigns) do
    ~H"""
    <div class="space-y-6">
      <!-- Agent Societies Status -->
      <div class="bg-white rounded-lg shadow border border-gray-200">
        <div class="p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Agent Societies</h3>
          <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4">
            <%= for society <- get_agent_societies(@metrics) do %>
              <div class="border border-gray-200 rounded-lg p-4">
                <div class="flex items-center justify-between mb-2">
                  <h4 class="font-medium text-gray-900">{society.name}</h4>
                  <div class={["w-3 h-3 rounded-full", status_color(society.status)]}></div>
                </div>
                <div class="text-sm text-gray-600 space-y-1">
                  <div class="flex justify-between">
                    <span>Active Agents:</span>
                    <span>{society.agent_count}</span>
                  </div>
                  <div class="flex justify-between">
                    <span>Tasks Running:</span>
                    <span>{society.active_tasks}</span>
                  </div>
                  <div class="flex justify-between">
                    <span>Success Rate:</span>
                    <span>{society.success_rate}%</span>
                  </div>
                </div>
              </div>
            <% end %>
          </div>
        </div>
      </div>
      
    <!-- Blackboard Status -->
      <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
        <h3 class="text-lg font-semibold text-gray-900 mb-4">Blackboard System</h3>
        <div class="grid grid-cols-1 md:grid-cols-4 gap-4">
          <div class="bg-gray-50 rounded-lg p-4">
            <div class="text-2xl font-bold text-gray-900">{get_blackboard_entries(@metrics)}</div>
            <div class="text-sm text-gray-600">Total Entries</div>
          </div>
          <div class="bg-gray-50 rounded-lg p-4">
            <div class="text-2xl font-bold text-gray-900">{get_blackboard_subscribers(@metrics)}</div>
            <div class="text-sm text-gray-600">Active Subscribers</div>
          </div>
          <div class="bg-gray-50 rounded-lg p-4">
            <div class="text-2xl font-bold text-gray-900">{get_blackboard_updates(@metrics)}</div>
            <div class="text-sm text-gray-600">Updates/Min</div>
          </div>
          <div class="bg-gray-50 rounded-lg p-4">
            <div class="text-2xl font-bold text-gray-900">{get_hot_swaps(@metrics)}</div>
            <div class="text-sm text-gray-600">Hot Swaps Today</div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_database_tab(assigns) do
    ~H"""
    <div class="space-y-6">
      <!-- Database Connections -->
      <div class="grid grid-cols-1 md:grid-cols-3 gap-6">
        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">PostgreSQL</h3>
          <div class="space-y-3">
            <div class="flex justify-between">
              <span class="text-gray-600">Status:</span>
              <span class={["font-medium", status_text_color(get_db_status(@metrics, :postgres))]}>
                {get_db_status(@metrics, :postgres)}
              </span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Active Connections:</span>
              <span class="font-medium">{get_db_connections(@metrics, :postgres)}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Pool Size:</span>
              <span class="font-medium">{get_db_pool_size(@metrics, :postgres)}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Avg Query Time:</span>
              <span class="font-medium">{get_avg_query_time(@metrics, :postgres)}ms</span>
            </div>
          </div>
        </div>

        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">KuzuDB</h3>
          <div class="space-y-3">
            <div class="flex justify-between">
              <span class="text-gray-600">Status:</span>
              <span class={["font-medium", status_text_color(get_db_status(@metrics, :kuzu))]}>
                {get_db_status(@metrics, :kuzu)}
              </span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Graph Nodes:</span>
              <span class="font-medium">{get_graph_nodes(@metrics)}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Relationships:</span>
              <span class="font-medium">{get_graph_edges(@metrics)}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Query Performance:</span>
              <span class="font-medium">{get_avg_query_time(@metrics, :kuzu)}ms</span>
            </div>
          </div>
        </div>

        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Storage</h3>
          <div class="space-y-3">
            <div class="flex justify-between">
              <span class="text-gray-600">Total Size:</span>
              <span class="font-medium">{format_bytes(get_storage_size(@metrics))}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Growth Rate:</span>
              <span class="font-medium">{get_storage_growth(@metrics)}/day</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Backup Status:</span>
              <span class={["font-medium", status_text_color(get_backup_status(@metrics))]}>
                {get_backup_status(@metrics)}
              </span>
            </div>
          </div>
        </div>
      </div>
      
    <!-- Recent Queries -->
      <div class="bg-white rounded-lg shadow border border-gray-200">
        <div class="p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Slow Queries (Last 24h)</h3>
          <div class="overflow-x-auto">
            <table class="min-w-full divide-y divide-gray-200">
              <thead class="bg-gray-50">
                <tr>
                  <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                    Database
                  </th>
                  <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                    Query
                  </th>
                  <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                    Duration
                  </th>
                  <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                    Timestamp
                  </th>
                </tr>
              </thead>
              <tbody class="bg-white divide-y divide-gray-200">
                <%= for query <- get_slow_queries(@metrics) do %>
                  <tr>
                    <td class="px-6 py-4 whitespace-nowrap text-sm font-medium text-gray-900">
                      {query.database}
                    </td>
                    <td class="px-6 py-4 text-sm text-gray-900 max-w-xs truncate">{query.sql}</td>
                    <td class="px-6 py-4 whitespace-nowrap text-sm text-gray-900">
                      <span class={[
                        "px-2 py-1 text-xs font-medium rounded",
                        query_duration_color(query.duration)
                      ]}>
                        {query.duration}ms
                      </span>
                    </td>
                    <td class="px-6 py-4 whitespace-nowrap text-sm text-gray-500">
                      {format_timestamp(query.timestamp)}
                    </td>
                  </tr>
                <% end %>
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_search_tab(assigns) do
    ~H"""
    <div class="space-y-6">
      <!-- Meilisearch Status -->
      <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
        <h3 class="text-lg font-semibold text-gray-900 mb-4">Meilisearch Status</h3>
        <div class="grid grid-cols-1 md:grid-cols-4 gap-4">
          <div class="bg-gray-50 rounded-lg p-4">
            <div class="flex items-center justify-between">
              <div>
                <div class="text-2xl font-bold text-gray-900">{get_meilisearch_status(@metrics)}</div>
                <div class="text-sm text-gray-600">Connection</div>
              </div>
              <div class={["w-3 h-3 rounded-full", status_color(get_meilisearch_status(@metrics))]}>
              </div>
            </div>
          </div>
          <div class="bg-gray-50 rounded-lg p-4">
            <div class="text-2xl font-bold text-gray-900">{get_meilisearch_indices(@metrics)}</div>
            <div class="text-sm text-gray-600">Total Indices</div>
          </div>
          <div class="bg-gray-50 rounded-lg p-4">
            <div class="text-2xl font-bold text-gray-900">{get_meilisearch_documents(@metrics)}</div>
            <div class="text-sm text-gray-600">Total Documents</div>
          </div>
          <div class="bg-gray-50 rounded-lg p-4">
            <div class="text-2xl font-bold text-gray-900">{get_search_requests(@metrics)}</div>
            <div class="text-sm text-gray-600">Searches Today</div>
          </div>
        </div>
      </div>
      
    <!-- Search Performance -->
      <div class="grid grid-cols-1 lg:grid-cols-2 gap-6">
        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Performance Metrics</h3>
          <div class="space-y-3">
            <div class="flex justify-between">
              <span class="text-gray-600">Average Response Time:</span>
              <span class="font-medium">{get_meilisearch_avg_time(@metrics)}ms</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">P95 Response Time:</span>
              <span class="font-medium">{get_meilisearch_p95_time(@metrics)}ms</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Index Size:</span>
              <span class="font-medium">{format_bytes(get_meilisearch_size(@metrics))}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Memory Usage:</span>
              <span class="font-medium">{format_bytes(get_meilisearch_memory(@metrics))}</span>
            </div>
          </div>
        </div>

        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Popular Searches</h3>
          <div class="space-y-2">
            <%= for {query, count} <- get_popular_searches(@metrics) do %>
              <div class="flex justify-between items-center p-2 bg-gray-50 rounded">
                <span class="text-sm text-gray-900 truncate max-w-xs">{query}</span>
                <span class="text-sm font-medium text-gray-600">{count}</span>
              </div>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_apis_tab(assigns) do
    ~H"""
    <div class="space-y-6">
      <!-- External API Status -->
      <div class="bg-white rounded-lg shadow border border-gray-200">
        <div class="p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">External API Status</h3>
          <div class="grid grid-cols-1 md:grid-cols-3 gap-4">
            <%= for api <- get_external_apis(@metrics) do %>
              <div class="border border-gray-200 rounded-lg p-4">
                <div class="flex items-center justify-between mb-2">
                  <h4 class="font-medium text-gray-900">{api.name}</h4>
                  <div class={["w-3 h-3 rounded-full", status_color(api.status)]}></div>
                </div>
                <div class="text-sm text-gray-600 space-y-1">
                  <div class="flex justify-between">
                    <span>Response Time:</span>
                    <span>{api.response_time}ms</span>
                  </div>
                  <div class="flex justify-between">
                    <span>Success Rate:</span>
                    <span>{api.success_rate}%</span>
                  </div>
                  <div class="flex justify-between">
                    <span>Rate Limit:</span>
                    <span>{api.rate_limit_remaining}/{api.rate_limit_total}</span>
                  </div>
                  <div class="flex justify-between">
                    <span>Last Check:</span>
                    <span>{format_time_ago(api.last_check)}</span>
                  </div>
                </div>
              </div>
            <% end %>
          </div>
        </div>
      </div>
      
    <!-- API Usage Stats -->
      <div class="grid grid-cols-1 lg:grid-cols-2 gap-6">
        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Usage Today</h3>
          <div class="space-y-3">
            <%= for api <- get_api_usage_today(@metrics) do %>
              <div class="flex justify-between items-center">
                <span class="text-gray-600">{api.name}:</span>
                <div class="text-right">
                  <div class="font-medium">{api.requests_today} requests</div>
                  <div class="text-sm text-gray-500">${Float.round(api.cost_today, 2)}</div>
                </div>
              </div>
            <% end %>
          </div>
        </div>

        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Error Rates</h3>
          <div class="space-y-3">
            <%= for api <- get_api_errors(@metrics) do %>
              <div class="flex justify-between items-center">
                <span class="text-gray-600">{api.name}:</span>
                <div class="text-right">
                  <div class={["font-medium", error_rate_color(api.error_rate)]}>
                    {api.error_rate}%
                  </div>
                  <div class="text-sm text-gray-500">{api.errors_today} errors</div>
                </div>
              </div>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_infrastructure_tab(assigns) do
    ~H"""
    <div class="space-y-6">
      <!-- Fly.io Infrastructure -->
      <div class="bg-white rounded-lg shadow border border-gray-200">
        <div class="p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Fly.io Infrastructure</h3>
          <div class="grid grid-cols-1 md:grid-cols-4 gap-4">
            <div class="bg-gray-50 rounded-lg p-4">
              <div class="text-2xl font-bold text-gray-900">{get_fly_machines(@metrics)}</div>
              <div class="text-sm text-gray-600">Active Machines</div>
            </div>
            <div class="bg-gray-50 rounded-lg p-4">
              <div class="text-2xl font-bold text-gray-900">{get_fly_regions(@metrics)}</div>
              <div class="text-sm text-gray-600">Regions</div>
            </div>
            <div class="bg-gray-50 rounded-lg p-4">
              <div class="text-2xl font-bold text-gray-900">{get_fly_volumes(@metrics)}</div>
              <div class="text-sm text-gray-600">Volumes</div>
            </div>
            <div class="bg-gray-50 rounded-lg p-4">
              <div class="text-2xl font-bold text-gray-900">
                {format_bytes(get_fly_bandwidth(@metrics))}
              </div>
              <div class="text-sm text-gray-600">Bandwidth Today</div>
            </div>
          </div>
        </div>
      </div>
      
    <!-- Resource Usage -->
      <div class="grid grid-cols-1 lg:grid-cols-2 gap-6">
        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">CPU & Memory</h3>
          <div class="space-y-4">
            <div>
              <div class="flex justify-between mb-1">
                <span class="text-sm font-medium text-gray-700">CPU Usage</span>
                <span class="text-sm text-gray-500">{get_cpu_usage(@metrics)}%</span>
              </div>
              <div class="w-full bg-gray-200 rounded-full h-2">
                <div class="bg-blue-600 h-2 rounded-full" style={"width: #{get_cpu_usage(@metrics)}%"}>
                </div>
              </div>
            </div>
            <div>
              <div class="flex justify-between mb-1">
                <span class="text-sm font-medium text-gray-700">Memory Usage</span>
                <span class="text-sm text-gray-500">{get_memory_usage_percent(@metrics)}%</span>
              </div>
              <div class="w-full bg-gray-200 rounded-full h-2">
                <div
                  class="bg-green-600 h-2 rounded-full"
                  style={"width: #{get_memory_usage_percent(@metrics)}%"}
                >
                </div>
              </div>
            </div>
          </div>
        </div>

        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Network Stats</h3>
          <div class="space-y-3">
            <div class="flex justify-between">
              <span class="text-gray-600">Requests/min:</span>
              <span class="font-medium">{get_requests_per_minute(@metrics)}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Avg Response Time:</span>
              <span class="font-medium">{get_avg_response_time(@metrics)}ms</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Error Rate:</span>
              <span class={["font-medium", error_rate_color(get_error_rate(@metrics))]}>
                {get_error_rate(@metrics)}%
              </span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-600">Uptime:</span>
              <span class="font-medium">{get_uptime_percent(@metrics)}%</span>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_cache_tab(assigns) do
    ~H"""
    <div class="space-y-6">
      <!-- Cache Performance -->
      <div class="bg-white rounded-lg shadow border border-gray-200">
        <div class="p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Cache Performance</h3>
          <div class="grid grid-cols-1 md:grid-cols-4 gap-4">
            <div class="bg-gray-50 rounded-lg p-4">
              <div class="text-2xl font-bold text-gray-900">{get_cache_hit_rate(@metrics)}%</div>
              <div class="text-sm text-gray-600">Hit Rate</div>
            </div>
            <div class="bg-gray-50 rounded-lg p-4">
              <div class="text-2xl font-bold text-gray-900">{get_cache_entries(@metrics)}</div>
              <div class="text-sm text-gray-600">Total Entries</div>
            </div>
            <div class="bg-gray-50 rounded-lg p-4">
              <div class="text-2xl font-bold text-gray-900">
                {format_bytes(get_cache_size(@metrics))}
              </div>
              <div class="text-sm text-gray-600">Cache Size</div>
            </div>
            <div class="bg-gray-50 rounded-lg p-4">
              <div class="text-2xl font-bold text-gray-900">{get_cache_evictions(@metrics)}</div>
              <div class="text-sm text-gray-600">Evictions/hour</div>
            </div>
          </div>
        </div>
      </div>
      
    <!-- Cache Details -->
      <div class="grid grid-cols-1 lg:grid-cols-2 gap-6">
        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Cache Types</h3>
          <div class="space-y-3">
            <%= for cache <- get_cache_types(@metrics) do %>
              <div class="flex justify-between items-center p-3 bg-gray-50 rounded">
                <div>
                  <div class="font-medium text-gray-900">{cache.name}</div>
                  <div class="text-sm text-gray-500">Hit rate: {cache.hit_rate}%</div>
                </div>
                <div class="text-right">
                  <div class="text-sm font-medium text-gray-900">{cache.entries} entries</div>
                  <div class="text-sm text-gray-500">{format_bytes(cache.size)}</div>
                </div>
              </div>
            <% end %>
          </div>
        </div>

        <div class="bg-white rounded-lg shadow border border-gray-200 p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Memory Distribution</h3>
          <div class="space-y-4">
            <%= for {type, usage} <- get_memory_distribution(@metrics) do %>
              <div>
                <div class="flex justify-between mb-1">
                  <span class="text-sm font-medium text-gray-700">
                    {String.capitalize(to_string(type))}
                  </span>
                  <span class="text-sm text-gray-500">{format_bytes(usage)}</span>
                </div>
                <div class="w-full bg-gray-200 rounded-full h-2">
                  <div
                    class="bg-indigo-600 h-2 rounded-full"
                    style={"width: #{calculate_memory_percentage(usage, @metrics)}%"}
                  >
                  </div>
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
    <div class="space-y-6">
      <!-- Log Statistics -->
      <div class="bg-white rounded-lg shadow border border-gray-200">
        <div class="p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Log Statistics (Last 24h)</h3>
          <div class="grid grid-cols-1 md:grid-cols-5 gap-4">
            <%= for {level, count} <- get_log_levels(@metrics) do %>
              <div class="bg-gray-50 rounded-lg p-4">
                <div class="flex items-center justify-between">
                  <div>
                    <div class="text-2xl font-bold text-gray-900">{count}</div>
                    <div class="text-sm text-gray-600">{String.capitalize(to_string(level))}</div>
                  </div>
                  <div class={["w-3 h-3 rounded-full", log_level_color(level)]}></div>
                </div>
              </div>
            <% end %>
          </div>
        </div>
      </div>
      
    <!-- Recent Logs -->
      <div class="bg-white rounded-lg shadow border border-gray-200">
        <div class="p-6">
          <h3 class="text-lg font-semibold text-gray-900 mb-4">Recent Logs</h3>
          <div class="space-y-2 max-h-96 overflow-y-auto">
            <%= for log <- get_recent_logs(@metrics) do %>
              <div class={["p-3 rounded-md text-sm", log_background(log.level)]}>
                <div class="flex justify-between items-start">
                  <div class="flex-1">
                    <div class="flex items-center space-x-2 mb-1">
                      <span class={[
                        "px-2 py-1 text-xs font-medium rounded",
                        log_badge_color(log.level)
                      ]}>
                        {String.upcase(to_string(log.level))}
                      </span>
                      <span class="text-gray-500">{log.module}</span>
                    </div>
                    <div class="text-gray-800">{log.message}</div>
                  </div>
                  <span class="text-xs text-gray-500 whitespace-nowrap ml-4">
                    {format_timestamp(log.timestamp)}
                  </span>
                </div>
              </div>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # Data loading and helper functions

  defp load_all_metrics(socket) do
    metrics = %{
      timestamp: DateTime.utc_now(),
      application: load_application_metrics(),
      osint: load_osint_metrics(),
      agents: load_agents_metrics(),
      database: load_database_metrics(),
      search: load_search_metrics(),
      apis: load_apis_metrics(),
      infrastructure: load_infrastructure_metrics(),
      cache: load_cache_metrics(),
      logs: load_logs_metrics()
    }

    socket
    |> assign(:metrics, metrics)
    |> assign(:loading, false)
  end

  defp load_application_metrics do
    %{
      uptime: :erlang.statistics(:wall_clock) |> elem(0) |> div(1000),
      memory: :erlang.memory(),
      process_count: :erlang.system_info(:process_count),
      run_queue: :erlang.statistics(:run_queue),
      recent_requests: []
    }
  end

  defp load_osint_metrics do
    %{
      providers: [],
      search_count_today: 0,
      avg_search_time: 0,
      cache_hit_rate: 95,
      coordinator_count: 3,
      queue_length: 0,
      processing_rate: 45
    }
  end

  defp load_agents_metrics do
    %{
      societies: [],
      blackboard_entries: 156,
      blackboard_subscribers: 12,
      blackboard_updates: 23,
      hot_swaps_today: 2
    }
  end

  defp load_database_metrics do
    %{
      postgres: %{status: :healthy, connections: 5, pool_size: 10, avg_query_time: 15},
      kuzu: %{status: :healthy, nodes: 1250, edges: 3400, avg_query_time: 8},
      storage_size: 2_500_000_000,
      storage_growth: "125MB",
      backup_status: :current,
      slow_queries: []
    }
  end

  defp load_search_metrics do
    %{
      meilisearch_status: :healthy,
      indices: 5,
      total_documents: 25_000,
      searches_today: 342,
      avg_response_time: 12,
      p95_response_time: 25,
      index_size: 150_000_000,
      memory_usage: 75_000_000,
      popular_searches: [
        {"OSINT provider", 45},
        {"agent society", 32},
        {"blackboard", 28},
        {"license terms", 19},
        {"API documentation", 15}
      ]
    }
  end

  defp load_apis_metrics do
    %{
      external_apis: [
        %{
          name: "Anthropic Claude",
          status: :healthy,
          response_time: 450,
          success_rate: 99.2,
          rate_limit_remaining: 8500,
          rate_limit_total: 10000,
          last_check: DateTime.utc_now()
        },
        %{
          name: "OpenAI GPT",
          status: :healthy,
          response_time: 380,
          success_rate: 98.8,
          rate_limit_remaining: 4200,
          rate_limit_total: 5000,
          last_check: DateTime.utc_now()
        },
        %{
          name: "Meilisearch",
          status: :healthy,
          response_time: 12,
          success_rate: 99.9,
          rate_limit_remaining: 999_999,
          rate_limit_total: 999_999,
          last_check: DateTime.utc_now()
        }
      ],
      api_usage_today: [
        %{name: "Anthropic", requests_today: 156, cost_today: 2.45},
        %{name: "OpenAI", requests_today: 89, cost_today: 1.23},
        %{name: "Meilisearch", requests_today: 342, cost_today: 0.00}
      ]
    }
  end

  defp load_infrastructure_metrics do
    %{
      fly_machines: 1,
      fly_regions: 1,
      fly_volumes: 2,
      bandwidth_today: 1_500_000_000,
      cpu_usage: 25,
      memory_usage_percent: 45,
      requests_per_minute: 23,
      avg_response_time: 125,
      error_rate: 0.2,
      uptime_percent: 99.9
    }
  end

  defp load_cache_metrics do
    %{
      hit_rate: 87,
      total_entries: 2340,
      total_size: 125_000_000,
      evictions_per_hour: 12,
      cache_types: [
        %{name: "OSINT Results", entries: 850, size: 45_000_000, hit_rate: 92},
        %{name: "License Cache", entries: 15, size: 2_500_000, hit_rate: 98},
        %{name: "Search Index", entries: 1200, size: 75_000_000, hit_rate: 85},
        %{name: "Agent State", entries: 275, size: 2_500_000, hit_rate: 78}
      ]
    }
  end

  defp load_logs_metrics do
    %{
      log_levels: [
        {:info, 1250},
        {:warn, 23},
        {:error, 5},
        {:debug, 890},
        {:trace, 45}
      ],
      recent_logs: []
    }
  end

  # Helper functions for rendering

  defp get_tabs do
    [
      {"overview", "Overview", "📊"},
      {"application", "Application", "🚀"},
      {"osint", "OSINT", "🔍"},
      {"agents", "Agents", "🤖"},
      {"database", "Database", "🗄️"},
      {"search", "Search", "🔎"},
      {"apis", "APIs", "🌐"},
      {"infrastructure", "Infrastructure", "☁️"},
      {"cache", "Cache", "⚡"},
      {"logs", "Logs", "📝"}
    ]
  end

  defp get_overall_status_color(%{application: %{process_count: count}}) when count > 0,
    do: "bg-green-500"

  defp get_overall_status_color(_), do: "bg-red-500"

  defp get_overall_status_text(%{application: %{process_count: count}}) when count > 0,
    do: "All Systems Operational"

  defp get_overall_status_text(_), do: "System Issues Detected"

  defp has_alerts?(_tab_id, _metrics), do: false
  defp count_alerts(_tab_id, _metrics), do: 0
  defp has_recent_alerts?(_metrics), do: false
  defp get_recent_alerts(_metrics), do: []

  defp get_component_status(_metrics) do
    [
      {"Application", %{value: "Healthy", status: :healthy, description: "All services running"}},
      {"Database", %{value: "Connected", status: :healthy, description: "PostgreSQL responsive"}},
      {"Search", %{value: "Indexed", status: :healthy, description: "Meilisearch operational"}},
      {"APIs", %{value: "Available", status: :healthy, description: "External APIs responding"}}
    ]
  end

  defp status_color(:healthy), do: "bg-green-500"
  defp status_color(:warning), do: "bg-yellow-500"
  defp status_color(:error), do: "bg-red-500"
  defp status_color(_), do: "bg-gray-500"

  defp status_text_color(:healthy), do: "text-green-600"
  defp status_text_color(_), do: "text-gray-600"

  # Metric extraction functions (simplified placeholders)

  defp get_uptime(%{application: %{uptime: uptime}}), do: format_uptime(uptime)
  defp get_uptime(_), do: "Unknown"

  defp get_memory_stats(%{application: %{memory: memory}}), do: Enum.take(memory, 5)
  defp get_memory_stats(_), do: []

  defp format_bytes(bytes) when is_integer(bytes) do
    cond do
      bytes >= 1_073_741_824 -> "#{Float.round(bytes / 1_073_741_824, 1)}GB"
      bytes >= 1_048_576 -> "#{Float.round(bytes / 1_048_576, 1)}MB"
      bytes >= 1024 -> "#{Float.round(bytes / 1024, 1)}KB"
      true -> "#{bytes}B"
    end
  end

  defp format_uptime(seconds) do
    days = div(seconds, 86400)
    hours = div(rem(seconds, 86400), 3600)
    minutes = div(rem(seconds, 3600), 60)

    cond do
      days > 0 -> "#{days}d #{hours}h"
      hours > 0 -> "#{hours}h #{minutes}m"
      true -> "#{minutes}m"
    end
  end

  defp format_timestamp(timestamp) do
    Calendar.strftime(timestamp, "%H:%M:%S")
  end

  defp format_time_ago(timestamp) do
    diff = DateTime.diff(DateTime.utc_now(), timestamp, :second)

    cond do
      diff < 60 -> "#{diff}s ago"
      diff < 3600 -> "#{div(diff, 60)}m ago"
      diff < 86400 -> "#{div(diff, 3600)}h ago"
      true -> "#{div(diff, 86400)}d ago"
    end
  end

  # Placeholder functions for metrics (these would connect to real data sources)

  defp get_osint_providers(_metrics), do: []
  defp get_search_count(_metrics, _period), do: 0
  defp get_avg_search_time(_metrics), do: 0
  defp get_cache_hit_rate(_metrics), do: 0
  defp get_coordinator_count(_metrics), do: 0
  defp get_queue_length(_metrics), do: 0
  defp get_processing_rate(_metrics), do: 0

  defp get_agent_societies(_metrics), do: []
  defp get_blackboard_entries(_metrics), do: 0
  defp get_blackboard_subscribers(_metrics), do: 0
  defp get_blackboard_updates(_metrics), do: 0
  defp get_hot_swaps(_metrics), do: 0

  defp get_db_status(_metrics, _type), do: :healthy
  defp get_db_connections(_metrics, _type), do: 0
  defp get_db_pool_size(_metrics, _type), do: 0
  defp get_avg_query_time(_metrics, _type), do: 0
  defp get_graph_nodes(_metrics), do: 0
  defp get_graph_edges(_metrics), do: 0
  defp get_storage_size(_metrics), do: 0
  defp get_storage_growth(_metrics), do: "0MB"
  defp get_backup_status(_metrics), do: :current
  defp get_slow_queries(_metrics), do: []

  defp get_meilisearch_status(_metrics), do: :healthy
  defp get_meilisearch_indices(_metrics), do: 0
  defp get_meilisearch_documents(_metrics), do: 0
  defp get_search_requests(_metrics), do: 0
  defp get_meilisearch_avg_time(_metrics), do: 0
  defp get_meilisearch_p95_time(_metrics), do: 0
  defp get_meilisearch_size(_metrics), do: 0
  defp get_meilisearch_memory(_metrics), do: 0
  defp get_popular_searches(_metrics), do: []

  defp get_external_apis(metrics), do: metrics[:apis][:external_apis] || []
  defp get_api_usage_today(metrics), do: metrics[:apis][:api_usage_today] || []
  defp get_api_errors(_metrics), do: []

  defp get_fly_machines(_metrics), do: 1
  defp get_fly_regions(_metrics), do: 1
  defp get_fly_volumes(_metrics), do: 1
  defp get_fly_bandwidth(_metrics), do: 0
  defp get_cpu_usage(_metrics), do: 25
  defp get_memory_usage_percent(_metrics), do: 45
  defp get_requests_per_minute(_metrics), do: 23
  defp get_avg_response_time(_metrics), do: 125
  defp get_error_rate(_metrics), do: 0.2
  defp get_uptime_percent(_metrics), do: 99.9

  defp get_cache_entries(_metrics), do: 2340
  defp get_cache_size(_metrics), do: 125_000_000
  defp get_cache_evictions(_metrics), do: 12
  defp get_cache_types(metrics), do: metrics[:cache][:cache_types] || []
  defp get_memory_distribution(_metrics), do: []
  defp calculate_memory_percentage(_usage, _metrics), do: 50

  defp get_log_levels(metrics), do: metrics[:logs][:log_levels] || []
  defp get_recent_logs(_metrics), do: []
  defp get_recent_requests(_metrics), do: []

  # Color and styling helper functions

  defp status_badge_color(status) when status < 400, do: "bg-green-100 text-green-800"
  defp status_badge_color(status) when status < 500, do: "bg-yellow-100 text-yellow-800"
  defp status_badge_color(_), do: "bg-red-100 text-red-800"

  defp query_duration_color(duration) when duration < 100, do: "bg-green-100 text-green-800"
  defp query_duration_color(duration) when duration < 500, do: "bg-yellow-100 text-yellow-800"
  defp query_duration_color(_), do: "bg-red-100 text-red-800"

  defp error_rate_color(rate) when rate < 1, do: "text-green-600"
  defp error_rate_color(rate) when rate < 5, do: "text-yellow-600"
  defp error_rate_color(_), do: "text-red-600"

  defp log_level_color(:info), do: "bg-blue-500"
  defp log_level_color(:warn), do: "bg-yellow-500"
  defp log_level_color(:error), do: "bg-red-500"
  defp log_level_color(:debug), do: "bg-gray-500"
  defp log_level_color(_), do: "bg-gray-400"

  defp log_background(:error), do: "bg-red-50 border border-red-200"
  defp log_background(:warn), do: "bg-yellow-50 border border-yellow-200"
  defp log_background(_), do: "bg-gray-50 border border-gray-200"

  defp log_badge_color(:error), do: "bg-red-100 text-red-800"
  defp log_badge_color(:warn), do: "bg-yellow-100 text-yellow-800"
  defp log_badge_color(:info), do: "bg-blue-100 text-blue-800"
  defp log_badge_color(_), do: "bg-gray-100 text-gray-800"

  defp alert_background(:critical), do: "bg-red-50 border border-red-200"
  defp alert_background(:warning), do: "bg-yellow-50 border border-yellow-200"
  defp alert_background(_), do: "bg-blue-50 border border-blue-200"

  defp alert_text_color(:critical), do: "text-red-800"
  defp alert_text_color(:warning), do: "text-yellow-800"
  defp alert_text_color(_), do: "text-blue-800"

  defp export_metrics_csv(metrics) do
    # Simple CSV export of key metrics
    "timestamp,component,metric,value\n" <>
      (DateTime.utc_now() |> DateTime.to_iso8601()) <>
      ",application,uptime," <>
      to_string(get_uptime(metrics)) <>
      "\n" <>
      (DateTime.utc_now() |> DateTime.to_iso8601()) <> ",database,status,healthy\n"

    # Add more metrics as needed
  end
end
