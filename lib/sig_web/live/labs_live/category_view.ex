defmodule SigWeb.LabsLive.CategoryView do
  @moduledoc """
  LiveView component for displaying lab category scenarios and controls.
  """

  use SigWeb, :live_component

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_category_scenarios()

    {:ok, socket}
  end

  @impl true
  def handle_event("select_scenario", %{"scenario" => scenario_id}, socket) do
    send(self(), {:select_scenario, scenario_id})
    {:noreply, socket}
  end

  def handle_event("start_lab", %{"scenario" => scenario_id}, socket) do
    send(self(), {:start_lab, scenario_id})
    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="category-view">
      <div class="mb-6">
        <h2 class="text-2xl font-semibold mb-2">
          {get_category_title(@category)}
        </h2>
        <p class="text-gray-600">{get_category_description(@category)}</p>
      </div>
      
    <!-- Scenario Grid -->
      <div class="grid grid-cols-1 md:grid-cols-2 gap-4 mb-6">
        <%= for scenario <- @scenarios do %>
          <div
            class={[
              "bg-white p-4 rounded-lg border-2 cursor-pointer transition-all",
              if @active_scenario == scenario do
                "border-blue-500 bg-blue-50"
              else
                "border-gray-200 hover:border-gray-300"
              end
            ]}
            phx-click="select_scenario"
            phx-value-scenario={scenario}
            phx-target={@myself}
          >
            <h3 class="font-medium text-gray-900 mb-2">
              {format_scenario_name(scenario)}
            </h3>
            <p class="text-sm text-gray-600 mb-3">
              {get_scenario_preview(@category, scenario)}
            </p>
            <div class="flex justify-between items-center">
              <div class="flex space-x-2 text-xs">
                <%= for complexity <- get_scenario_tags(@category, scenario) do %>
                  <span class="px-2 py-1 bg-gray-100 text-gray-600 rounded">
                    {complexity}
                  </span>
                <% end %>
              </div>
              <div class="text-xs text-gray-500">
                {get_scenario_duration(@category, scenario)}
              </div>
            </div>
          </div>
        <% end %>
      </div>
      
    <!-- Scenario Details Panel -->
      <%= if @active_scenario && @scenario_details do %>
        <div class="bg-white p-6 rounded-lg shadow-lg border">
          <div class="flex justify-between items-start mb-4">
            <div>
              <h3 class="text-xl font-semibold text-gray-900">{@scenario_details.title}</h3>
              <p class="text-gray-600 mt-1">{@scenario_details.description}</p>
            </div>
            <button
              phx-click="start_lab"
              phx-value-scenario={@active_scenario}
              phx-target={@myself}
              class="bg-blue-600 hover:bg-blue-700 text-white px-6 py-2 rounded-md font-medium transition-colors"
              disabled={is_scenario_running?(@active_scenario, @running_labs)}
            >
              <%= if is_scenario_running?(@active_scenario, @running_labs) do %>
                🔄 Running
              <% else %>
                🚀 Start Lab
              <% end %>
            </button>
          </div>

          <div class="grid grid-cols-1 md:grid-cols-2 gap-6">
            <!-- Left Column -->
            <div class="space-y-4">
              <div>
                <h4 class="font-medium text-gray-900 mb-2">Required Agents</h4>
                <div class="space-y-2">
                  <%= for agent_role <- @scenario_details.agents_required do %>
                    <div class="flex items-center p-2 bg-gray-50 rounded">
                      <div class="w-2 h-2 rounded-full bg-green-500 mr-2"></div>
                      <span class="text-sm font-medium">
                        {format_agent_role(agent_role)}
                      </span>
                    </div>
                  <% end %>
                </div>
              </div>

              <div>
                <h4 class="font-medium text-gray-900 mb-2">Prerequisites</h4>
                <ul class="text-sm text-gray-600 space-y-1">
                  <%= for prereq <- @scenario_details.prerequisites do %>
                    <li class="flex items-start">
                      <span class="mr-2">•</span>
                      {prereq}
                    </li>
                  <% end %>
                </ul>
              </div>
            </div>
            
    <!-- Right Column -->
            <div class="space-y-4">
              <div class="grid grid-cols-2 gap-4">
                <div class="bg-gray-50 p-3 rounded">
                  <div class="text-xs text-gray-500 mb-1">Duration</div>
                  <div class="font-medium">{@scenario_details.duration_estimate}</div>
                </div>
                <div class="bg-gray-50 p-3 rounded">
                  <div class="text-xs text-gray-500 mb-1">Complexity</div>
                  <div class={[
                    "font-medium",
                    case @scenario_details.complexity do
                      :high -> "text-red-600"
                      :very_high -> "text-red-700"
                      :medium -> "text-yellow-600"
                      :experimental -> "text-purple-600"
                      _ -> "text-green-600"
                    end
                  ]}>
                    {String.capitalize(to_string(@scenario_details.complexity))}
                  </div>
                </div>
              </div>

              <div>
                <h4 class="font-medium text-gray-900 mb-2">Learning Objectives</h4>
                <ul class="text-sm text-gray-600 space-y-1">
                  <%= for objective <- @scenario_details.learning_objectives do %>
                    <li class="flex items-start">
                      <span class="mr-2 text-blue-500">✓</span>
                      {objective}
                    </li>
                  <% end %>
                </ul>
              </div>
            </div>
          </div>
          
    <!-- Scenario Parameters -->
          <%= if map_size(@scenario_details.scenario_parameters) > 0 do %>
            <div class="mt-6 pt-6 border-t">
              <h4 class="font-medium text-gray-900 mb-3">Scenario Parameters</h4>
              <div class="grid grid-cols-2 md:grid-cols-4 gap-3">
                <%= for {param, value} <- @scenario_details.scenario_parameters do %>
                  <div class="bg-blue-50 p-2 rounded text-center">
                    <div class="text-xs text-blue-600 mb-1">
                      {format_parameter_name(param)}
                    </div>
                    <div class="font-medium text-blue-900">
                      {format_parameter_value(value)}
                    </div>
                  </div>
                <% end %>
              </div>
            </div>
          <% end %>
        </div>
      <% end %>
    </div>
    """
  end

  # Private helper functions

  defp assign_category_scenarios(socket) do
    category = socket.assigns.category
    scenarios = get_category_scenarios(category)
    assign(socket, :scenarios, scenarios)
  end

  defp get_category_scenarios(category) do
    case category do
      :crisis_negotiation ->
        [
          :hostage_negotiation,
          :suicide_prevention,
          :workplace_crisis,
          :community_mediation,
          :international_diplomatic_crisis
        ]

      :osint_intelligence ->
        [
          :comprehensive_entity_investigation,
          :threat_analysis_operation,
          :financial_crime_investigation,
          :supply_chain_analysis,
          :geopolitical_monitoring
        ]

      :consciousness_research ->
        [
          :theory_of_mind_emergence,
          :recursive_self_reflection,
          :epistemic_paradox_resolution,
          :meaning_making_simulation,
          :ethical_reasoning_development
        ]

      :business_simulation ->
        [
          :merger_acquisition_simulation,
          :crisis_management_drill,
          :strategic_planning_session,
          :stakeholder_negotiation,
          :innovation_portfolio_optimization
        ]

      :financial_modeling ->
        [
          :market_crash_simulation,
          :portfolio_optimization,
          :derivatives_pricing,
          :fraud_detection_system,
          :regulatory_compliance_audit
        ]

      :social_dynamics ->
        [
          :community_consensus_building,
          :misinformation_detection,
          :cultural_adaptation_study,
          :conflict_resolution_workshop,
          :public_opinion_modeling
        ]

      _ ->
        []
    end
  end

  defp get_category_title(category) do
    case category do
      :crisis_negotiation -> "Crisis Negotiation & Intervention"
      :osint_intelligence -> "OSINT Intelligence Operations"
      :consciousness_research -> "Consciousness & Cognition Labs"
      :business_simulation -> "Business Strategy & Operations"
      :financial_modeling -> "Financial Markets & Risk"
      :social_dynamics -> "Social Dynamics & Communication"
      _ -> "Lab Category"
    end
  end

  defp get_category_description(category) do
    case category do
      :crisis_negotiation ->
        "Interactive crisis scenarios with AI negotiators and multi-agent coordination"

      :osint_intelligence ->
        "Multi-agent intelligence gathering and analysis with real-world data sources"

      :consciousness_research ->
        "AI consciousness research and cognitive experiments exploring theory of mind"

      :business_simulation ->
        "Enterprise decision-making and organizational dynamics simulation"

      :financial_modeling ->
        "Algorithmic trading and risk management scenarios with market simulation"

      :social_dynamics ->
        "Human interaction and communication pattern analysis with social modeling"

      _ ->
        "Interactive demonstration scenarios"
    end
  end

  defp format_scenario_name(scenario) do
    scenario
    |> to_string()
    |> String.replace("_", " ")
    |> String.split(" ")
    |> Enum.map(&String.capitalize/1)
    |> Enum.join(" ")
  end

  defp get_scenario_preview(category, scenario) do
    case {category, scenario} do
      {:crisis_negotiation, :hostage_negotiation} ->
        "Multi-agent crisis negotiation with psychological profiling and tactical coordination"

      {:osint_intelligence, :comprehensive_entity_investigation} ->
        "Deep-dive investigation using all OSINT providers with cross-source validation"

      {:consciousness_research, :theory_of_mind_emergence} ->
        "Study how agents develop understanding of other agents' mental states"

      _ ->
        "Interactive demonstration scenario with multi-agent coordination"
    end
  end

  defp get_scenario_tags(category, scenario) do
    case {category, scenario} do
      {:crisis_negotiation, :hostage_negotiation} ->
        ["High Stress", "Multi-Agent", "Real-time"]

      {:osint_intelligence, :comprehensive_entity_investigation} ->
        ["Multi-Source", "Deep Analysis", "Cross-Reference"]

      {:consciousness_research, :theory_of_mind_emergence} ->
        ["Experimental", "Cognitive", "Recursive"]

      _ ->
        ["Interactive", "Demonstration"]
    end
  end

  defp get_scenario_duration(_category, _scenario) do
    "30-45 min"
  end

  defp format_agent_role(agent_role) do
    agent_role
    |> to_string()
    |> String.replace("_", " ")
    |> String.split(" ")
    |> Enum.map(&String.capitalize/1)
    |> Enum.join(" ")
  end

  defp format_parameter_name(param) do
    param
    |> to_string()
    |> String.replace("_", " ")
    |> String.split(" ")
    |> Enum.map(&String.capitalize/1)
    |> Enum.join(" ")
  end

  defp format_parameter_value(value) when is_atom(value) do
    value |> to_string() |> String.capitalize()
  end

  defp format_parameter_value(value) when is_number(value) do
    to_string(value)
  end

  defp format_parameter_value(value) do
    inspect(value)
  end

  defp is_scenario_running?(scenario, running_labs) do
    Enum.any?(running_labs, fn {_lab_id, lab} ->
      lab.scenario == scenario and lab.status in [:active, :initializing]
    end)
  end
end
