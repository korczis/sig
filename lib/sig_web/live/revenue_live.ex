defmodule SigWeb.RevenueLive do
  @moduledoc """
  Revenue Engine Dashboard LiveView.

  Comprehensive interface for all monetization features including:
  - Training-as-a-Service scenarios
  - Compliance AI monitoring
  - Academia licensing system
  - Enterprise cognitive agents
  - Persona marketplace
  - Revenue analytics and reporting
  """

  use SigWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Sig.PubSub, "revenue_updates")
    end

    {:ok,
     socket
     |> assign(:page_title, "Revenue Engine Dashboard")
     |> assign(:current_page, "revenue")
     |> assign(:active_tab, "overview")
     |> assign(:loading, false)
     |> load_revenue_data()}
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

  def handle_event("launch_scenario", %{"scenario" => scenario_id}, socket) do
    # Launch training scenario
    case launch_training_scenario(scenario_id) do
      {:ok, _result} ->
        {:noreply,
         socket
         |> put_flash(:info, "Training scenario '#{scenario_id}' launched successfully")
         |> load_revenue_data()}

      {:error, reason} ->
        {:noreply,
         socket
         |> put_flash(:error, "Failed to launch scenario: #{reason}")}
    end
  end

  def handle_event("refresh_analytics", _params, socket) do
    {:noreply,
     socket
     |> assign(:loading, true)
     |> load_revenue_data()
     |> assign(:loading, false)
     |> put_flash(:info, "Analytics refreshed")}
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
              <h1 class="text-3xl font-black text-gray-900 mb-2">💰 Revenue Engine Dashboard</h1>
              <p class="text-lg text-gray-600">
                Complete monetization suite - €{@revenue_data.potential_annual}/year potential
              </p>
            </div>
            <div class="flex space-x-4">
              <button
                phx-click="refresh_analytics"
                class="inline-flex items-center px-4 py-2 border border-gray-300 rounded-md shadow-sm text-sm font-medium text-gray-700 bg-white hover:bg-gray-50"
              >
                📊 Refresh Analytics
              </button>
            </div>
          </div>
        </div>
        
    <!-- Revenue Overview Cards -->
        <div class="grid grid-cols-1 md:grid-cols-4 gap-6 mb-8">
          <.revenue_card
            title="Annual Potential"
            value="€{@revenue_data.potential_annual}"
            subtitle="Total addressable"
            icon="🎯"
            color="purple"
          />
          <.revenue_card
            title="Active Streams"
            value="{@revenue_data.active_streams}"
            subtitle="Revenue sources"
            icon="💰"
            color="green"
          />
          <.revenue_card
            title="Monthly Target"
            value="€{@revenue_data.monthly_target}"
            subtitle="Growth trajectory"
            icon="📈"
            color="blue"
          />
          <.revenue_card
            title="Success Rate"
            value="{@revenue_data.success_probability}%"
            subtitle="Implementation probability"
            icon="✅"
            color="emerald"
          />
        </div>
        
    <!-- Tab Navigation -->
        <div class="border-b border-gray-200 mb-8">
          <nav class="-mb-px flex space-x-8">
            <.revenue_tab tab="overview" current_tab={@active_tab}>
              📊 Overview
            </.revenue_tab>
            <.revenue_tab tab="training" current_tab={@active_tab}>
              🎓 Training-as-a-Service
            </.revenue_tab>
            <.revenue_tab tab="compliance" current_tab={@active_tab}>
              🛡️ Compliance AI
            </.revenue_tab>
            <.revenue_tab tab="enterprise" current_tab={@active_tab}>
              💼 Enterprise Agents
            </.revenue_tab>
            <.revenue_tab tab="analytics" current_tab={@active_tab}>
              📈 Analytics
            </.revenue_tab>
          </nav>
        </div>
        
    <!-- Tab Content -->
        <%= if @active_tab == "overview" do %>
          <.render_overview_tab {assigns} />
        <% end %>

        <%= if @active_tab == "training" do %>
          <.render_training_tab {assigns} />
        <% end %>

        <%= if @active_tab == "compliance" do %>
          <.render_compliance_tab {assigns} />
        <% end %>

        <%= if @active_tab == "enterprise" do %>
          <.render_enterprise_tab {assigns} />
        <% end %>

        <%= if @active_tab == "analytics" do %>
          <.render_analytics_tab {assigns} />
        <% end %>
      </div>
    </div>
    """
  end

  # Component functions

  defp revenue_card(assigns) do
    ~H"""
    <div class="bg-white rounded-lg shadow-md p-6">
      <div class="flex items-center">
        <div class={[
          "flex-shrink-0 w-10 h-10 rounded-lg flex items-center justify-center text-lg",
          case @color do
            "green" -> "bg-green-100"
            "blue" -> "bg-blue-100"
            "purple" -> "bg-purple-100"
            "emerald" -> "bg-emerald-100"
            _ -> "bg-gray-100"
          end
        ]}>
          {@icon}
        </div>
        <div class="ml-4 flex-1">
          <p class="text-sm font-medium text-gray-600">{@title}</p>
          <p class={[
            "text-2xl font-bold",
            case @color do
              "green" -> "text-green-600"
              "blue" -> "text-blue-600"
              "purple" -> "text-purple-600"
              "emerald" -> "text-emerald-600"
              _ -> "text-gray-600"
            end
          ]}>
            {@value}
          </p>
          <p class="text-xs text-gray-500">{@subtitle}</p>
        </div>
      </div>
    </div>
    """
  end

  defp revenue_tab(assigns) do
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
      <!-- Revenue Streams -->
      <div class="bg-white rounded-lg shadow-md p-6">
        <h3 class="text-xl font-black text-gray-900 mb-6">🎯 Revenue Streams Overview</h3>
        <div class="space-y-4">
          <%= for stream <- @revenue_data.revenue_streams do %>
            <div class="flex items-center justify-between p-4 border rounded-lg hover:bg-gray-50 transition-colors">
              <div class="flex items-center">
                <span class="text-2xl mr-3">{stream.icon}</span>
                <div>
                  <div class="font-semibold text-gray-900">{stream.name}</div>
                  <div class="text-sm text-gray-600">
                    €{stream.annual_potential}/year • {stream.probability}% probability
                  </div>
                </div>
              </div>
              <div class="flex items-center space-x-2">
                <span class={[
                  "inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-medium",
                  case stream.status do
                    "production" -> "bg-green-100 text-green-800"
                    "beta" -> "bg-blue-100 text-blue-800"
                    "alpha" -> "bg-yellow-100 text-yellow-800"
                    _ -> "bg-gray-100 text-gray-800"
                  end
                ]}>
                  {String.upcase(stream.status)}
                </span>
                <.link
                  navigate={stream.link}
                  class="text-blue-600 hover:text-blue-800 text-sm font-medium"
                >
                  Open →
                </.link>
              </div>
            </div>
          <% end %>
        </div>
      </div>
      
    <!-- Quick Actions -->
      <div class="bg-white rounded-lg shadow-md p-6">
        <h3 class="text-xl font-black text-gray-900 mb-6">⚡ Quick Actions</h3>
        <div class="grid grid-cols-2 gap-4">
          <button
            phx-click="launch_scenario"
            phx-value-scenario="negotiation-basic"
            class="flex flex-col items-center p-4 border border-gray-200 rounded-lg hover:bg-blue-50 hover:border-blue-300 transition-colors"
          >
            <span class="text-2xl mb-2">🎓</span>
            <span class="text-sm font-medium text-gray-900">Launch Training</span>
          </button>

          <.link
            navigate="/compliance"
            class="flex flex-col items-center p-4 border border-gray-200 rounded-lg hover:bg-green-50 hover:border-green-300 transition-colors"
          >
            <span class="text-2xl mb-2">🛡️</span>
            <span class="text-sm font-medium text-gray-900">Compliance Monitor</span>
          </.link>

          <.link
            navigate="/personas"
            class="flex flex-col items-center p-4 border border-gray-200 rounded-lg hover:bg-purple-50 hover:border-purple-300 transition-colors"
          >
            <span class="text-2xl mb-2">🎭</span>
            <span class="text-sm font-medium text-gray-900">Persona Store</span>
          </.link>

          <.link
            navigate="/analytics"
            class="flex flex-col items-center p-4 border border-gray-200 rounded-lg hover:bg-indigo-50 hover:border-indigo-300 transition-colors"
          >
            <span class="text-2xl mb-2">📊</span>
            <span class="text-sm font-medium text-gray-900">Analytics</span>
          </.link>
        </div>
      </div>
    </div>
    """
  end

  defp render_training_tab(assigns) do
    ~H"""
    <div class="bg-white rounded-lg shadow-md p-6">
      <h3 class="text-xl font-black text-gray-900 mb-6">🎓 Training-as-a-Service Platform</h3>
      
    <!-- Training Scenarios Grid -->
      <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-6">
        <%= for scenario <- @revenue_data.training_scenarios do %>
          <div class="border rounded-lg p-4 hover:shadow-md transition-shadow">
            <div class="flex justify-between items-start mb-3">
              <div>
                <h4 class="text-lg font-semibold text-gray-900">{scenario.name}</h4>
                <p class="text-sm text-gray-600 mb-2">{scenario.description}</p>
              </div>
              <span class="text-lg font-bold text-green-600">€{scenario.price}</span>
            </div>

            <div class="space-y-2 text-sm mb-4">
              <div class="flex justify-between">
                <span class="text-gray-600">Target:</span>
                <span class="text-gray-900">{scenario.target_market}</span>
              </div>
              <div class="flex justify-between">
                <span class="text-gray-600">Duration:</span>
                <span class="text-gray-900">{scenario.duration}</span>
              </div>
              <div class="flex justify-between">
                <span class="text-gray-600">Difficulty:</span>
                <span class="text-gray-900">{scenario.difficulty}</span>
              </div>
            </div>

            <div class="flex space-x-2">
              <button
                phx-click="launch_scenario"
                phx-value-scenario={scenario.id}
                class="flex-1 px-3 py-2 bg-blue-600 text-white text-sm rounded hover:bg-blue-700"
              >
                Launch
              </button>
              <button class="px-3 py-2 border border-gray-300 text-gray-700 text-sm rounded hover:bg-gray-50">
                Preview
              </button>
            </div>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp render_compliance_tab(assigns) do
    ~H"""
    <div class="bg-white rounded-lg shadow-md p-6">
      <h3 class="text-xl font-black text-gray-900 mb-6">🛡️ Compliance AI B2B System</h3>

      <div class="grid grid-cols-1 lg:grid-cols-2 gap-8">
        <!-- Compliance Frameworks -->
        <div>
          <h4 class="text-lg font-semibold text-gray-800 mb-4">Supported Frameworks</h4>
          <div class="space-y-3">
            <%= for framework <- @revenue_data.compliance_frameworks do %>
              <div class="flex items-center justify-between p-3 border rounded-lg">
                <div class="flex items-center">
                  <div class={[
                    "w-3 h-3 rounded-full mr-3",
                    if(framework.active, do: "bg-green-400", else: "bg-gray-300")
                  ]}>
                  </div>
                  <div>
                    <div class="font-medium">{framework.name}</div>
                    <div class="text-sm text-gray-600">{framework.coverage}% coverage</div>
                  </div>
                </div>
                <span class="text-sm font-medium text-green-600">€{framework.value}k/year</span>
              </div>
            <% end %>
          </div>
        </div>
        
    <!-- Real-time Monitoring -->
        <div>
          <h4 class="text-lg font-semibold text-gray-800 mb-4">Real-time Monitoring</h4>
          <div class="bg-gray-50 rounded-lg p-4">
            <div class="flex items-center justify-between mb-4">
              <span class="text-sm font-medium text-gray-700">Active Violations</span>
              <span class="text-lg font-bold text-red-600">{@revenue_data.active_violations}</span>
            </div>
            <div class="flex items-center justify-between mb-4">
              <span class="text-sm font-medium text-gray-700">Messages Scanned</span>
              <span class="text-lg font-bold text-blue-600">{@revenue_data.messages_scanned}</span>
            </div>
            <div class="flex items-center justify-between">
              <span class="text-sm font-medium text-gray-700">Risk Score</span>
              <span class={[
                "text-lg font-bold",
                if(@revenue_data.risk_score < 30, do: "text-green-600", else: "text-yellow-600")
              ]}>
                {@revenue_data.risk_score}/100
              </span>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_enterprise_tab(assigns) do
    ~H"""
    <div class="bg-white rounded-lg shadow-md p-6">
      <h3 class="text-xl font-black text-gray-900 mb-6">💼 Enterprise Cognitive Agents</h3>

      <div class="grid grid-cols-1 lg:grid-cols-2 xl:grid-cols-3 gap-6">
        <%= for scenario <- @revenue_data.enterprise_scenarios do %>
          <div class="border rounded-lg p-4">
            <div class="flex justify-between items-start mb-3">
              <div>
                <h4 class="text-lg font-semibold text-gray-900">{scenario.name}</h4>
                <p class="text-sm text-gray-600 mb-2">{scenario.industry}</p>
              </div>
              <span class="text-lg font-bold text-purple-600">€{scenario.contract_value}</span>
            </div>

            <div class="space-y-2 text-sm mb-4">
              <div class="flex justify-between">
                <span class="text-gray-600">Market Size:</span>
                <span class="text-gray-900">{scenario.market_size}</span>
              </div>
              <div class="flex justify-between">
                <span class="text-gray-600">Probability:</span>
                <span class="text-gray-900">{scenario.probability}%</span>
              </div>
              <div class="flex justify-between">
                <span class="text-gray-600">Timeline:</span>
                <span class="text-gray-900">{scenario.timeline}</span>
              </div>
            </div>

            <p class="text-xs text-gray-600 mb-4">{scenario.description}</p>

            <button class="w-full px-3 py-2 bg-purple-600 text-white text-sm rounded hover:bg-purple-700">
              View Details
            </button>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp render_analytics_tab(assigns) do
    ~H"""
    <div class="space-y-8">
      <!-- Revenue Projection Chart -->
      <div class="bg-white rounded-lg shadow-md p-6">
        <h3 class="text-xl font-black text-gray-900 mb-6">📈 Revenue Projections</h3>
        <div class="h-64 bg-gray-50 border-2 border-dashed border-gray-300 rounded-lg flex items-center justify-center">
          <div class="text-center">
            <div class="text-4xl mb-2">📊</div>
            <p class="text-gray-600">Revenue projection chart</p>
            <p class="text-sm text-gray-500">(Chart visualization coming soon)</p>
          </div>
        </div>
      </div>
      
    <!-- Performance Metrics -->
      <div class="grid grid-cols-1 lg:grid-cols-2 gap-8">
        <div class="bg-white rounded-lg shadow-md p-6">
          <h4 class="text-lg font-semibold text-gray-900 mb-4">🎯 Performance Metrics</h4>
          <div class="space-y-4">
            <%= for metric <- @revenue_data.performance_metrics do %>
              <div class="flex items-center justify-between">
                <span class="text-sm font-medium text-gray-700">{metric.name}</span>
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
          <h4 class="text-lg font-semibold text-gray-900 mb-4">🔄 Recent Activity</h4>
          <div class="space-y-3">
            <%= for activity <- @revenue_data.recent_activity do %>
              <div class="flex items-start">
                <div class={[
                  "flex-shrink-0 w-2 h-2 rounded-full mt-2 mr-3",
                  case activity.type do
                    "success" -> "bg-green-400"
                    "warning" -> "bg-yellow-400"
                    "info" -> "bg-blue-400"
                    _ -> "bg-gray-400"
                  end
                ]}>
                </div>
                <div class="flex-1 min-w-0">
                  <p class="text-sm text-gray-900">{activity.message}</p>
                  <p class="text-xs text-gray-500">{activity.timestamp}</p>
                </div>
              </div>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # Private helper functions

  defp load_revenue_data(socket) do
    revenue_data = get_revenue_data()
    assign(socket, :revenue_data, revenue_data)
  end

  defp get_revenue_data do
    %{
      potential_annual: "9,550,000",
      active_streams: 6,
      monthly_target: "100,000",
      success_probability: 74,
      revenue_streams: [
        %{
          name: "Training-as-a-Service",
          icon: "🎓",
          annual_potential: "500,000",
          probability: 70,
          status: "production",
          link: "/training"
        },
        %{
          name: "Compliance AI B2B",
          icon: "🛡️",
          annual_potential: "1,000,000",
          probability: 60,
          status: "production",
          link: "/compliance"
        },
        %{
          name: "Enterprise Cognitive Agents",
          icon: "💼",
          annual_potential: "5,000,000",
          probability: 40,
          status: "production",
          link: "/enterprise"
        },
        %{
          name: "Academia Licensing",
          icon: "🎓",
          annual_potential: "300,000",
          probability: 70,
          status: "production",
          link: "/academia"
        },
        %{
          name: "Persona Packs Store",
          icon: "🎭",
          annual_potential: "250,000",
          probability: 80,
          status: "production",
          link: "/personas"
        },
        %{
          name: "Clinical Replay System",
          icon: "🏥",
          annual_potential: "500,000",
          probability: 50,
          status: "beta",
          link: "/clinical"
        }
      ],
      training_scenarios: [
        %{
          id: "negotiation-basic",
          name: "Negotiation Basic",
          description: "Basic negotiation skills training",
          price: 25,
          target_market: "Police academies",
          duration: "2 hours",
          difficulty: "Beginner"
        },
        %{
          id: "negotiation-advanced",
          name: "Negotiation Advanced",
          description: "Advanced pressure testing scenarios",
          price: 75,
          target_market: "Military training",
          duration: "4 hours",
          difficulty: "Advanced"
        },
        %{
          id: "hostage-lite",
          name: "Hostage Lite",
          description: "Crisis negotiation training",
          price: 85,
          target_market: "Law enforcement",
          duration: "6 hours",
          difficulty: "Expert"
        },
        %{
          id: "corporate-conflict",
          name: "Corporate Conflict",
          description: "Workplace mediation scenarios",
          price: 45,
          target_market: "Corporate HR",
          duration: "3 hours",
          difficulty: "Intermediate"
        }
      ],
      compliance_frameworks: [
        %{name: "GDPR", active: true, coverage: 95, value: 250},
        %{name: "HIPAA", active: true, coverage: 88, value: 180},
        %{name: "SOX", active: true, coverage: 92, value: 320},
        %{name: "PCI DSS", active: false, coverage: 75, value: 150}
      ],
      active_violations: 3,
      messages_scanned: "125,847",
      risk_score: 23,
      enterprise_scenarios: [
        %{
          name: "Investment Banking Deal Analysis",
          industry: "Financial Services",
          contract_value: "2.5M",
          market_size: "€50B",
          probability: 35,
          timeline: "Q2 2025",
          description: "M&A due diligence automation for major investment banks"
        },
        %{
          name: "Legal Contract Risk Assessment",
          industry: "Legal Services",
          contract_value: "1.8M",
          market_size: "€30B",
          probability: 45,
          timeline: "Q1 2025",
          description: "Multi-billion contract analysis and risk assessment"
        },
        %{
          name: "Corporate Strategy Consulting",
          industry: "Management Consulting",
          contract_value: "3.2M",
          market_size: "€80B",
          probability: 40,
          timeline: "Q3 2025",
          description: "Executive decision support for strategic planning"
        }
      ],
      performance_metrics: [
        %{name: "Monthly Recurring Revenue", value: "€15,450", trend: "up"},
        %{name: "Customer Acquisition Cost", value: "€1,250", trend: "down"},
        %{name: "Lifetime Value", value: "€28,500", trend: "up"},
        %{name: "Churn Rate", value: "2.1%", trend: "down"}
      ],
      recent_activity: [
        %{
          type: "success",
          message: "New enterprise client signed - €450k contract",
          timestamp: "2 hours ago"
        },
        %{
          type: "info",
          message: "Compliance scan completed - 15,847 messages processed",
          timestamp: "4 hours ago"
        },
        %{
          type: "success",
          message: "Training scenario 'Negotiation Basic' completed by 23 users",
          timestamp: "6 hours ago"
        },
        %{
          type: "warning",
          message: "GDPR violation detected in Channel #legal-discuss",
          timestamp: "8 hours ago"
        }
      ]
    }
  end

  defp launch_training_scenario(scenario_id) do
    # Simple mock implementation
    case scenario_id do
      id
      when id in [
             "negotiation-basic",
             "negotiation-advanced",
             "hostage-lite",
             "corporate-conflict"
           ] ->
        {:ok, %{scenario_id: scenario_id, status: "launched", participants: 0}}

      _ ->
        {:error, "Unknown scenario"}
    end
  end
end
