defmodule Sig.Training.ScenarioManager do
  @moduledoc """
  Training-as-a-Service scenario management for monetization.

  Manages training scenarios for police, military, academy, and corporate clients.
  This is the core monetization engine for Q1 kill-list strategy with 70%
  probability of 500k €/year revenue.

  Supported scenarios:
  - Negotiation training (basic/advanced)
  - Crisis response simulation
  - Hostage situation training
  - Corporate team conflict resolution
  - Diplomatic scenario training

  Features:
  - Pay-per-scenario model
  - Custom scenario creation
  - Replay and analysis
  - Multi-participant sessions
  - Progress tracking and certification
  """

  use GenServer
  require Logger

  alias Sig.Streaming.MessageProducer
  alias Sig.Persistence.AgentPersistence

  defstruct [
    :scenarios,
    :active_sessions,
    :pricing_config,
    :analytics
  ]

  # Scenario definitions for monetization
  @default_scenarios %{
    "negotiation_basic" => %{
      id: "negotiation_basic",
      title: "Basic Negotiation Training",
      description: "Fundamental negotiation skills with AI opponents",
      duration_minutes: 30,
      max_participants: 2,
      price_eur: 25,
      difficulty: :beginner,
      target_audience: [:police, :corporate, :academy],
      learning_objectives: [
        "Active listening techniques",
        "Finding common ground",
        "Managing emotions under pressure",
        "Basic de-escalation strategies"
      ]
    },
    "negotiation_advanced" => %{
      id: "negotiation_advanced",
      title: "Advanced Crisis Negotiation",
      description: "High-stakes negotiation with multiple variables",
      duration_minutes: 60,
      max_participants: 4,
      price_eur: 75,
      difficulty: :advanced,
      target_audience: [:police, :military, :security],
      learning_objectives: [
        "Multi-party negotiation dynamics",
        "Psychological pressure management",
        "Strategic concession planning",
        "Time-critical decision making"
      ]
    },
    "hostage_lite" => %{
      id: "hostage_lite",
      title: "Hostage Situation - Training Mode",
      description: "Realistic but controlled hostage scenario simulation",
      duration_minutes: 45,
      max_participants: 3,
      price_eur: 85,
      difficulty: :intermediate,
      target_audience: [:police, :security, :military],
      learning_objectives: [
        "Situation assessment protocols",
        "Communication with suspects",
        "Team coordination under stress",
        "Ethical decision making"
      ]
    },
    "corporate_conflict" => %{
      id: "corporate_conflict",
      title: "Corporate Team Conflict Resolution",
      description: "Workplace mediation and team dynamics",
      duration_minutes: 40,
      max_participants: 6,
      price_eur: 45,
      difficulty: :beginner,
      target_audience: [:corporate, :hr, :management],
      learning_objectives: [
        "Workplace mediation techniques",
        "Understanding team dynamics",
        "Conflict prevention strategies",
        "Professional communication"
      ]
    },
    "diplomatic_scenario" => %{
      id: "diplomatic_scenario",
      title: "International Diplomatic Simulation",
      description: "Multi-cultural negotiation with diplomatic protocols",
      duration_minutes: 90,
      max_participants: 8,
      price_eur: 150,
      difficulty: :expert,
      target_audience: [:government, :diplomatic, :academia],
      learning_objectives: [
        "Cultural sensitivity in negotiations",
        "International protocol adherence",
        "Long-term relationship building",
        "Complex multi-party agreements"
      ]
    }
  }

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  # Public API for monetization

  @doc "List available scenarios with pricing"
  def list_scenarios(filter \\ %{}) do
    GenServer.call(__MODULE__, {:list_scenarios, filter})
  end

  @doc "Purchase and start a training scenario"
  def start_scenario(scenario_id, participants, payment_token) do
    GenServer.call(__MODULE__, {:start_scenario, scenario_id, participants, payment_token})
  end

  @doc """
  Start a training session that the caller has already billed (used by
  `Sig.Revenue.CoreEngine`, which takes the payment itself).

  Expects `:customer_id` and `:scenario_type` (a scenario id such as `"negotiation_basic"`).
  Returns `{:ok, %{session_id: id, scenario: scenario}}` or `{:error, :scenario_not_found}`.
  """
  def start_customer_session(%{customer_id: customer_id, scenario_type: scenario_id}) do
    GenServer.call(__MODULE__, {:start_customer_session, scenario_id, customer_id})
  end

  @doc "End a training scenario and generate report"
  def end_scenario(session_id) do
    GenServer.call(__MODULE__, {:end_scenario, session_id})
  end

  @doc "Get training analytics for billing"
  def get_analytics(client_id \\ nil) do
    GenServer.call(__MODULE__, {:get_analytics, client_id})
  end

  @doc "Create custom scenario (premium pricing)"
  def create_custom_scenario(scenario_spec, client_id) do
    GenServer.call(__MODULE__, {:create_custom_scenario, scenario_spec, client_id})
  end

  # GenServer callbacks

  @impl true
  def init(_opts) do
    Logger.info("[ScenarioManager] Starting Training-as-a-Service monetization engine")

    state = %__MODULE__{
      scenarios: @default_scenarios,
      active_sessions: %{},
      pricing_config: load_pricing_config(),
      analytics: %{
        total_revenue: 0,
        sessions_completed: 0,
        unique_clients: MapSet.new(),
        scenario_popularity: %{}
      }
    }

    {:ok, state}
  end

  @impl true
  def handle_call({:list_scenarios, filter}, _from, state) do
    scenarios = filter_scenarios(state.scenarios, filter)

    enriched_scenarios =
      Enum.map(scenarios, fn {_id, scenario} ->
        Map.put(scenario, :estimated_revenue, calculate_scenario_revenue(scenario))
      end)

    {:reply, {:ok, enriched_scenarios}, state}
  end

  @impl true
  def handle_call({:start_scenario, scenario_id, participants, payment_token}, _from, state) do
    case Map.get(state.scenarios, scenario_id) do
      nil ->
        {:reply, {:error, :scenario_not_found}, state}

      scenario ->
        case validate_payment(payment_token, scenario.price_eur) do
          :ok ->
            {reply, new_state} = open_session(scenario_id, scenario, participants, state)
            {:reply, reply, new_state}

          {:error, reason} ->
            {:reply, {:error, {:payment_failed, reason}}, state}
        end
    end
  end

  @impl true
  def handle_call({:start_customer_session, scenario_id, customer_id}, _from, state) do
    case Map.get(state.scenarios, scenario_id) do
      nil ->
        {:reply, {:error, :scenario_not_found}, state}

      scenario ->
        # Payment was taken by the caller
        {reply, new_state} = open_session(scenario_id, scenario, [customer_id], state)
        {:reply, reply, new_state}
    end
  end

  @impl true
  def handle_call({:end_scenario, session_id}, _from, state) do
    case Map.get(state.active_sessions, session_id) do
      nil ->
        {:reply, {:error, :session_not_found}, state}

      session ->
        # Generate training report
        report = generate_training_report(session)

        # Persist session data
        AgentPersistence.store_message(session_id, %{
          type: :training_session_completed,
          session: session,
          report: report,
          completed_at: DateTime.utc_now()
        })

        # Stream completion event
        MessageProducer.queue_message(%{
          type: :training_scenario_completed,
          session_id: session_id,
          duration: DateTime.diff(DateTime.utc_now(), session.started_at, :minute),
          revenue_confirmed: session.revenue,
          timestamp: DateTime.utc_now()
        })

        new_state = %{
          state
          | active_sessions: Map.delete(state.active_sessions, session_id),
            analytics: update_analytics(state.analytics, :scenario_completed, session)
        }

        {:reply, {:ok, report}, new_state}
    end
  end

  @impl true
  def handle_call({:get_analytics, client_id}, _from, state) do
    analytics =
      case client_id do
        nil -> state.analytics
        client -> filter_analytics_by_client(state.analytics, client)
      end

    enriched_analytics =
      Map.merge(analytics, %{
        monthly_recurring_revenue: calculate_monthly_revenue(analytics),
        growth_rate: calculate_growth_rate(analytics),
        popular_scenarios: get_popular_scenarios(state.scenarios, analytics),
        projected_annual: project_annual_revenue(analytics)
      })

    {:reply, {:ok, enriched_analytics}, state}
  end

  @impl true
  def handle_call({:create_custom_scenario, scenario_spec, client_id}, _from, state) do
    # Custom scenarios are premium priced at 3x base rate
    # €2.5 per minute
    base_price = scenario_spec[:duration_minutes] * 2.5
    # 3x multiplier for custom content
    custom_price = base_price * 3

    custom_scenario =
      Map.merge(scenario_spec, %{
        id: "custom_#{generate_scenario_id()}",
        price_eur: custom_price,
        target_audience: [:custom],
        created_for: client_id,
        created_at: DateTime.utc_now()
      })

    new_scenarios = Map.put(state.scenarios, custom_scenario.id, custom_scenario)
    new_state = %{state | scenarios: new_scenarios}

    # Stream custom scenario creation for sales tracking
    MessageProducer.queue_message(%{
      type: :custom_scenario_created,
      scenario_id: custom_scenario.id,
      client_id: client_id,
      price_eur: custom_price,
      timestamp: DateTime.utc_now()
    })

    {:reply, {:ok, custom_scenario}, new_state}
  end

  # Private functions

  # Opens a paid session: starts its agents, streams the event and records it
  defp open_session(scenario_id, scenario, participants, state) do
    session_id = generate_session_id()

    session = %{
      id: session_id,
      scenario_id: scenario_id,
      participants: participants,
      started_at: DateTime.utc_now(),
      status: :active,
      payment_confirmed: true,
      revenue: scenario.price_eur
    }

    # Start scenario agents
    spawn(fn -> initialize_scenario_agents(scenario_id, session_id, participants) end)

    # Stream training event for analytics
    MessageProducer.queue_message(%{
      type: :training_scenario_started,
      scenario_id: scenario_id,
      session_id: session_id,
      participants: length(participants),
      revenue: scenario.price_eur,
      timestamp: DateTime.utc_now()
    })

    new_state = %{
      state
      | active_sessions: Map.put(state.active_sessions, session_id, session),
        analytics: update_analytics(state.analytics, :scenario_started, scenario)
    }

    {{:ok, %{session_id: session_id, scenario: scenario}}, new_state}
  end

  defp load_pricing_config do
    %{
      base_multiplier: 1.0,
      volume_discounts: %{
        # 5% discount for 10+ scenarios
        10 => 0.05,
        # 10% discount for 50+ scenarios
        50 => 0.10,
        # 15% discount for 100+ scenarios
        100 => 0.15
      },
      currency: "EUR",
      payment_methods: [:stripe, :bank_transfer, :corporate_billing]
    }
  end

  defp filter_scenarios(scenarios, filter) do
    scenarios
    |> Enum.filter(fn {_id, scenario} ->
      matches_filter?(scenario, filter)
    end)
  end

  defp matches_filter?(scenario, filter) do
    Enum.all?(filter, fn {key, value} ->
      case key do
        :target_audience -> value in scenario.target_audience
        :max_price -> scenario.price_eur <= value
        :difficulty -> scenario.difficulty == value
        :max_duration -> scenario.duration_minutes <= value
        _ -> true
      end
    end)
  end

  defp validate_payment(payment_token, _amount_eur) do
    # Mock payment validation - in production integrate with Stripe
    case payment_token do
      "valid_" <> _ -> :ok
      "invalid_" <> _ -> {:error, :invalid_token}
      _ -> {:error, :payment_service_unavailable}
    end
  end

  defp initialize_scenario_agents(scenario_id, session_id, _participants) do
    Logger.info("[ScenarioManager] Initializing agents for scenario #{scenario_id}")

    # Start scenario-specific agents based on training type
    case scenario_id do
      "negotiation_" <> _ ->
        # Start negotiation opponent agent
        {:ok, _agent} =
          Sig.Agents.EnhancedAgent.start_link(
            id: "negotiation_opponent_#{session_id}",
            type: :training_opponent,
            capabilities: ["negotiation", "pressure_testing", "scenario_guidance"],
            streaming: true
          )

      "hostage_lite" ->
        # Start hostage scenario coordinator + suspect
        {:ok, _coordinator} =
          Sig.Agents.EnhancedAgent.start_link(
            id: "hostage_coordinator_#{session_id}",
            type: :scenario_coordinator,
            capabilities: ["scenario_control", "evaluation", "safety_monitoring"]
          )

      _ ->
        # Generic training facilitator
        {:ok, _facilitator} =
          Sig.Agents.EnhancedAgent.start_link(
            id: "facilitator_#{session_id}",
            type: :training_facilitator,
            capabilities: ["guidance", "evaluation", "progress_tracking"]
          )
    end
  end

  defp generate_training_report(session) do
    %{
      session_id: session.id,
      scenario_id: session.scenario_id,
      participants: length(session.participants),
      duration: DateTime.diff(DateTime.utc_now(), session.started_at, :minute),
      # Completed scenarios have 100% rate
      completion_rate: 1.0,
      learning_objectives_met: generate_mock_objectives_score(),
      performance_metrics: generate_mock_performance_metrics(),
      recommendations: generate_recommendations(session.scenario_id),
      revenue_generated: session.revenue,
      generated_at: DateTime.utc_now()
    }
  end

  defp generate_mock_objectives_score do
    # Mock learning objectives assessment
    %{
      # 60-100%
      communication_skills: :rand.uniform(40) + 60,
      # 65-100%
      problem_solving: :rand.uniform(35) + 65,
      # 70-100%
      stress_management: :rand.uniform(30) + 70,
      # 75-100%
      team_coordination: :rand.uniform(25) + 75
    }
  end

  defp generate_mock_performance_metrics do
    %{
      # 15-45 seconds
      response_time_avg: :rand.uniform(30) + 15,
      # 80-100%
      decision_accuracy: :rand.uniform(20) + 80,
      # 10-40% stress
      stress_indicators: :rand.uniform(30) + 10,
      # 85-100%
      collaboration_score: :rand.uniform(15) + 85
    }
  end

  defp generate_recommendations(scenario_id) do
    base_recommendations = [
      "Continue practicing active listening techniques",
      "Focus on maintaining calm under pressure",
      "Review de-escalation strategies for future scenarios"
    ]

    case scenario_id do
      "negotiation_" <> _ ->
        ["Consider advanced negotiation certification" | base_recommendations]

      "hostage_lite" ->
        ["Practice tactical communication protocols" | base_recommendations]

      _ ->
        base_recommendations
    end
  end

  defp update_analytics(analytics, event_type, data) do
    case event_type do
      :scenario_started ->
        %{
          analytics
          | scenario_popularity: Map.update(analytics.scenario_popularity, data.id, 1, &(&1 + 1))
        }

      :scenario_completed ->
        %{
          analytics
          | total_revenue: analytics.total_revenue + data.revenue,
            sessions_completed: analytics.sessions_completed + 1,
            unique_clients: MapSet.put(analytics.unique_clients, "client_#{data.id}")
        }
    end
  end

  defp calculate_scenario_revenue(scenario) do
    # Estimate potential monthly revenue based on scenario pricing and target audience
    audience_multiplier =
      case scenario.target_audience do
        audiences when is_list(audiences) ->
          cond do
            :government in audiences or :military in audiences -> 50
            :corporate in audiences -> 30
            :police in audiences -> 25
            true -> 15
          end

        _ ->
          15
      end

    scenario.price_eur * audience_multiplier
  end

  defp calculate_monthly_revenue(analytics) do
    # Simple projection based on completed sessions
    if analytics.sessions_completed > 0 do
      analytics.total_revenue * 30 / analytics.sessions_completed
    else
      0
    end
  end

  defp calculate_growth_rate(_analytics) do
    # Mock growth rate - in production track over time
    # 5-25% monthly growth
    :rand.uniform(20) + 5
  end

  defp get_popular_scenarios(scenarios, analytics) do
    analytics.scenario_popularity
    |> Enum.sort_by(&elem(&1, 1), :desc)
    |> Enum.take(3)
    |> Enum.map(fn {scenario_id, count} ->
      %{scenario: scenarios[scenario_id], usage_count: count}
    end)
  end

  defp project_annual_revenue(analytics) do
    monthly = calculate_monthly_revenue(analytics)
    annual_base = monthly * 12

    # Factor in growth and seasonal variations
    # 30% growth factor
    annual_base * 1.3
  end

  defp generate_session_id do
    "training_" <> (:crypto.strong_rand_bytes(8) |> Base.url_encode64(padding: false))
  end

  defp generate_scenario_id do
    :crypto.strong_rand_bytes(4) |> Base.url_encode64(padding: false)
  end

  defp filter_analytics_by_client(_analytics, _client_id) do
    # Mock client-specific analytics
    %{
      total_revenue: :rand.uniform(5000) + 1000,
      sessions_completed: :rand.uniform(50) + 10,
      favorite_scenarios: ["negotiation_basic", "corporate_conflict"]
    }
  end
end
