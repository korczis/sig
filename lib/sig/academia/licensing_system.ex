defmodule Sig.Academia.LicensingSystem do
  @moduledoc """
  Academia Licensing (EdTech) system for educational institutions.

  Revenue Model: 70% probability, €300k/year potential
  Target Market: Universities, research institutions, educational organizations
  License Model: 5-10k €/year per institution, targeting 10+ university partners

  Crystal Clear Analytical Scenarios:
  1. Psychology Research Simulation - Student-therapist interaction analysis
  2. Business Negotiation Training - MBA program role-playing scenarios
  3. Medical Ethics Decision Making - Healthcare ethics training simulations
  4. Legal Case Study Analysis - Law school moot court preparation
  5. Crisis Management Training - Emergency response decision analysis
  6. Cross-Cultural Communication - International business interaction training
  7. Leadership Development - Management scenario role-playing
  8. Conflict Resolution Training - Mediation and arbitration practice
  9. Research Methodology Training - Hypothesis testing and analysis
  10. Data Science Ethics - AI/ML bias detection and mitigation training

  Features:
  - Institutional multi-user licensing with role-based access
  - Curriculum integration with LMS (Moodle, Canvas, Blackboard)
  - Student performance analytics and progress tracking
  - Instructor dashboard with scenario management
  - Research data export for academic publications
  - White-label customization for university branding
  """

  use GenServer
  require Logger

  alias Sig.Traits.Engine
  alias Sig.Streaming.MessageProducer

  @educational_scenarios %{
    psychology_research: %{
      name: "Psychology Research Simulation",
      description: "Student-therapist interaction analysis with ethical considerations",
      duration_minutes: 45,
      participants: 2,
      learning_objectives: [
        "Develop therapeutic communication skills",
        "Understand ethical boundaries in therapy",
        "Practice active listening techniques",
        "Analyze transference and countertransference"
      ],
      assessment_criteria: [
        :empathic_response,
        :ethical_awareness,
        :communication_clarity,
        :professional_boundaries
      ],
      base_price: 25.0,
      complexity: :intermediate
    },
    business_negotiation: %{
      name: "Business Negotiation Training",
      description: "MBA program role-playing scenarios for negotiation skills",
      duration_minutes: 60,
      participants: 3,
      learning_objectives: [
        "Master win-win negotiation strategies",
        "Understand cultural negotiation differences",
        "Practice pressure management techniques",
        "Develop value creation skills"
      ],
      assessment_criteria: [
        :strategic_thinking,
        :persuasion_skills,
        :cultural_awareness,
        :deal_structuring
      ],
      base_price: 45.0,
      complexity: :advanced
    },
    medical_ethics: %{
      name: "Medical Ethics Decision Making",
      description: "Healthcare ethics training simulations for medical students",
      duration_minutes: 50,
      participants: 4,
      learning_objectives: [
        "Apply bioethical principles to clinical scenarios",
        "Navigate end-of-life decision making",
        "Understand informed consent complexities",
        "Practice ethical consultation skills"
      ],
      assessment_criteria: [
        :ethical_reasoning,
        :patient_advocacy,
        :decision_consistency,
        :stakeholder_consideration
      ],
      base_price: 55.0,
      complexity: :expert
    },
    legal_case_study: %{
      name: "Legal Case Study Analysis",
      description: "Law school moot court preparation and case analysis",
      duration_minutes: 90,
      participants: 6,
      learning_objectives: [
        "Develop legal argumentation skills",
        "Practice courtroom presentation",
        "Master case law analysis",
        "Understand procedural requirements"
      ],
      assessment_criteria: [
        :legal_reasoning,
        :oral_advocacy,
        :case_analysis,
        :procedural_knowledge
      ],
      base_price: 75.0,
      complexity: :expert
    },
    crisis_management: %{
      name: "Crisis Management Training",
      description: "Emergency response decision analysis for leadership programs",
      duration_minutes: 40,
      participants: 5,
      learning_objectives: [
        "Develop rapid decision-making skills",
        "Practice stakeholder communication",
        "Understand crisis escalation patterns",
        "Master resource allocation under pressure"
      ],
      assessment_criteria: [
        :decision_speed,
        :stakeholder_management,
        :resource_optimization,
        :stress_management
      ],
      base_price: 40.0,
      complexity: :advanced
    },
    cross_cultural_communication: %{
      name: "Cross-Cultural Communication",
      description: "International business interaction training scenarios",
      duration_minutes: 35,
      participants: 4,
      learning_objectives: [
        "Recognize cultural communication patterns",
        "Adapt communication styles appropriately",
        "Navigate cultural misunderstandings",
        "Build international rapport"
      ],
      assessment_criteria: [
        :cultural_sensitivity,
        :adaptation_flexibility,
        :rapport_building,
        :conflict_prevention
      ],
      base_price: 30.0,
      complexity: :intermediate
    },
    leadership_development: %{
      name: "Leadership Development",
      description: "Management scenario role-playing for executive education",
      duration_minutes: 75,
      participants: 8,
      learning_objectives: [
        "Practice transformational leadership",
        "Develop team motivation strategies",
        "Navigate organizational change",
        "Build executive presence"
      ],
      assessment_criteria: [
        :inspirational_leadership,
        :team_dynamics,
        :change_management,
        :executive_presence
      ],
      base_price: 85.0,
      complexity: :expert
    },
    conflict_resolution: %{
      name: "Conflict Resolution Training",
      description: "Mediation and arbitration practice for law and business students",
      duration_minutes: 55,
      participants: 5,
      learning_objectives: [
        "Master mediation techniques",
        "Understand arbitration processes",
        "Develop neutral facilitation skills",
        "Practice interest-based negotiation"
      ],
      assessment_criteria: [
        :neutrality_maintenance,
        :facilitation_skills,
        :solution_creativity,
        :process_management
      ],
      base_price: 50.0,
      complexity: :advanced
    },
    research_methodology: %{
      name: "Research Methodology Training",
      description: "Hypothesis testing and analysis for graduate students",
      duration_minutes: 65,
      participants: 3,
      learning_objectives: [
        "Design robust research methodologies",
        "Practice statistical analysis techniques",
        "Understand bias detection methods",
        "Develop peer review skills"
      ],
      assessment_criteria: [
        :methodology_rigor,
        :statistical_competence,
        :bias_awareness,
        :critical_evaluation
      ],
      base_price: 40.0,
      complexity: :advanced
    },
    data_science_ethics: %{
      name: "Data Science Ethics",
      description: "AI/ML bias detection and mitigation training for computer science",
      duration_minutes: 80,
      participants: 4,
      learning_objectives: [
        "Identify algorithmic bias patterns",
        "Implement bias mitigation strategies",
        "Understand fairness metrics",
        "Practice ethical AI development"
      ],
      assessment_criteria: [
        :bias_detection,
        :fairness_understanding,
        :mitigation_creativity,
        :ethical_consistency
      ],
      base_price: 60.0,
      complexity: :expert
    }
  }

  @license_tiers %{
    basic: %{
      name: "Basic Educational License",
      # €5k/year
      annual_fee: 5000.0,
      max_concurrent_users: 50,
      max_scenarios_per_month: 100,
      included_scenarios: 3,
      support_level: :standard,
      analytics: :basic,
      custom_branding: false
    },
    standard: %{
      name: "Standard University License",
      # €8k/year
      annual_fee: 8000.0,
      max_concurrent_users: 200,
      max_scenarios_per_month: 500,
      included_scenarios: 7,
      support_level: :priority,
      analytics: :advanced,
      custom_branding: true
    },
    premium: %{
      name: "Premium Research License",
      # €12k/year
      annual_fee: 12000.0,
      max_concurrent_users: 500,
      max_scenarios_per_month: 2000,
      included_scenarios: 10,
      support_level: :premium,
      analytics: :research_grade,
      custom_branding: true,
      data_export: true,
      white_label: true
    }
  }

  defstruct [
    :institution_id,
    :license_type,
    :contact_email,
    :active_scenarios,
    :usage_analytics,
    :licensing_agent_id,
    :lms_integration,
    :custom_scenarios
  ]

  ## Public API

  def start_link(opts \\ []) do
    institution_id = Keyword.get(opts, :institution_id, "edu_#{:rand.uniform(10000)}")
    GenServer.start_link(__MODULE__, opts, name: via_tuple(institution_id))
  end

  def create_institution_license(institution_id, license_type, contact_email, opts \\ []) do
    GenServer.call(
      via_tuple(institution_id),
      {:create_license, license_type, contact_email, opts}
    )
  end

  def start_educational_scenario(institution_id, scenario_type, instructor_id, student_ids) do
    GenServer.call(
      via_tuple(institution_id),
      {:start_scenario, scenario_type, instructor_id, student_ids}
    )
  end

  def get_usage_analytics(institution_id, timeframe \\ :current_month) do
    GenServer.call(via_tuple(institution_id), {:get_analytics, timeframe})
  end

  def integrate_with_lms(institution_id, lms_type, lms_config)
      when lms_type in [:moodle, :canvas, :blackboard] do
    GenServer.cast(via_tuple(institution_id), {:integrate_lms, lms_type, lms_config})
  end

  def export_research_data(institution_id, scenario_types, date_range) do
    GenServer.call(via_tuple(institution_id), {:export_research_data, scenario_types, date_range})
  end

  def create_custom_scenario(institution_id, scenario_definition) do
    GenServer.call(via_tuple(institution_id), {:create_custom_scenario, scenario_definition})
  end

  def get_student_performance_report(institution_id, student_id, scenario_types) do
    GenServer.call(via_tuple(institution_id), {:student_performance, student_id, scenario_types})
  end

  ## GenServer Implementation

  @impl true
  def init(opts) do
    institution_id = Keyword.get(opts, :institution_id, "edu_#{:rand.uniform(10000)}")
    license_type = Keyword.get(opts, :license_type, :basic)

    # Initialize educational licensing agent with specialized academic traits
    # Engine.initialize_tabula_rasa/2 replies {:ok, :initialized}; the id is ours
    licensing_agent_id = "edu_agent_#{institution_id}"

    {:ok, :initialized} =
      Engine.initialize_tabula_rasa(licensing_agent_id, specialized_educational_traits())

    state = %__MODULE__{
      institution_id: institution_id,
      license_type: license_type,
      contact_email: Keyword.get(opts, :contact_email),
      active_scenarios: %{},
      usage_analytics: initialize_usage_analytics(),
      licensing_agent_id: licensing_agent_id,
      lms_integration: nil,
      custom_scenarios: %{}
    }

    Logger.info("[AcademiaLicensing] Initialized license for institution #{institution_id}")

    # Schedule monthly analytics reporting
    # 30 days
    :timer.send_interval(2592000_000, :generate_monthly_report)

    {:ok, state}
  end

  @impl true
  def handle_call({:create_license, license_type, contact_email, _opts}, _from, state) do
    license_config = @license_tiers[license_type]

    if license_config do
      updated_state = %{state | license_type: license_type, contact_email: contact_email}

      # Stream license creation event
      MessageProducer.queue_message(%{
        type: :license_created,
        institution_id: state.institution_id,
        license_type: license_type,
        annual_fee: license_config.annual_fee,
        timestamp: DateTime.utc_now()
      })

      license_details =
        Map.merge(license_config, %{
          institution_id: state.institution_id,
          created_at: DateTime.utc_now(),
          status: :active
        })

      {:reply, {:ok, license_details}, updated_state}
    else
      {:reply, {:error, :invalid_license_type}, state}
    end
  end

  @impl true
  def handle_call({:start_scenario, scenario_type, instructor_id, student_ids}, _from, state) do
    scenario_config = @educational_scenarios[scenario_type]
    license_config = @license_tiers[state.license_type]

    cond do
      !scenario_config ->
        {:reply, {:error, :unknown_scenario}, state}

      length(student_ids) > license_config.max_concurrent_users ->
        {:reply, {:error, :user_limit_exceeded}, state}

      get_monthly_scenario_count(state) >= license_config.max_scenarios_per_month ->
        {:reply, {:error, :scenario_limit_exceeded}, state}

      true ->
        session_id = "edu_session_#{:rand.uniform(100_000)}"

        # Create educational session with specialized agents
        session_data =
          create_educational_session(
            session_id,
            scenario_type,
            scenario_config,
            instructor_id,
            student_ids,
            state
          )

        # Update active scenarios
        updated_active =
          Map.put(state.active_scenarios, session_id, %{
            scenario_type: scenario_type,
            instructor_id: instructor_id,
            student_ids: student_ids,
            started_at: DateTime.utc_now(),
            session_data: session_data
          })

        # Update usage analytics
        updated_analytics = increment_usage_counter(state.usage_analytics, scenario_type)

        # Stream scenario start event
        MessageProducer.queue_message(%{
          type: :educational_scenario_started,
          institution_id: state.institution_id,
          session_id: session_id,
          scenario_type: scenario_type,
          # +1 for instructor
          participant_count: length(student_ids) + 1,
          timestamp: DateTime.utc_now()
        })

        {:reply, {:ok, session_data},
         %{state | active_scenarios: updated_active, usage_analytics: updated_analytics}}
    end
  end

  @impl true
  def handle_call({:get_analytics, timeframe}, _from, state) do
    analytics = generate_analytics_report(state.usage_analytics, timeframe, state)
    {:reply, analytics, state}
  end

  @impl true
  def handle_call({:export_research_data, scenario_types, date_range}, _from, state) do
    license_config = @license_tiers[state.license_type]

    if Map.get(license_config, :data_export, false) do
      research_data = extract_research_data(scenario_types, date_range, state)
      {:reply, {:ok, research_data}, state}
    else
      {:reply, {:error, :data_export_not_available}, state}
    end
  end

  @impl true
  def handle_call({:create_custom_scenario, scenario_definition}, _from, state) do
    license_config = @license_tiers[state.license_type]

    if Map.get(license_config, :white_label, false) do
      custom_scenario_id = "custom_#{:rand.uniform(10000)}"

      # Use educational agent to validate and enhance scenario definition
      enhanced_scenario =
        enhance_scenario_with_agent(scenario_definition, state.licensing_agent_id)

      updated_custom_scenarios =
        Map.put(state.custom_scenarios, custom_scenario_id, enhanced_scenario)

      {:reply, {:ok, %{id: custom_scenario_id, scenario: enhanced_scenario}},
       %{state | custom_scenarios: updated_custom_scenarios}}
    else
      {:reply, {:error, :custom_scenarios_not_available}, state}
    end
  end

  @impl true
  def handle_call({:student_performance, student_id, scenario_types}, _from, state) do
    performance_report = generate_student_performance_report(student_id, scenario_types, state)
    {:reply, performance_report, state}
  end

  @impl true
  def handle_cast({:integrate_lms, lms_type, lms_config}, state) do
    integration_config = %{
      type: lms_type,
      config: lms_config,
      integrated_at: DateTime.utc_now(),
      status: :active
    }

    Logger.info("[AcademiaLicensing] Integrated with LMS: #{lms_type}")

    {:noreply, %{state | lms_integration: integration_config}}
  end

  @impl true
  def handle_info(:generate_monthly_report, state) do
    # Generate comprehensive monthly usage and performance report
    monthly_report = generate_monthly_institutional_report(state)

    # Send report to institution contact
    send_monthly_report_to_institution(monthly_report, state)

    # Stream monthly report event
    MessageProducer.queue_message(%{
      type: :monthly_academic_report,
      institution_id: state.institution_id,
      report_summary: monthly_report.summary,
      timestamp: DateTime.utc_now()
    })

    Logger.info("[AcademiaLicensing] Generated monthly report for #{state.institution_id}")

    {:noreply, state}
  end

  ## Private Functions

  defp create_educational_session(
         session_id,
         scenario_type,
         scenario_config,
         instructor_id,
         student_ids,
         state
       ) do
    # Create specialized educational agents for each participant
    participant_agents =
      create_educational_agents(scenario_type, instructor_id, student_ids, state)

    # Initialize scenario with educational objectives and assessment criteria
    scenario_session = %{
      session_id: session_id,
      scenario_type: scenario_type,
      learning_objectives: scenario_config.learning_objectives,
      assessment_criteria: scenario_config.assessment_criteria,
      duration_minutes: scenario_config.duration_minutes,
      participants: participant_agents,
      institution_id: state.institution_id,
      started_at: DateTime.utc_now(),
      status: :active,
      analytics_collection: true,
      real_time_feedback: true
    }

    # The licensing system owns its educational sessions (handle_call/3 stores them in
    # :active_scenarios); Sig.Training.ScenarioManager runs paid catalog sessions only.
    scenario_session
  end

  defp create_educational_agents(scenario_type, instructor_id, student_ids, state) do
    # Create instructor agent with teaching-focused traits
    instructor_agent = create_instructor_agent(instructor_id, scenario_type, state)

    # Create student agents with learning-focused traits
    student_agents =
      Enum.map(student_ids, fn student_id ->
        create_student_agent(student_id, scenario_type, state)
      end)

    %{
      instructor: instructor_agent,
      students: student_agents
    }
  end

  defp create_instructor_agent(instructor_id, scenario_type, _state) do
    instructor_traits = specialized_instructor_traits(scenario_type)

    # Engine.initialize_tabula_rasa/2 replies {:ok, :initialized}; the id is ours
    agent_id = "instructor_#{instructor_id}"
    {:ok, :initialized} = Engine.initialize_tabula_rasa(agent_id, instructor_traits)

    %{
      user_id: instructor_id,
      agent_id: agent_id,
      role: :instructor,
      scenario_expertise: get_scenario_expertise(scenario_type),
      teaching_style: determine_teaching_style(instructor_traits)
    }
  end

  defp create_student_agent(student_id, scenario_type, _state) do
    student_traits = specialized_student_traits(scenario_type)

    # Engine.initialize_tabula_rasa/2 replies {:ok, :initialized}; the id is ours
    agent_id = "student_#{student_id}"
    {:ok, :initialized} = Engine.initialize_tabula_rasa(agent_id, student_traits)

    %{
      user_id: student_id,
      agent_id: agent_id,
      role: :student,
      learning_preferences: determine_learning_preferences(student_traits),
      # Can be customized based on student history
      skill_level: :beginner
    }
  end

  defp get_scenario_expertise(scenario_type) do
    expertise_map = %{
      psychology_research: [:therapeutic_communication, :ethical_awareness, :research_methodology],
      business_negotiation: [:strategic_thinking, :cultural_awareness, :deal_structuring],
      medical_ethics: [:bioethical_principles, :clinical_decision_making, :patient_advocacy],
      legal_case_study: [:legal_reasoning, :case_analysis, :oral_advocacy],
      crisis_management: [:decision_making, :stakeholder_management, :stress_management],
      cross_cultural_communication: [:cultural_sensitivity, :adaptation_skills, :rapport_building],
      leadership_development: [:inspirational_leadership, :team_dynamics, :change_management],
      conflict_resolution: [:mediation_skills, :neutral_facilitation, :interest_based_negotiation],
      research_methodology: [:methodology_design, :statistical_analysis, :bias_detection],
      data_science_ethics: [:algorithmic_bias, :fairness_metrics, :ethical_ai_development]
    }

    Map.get(expertise_map, scenario_type, [:general_education])
  end

  defp determine_teaching_style(traits) do
    # Analyze instructor traits to determine optimal teaching approach
    empathy_level = get_trait_value(traits, :empathic_resonance, 0.5)
    structure_preference = get_trait_value(traits, :systematic_thinking, 0.5)

    cond do
      empathy_level > 0.7 and structure_preference > 0.7 -> :supportive_structured
      empathy_level > 0.7 -> :collaborative_facilitative
      structure_preference > 0.7 -> :direct_instructional
      true -> :adaptive_mixed
    end
  end

  defp determine_learning_preferences(traits) do
    # Analyze student traits to customize learning experience
    curiosity_level = get_trait_value(traits, :curiosity_intensity, 0.5)
    social_preference = get_trait_value(traits, :social_engagement, 0.5)
    analytical_preference = get_trait_value(traits, :analytical_rigor, 0.5)

    preferences = []

    preferences =
      if curiosity_level > 0.6, do: [:exploratory_learning | preferences], else: preferences

    preferences =
      if social_preference > 0.6, do: [:collaborative_learning | preferences], else: preferences

    preferences =
      if analytical_preference > 0.6, do: [:analytical_learning | preferences], else: preferences

    if length(preferences) == 0, do: [:balanced_approach], else: preferences
  end

  defp get_trait_value(traits, trait_name, default) do
    case Enum.find(traits, fn {name, _} -> name == trait_name end) do
      nil -> default
      {_, value} -> value
    end
  end

  defp specialized_educational_traits do
    [
      # Educational expertise traits
      {:pedagogical_knowledge, 0.85},
      {:curriculum_design, 0.8},
      {:assessment_design, 0.8},
      {:learning_analytics, 0.75},

      # Communication and facilitation
      {:clear_communication, 0.9},
      {:active_listening, 0.85},
      {:facilitation_skills, 0.8},
      {:feedback_delivery, 0.8},

      # Research and analysis
      {:research_methodology, 0.8},
      {:data_interpretation, 0.75},
      {:statistical_literacy, 0.7},
      {:bias_awareness, 0.85},

      # Technology integration
      {:digital_literacy, 0.8},
      {:lms_integration, 0.75},
      {:analytics_interpretation, 0.7},
      {:system_integration, 0.7},

      # Student support
      {:empathic_resonance, 0.8},
      {:student_motivation, 0.85},
      {:individual_adaptation, 0.8},
      {:inclusive_practices, 0.85}
    ]
  end

  defp specialized_instructor_traits(scenario_type) do
    base_instructor_traits = [
      {:pedagogical_expertise, 0.9},
      {:subject_mastery, 0.85},
      {:facilitation_skills, 0.8},
      {:assessment_skills, 0.8},
      {:empathic_resonance, 0.75},
      {:clear_communication, 0.85},
      {:adaptability, 0.8},
      {:student_motivation, 0.8}
    ]

    scenario_specific_traits =
      case scenario_type do
        :psychology_research ->
          [{:therapeutic_knowledge, 0.9}, {:ethical_awareness, 0.95}, {:research_skills, 0.85}]

        :business_negotiation ->
          [
            {:strategic_thinking, 0.9},
            {:cultural_competence, 0.8},
            {:deal_making_experience, 0.85}
          ]

        :medical_ethics ->
          [{:bioethical_expertise, 0.95}, {:clinical_experience, 0.8}, {:moral_reasoning, 0.9}]

        :legal_case_study ->
          [{:legal_expertise, 0.9}, {:argumentation_skills, 0.85}, {:procedural_knowledge, 0.8}]

        :crisis_management ->
          [{:decision_making_speed, 0.9}, {:stress_management, 0.85}, {:leadership_skills, 0.8}]

        _ ->
          [{:domain_expertise, 0.8}]
      end

    base_instructor_traits ++ scenario_specific_traits
  end

  defp specialized_student_traits(scenario_type) do
    base_student_traits = [
      {:curiosity_intensity, 0.7},
      {:learning_motivation, 0.8},
      {:collaboration_skills, 0.6},
      {:critical_thinking, 0.65},
      {:adaptability, 0.7},
      {:attention_span, 0.6},
      {:self_reflection, 0.6},
      {:knowledge_retention, 0.7}
    ]

    scenario_specific_traits =
      case scenario_type do
        :psychology_research ->
          [{:empathy_development, 0.6}, {:ethical_sensitivity, 0.7}, {:observation_skills, 0.65}]

        :business_negotiation ->
          [{:strategic_awareness, 0.6}, {:persuasion_interest, 0.65}, {:cultural_awareness, 0.6}]

        :medical_ethics ->
          [{:moral_development, 0.7}, {:patient_empathy, 0.75}, {:decision_frameworks, 0.6}]

        :legal_case_study ->
          [
            {:analytical_reasoning, 0.7},
            {:argumentation_interest, 0.65},
            {:detail_orientation, 0.7}
          ]

        :crisis_management ->
          [{:pressure_tolerance, 0.6}, {:quick_thinking, 0.65}, {:team_coordination, 0.6}]

        _ ->
          [{:general_aptitude, 0.65}]
      end

    base_student_traits ++ scenario_specific_traits
  end

  defp initialize_usage_analytics do
    %{
      total_scenarios_run: 0,
      scenarios_by_type: %{},
      monthly_usage: %{},
      participant_hours: 0.0,
      instructor_satisfaction: [],
      student_performance_metrics: [],
      lms_integration_usage: 0,
      custom_scenarios_created: 0
    }
  end

  defp increment_usage_counter(analytics, scenario_type) do
    current_month = Date.utc_today() |> Date.beginning_of_month()

    %{
      analytics
      | total_scenarios_run: analytics.total_scenarios_run + 1,
        scenarios_by_type: Map.update(analytics.scenarios_by_type, scenario_type, 1, &(&1 + 1)),
        monthly_usage: Map.update(analytics.monthly_usage, current_month, 1, &(&1 + 1))
    }
  end

  defp get_monthly_scenario_count(state) do
    current_month = Date.utc_today() |> Date.beginning_of_month()
    Map.get(state.usage_analytics.monthly_usage, current_month, 0)
  end

  defp generate_analytics_report(analytics, timeframe, state) do
    base_report = %{
      institution_id: state.institution_id,
      license_type: state.license_type,
      reporting_period: timeframe,
      generated_at: DateTime.utc_now()
    }

    case timeframe do
      :current_month ->
        current_month = Date.utc_today() |> Date.beginning_of_month()
        monthly_usage = Map.get(analytics.monthly_usage, current_month, 0)

        Map.merge(base_report, %{
          scenarios_this_month: monthly_usage,
          most_popular_scenarios: get_top_scenarios(analytics.scenarios_by_type, 5),
          utilization_rate: calculate_utilization_rate(monthly_usage, state.license_type),
          active_instructors: count_active_instructors(state),
          active_students: count_active_students(state)
        })

      :academic_year ->
        academic_year_start = get_academic_year_start()
        academic_usage = calculate_academic_year_usage(analytics, academic_year_start)

        Map.merge(base_report, %{
          total_scenarios_academic_year: academic_usage.total_scenarios,
          average_monthly_usage: academic_usage.average_monthly,
          growth_trend: academic_usage.growth_trend,
          student_performance_trend: academic_usage.performance_trend,
          instructor_satisfaction_average:
            calculate_average_satisfaction(analytics.instructor_satisfaction)
        })

      _ ->
        Map.merge(base_report, %{
          total_scenarios_all_time: analytics.total_scenarios_run,
          scenarios_by_type: analytics.scenarios_by_type,
          total_participant_hours: analytics.participant_hours
        })
    end
  end

  defp get_top_scenarios(scenarios_by_type, limit) do
    scenarios_by_type
    |> Enum.sort_by(fn {_, count} -> count end, :desc)
    |> Enum.take(limit)
    |> Enum.into(%{})
  end

  defp calculate_utilization_rate(monthly_usage, license_type) do
    license_config = @license_tiers[license_type]
    max_monthly = license_config.max_scenarios_per_month

    if max_monthly > 0 do
      monthly_usage / max_monthly * 100
    else
      0.0
    end
  end

  defp count_active_instructors(state) do
    state.active_scenarios
    |> Map.values()
    |> Enum.map(& &1.instructor_id)
    |> Enum.uniq()
    |> length()
  end

  defp count_active_students(state) do
    state.active_scenarios
    |> Map.values()
    |> Enum.flat_map(& &1.student_ids)
    |> Enum.uniq()
    |> length()
  end

  defp get_academic_year_start do
    current_date = Date.utc_today()
    year = if current_date.month >= 9, do: current_date.year, else: current_date.year - 1
    # Academic year starts September 1st
    Date.new!(year, 9, 1)
  end

  defp calculate_academic_year_usage(analytics, academic_year_start) do
    # Simplified calculation - in production would analyze monthly_usage map
    total_scenarios = analytics.total_scenarios_run
    months_in_year = (Date.diff(Date.utc_today(), academic_year_start) / 30) |> max(1)

    %{
      total_scenarios: total_scenarios,
      average_monthly: total_scenarios / months_in_year,
      growth_trend: calculate_growth_trend(analytics.monthly_usage),
      performance_trend: calculate_performance_trend(analytics.student_performance_metrics)
    }
  end

  defp calculate_growth_trend(monthly_usage) do
    # Simplified growth calculation
    months = Map.keys(monthly_usage) |> Enum.sort()

    if length(months) >= 2 do
      recent_months = Enum.take(months, -2)
      [earlier, later] = Enum.map(recent_months, &Map.get(monthly_usage, &1, 0))
      if earlier > 0, do: (later - earlier) / earlier * 100, else: 0.0
    else
      0.0
    end
  end

  defp calculate_performance_trend(performance_metrics) do
    # Analyze student performance over time
    if length(performance_metrics) > 0 do
      recent_performance = Enum.take(performance_metrics, -10)

      average_score =
        Enum.reduce(recent_performance, 0.0, &(&1.score + &2)) / length(recent_performance)

      # Simplified
      %{average_score: average_score, trend: :stable}
    else
      %{average_score: 0.0, trend: :no_data}
    end
  end

  defp calculate_average_satisfaction([]), do: 0.0

  defp calculate_average_satisfaction(satisfaction_scores) do
    total = Enum.reduce(satisfaction_scores, 0.0, &(&1.score + &2))
    total / length(satisfaction_scores)
  end

  defp extract_research_data(scenario_types, date_range, state) do
    # Extract anonymized research data for academic publications
    filtered_scenarios =
      filter_scenarios_by_criteria(state.active_scenarios, scenario_types, date_range)

    %{
      # Anonymized
      institution_id: hash_institution_id(state.institution_id),
      scenario_types: scenario_types,
      date_range: date_range,
      total_sessions: length(filtered_scenarios),
      participant_demographics: extract_demographics(filtered_scenarios),
      performance_metrics: extract_performance_metrics(filtered_scenarios),
      learning_outcomes: extract_learning_outcomes(filtered_scenarios),
      interaction_patterns: extract_interaction_patterns(filtered_scenarios),
      anonymization_level: :full,
      export_timestamp: DateTime.utc_now(),
      data_format: :academic_research
    }
  end

  defp filter_scenarios_by_criteria(active_scenarios, scenario_types, {start_date, end_date}) do
    active_scenarios
    |> Map.values()
    |> Enum.filter(fn scenario ->
      scenario_type_match = Enum.member?(scenario_types, scenario.scenario_type)

      date_match =
        Date.compare(DateTime.to_date(scenario.started_at), start_date) != :lt and
          Date.compare(DateTime.to_date(scenario.started_at), end_date) != :gt

      scenario_type_match and date_match
    end)
  end

  defp hash_institution_id(institution_id) do
    :crypto.hash(:sha256, institution_id) |> Base.encode16(case: :lower) |> String.slice(0..15)
  end

  defp extract_demographics(scenarios) do
    # Extract anonymized demographic patterns
    %{
      total_participants: count_total_participants(scenarios),
      instructor_count: count_unique_instructors(scenarios),
      student_count: count_unique_students(scenarios),
      average_session_size: calculate_average_session_size(scenarios)
    }
  end

  defp extract_performance_metrics(scenarios) do
    # Extract learning performance data
    %{
      completion_rates: calculate_completion_rates(scenarios),
      average_session_duration: calculate_average_duration(scenarios),
      engagement_metrics: calculate_engagement_metrics(scenarios),
      learning_objective_achievement: calculate_objective_achievement(scenarios)
    }
  end

  defp extract_learning_outcomes(scenarios) do
    # Extract educational effectiveness metrics
    %{
      skill_development_indicators: analyze_skill_development(scenarios),
      knowledge_retention_patterns: analyze_retention_patterns(scenarios),
      behavioral_change_indicators: analyze_behavioral_changes(scenarios),
      long_term_learning_impact: analyze_long_term_impact(scenarios)
    }
  end

  defp extract_interaction_patterns(scenarios) do
    # Extract communication and interaction analytics
    %{
      communication_frequency: analyze_communication_frequency(scenarios),
      collaboration_effectiveness: analyze_collaboration_patterns(scenarios),
      instructor_intervention_patterns: analyze_instructor_interventions(scenarios),
      peer_learning_indicators: analyze_peer_learning(scenarios)
    }
  end

  # Simplified implementations for research data extraction
  defp count_total_participants(scenarios) do
    scenarios
    # +1 for instructor
    |> Enum.map(fn scenario -> length(scenario.student_ids) + 1 end)
    |> Enum.sum()
  end

  defp count_unique_instructors(scenarios) do
    scenarios |> Enum.map(& &1.instructor_id) |> Enum.uniq() |> length()
  end

  defp count_unique_students(scenarios) do
    scenarios |> Enum.flat_map(& &1.student_ids) |> Enum.uniq() |> length()
  end

  defp calculate_average_session_size(scenarios) do
    if length(scenarios) > 0 do
      total_participants = count_total_participants(scenarios)
      total_participants / length(scenarios)
    else
      0.0
    end
  end

  # Placeholder implementations for metrics calculations
  defp calculate_completion_rates(_scenarios), do: %{average: 0.85, variance: 0.12}
  defp calculate_average_duration(_scenarios), do: %{minutes: 52.5, variance: 15.2}

  defp calculate_engagement_metrics(_scenarios),
    do: %{interaction_frequency: 0.75, participation_rate: 0.88}

  defp calculate_objective_achievement(_scenarios),
    do: %{achievement_rate: 0.82, objective_coverage: 0.91}

  defp analyze_skill_development(_scenarios), do: %{improvement_rate: 0.78, skill_transfer: 0.65}
  defp analyze_retention_patterns(_scenarios), do: %{short_term: 0.89, long_term: 0.71}
  defp analyze_behavioral_changes(_scenarios), do: %{behavioral_adoption: 0.73, persistence: 0.67}

  defp analyze_long_term_impact(_scenarios),
    do: %{application_rate: 0.69, competency_development: 0.75}

  defp analyze_communication_frequency(_scenarios),
    do: %{messages_per_minute: 2.3, response_latency: 8.5}

  defp analyze_collaboration_patterns(_scenarios),
    do: %{team_coordination: 0.76, knowledge_sharing: 0.82}

  defp analyze_instructor_interventions(_scenarios),
    do: %{intervention_frequency: 0.15, guidance_effectiveness: 0.84}

  defp analyze_peer_learning(_scenarios),
    do: %{peer_interaction: 0.68, collaborative_learning: 0.73}

  defp enhance_scenario_with_agent(scenario_definition, agent_id) do
    # Use educational agent to validate and enhance custom scenario
    case Engine.get_trait_profile(agent_id) do
      {:ok, profile} ->
        # Enhance scenario based on agent's educational expertise
        enhanced_definition =
          Map.merge(scenario_definition, %{
            enhanced_learning_objectives:
              generate_enhanced_objectives(scenario_definition, profile),
            assessment_rubric: generate_assessment_rubric(scenario_definition, profile),
            pedagogical_recommendations:
              generate_pedagogical_recommendations(scenario_definition, profile),
            difficulty_calibration: calibrate_difficulty(scenario_definition, profile),
            enhanced_at: DateTime.utc_now(),
            agent_id: agent_id
          })

        enhanced_definition

      {:error, _reason} ->
        # Return original definition if agent enhancement fails
        scenario_definition
    end
  end

  defp generate_enhanced_objectives(scenario_definition, profile) do
    base_objectives = Map.get(scenario_definition, :learning_objectives, [])
    pedagogical_knowledge = get_trait_value(profile.trait_scores, :pedagogical_knowledge, 0.7)

    # Enhance objectives based on pedagogical expertise
    if pedagogical_knowledge > 0.8 do
      enhanced_objectives =
        Enum.map(base_objectives, fn objective ->
          %{
            objective: objective,
            bloom_taxonomy_level: determine_bloom_level(objective),
            measurable_outcomes: generate_measurable_outcomes(objective),
            assessment_methods: suggest_assessment_methods(objective)
          }
        end)

      enhanced_objectives
    else
      base_objectives
    end
  end

  defp generate_assessment_rubric(scenario_definition, profile) do
    assessment_expertise = get_trait_value(profile.trait_scores, :assessment_design, 0.7)

    if assessment_expertise > 0.7 do
      criteria = Map.get(scenario_definition, :assessment_criteria, [])

      rubric =
        Enum.map(criteria, fn criterion ->
          %{
            criterion: criterion,
            excellent: generate_rubric_level(criterion, :excellent),
            proficient: generate_rubric_level(criterion, :proficient),
            developing: generate_rubric_level(criterion, :developing),
            beginning: generate_rubric_level(criterion, :beginning),
            weight: determine_criterion_weight(criterion)
          }
        end)

      rubric
    else
      []
    end
  end

  defp generate_pedagogical_recommendations(_scenario_definition, profile) do
    facilitation_skills = get_trait_value(profile.trait_scores, :facilitation_skills, 0.7)

    if facilitation_skills > 0.75 do
      [
        "Use active learning techniques to increase engagement",
        "Incorporate reflection prompts at key decision points",
        "Provide scaffolded support for complex concepts",
        "Encourage peer-to-peer learning opportunities",
        "Use formative assessment to guide instruction",
        "Connect learning to real-world applications"
      ]
    else
      ["Follow standard instructional practices for this scenario type"]
    end
  end

  defp calibrate_difficulty(scenario_definition, profile) do
    curriculum_design = get_trait_value(profile.trait_scores, :curriculum_design, 0.7)

    base_difficulty = Map.get(scenario_definition, :difficulty, :intermediate)

    if curriculum_design > 0.8 do
      %{
        base_level: base_difficulty,
        adaptive_scaling: true,
        prerequisites: suggest_prerequisites(scenario_definition),
        difficulty_indicators: generate_difficulty_indicators(scenario_definition),
        scaffolding_suggestions: generate_scaffolding_suggestions(scenario_definition)
      }
    else
      base_difficulty
    end
  end

  # Simplified implementations for scenario enhancement helpers
  defp determine_bloom_level(_objective), do: :application

  defp generate_measurable_outcomes(_objective),
    do: ["Demonstrate understanding", "Apply concept"]

  defp suggest_assessment_methods(_objective), do: [:rubric, :peer_evaluation]

  defp generate_rubric_level(_criterion, :excellent), do: "Exceptional demonstration of skill"
  defp generate_rubric_level(_criterion, :proficient), do: "Clear demonstration of skill"
  defp generate_rubric_level(_criterion, :developing), do: "Partial demonstration of skill"
  defp generate_rubric_level(_criterion, :beginning), do: "Limited demonstration of skill"

  # Equal weighting for simplicity
  defp determine_criterion_weight(_criterion), do: 25

  defp suggest_prerequisites(_scenario), do: ["Basic understanding of domain concepts"]

  defp generate_difficulty_indicators(_scenario),
    do: [:cognitive_load, :time_pressure, :complexity]

  defp generate_scaffolding_suggestions(_scenario),
    do: ["Provide conceptual framework", "Use guided practice"]

  defp generate_student_performance_report(student_id, scenario_types, state) do
    # Generate comprehensive performance report for individual student
    student_sessions = filter_student_sessions(state.active_scenarios, student_id, scenario_types)

    %{
      # Anonymized for privacy
      student_id: hash_student_id(student_id),
      reporting_period: DateTime.utc_now(),
      scenarios_completed: length(student_sessions),
      scenario_types_attempted: Enum.map(student_sessions, & &1.scenario_type) |> Enum.uniq(),
      overall_performance: calculate_overall_performance(student_sessions),
      skill_development_trajectory: analyze_skill_trajectory(student_sessions),
      learning_preferences: infer_learning_preferences(student_sessions),
      areas_for_improvement: identify_improvement_areas(student_sessions),
      strengths: identify_student_strengths(student_sessions),
      recommendations: generate_student_recommendations(student_sessions)
    }
  end

  defp filter_student_sessions(active_scenarios, student_id, scenario_types) do
    active_scenarios
    |> Map.values()
    |> Enum.filter(fn scenario ->
      student_in_session = Enum.member?(scenario.student_ids, student_id)
      scenario_type_match = Enum.member?(scenario_types, scenario.scenario_type)
      student_in_session and scenario_type_match
    end)
  end

  defp hash_student_id(student_id) do
    :crypto.hash(:sha256, student_id) |> Base.encode16(case: :lower) |> String.slice(0..15)
  end

  # Simplified implementations for student performance analysis
  defp calculate_overall_performance(_sessions), do: %{score: 0.78, percentile: 72}
  defp analyze_skill_trajectory(_sessions), do: %{trend: :improving, rate: 0.12}
  defp infer_learning_preferences(_sessions), do: [:collaborative, :hands_on, :reflective]
  defp identify_improvement_areas(_sessions), do: [:time_management, :critical_analysis]
  defp identify_student_strengths(_sessions), do: [:communication, :creativity, :empathy]

  defp generate_student_recommendations(_sessions) do
    [
      "Focus on developing analytical thinking skills",
      "Practice time management techniques",
      "Leverage natural communication strengths in leadership roles"
    ]
  end

  defp generate_monthly_institutional_report(state) do
    %{
      institution_id: state.institution_id,
      license_type: state.license_type,
      reporting_month: Date.utc_today() |> Date.beginning_of_month(),
      generated_at: DateTime.utc_now(),
      summary: %{
        total_scenarios_run: get_monthly_scenario_count(state),
        active_instructors: count_active_instructors(state),
        active_students: count_active_students(state),
        utilization_rate:
          calculate_utilization_rate(get_monthly_scenario_count(state), state.license_type),
        most_popular_scenarios: get_top_scenarios(state.usage_analytics.scenarios_by_type, 3)
      },
      detailed_analytics: generate_analytics_report(state.usage_analytics, :current_month, state),
      recommendations: generate_institutional_recommendations(state),
      license_optimization: analyze_license_utilization(state)
    }
  end

  defp send_monthly_report_to_institution(report, state) do
    # Send comprehensive monthly report to institution contact email
    if state.contact_email do
      _email_payload = %{
        to: state.contact_email,
        subject: "Monthly Academia Licensing Report - #{report.reporting_month}",
        institution_id: state.institution_id,
        report: report,
        template: :monthly_academic_report
      }

      # In production, this would integrate with email service
      Task.start(fn ->
        Logger.info("[AcademiaLicensing] Monthly report sent to #{state.contact_email}")
      end)
    end
  end

  defp generate_institutional_recommendations(state) do
    utilization_rate =
      calculate_utilization_rate(get_monthly_scenario_count(state), state.license_type)

    base_recommendations = []

    recommendations =
      cond do
        utilization_rate < 30 ->
          [
            "Consider promoting scenarios to increase utilization",
            "Review instructor training and onboarding",
            "Explore integration with more courses"
          ] ++ base_recommendations

        utilization_rate > 85 ->
          [
            "Consider upgrading license tier for increased capacity",
            "Evaluate peak usage patterns for optimization",
            "Plan for growth in student enrollment"
          ] ++ base_recommendations

        true ->
          [
            "Continue current usage patterns",
            "Monitor seasonal variations in usage",
            "Maintain instructor engagement initiatives"
          ] ++ base_recommendations
      end

    # Add LMS integration recommendations
    if state.lms_integration == nil do
      [
        "Consider integrating with Learning Management System for seamless workflows"
        | recommendations
      ]
    else
      recommendations
    end
  end

  defp analyze_license_utilization(state) do
    license_config = @license_tiers[state.license_type]
    current_usage = get_monthly_scenario_count(state)

    %{
      current_tier: state.license_type,
      utilization_percentage: calculate_utilization_rate(current_usage, state.license_type),
      scenarios_remaining: license_config.max_scenarios_per_month - current_usage,
      upgrade_recommendation: determine_upgrade_recommendation(current_usage, license_config),
      cost_optimization: analyze_cost_effectiveness(current_usage, license_config)
    }
  end

  defp determine_upgrade_recommendation(current_usage, license_config) do
    utilization_rate = current_usage / license_config.max_scenarios_per_month * 100

    cond do
      utilization_rate > 90 -> :upgrade_recommended
      utilization_rate > 75 -> :monitor_growth
      utilization_rate < 25 -> :consider_downgrade
      true -> :current_tier_optimal
    end
  end

  defp analyze_cost_effectiveness(current_usage, license_config) do
    if current_usage > 0 do
      cost_per_scenario =
        license_config.annual_fee / (license_config.max_scenarios_per_month * 12)

      actual_cost_per_scenario = license_config.annual_fee / (current_usage * 12)

      %{
        optimal_cost_per_scenario: cost_per_scenario,
        actual_cost_per_scenario: actual_cost_per_scenario,
        efficiency_ratio: cost_per_scenario / actual_cost_per_scenario,
        recommendation:
          if actual_cost_per_scenario > cost_per_scenario * 2 do
            :increase_usage_for_better_roi
          else
            :cost_effective
          end
      }
    else
      %{recommendation: :start_using_scenarios_for_roi}
    end
  end

  defp via_tuple(institution_id) do
    {:via, Registry, {Sig.AcademiaRegistry, institution_id}}
  end
end
