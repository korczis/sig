defmodule SigWeb.LabsLive.Index do
  @moduledoc """
  Labs Live - Comprehensive demonstration system for all ADR applications.

  This module creates interactive laboratories for demonstrating:
  - Crisis negotiator scenarios
  - All ADR-described applications
  - OSINT provider integrations
  - Agent societies coordination
  - Blackboard system collaboration
  - Prompt library utilization
  - Analytics scenarios

  Connects all system components in real-world demonstration scenarios.
  """

  use SigWeb, :live_view
  import Phoenix.Component

  alias Sig.OSINT.{ProviderRegistry, AgentIntegration}
  # alias Sig.Agents.PromptLibrary
  alias Sig.Agents.CoordinationEngine
  alias Sig.Blackboard

  require Logger

  @lab_categories [
    %{
      id: :crisis_negotiation,
      title: "Crisis Negotiation & Intervention",
      description: "Interactive crisis scenarios with AI negotiators",
      scenarios: [
        :hostage_negotiation,
        :suicide_prevention,
        :workplace_crisis,
        :community_mediation,
        :international_diplomatic_crisis
      ]
    },
    %{
      id: :osint_intelligence,
      title: "OSINT Intelligence Operations",
      description: "Multi-agent intelligence gathering and analysis",
      scenarios: [
        :comprehensive_entity_investigation,
        :threat_analysis_operation,
        :financial_crime_investigation,
        :supply_chain_analysis,
        :geopolitical_monitoring
      ]
    },
    %{
      id: :consciousness_research,
      title: "Consciousness & Cognition Labs",
      description: "AI consciousness research and cognitive experiments",
      scenarios: [
        :theory_of_mind_emergence,
        :recursive_self_reflection,
        :epistemic_paradox_resolution,
        :meaning_making_simulation,
        :ethical_reasoning_development
      ]
    },
    %{
      id: :business_simulation,
      title: "Business Strategy & Operations",
      description: "Enterprise decision-making and organizational dynamics",
      scenarios: [
        :merger_acquisition_simulation,
        :crisis_management_drill,
        :strategic_planning_session,
        :stakeholder_negotiation,
        :innovation_portfolio_optimization
      ]
    },
    %{
      id: :financial_modeling,
      title: "Financial Markets & Risk",
      description: "Algorithmic trading and risk management scenarios",
      scenarios: [
        :market_crash_simulation,
        :portfolio_optimization,
        :derivatives_pricing,
        :fraud_detection_system,
        :regulatory_compliance_audit
      ]
    },
    %{
      id: :social_dynamics,
      title: "Social Dynamics & Communication",
      description: "Human interaction and communication pattern analysis",
      scenarios: [
        :community_consensus_building,
        :misinformation_detection,
        :cultural_adaptation_study,
        :conflict_resolution_workshop,
        :public_opinion_modeling
      ]
    }
  ]

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      # Subscribe to system-wide updates
      Phoenix.PubSub.subscribe(Sig.PubSub, "labs_updates")
      Phoenix.PubSub.subscribe(Sig.PubSub, "agent_society_updates")
      Phoenix.PubSub.subscribe(Sig.PubSub, "osint_updates")
    end

    socket =
      socket
      |> assign(:page_title, "Sig Labs - Interactive AI Demonstrations")
      |> assign(:lab_categories, @lab_categories)
      |> assign(:active_category, nil)
      |> assign(:active_scenario, nil)
      |> assign(:running_labs, %{})
      |> assign(:system_status, get_system_status())
      |> assign(:recent_activities, [])
      |> assign(:performance_metrics, get_performance_metrics())

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"category" => category_id, "scenario" => scenario_id}, _uri, socket) do
    socket =
      socket
      |> assign(:active_category, String.to_atom(category_id))
      |> assign(:active_scenario, String.to_atom(scenario_id))
      |> load_scenario_details(String.to_atom(category_id), String.to_atom(scenario_id))

    {:noreply, socket}
  end

  def handle_params(%{"category" => category_id}, _uri, socket) do
    socket =
      socket
      |> assign(:active_category, String.to_atom(category_id))
      |> assign(:active_scenario, nil)

    {:noreply, socket}
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("select_category", %{"category" => category_id}, socket) do
    category_atom = String.to_atom(category_id)

    socket =
      socket
      |> assign(:active_category, category_atom)
      |> assign(:active_scenario, nil)
      |> push_patch(to: "/labs/#{category_id}")

    {:noreply, socket}
  end

  def handle_event("select_scenario", %{"scenario" => scenario_id}, socket) do
    scenario_atom = String.to_atom(scenario_id)
    category_id = Atom.to_string(socket.assigns.active_category)

    socket =
      socket
      |> assign(:active_scenario, scenario_atom)
      |> load_scenario_details(socket.assigns.active_category, scenario_atom)
      |> push_patch(to: "/labs/#{category_id}/#{scenario_id}")

    {:noreply, socket}
  end

  def handle_event("start_lab", %{"scenario" => scenario_id}, socket) do
    scenario_atom = String.to_atom(scenario_id)
    category = socket.assigns.active_category

    case start_lab_scenario(category, scenario_atom) do
      {:ok, lab_id} ->
        Logger.info("Started lab scenario: #{scenario_id} with ID: #{lab_id}")

        # Update running labs
        running_labs =
          Map.put(socket.assigns.running_labs, lab_id, %{
            scenario: scenario_atom,
            category: category,
            started_at: DateTime.utc_now(),
            status: :initializing,
            participants: [],
            results: %{}
          })

        socket =
          socket
          |> assign(:running_labs, running_labs)
          |> put_flash(:info, "Lab scenario '#{scenario_id}' started successfully")

        {:noreply, socket}

      {:error, reason} ->
        Logger.error("Failed to start lab scenario #{scenario_id}: #{inspect(reason)}")
        socket = put_flash(socket, :error, "Failed to start lab scenario: #{reason}")
        {:noreply, socket}
    end
  end

  def handle_event("stop_lab", %{"lab_id" => lab_id}, socket) do
    socket =
      case stop_lab_scenario(lab_id) do
        :ok ->
          running_labs = Map.delete(socket.assigns.running_labs, lab_id)

          socket
          |> assign(:running_labs, running_labs)
          |> put_flash(:info, "Lab scenario stopped")

        {:error, reason} ->
          put_flash(socket, :error, "Failed to stop lab: #{reason}")
      end

    {:noreply, socket}
  end

  def handle_event("refresh_system_status", _params, socket) do
    socket = assign(socket, :system_status, get_system_status())
    {:noreply, socket}
  end

  @impl true
  def handle_info({:lab_update, lab_id, update}, socket) do
    running_labs = update_in(socket.assigns.running_labs, [lab_id], &Map.merge(&1, update))
    socket = assign(socket, :running_labs, running_labs)
    {:noreply, socket}
  end

  def handle_info({:new_activity, activity}, socket) do
    recent_activities = [activity | socket.assigns.recent_activities] |> Enum.take(10)
    socket = assign(socket, :recent_activities, recent_activities)
    {:noreply, socket}
  end

  # SigWeb.LabsLive.CategoryView handles its buttons and forwards them here.
  def handle_info({:select_scenario, scenario_id}, socket) do
    handle_event("select_scenario", %{"scenario" => scenario_id}, socket)
  end

  def handle_info({:start_lab, scenario_id}, socket) do
    handle_event("start_lab", %{"scenario" => scenario_id}, socket)
  end

  def handle_info(_msg, socket) do
    {:noreply, socket}
  end

  # Private helper functions

  defp load_scenario_details(socket, category, scenario) do
    scenario_details = get_scenario_details(category, scenario)
    assign(socket, :scenario_details, scenario_details)
  end

  defp get_scenario_details(category, scenario) do
    case {category, scenario} do
      {:crisis_negotiation, :hostage_negotiation} ->
        %{
          title: "Hostage Negotiation Scenario",
          description:
            "Multi-agent crisis negotiation with specialized roles: primary negotiator, psychological profiler, tactical coordinator, and communication specialist.",
          agents_required: [
            :crisis_negotiator,
            :psychological_profiler,
            :tactical_coordinator,
            :communications_specialist
          ],
          duration_estimate: "30-45 minutes",
          complexity: :high,
          prerequisites: [
            "Crisis negotiation protocols",
            "Multi-agent coordination",
            "Real-time communication"
          ],
          learning_objectives: [
            "De-escalation techniques in high-stress situations",
            "Multi-stakeholder coordination under pressure",
            "Real-time decision making with incomplete information",
            "Psychological assessment and intervention strategies"
          ],
          scenario_parameters: %{
            hostage_count: 3,
            perpetrator_profile: :unknown,
            location_type: :office_building,
            media_attention: :high,
            time_pressure: :extreme
          }
        }

      {:osint_intelligence, :comprehensive_entity_investigation} ->
        %{
          title: "Comprehensive Entity Investigation",
          description:
            "Multi-source intelligence gathering using all available OSINT providers with agent-enhanced analysis and cross-referencing.",
          agents_required: [
            :intelligence_gatherer,
            :semantic_analyzer,
            :pattern_recognizer,
            :threat_analyst
          ],
          duration_estimate: "45-60 minutes",
          complexity: :very_high,
          prerequisites: ["OSINT methodology", "Multi-source analysis", "Intelligence tradecraft"],
          learning_objectives: [
            "Systematic intelligence collection from multiple sources",
            "Cross-source validation and verification techniques",
            "Pattern recognition across disparate data sources",
            "Threat assessment and risk evaluation"
          ],
          scenario_parameters: %{
            target_entity: "Sample Corporation XYZ",
            investigation_scope: [
              :corporate_structure,
              :financial_analysis,
              :regulatory_compliance,
              :key_personnel
            ],
            time_horizon: :comprehensive,
            classification: :confidential
          }
        }

      {:consciousness_research, :theory_of_mind_emergence} ->
        %{
          title: "Theory of Mind Emergence Experiment",
          description:
            "Study how agents develop understanding of other agents' mental states through interaction and observation.",
          agents_required: [
            :observer_agent,
            :subject_agent_1,
            :subject_agent_2,
            :metacognitive_analyzer
          ],
          duration_estimate: "60-90 minutes",
          complexity: :experimental,
          prerequisites: [
            "Theory of mind concepts",
            "Agent interaction protocols",
            "Cognitive assessment metrics"
          ],
          learning_objectives: [
            "Emergence of recursive mental modeling",
            "Development of empathetic responses",
            "Recognition of deceptive behavior",
            "Meta-cognitive awareness development"
          ],
          scenario_parameters: %{
            interaction_rounds: 10,
            deception_probability: 0.3,
            observation_depth: 3,
            cognitive_complexity: :increasing
          }
        }

      _ ->
        %{
          title: "Lab Scenario",
          description: "Interactive demonstration scenario",
          agents_required: [],
          duration_estimate: "15-30 minutes",
          complexity: :medium,
          prerequisites: [],
          learning_objectives: [],
          scenario_parameters: %{}
        }
    end
  end

  defp start_lab_scenario(category, scenario) do
    lab_id = generate_lab_id(category, scenario)

    # Get scenario configuration
    scenario_details = get_scenario_details(category, scenario)

    # Create required agents
    case create_scenario_agents(scenario_details.agents_required, lab_id) do
      {:ok, agent_ids} ->
        # Initialize scenario context on blackboard
        scenario_context = %{
          lab_id: lab_id,
          category: category,
          scenario: scenario,
          agents: agent_ids,
          parameters: scenario_details.scenario_parameters,
          started_at: DateTime.utc_now(),
          status: :active
        }

        :ok = Blackboard.post("lab:#{lab_id}", scenario_context)

        # Start coordinated scenario execution
        case execute_scenario(category, scenario, scenario_context) do
          {:ok, _execution_id} ->
            # Notify subscribers
            Phoenix.PubSub.broadcast(
              Sig.PubSub,
              "labs_updates",
              {:lab_started, lab_id, scenario_context}
            )

            {:ok, lab_id}

          {:error, reason} ->
            {:error, reason}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp create_scenario_agents(required_agents, lab_id) do
    agent_ids =
      Enum.map(required_agents, fn agent_role ->
        case AgentIntegration.create_osint_agent(agent_role, get_agent_capabilities(agent_role),
               investigation_type: :lab_scenario,
               lab_id: lab_id
             ) do
          {:ok, agent_id} ->
            # The coordination engine plans only over agents registered with it
            :ok =
              CoordinationEngine.register_agent(agent_id, get_agent_capabilities(agent_role), %{
                role: agent_role
              })

            agent_id

          {:error, reason} ->
            Logger.error("Failed to create agent #{agent_role}: #{inspect(reason)}")
            nil
        end
      end)

    valid_agents = Enum.filter(agent_ids, &(&1 != nil))

    if length(valid_agents) == length(required_agents) do
      {:ok, valid_agents}
    else
      {:error, "Failed to create all required agents"}
    end
  end

  defp execute_scenario(:crisis_negotiation, :hostage_negotiation, context) do
    # Crisis negotiation scenario execution
    investigation_spec = %{
      type: :crisis_negotiation,
      scenario: :hostage_negotiation,
      parameters: context.parameters,
      priority: :critical,
      coordination_required: true
    }

    case CoordinationEngine.coordinate_multi_agent_task(%{
           type: :crisis_response,
           description: "Crisis response for lab #{context.lab_id}",
           investigation: investigation_spec,
           agents: context.agents,
           coordination_channel: "crisis_coordination:#{context.lab_id}",
           blackboard_context: "lab:#{context.lab_id}"
         }) do
      {:ok, execution_id} ->
        {:ok, execution_id}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp execute_scenario(:osint_intelligence, :comprehensive_entity_investigation, context) do
    # OSINT investigation scenario
    investigation_spec = %{
      target: context.parameters.target_entity,
      scope: context.parameters.investigation_scope,
      type: :comprehensive_investigation,
      priority: :high
    }

    case AgentIntegration.start_investigation(investigation_spec, lab_context: context.lab_id) do
      {:ok, investigation_id, _coordination} ->
        {:ok, investigation_id}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp execute_scenario(:consciousness_research, :theory_of_mind_emergence, context) do
    # Theory of Mind experiment
    _experiment_spec = %{
      type: :theory_of_mind_emergence,
      agents: context.agents,
      parameters: context.parameters,
      observation_framework: :recursive_modeling
    }

    # Start consciousness research experiment (placeholder)
    execution_id = "tom_exp_#{System.system_time(:millisecond)}"
    {:ok, execution_id}
  end

  defp execute_scenario(_category, _scenario, _context) do
    # Generic scenario execution
    execution_id = "generic_#{System.system_time(:millisecond)}"
    {:ok, execution_id}
  end

  defp stop_lab_scenario(lab_id) do
    # Stop all agents and cleanup scenario
    case Blackboard.read("lab:#{lab_id}") do
      {:ok, context} ->
        # Stop associated agents and cleanup
        Enum.each(context.agents, fn agent_id ->
          # Agent cleanup would go here
          Logger.info("Stopping agent: #{agent_id}")
        end)

        # Clear blackboard context
        :ok = Blackboard.delete("lab:#{lab_id}")

        # Notify subscribers
        Phoenix.PubSub.broadcast(Sig.PubSub, "labs_updates", {:lab_stopped, lab_id})
        :ok

      {:error, _} ->
        {:error, "Lab context not found"}
    end
  end

  defp generate_lab_id(category, scenario) do
    timestamp = System.system_time(:millisecond)
    "lab_#{category}_#{scenario}_#{timestamp}"
  end

  defp get_agent_capabilities(:crisis_negotiator) do
    [:crisis_communication, :de_escalation, :psychological_assessment, :tactical_awareness]
  end

  defp get_agent_capabilities(:psychological_profiler) do
    [:behavioral_analysis, :risk_assessment, :intervention_planning, :crisis_psychology]
  end

  defp get_agent_capabilities(:intelligence_gatherer) do
    [:multi_source_intelligence, :cross_reference_analysis, :entity_relationship_mapping]
  end

  defp get_agent_capabilities(:semantic_analyzer) do
    [:pattern_recognition, :semantic_analysis, :temporal_analysis]
  end

  defp get_agent_capabilities(_default) do
    [:general_analysis, :coordination, :reporting]
  end

  @doc """
  Summarises `Sig.OSINT.ProviderRegistry.get_health_status/0`, a map of provider id to
  `%{status: ...}`, for the status card: how many providers are registered, healthy and
  unhealthy, and the card's state - `:unhealthy` when any provider is, `:healthy` when at
  least one was checked healthy and none is unhealthy, `:unchecked` otherwise.
  """
  @spec osint_provider_summary(map()) :: %{
          status: :healthy | :unhealthy | :unchecked,
          registered: non_neg_integer(),
          healthy: non_neg_integer(),
          unhealthy: non_neg_integer()
        }
  def osint_provider_summary(health) when is_map(health) do
    counts = health |> Map.values() |> Enum.frequencies_by(& &1.status)
    healthy = Map.get(counts, :healthy, 0)
    unhealthy = Map.get(counts, :unhealthy, 0)

    status =
      cond do
        unhealthy > 0 -> :unhealthy
        healthy > 0 -> :healthy
        true -> :unchecked
      end

    %{status: status, registered: map_size(health), healthy: healthy, unhealthy: unhealthy}
  end

  defp get_system_status do
    %{
      osint_providers: osint_provider_summary(ProviderRegistry.get_health_status()),
      agent_society: get_agent_society_status(),
      blackboard: get_blackboard_status(),
      prompt_library: :operational,
      last_updated: DateTime.utc_now()
    }
  end

  defp get_agent_society_status do
    # Get agent society system status
    :operational
  end

  defp get_blackboard_status do
    # Get blackboard system status
    :operational
  end

  defp get_performance_metrics do
    %{
      total_labs_run: 0,
      average_duration: 0,
      success_rate: 1.0,
      agent_utilization: 0.5,
      last_calculated: DateTime.utc_now()
    }
  end
end
