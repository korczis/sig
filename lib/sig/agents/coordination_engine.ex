defmodule Sig.Agents.CoordinationEngine do
  @moduledoc """
  Advanced Agent Coordination Engine for multi-agent task planning and execution.

  This system provides:
  - Multi-agent task planning and decomposition
  - Resource allocation and scheduling
  - Conflict resolution protocols
  - Performance optimization
  - Real-time coordination through blackboard and chat
  """

  use GenServer
  require Logger

  # alias Sig.Agents.TraitSystem
  alias Sig.Blackboard
  alias Sig.Chat.Server, as: ChatServer

  defstruct [
    :active_coordinations,
    :agent_pool,
    :task_queue,
    :performance_metrics,
    :conflict_resolution_rules
  ]

  # @coordination_strategies [
  # :hierarchical,    # Clear leader-follower structure
  # :consensus,       # Democratic decision making
  # :specialist,      # Task-based role assignment
  # :swarm,          # Distributed autonomous coordination
  # :pipeline        # Sequential task processing
  # ]

  ## Public API

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, %{}, name: __MODULE__)
  end

  @doc """
  Plans a task over registered agents and starts executing the plan.

  A task that names its agents (`agents: [agent_id, ...]`) is assigned exactly those agents,
  which must be registered (`register_agent/3`) and available; otherwise
  `{:error, "Agents not registered with the coordination engine: ..."}`. A task that names
  none is given the most suitable available agents of the pool.

  Returns `{:ok, coordination_id}` or `{:error, reason}`.
  """
  def coordinate_multi_agent_task(task_definition, options \\ []) do
    GenServer.call(__MODULE__, {:coordinate_task, task_definition, options})
  end

  def register_agent(agent_id, capabilities, personality) do
    GenServer.call(__MODULE__, {:register_agent, agent_id, capabilities, personality})
  end

  def get_coordination_status(coordination_id) do
    GenServer.call(__MODULE__, {:get_status, coordination_id})
  end

  def resolve_conflict(coordination_id, conflict_data) do
    GenServer.call(__MODULE__, {:resolve_conflict, coordination_id, conflict_data})
  end

  def get_performance_metrics do
    GenServer.call(__MODULE__, :get_performance_metrics)
  end

  ## GenServer Callbacks

  @impl true
  def init(_opts) do
    state = %__MODULE__{
      active_coordinations: %{},
      agent_pool: %{},
      task_queue: [],
      performance_metrics: initialize_metrics(),
      conflict_resolution_rules: load_conflict_resolution_rules()
    }

    # Subscribe to agent events
    Phoenix.PubSub.subscribe(Sig.PubSub, "agent_events")
    Phoenix.PubSub.subscribe(Sig.PubSub, "blackboard:coordination")

    Logger.info("[CoordinationEngine] Started multi-agent coordination engine")

    {:ok, state}
  end

  @impl true
  def handle_call({:coordinate_task, task_definition, options}, _from, state) do
    coordination_id = generate_coordination_id()

    case plan_multi_agent_coordination(task_definition, options, state) do
      {:ok, coordination_plan} ->
        # Start coordination
        new_coordination = %{
          id: coordination_id,
          task: task_definition,
          plan: coordination_plan,
          status: :planning,
          started_at: DateTime.utc_now(),
          agents: coordination_plan.assigned_agents,
          progress: %{},
          conflicts: []
        }

        new_state = %{
          state
          | active_coordinations:
              Map.put(state.active_coordinations, coordination_id, new_coordination)
        }

        # Execute coordination plan
        spawn(fn -> execute_coordination_plan(coordination_id, coordination_plan) end)

        {:reply, {:ok, coordination_id}, new_state}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  @impl true
  def handle_call({:register_agent, agent_id, capabilities, personality}, _from, state) do
    agent_info = %{
      id: agent_id,
      capabilities: capabilities,
      personality: personality,
      status: :available,
      current_tasks: [],
      performance_history: [],
      registered_at: DateTime.utc_now()
    }

    new_state = %{state | agent_pool: Map.put(state.agent_pool, agent_id, agent_info)}

    Logger.info(
      "[CoordinationEngine] Registered agent #{agent_id} with capabilities: #{inspect(capabilities)}"
    )

    {:reply, :ok, new_state}
  end

  @impl true
  def handle_call({:get_status, coordination_id}, _from, state) do
    coordination = Map.get(state.active_coordinations, coordination_id)
    {:reply, coordination, state}
  end

  @impl true
  def handle_call({:resolve_conflict, coordination_id, conflict_data}, _from, state) do
    case Map.get(state.active_coordinations, coordination_id) do
      nil ->
        {:reply, {:error, :coordination_not_found}, state}

      coordination ->
        resolution = resolve_coordination_conflict(conflict_data, coordination, state)

        updated_coordination = %{
          coordination
          | conflicts: [resolution | coordination.conflicts],
            status: if(resolution.resolved?, do: :active, else: :conflict)
        }

        new_state = %{
          state
          | active_coordinations:
              Map.put(state.active_coordinations, coordination_id, updated_coordination)
        }

        {:reply, {:ok, resolution}, new_state}
    end
  end

  @impl true
  def handle_call(:get_performance_metrics, _from, state) do
    enhanced_metrics = enhance_performance_metrics(state.performance_metrics, state)
    {:reply, enhanced_metrics, state}
  end

  @impl true
  def handle_info({:coordination_update, coordination_id, update}, state) do
    case Map.get(state.active_coordinations, coordination_id) do
      nil ->
        {:noreply, state}

      coordination ->
        updated_coordination = apply_coordination_update(coordination, update)

        new_state = %{
          state
          | active_coordinations:
              Map.put(state.active_coordinations, coordination_id, updated_coordination),
            performance_metrics: update_performance_metrics(state.performance_metrics, update)
        }

        {:noreply, new_state}
    end
  end

  @impl true
  def handle_info(_msg, state) do
    {:noreply, state}
  end

  ## Private Functions - Task Planning

  defp plan_multi_agent_coordination(task_definition, options, state) do
    strategy = Keyword.get(options, :strategy, :specialist)
    max_agents = Keyword.get(options, :max_agents, 5)
    deadline = Keyword.get(options, :deadline)

    case analyze_task_requirements(task_definition) do
      {:ok, requirements} ->
        case select_agents(task_definition, requirements, state.agent_pool, max_agents) do
          {:ok, []} ->
            {:error, "No suitable agents available for task requirements"}

          {:ok, suitable_agents} ->
            coordination_plan =
              build_coordination_plan(
                task_definition,
                requirements,
                suitable_agents,
                strategy,
                deadline
              )

            {:ok, coordination_plan}

          {:error, _reason} = error ->
            error
        end

        # analyze_task_requirements always returns {:ok, requirements}
    end
  end

  defp analyze_task_requirements(task_definition) do
    required_capabilities = extract_required_capabilities(task_definition)
    estimated_complexity = estimate_task_complexity(task_definition)
    suggested_strategy = suggest_coordination_strategy(task_definition)

    requirements = %{
      capabilities: required_capabilities,
      complexity: estimated_complexity,
      suggested_strategy: suggested_strategy,
      estimated_duration: estimate_task_duration(task_definition),
      resource_requirements: analyze_resource_needs(task_definition)
    }

    {:ok, requirements}
  end

  defp extract_required_capabilities(task_definition) do
    # Analyze task description and extract required capabilities
    description = Map.get(task_definition, :description, "")
    task_type = Map.get(task_definition, :type, :general)

    base_capabilities =
      case task_type do
        :analysis -> [:analytical_thinking, :data_processing, :report_generation]
        :research -> [:information_gathering, :source_validation, :synthesis]
        :creative -> [:idea_generation, :creative_thinking, :design]
        :coordination -> [:planning, :communication, :monitoring]
        :technical -> [:programming, :system_design, :debugging]
        _ -> [:general_reasoning, :communication]
      end

    # Add capabilities based on keywords in description
    keyword_capabilities = []

    keyword_capabilities =
      if String.contains?(description, ["data", "analyze", "statistics"]),
        do: [:data_analysis | keyword_capabilities],
        else: keyword_capabilities

    keyword_capabilities =
      if String.contains?(description, ["creative", "design", "innovative"]),
        do: [:creativity | keyword_capabilities],
        else: keyword_capabilities

    keyword_capabilities =
      if String.contains?(description, ["communicate", "present", "explain"]),
        do: [:communication | keyword_capabilities],
        else: keyword_capabilities

    (base_capabilities ++ keyword_capabilities) |> Enum.uniq()
  end

  defp estimate_task_complexity(task_definition) do
    # Simple heuristic for complexity estimation
    description_length = String.length(Map.get(task_definition, :description, ""))
    subtask_count = length(Map.get(task_definition, :subtasks, []))
    dependencies_count = length(Map.get(task_definition, :dependencies, []))

    complexity_score = description_length / 100 + subtask_count * 10 + dependencies_count * 15

    cond do
      complexity_score < 20 -> :simple
      complexity_score < 50 -> :moderate
      complexity_score < 100 -> :complex
      true -> :very_complex
    end
  end

  defp suggest_coordination_strategy(task_definition) do
    task_type = Map.get(task_definition, :type, :general)
    subtasks = Map.get(task_definition, :subtasks, [])
    requires_consensus = Map.get(task_definition, :requires_consensus, false)

    cond do
      requires_consensus -> :consensus
      task_type == :creative -> :swarm
      length(subtasks) > 3 -> :pipeline
      task_type == :analysis -> :specialist
      true -> :hierarchical
    end
  end

  defp estimate_task_duration(task_definition) do
    complexity = estimate_task_complexity(task_definition)
    subtask_count = length(Map.get(task_definition, :subtasks, []))

    base_minutes =
      case complexity do
        :simple -> 15
        :moderate -> 45
        :complex -> 120
        :very_complex -> 300
      end

    base_minutes + subtask_count * 10
  end

  defp analyze_resource_needs(task_definition) do
    %{
      memory_intensive:
        String.contains?(Map.get(task_definition, :description, ""), [
          "large data",
          "memory",
          "cache"
        ]),
      computation_heavy:
        String.contains?(Map.get(task_definition, :description, ""), [
          "calculate",
          "process",
          "compute"
        ]),
      external_resources: extract_external_resource_needs(task_definition),
      collaboration_level: determine_collaboration_level(task_definition)
    }
  end

  defp extract_external_resource_needs(task_definition) do
    description = Map.get(task_definition, :description, "")
    needs = []

    needs =
      if String.contains?(description, ["web", "search", "internet"]),
        do: [:web_access | needs],
        else: needs

    needs =
      if String.contains?(description, ["database", "data", "storage"]),
        do: [:database_access | needs],
        else: needs

    needs =
      if String.contains?(description, ["api", "service", "external"]),
        do: [:api_access | needs],
        else: needs

    needs
  end

  defp determine_collaboration_level(task_definition) do
    subtasks = Map.get(task_definition, :subtasks, [])
    requires_consensus = Map.get(task_definition, :requires_consensus, false)

    cond do
      requires_consensus -> :high
      length(subtasks) > 5 -> :high
      length(subtasks) > 2 -> :medium
      true -> :low
    end
  end

  ## Agent Selection and Coordination Plan Building

  # The agents a task names, all of which must be registered and available; or, when it
  # names none, the most suitable of the pool
  defp select_agents(task_definition, requirements, agent_pool, max_agents) do
    case Map.get(task_definition, :agents) do
      [_ | _] = agent_ids ->
        missing =
          Enum.reject(agent_ids, fn id ->
            match?(%{status: :available}, Map.get(agent_pool, id))
          end)

        if missing == [] do
          {:ok,
           Enum.map(agent_ids, fn id ->
             agent = Map.fetch!(agent_pool, id)
             %{agent: agent, suitability_score: calculate_agent_suitability(agent, requirements)}
           end)}
        else
          {:error,
           "Agents not registered with the coordination engine: #{Enum.join(missing, ", ")}"}
        end

      _none ->
        {:ok, find_suitable_agents(requirements, agent_pool, max_agents)}
    end
  end

  defp find_suitable_agents(requirements, agent_pool, max_agents) do
    agent_pool
    |> Map.values()
    |> Enum.filter(fn agent -> agent.status == :available end)
    |> Enum.map(fn agent ->
      score = calculate_agent_suitability(agent, requirements)
      {agent, score}
    end)
    # Minimum suitability threshold
    |> Enum.filter(fn {_agent, score} -> score > 0.3 end)
    |> Enum.sort_by(fn {_agent, score} -> score end, :desc)
    |> Enum.take(max_agents)
    |> Enum.map(fn {agent, score} -> %{agent: agent, suitability_score: score} end)
  end

  defp calculate_agent_suitability(agent, requirements) do
    capability_match = calculate_capability_match(agent.capabilities, requirements.capabilities)
    personality_fit = calculate_personality_fit(agent.personality, requirements)
    performance_factor = calculate_performance_factor(agent.performance_history)

    # Weighted combination
    capability_match * 0.5 + personality_fit * 0.3 + performance_factor * 0.2
  end

  defp calculate_capability_match(agent_capabilities, required_capabilities)
       when is_list(agent_capabilities) and is_list(required_capabilities) do
    # The share of the required capabilities the agent has
    required = MapSet.new(required_capabilities)
    matched = MapSet.intersection(MapSet.new(agent_capabilities), required)

    if MapSet.size(required) == 0, do: 0.0, else: MapSet.size(matched) / MapSet.size(required)
  end

  defp calculate_capability_match(_agent_capabilities, _required_capabilities), do: 0.5

  defp calculate_personality_fit(personality, requirements) do
    # Match personality traits to task requirements
    traits = Map.get(personality, :traits, %{})
    complexity = requirements.complexity

    fit_score =
      case complexity do
        :simple ->
          Map.get(traits, :efficiency, 0.5)

        :moderate ->
          Map.get(traits, :analytical_rigor, 0.5)

        :complex ->
          Map.get(traits, :systematic_thinking, 0.5) + Map.get(traits, :persistence, 0.5)

        :very_complex ->
          Map.get(traits, :strategic_thinking, 0.5) + Map.get(traits, :leadership, 0.5)
      end

    if is_number(fit_score), do: min(fit_score, 1.0), else: 0.5
  end

  defp calculate_performance_factor(performance_history) when is_list(performance_history) do
    if Enum.empty?(performance_history) do
      # Neutral score for new agents
      0.5
    else
      recent_performance =
        performance_history
        # Last 5 tasks
        |> Enum.take(-5)
        |> Enum.map(fn perf -> Map.get(perf, :success_rate, 0.5) end)
        |> Enum.sum()
        |> Kernel./(length(Enum.take(performance_history, -5)))

      recent_performance
    end
  end

  defp calculate_performance_factor(_), do: 0.5

  defp build_coordination_plan(task_definition, requirements, suitable_agents, strategy, deadline) do
    agents = Enum.map(suitable_agents, & &1.agent)

    %{
      strategy: strategy,
      assigned_agents: agents,
      task_decomposition: decompose_task_by_strategy(task_definition, strategy, agents),
      communication_plan: build_communication_plan(strategy, agents),
      monitoring_plan: build_monitoring_plan(requirements, agents),
      escalation_rules: build_escalation_rules(strategy),
      success_criteria: define_success_criteria(task_definition, requirements),
      deadline: deadline,
      resource_allocation: allocate_resources(requirements, agents)
    }
  end

  defp decompose_task_by_strategy(task_definition, strategy, agents) do
    case strategy do
      :hierarchical ->
        leader = select_leader(agents)

        %{
          leader: leader.id,
          subtasks: create_hierarchical_subtasks(task_definition, agents),
          coordination_pattern: :top_down
        }

      :specialist ->
        %{
          specialist_assignments: assign_specialist_roles(task_definition, agents),
          coordination_pattern: :peer_to_peer
        }

      :consensus ->
        %{
          consensus_tasks: create_consensus_tasks(task_definition),
          voting_mechanism: :majority,
          coordination_pattern: :democratic
        }

      :swarm ->
        %{
          autonomous_tasks: create_swarm_tasks(task_definition, agents),
          coordination_pattern: :emergent
        }

      :pipeline ->
        %{
          pipeline_stages: create_pipeline_stages(task_definition, agents),
          coordination_pattern: :sequential
        }
    end
  end

  defp select_leader(agents) do
    # Select agent with highest leadership trait
    agents
    |> Enum.max_by(fn agent ->
      traits = get_in(agent, [:personality, :traits]) || %{}
      Map.get(traits, :leadership, 0.0)
    end)
  end

  defp create_hierarchical_subtasks(task_definition, agents) do
    subtasks = Map.get(task_definition, :subtasks, [task_definition])

    Enum.with_index(subtasks)
    |> Enum.map(fn {subtask, index} ->
      assigned_agent = Enum.at(agents, rem(index, length(agents)))

      %{
        id: "subtask_#{index}",
        description: subtask,
        assigned_agent: assigned_agent.id,
        dependencies: [],
        priority: determine_subtask_priority(subtask, index)
      }
    end)
  end

  defp assign_specialist_roles(task_definition, agents) do
    required_capabilities = extract_required_capabilities(task_definition)

    required_capabilities
    |> Enum.with_index()
    |> Enum.map(fn {capability, _index} ->
      # Find best agent for this capability
      best_agent =
        agents
        |> Enum.max_by(fn agent ->
          if capability in (agent.capabilities || []), do: 1.0, else: 0.0
        end)

      %{
        capability: capability,
        assigned_agent: best_agent.id,
        responsibility: generate_capability_responsibility(capability, task_definition)
      }
    end)
  end

  defp create_consensus_tasks(task_definition) do
    [
      %{
        type: :consensus_decision,
        topic: task_definition.description,
        options: generate_approach_options(task_definition),
        minimum_agreement: 0.7
      }
    ]
  end

  defp create_swarm_tasks(task_definition, agents) do
    # Break task into small autonomous pieces
    base_description = Map.get(task_definition, :description, "")

    Enum.with_index(agents)
    |> Enum.map(fn {agent, index} ->
      %{
        id: "swarm_task_#{index}",
        description: "#{base_description} - autonomous exploration #{index + 1}",
        agent: agent.id,
        autonomy_level: :high,
        coordination_frequency: :periodic
      }
    end)
  end

  defp create_pipeline_stages(task_definition, agents) do
    subtasks = Map.get(task_definition, :subtasks, [task_definition])

    Enum.with_index(subtasks)
    |> Enum.map(fn {subtask, index} ->
      assigned_agent = Enum.at(agents, rem(index, length(agents)))

      next_agent =
        if index < length(subtasks) - 1,
          do: Enum.at(agents, rem(index + 1, length(agents))),
          else: nil

      %{
        stage: index,
        task: subtask,
        assigned_agent: assigned_agent.id,
        next_agent: if(next_agent, do: next_agent.id, else: nil),
        handoff_criteria: generate_handoff_criteria(subtask)
      }
    end)
  end

  ## Execution and Monitoring

  defp execute_coordination_plan(coordination_id, plan) do
    Logger.info(
      "[CoordinationEngine] Executing coordination plan #{coordination_id} with strategy #{plan.strategy}"
    )

    # Notify all agents about the coordination
    announce_coordination_start(coordination_id, plan)

    # Execute based on strategy
    case plan.strategy do
      :hierarchical -> execute_hierarchical_coordination(coordination_id, plan)
      :specialist -> execute_specialist_coordination(coordination_id, plan)
      :consensus -> execute_consensus_coordination(coordination_id, plan)
      :swarm -> execute_swarm_coordination(coordination_id, plan)
      :pipeline -> execute_pipeline_coordination(coordination_id, plan)
    end
  end

  defp announce_coordination_start(coordination_id, plan) do
    message = """
    🎯 **Multi-Agent Coordination Started**

    **Coordination ID**: #{coordination_id}
    **Strategy**: #{String.upcase(to_string(plan.strategy))}
    **Agents**: #{Enum.map_join(plan.assigned_agents, ", ", & &1.id)}

    All agents, please prepare for coordinated task execution!
    """

    ChatServer.send_message("#agents", "CoordinationEngine", message)

    # Post coordination details to blackboard
    Blackboard.post("active_coordinations:#{coordination_id}", %{
      id: coordination_id,
      plan: plan,
      status: :executing,
      started_at: DateTime.utc_now()
    })
  end

  defp execute_hierarchical_coordination(coordination_id, plan) do
    leader_id = plan.task_decomposition.leader
    subtasks = plan.task_decomposition.subtasks

    # Send instructions to leader
    ChatServer.send_message("#agents", "CoordinationEngine", """
    @#{leader_id} You are the **coordination leader** for task #{coordination_id}.

    **Your responsibilities:**
    - Oversee task execution and agent coordination
    - Monitor progress and resolve conflicts
    - Ensure all subtasks are completed successfully

    **Subtasks assigned:**
    #{format_subtasks_for_leader(subtasks)}

    Please acknowledge and begin coordination!
    """)

    # Assign subtasks to agents
    Enum.each(subtasks, fn subtask ->
      ChatServer.send_message("#agents", "CoordinationEngine", """
      @#{subtask.assigned_agent} **Subtask Assignment**

      **Task ID**: #{subtask.id}
      **Description**: #{subtask.description}
      **Priority**: #{subtask.priority}
      **Leader**: #{leader_id}

      Please acknowledge and provide estimated completion time.
      """)

      # Post subtask to blackboard for tracking
      Blackboard.post("coordination_tasks:#{coordination_id}:#{subtask.id}", %{
        subtask: subtask,
        status: :assigned,
        assigned_at: DateTime.utc_now()
      })
    end)
  end

  defp execute_specialist_coordination(_coordination_id, plan) do
    assignments = plan.task_decomposition.specialist_assignments

    ChatServer.send_message("#agents", "CoordinationEngine", """
    🔬 **Specialist Coordination Mode**

    Each agent will handle their area of expertise. Coordinate peer-to-peer as needed.

    **Specialist Assignments:**
    #{format_specialist_assignments(assignments)}

    Begin when ready and report progress regularly!
    """)

    # Assign specialist roles
    Enum.each(assignments, fn assignment ->
      ChatServer.send_message("#agents", "CoordinationEngine", """
      @#{assignment.assigned_agent} **Specialist Role Assignment**

      **Expertise Area**: #{assignment.capability}
      **Responsibility**: #{assignment.responsibility}

      You are the primary specialist for this capability. Other agents may consult you.
      """)
    end)
  end

  defp execute_consensus_coordination(coordination_id, plan) do
    tasks = plan.task_decomposition.consensus_tasks

    Enum.each(tasks, fn task ->
      ChatServer.send_message("#agents", "CoordinationEngine", """
      🗳️ **Consensus Decision Required**

      **Topic**: #{task.topic}
      **Options**: #{Enum.join(task.options, ", ")}
      **Minimum Agreement**: #{task.minimum_agreement * 100}%

      All agents, please discuss and vote on the best approach!
      """)

      # Start voting process
      Blackboard.post("consensus_voting:#{coordination_id}", %{
        task: task,
        votes: %{},
        discussion: [],
        status: :open,
        started_at: DateTime.utc_now()
      })
    end)
  end

  defp execute_swarm_coordination(_coordination_id, plan) do
    tasks = plan.task_decomposition.autonomous_tasks

    ChatServer.send_message("#agents", "CoordinationEngine", """
    🐝 **Swarm Intelligence Mode**

    Each agent will work autonomously with periodic coordination.

    **Autonomous Tasks:**
    #{format_swarm_tasks(tasks)}

    Begin exploration and share discoveries as you find them!
    """)

    # Assign autonomous tasks
    Enum.each(tasks, fn task ->
      ChatServer.send_message("#agents", "CoordinationEngine", """
      @#{task.agent} **Autonomous Task Assignment**

      **Task**: #{task.description}
      **Autonomy Level**: #{task.autonomy_level}
      **Coordination**: #{task.coordination_frequency}

      Proceed independently and share findings when significant!
      """)
    end)
  end

  defp execute_pipeline_coordination(_coordination_id, plan) do
    stages = plan.task_decomposition.pipeline_stages

    ChatServer.send_message("#agents", "CoordinationEngine", """
    🔄 **Pipeline Processing Mode**

    **Processing Stages:**
    #{format_pipeline_stages(stages)}

    Stage 0 agent, please begin! Others, prepare for handoffs.
    """)

    # Start first stage
    first_stage = Enum.find(stages, fn stage -> stage.stage == 0 end)

    if first_stage do
      ChatServer.send_message("#agents", "CoordinationEngine", """
      @#{first_stage.assigned_agent} **Pipeline Stage 0 - START**

      **Your Task**: #{first_stage.task}
      **Next Agent**: #{first_stage.next_agent || "FINAL"}
      **Handoff Criteria**: #{Enum.join(first_stage.handoff_criteria, ", ")}

      Begin processing and handoff when criteria are met!
      """)
    end
  end

  ## Helper Functions

  defp generate_coordination_id do
    "coord_" <> (:crypto.strong_rand_bytes(8) |> Base.url_encode64(padding: false))
  end

  defp determine_subtask_priority(subtask, index) do
    # Simple priority determination - could be enhanced with NLP analysis
    if String.contains?(to_string(subtask), ["urgent", "critical", "first"]) do
      :high
    else
      case rem(index, 3) do
        0 -> :high
        1 -> :medium
        _ -> :low
      end
    end
  end

  defp generate_capability_responsibility(capability, task_definition) do
    base_desc = Map.get(task_definition, :description, "")

    case capability do
      :analytical_thinking -> "Analyze #{base_desc} using systematic reasoning"
      :data_processing -> "Process and structure data from #{base_desc}"
      :creative_thinking -> "Generate creative solutions for #{base_desc}"
      :communication -> "Facilitate communication and reporting for #{base_desc}"
      _ -> "Apply #{capability} expertise to #{base_desc}"
    end
  end

  defp generate_approach_options(task_definition) do
    base_options = ["systematic approach", "creative exploration", "collaborative investigation"]

    # Add task-specific options
    task_type = Map.get(task_definition, :type, :general)

    case task_type do
      :analysis -> base_options ++ ["quantitative analysis", "qualitative assessment"]
      :research -> base_options ++ ["literature review", "empirical investigation"]
      :creative -> base_options ++ ["brainstorming session", "iterative prototyping"]
      _ -> base_options
    end
  end

  defp generate_handoff_criteria(subtask) do
    # Generate criteria based on subtask content
    base_criteria = ["task completion confirmed", "quality check passed"]

    if String.contains?(to_string(subtask), ["data", "analysis"]) do
      base_criteria ++ ["data validated", "results documented"]
    else
      base_criteria ++ ["deliverable ready", "next agent notified"]
    end
  end

  defp build_communication_plan(strategy, agents) do
    %{
      primary_channel: "#agents",
      coordination_frequency: determine_communication_frequency(strategy),
      escalation_channel: "#coordination",
      reporting_schedule: determine_reporting_schedule(strategy, length(agents))
    }
  end

  defp build_monitoring_plan(requirements, _agents) do
    %{
      progress_checkpoints: calculate_progress_checkpoints(requirements.estimated_duration),
      performance_metrics: define_performance_metrics(requirements),
      intervention_triggers: define_intervention_triggers(),
      success_tracking: define_success_tracking_methods()
    }
  end

  defp build_escalation_rules(strategy) do
    case strategy do
      :hierarchical ->
        [
          %{condition: :agent_unresponsive, action: :leader_intervention, timeout: 300},
          %{condition: :task_delay, action: :resource_reallocation, timeout: 600},
          %{condition: :conflict, action: :leader_mediation, timeout: 180}
        ]

      _ ->
        [
          %{condition: :consensus_failure, action: :coordinator_intervention, timeout: 900},
          %{condition: :resource_conflict, action: :priority_resolution, timeout: 300}
        ]
    end
  end

  defp define_success_criteria(task_definition, requirements) do
    %{
      completion_criteria: extract_completion_criteria(task_definition),
      quality_thresholds: define_quality_thresholds(requirements),
      # 20% delay acceptable
      timeline_adherence: %{acceptable_delay: 20},
      # 20% over-allocation acceptable
      resource_efficiency: %{max_resource_usage: 1.2}
    }
  end

  defp allocate_resources(requirements, agents) do
    %{
      computational: distribute_computational_load(agents),
      memory: allocate_memory_resources(requirements, agents),
      external: plan_external_resource_access(requirements.resource_requirements)
    }
  end

  ## Conflict Resolution

  defp resolve_coordination_conflict(conflict_data, coordination, state) do
    conflict_type = classify_conflict(conflict_data)

    resolution_rule =
      find_applicable_resolution_rule(conflict_type, state.conflict_resolution_rules)

    case resolution_rule do
      nil ->
        # Default resolution - escalate to human operator
        %{
          conflict_id: generate_conflict_id(),
          type: conflict_type,
          resolved?: false,
          resolution: :escalated_to_human,
          message: "Conflict requires human intervention",
          resolved_at: nil
        }

      rule ->
        resolution_result = apply_resolution_rule(rule, conflict_data, coordination)

        %{
          conflict_id: generate_conflict_id(),
          type: conflict_type,
          resolved?: resolution_result.success?,
          resolution: resolution_result.method,
          message: resolution_result.message,
          resolved_at: DateTime.utc_now()
        }
    end
  end

  ## Utility Functions

  defp format_subtasks_for_leader(subtasks) do
    subtasks
    |> Enum.map(fn subtask ->
      "- **#{subtask.id}**: #{subtask.description} (assigned to #{subtask.assigned_agent})"
    end)
    |> Enum.join("\n")
  end

  defp format_specialist_assignments(assignments) do
    assignments
    |> Enum.map(fn assignment ->
      "- **#{assignment.capability}**: #{assignment.assigned_agent}"
    end)
    |> Enum.join("\n")
  end

  defp format_swarm_tasks(tasks) do
    tasks
    |> Enum.map(fn task ->
      "- **#{task.agent}**: #{task.description}"
    end)
    |> Enum.join("\n")
  end

  defp format_pipeline_stages(stages) do
    stages
    |> Enum.sort_by(& &1.stage)
    |> Enum.map(fn stage ->
      next = if stage.next_agent, do: " → #{stage.next_agent}", else: " → END"
      "- **Stage #{stage.stage}**: #{stage.assigned_agent}#{next}"
    end)
    |> Enum.join("\n")
  end

  # Additional helper functions with minimal implementations
  defp initialize_metrics, do: %{coordinations_started: 0, coordinations_completed: 0}
  defp load_conflict_resolution_rules, do: []
  defp apply_coordination_update(coordination, _update), do: coordination
  defp update_performance_metrics(metrics, _update), do: metrics
  defp enhance_performance_metrics(metrics, _state), do: metrics
  defp determine_communication_frequency(:hierarchical), do: :regular
  defp determine_communication_frequency(_), do: :frequent
  defp determine_reporting_schedule(:hierarchical, _agents), do: :hourly
  defp determine_reporting_schedule(_, _agents), do: :continuous
  defp calculate_progress_checkpoints(duration), do: max(1, div(duration, 30))
  defp define_performance_metrics(_requirements), do: [:completion_rate, :quality_score]
  defp define_intervention_triggers, do: [:timeout, :quality_drop, :agent_failure]
  defp define_success_tracking_methods, do: [:milestone_tracking, :quality_assessment]

  defp extract_completion_criteria(task_def),
    do: [Map.get(task_def, :success_criteria, "Task completed")]

  defp define_quality_thresholds(_req), do: %{minimum_score: 0.7}
  defp distribute_computational_load(agents), do: Enum.map(agents, &{&1.id, 1.0})
  defp allocate_memory_resources(_req, agents), do: Enum.map(agents, &{&1.id, "1GB"})
  defp plan_external_resource_access(resources), do: resources
  defp classify_conflict(_data), do: :general
  defp find_applicable_resolution_rule(_type, _rules), do: nil

  defp apply_resolution_rule(_rule, _data, _coord),
    do: %{success?: true, method: :automatic, message: "Resolved"}

  defp generate_conflict_id,
    do: "conflict_" <> (:crypto.strong_rand_bytes(4) |> Base.url_encode64(padding: false))
end
