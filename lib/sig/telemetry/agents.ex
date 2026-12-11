defmodule Sig.Telemetry.Agents do
  @moduledoc """
  🤝 **MULTI-AGENT SYSTEM DASHBOARD PAGE**

  Complete multi-agent system monitoring dashboard:
  - Agent lifecycle and behavior tracking
  - Inter-agent communication patterns
  - Cognitive trait evolution monitoring
  - Task coordination and collaboration
  - Agent performance and efficiency
  - Social dynamics and interactions
  """

  import TelemetryUI.Metrics

  @doc """
  Returns complete multi-agent dashboard metrics - designed as a full monitoring page.
  """
  def metrics do
    agent_lifecycle_metrics() ++
      interaction_metrics() ++
      cognitive_metrics() ++
      task_metrics() ++
      performance_metrics() ++
      social_metrics()
  end

  # Agent lifecycle and behavior
  defp agent_lifecycle_metrics do
    [
      # Agent creation and lifecycle
      counter("sig.agent.lifecycle.created",
        description: "Agents Created",
        tags: [:agent_type],
        ui_options: [unit: " agents"]
      ),
      counter("sig.agent.lifecycle.destroyed",
        description: "Agents Destroyed",
        tags: [:agent_type, :reason],
        ui_options: [unit: " agents"]
      ),
      last_value("sig.agent.active.count",
        description: "Active Agents",
        tags: [:agent_type]
      ),

      # Agent session duration
      summary("sig.agent.session.duration",
        description: "Agent Session Duration",
        tags: [:agent_type],
        ui_options: [unit: " minutes"]
      ),

      # Agent state transitions
      counter("sig.agent.state.transition",
        description: "Agent State Transitions",
        tags: [:agent_type, :from_state, :to_state],
        ui_options: [unit: " transitions"]
      ),

      # Agent health monitoring
      last_value("sig.agent.health.score",
        description: "Agent Health Score",
        tags: [:agent_id, :agent_type],
        ui_options: [unit: "/100"]
      ),

      # Agent memory usage
      summary("sig.agent.memory.usage",
        description: "Agent Memory Usage",
        tags: [:agent_type],
        ui_options: [unit: " MB"]
      ),

      # Agent processing load
      summary("sig.agent.load.processing",
        description: "Agent Processing Load",
        tags: [:agent_type],
        ui_options: [unit: "%"]
      )
    ]
  end

  # Inter-agent interactions
  defp interaction_metrics do
    [
      # Interaction volume
      counter("sig.agent.interaction.count",
        description: "Agent Interactions",
        tags: [:agent_type, :interaction_type, :status],
        ui_options: [unit: " interactions"]
      ),
      sum("sig.agent.interaction.count",
        description: "Interactions Over Time",
        tags: [:agent_type],
        ui_options: [unit: " interactions/min"]
      ),

      # Interaction performance
      summary("sig.agent.interaction.duration",
        description: "Interaction Duration",
        tags: [:agent_type, :interaction_type],
        ui_options: [unit: "ms"]
      ),
      distribution("sig.agent.interaction.duration",
        description: "Interaction Duration Distribution",
        tags: [:agent_type],
        ui_options: [unit: "ms"],
        reporter_options: [buckets: [0, 10, 50, 100, 500, 1000, 5000, 10000]]
      ),

      # Communication patterns
      counter("sig.agent.communication.message",
        description: "Messages Sent",
        tags: [:sender_type, :receiver_type, :message_type],
        ui_options: [unit: " messages"]
      ),
      summary("sig.agent.communication.message_size",
        description: "Message Size",
        tags: [:message_type],
        ui_options: [unit: " bytes"]
      ),

      # Collaboration metrics
      counter("sig.agent.collaboration.session",
        description: "Collaboration Sessions",
        tags: [:session_type, :participant_count],
        ui_options: [unit: " sessions"]
      ),
      summary("sig.agent.collaboration.effectiveness",
        description: "Collaboration Effectiveness",
        tags: [:session_type],
        ui_options: [unit: "%"]
      ),

      # Agent reputation and trust
      summary("sig.agent.reputation.score",
        description: "Agent Reputation",
        tags: [:agent_id, :agent_type],
        ui_options: [unit: "/100"]
      ),
      summary("sig.agent.trust.level",
        description: "Inter-Agent Trust Level",
        tags: [:agent_type, :partner_type],
        ui_options: [unit: "/100"]
      )
    ]
  end

  # Cognitive and trait monitoring
  defp cognitive_metrics do
    [
      # Trait evolution tracking
      value_over_time("sig.agent.trait.evolution",
        description: "Trait Evolution Over Time",
        tags: [:agent_id, :trait_category, :trait_name],
        ui_options: [unit: " trait_value"]
      ),

      # Trait distribution
      summary("sig.agent.trait.distribution",
        description: "Trait Distribution",
        tags: [:trait_category, :trait_name],
        ui_options: [unit: " value"]
      ),

      # Behavioral modalities
      counter("sig.agent.modality.expression",
        description: "Modality Expressions",
        tags: [:agent_type, :modality_type],
        ui_options: [unit: " expressions"]
      ),

      # Learning and adaptation
      counter("sig.agent.learning.event",
        description: "Learning Events",
        tags: [:agent_type, :learning_type],
        ui_options: [unit: " events"]
      ),
      summary("sig.agent.learning.effectiveness",
        description: "Learning Effectiveness",
        tags: [:agent_type, :learning_type],
        ui_options: [unit: "%"]
      ),

      # Decision making
      counter("sig.agent.decision.made",
        description: "Decisions Made",
        tags: [:agent_type, :decision_type, :outcome],
        ui_options: [unit: " decisions"]
      ),
      summary("sig.agent.decision.quality",
        description: "Decision Quality Score",
        tags: [:agent_type],
        ui_options: [unit: "/100"]
      ),
      summary("sig.agent.decision.time",
        description: "Decision Making Time",
        tags: [:agent_type, :decision_complexity],
        ui_options: [unit: "ms"]
      ),

      # Cognitive load
      summary("sig.agent.cognitive.load",
        description: "Cognitive Load",
        tags: [:agent_type],
        ui_options: [unit: "%"]
      ),

      # Personality coherence
      summary("sig.agent.personality.coherence",
        description: "Personality Coherence",
        tags: [:agent_id],
        ui_options: [unit: "%"]
      )
    ]
  end

  # Task and goal management
  defp task_metrics do
    [
      # Task assignment and completion
      counter("sig.agent.task.assigned",
        description: "Tasks Assigned",
        tags: [:agent_type, :task_type, :priority],
        ui_options: [unit: " tasks"]
      ),
      counter("sig.agent.task.completed",
        description: "Tasks Completed",
        tags: [:agent_type, :task_type, :outcome],
        ui_options: [unit: " tasks"]
      ),
      summary("sig.agent.task.completion_time",
        description: "Task Completion Time",
        tags: [:agent_type, :task_type],
        ui_options: [unit: " minutes"]
      ),

      # Task success rate
      summary("sig.agent.task.success_rate",
        description: "Task Success Rate",
        tags: [:agent_type, :task_type],
        ui_options: [unit: "%"]
      ),

      # Goal achievement
      counter("sig.agent.goal.achieved",
        description: "Goals Achieved",
        tags: [:agent_type, :goal_type],
        ui_options: [unit: " goals"]
      ),
      summary("sig.agent.goal.achievement_rate",
        description: "Goal Achievement Rate",
        tags: [:agent_type],
        ui_options: [unit: "%"]
      ),

      # Task coordination
      counter("sig.agent.coordination.event",
        description: "Coordination Events",
        tags: [:coordinator_type, :event_type],
        ui_options: [unit: " events"]
      ),
      summary("sig.agent.coordination.efficiency",
        description: "Coordination Efficiency",
        tags: [:task_type],
        ui_options: [unit: "%"]
      ),

      # Resource utilization
      summary("sig.agent.resource.utilization",
        description: "Resource Utilization",
        tags: [:agent_type, :resource_type],
        ui_options: [unit: "%"]
      ),

      # Priority management
      summary("sig.agent.priority.handling",
        description: "Priority Handling Score",
        tags: [:agent_type],
        ui_options: [unit: "/100"]
      )
    ]
  end

  # Performance and efficiency
  defp performance_metrics do
    [
      # Agent productivity
      summary("sig.agent.productivity.score",
        description: "Agent Productivity",
        tags: [:agent_type],
        ui_options: [unit: "/100"]
      ),

      # Response times
      summary("sig.agent.response.time",
        description: "Agent Response Time",
        tags: [:agent_type, :stimulus_type],
        ui_options: [unit: "ms"]
      ),

      # Throughput metrics
      summary("sig.agent.throughput.tasks_per_hour",
        description: "Tasks per Hour",
        tags: [:agent_type],
        ui_options: [unit: " tasks/hour"]
      ),

      # Error tracking
      counter("sig.agent.error.count",
        description: "Agent Errors",
        tags: [:agent_type, :error_type],
        ui_options: [unit: " errors"]
      ),
      summary("sig.agent.error.rate",
        description: "Agent Error Rate",
        tags: [:agent_type],
        ui_options: [unit: "%"]
      ),

      # Adaptation speed
      summary("sig.agent.adaptation.speed",
        description: "Adaptation Speed",
        tags: [:agent_type, :change_type],
        ui_options: [unit: "/100"]
      ),

      # Efficiency trends
      value_over_time("sig.agent.efficiency.trend",
        description: "Efficiency Trend",
        tags: [:agent_type],
        ui_options: [unit: "%"]
      ),

      # Resource optimization
      summary("sig.agent.optimization.score",
        description: "Resource Optimization",
        tags: [:agent_type],
        ui_options: [unit: "/100"]
      )
    ]
  end

  # Social dynamics and emergent behavior
  defp social_metrics do
    [
      # Social network analysis
      last_value("sig.agent.social.network_density",
        description: "Social Network Density",
        ui_options: [unit: "%"]
      ),
      summary("sig.agent.social.centrality",
        description: "Agent Centrality Score",
        tags: [:agent_id, :centrality_type],
        ui_options: [unit: "/100"]
      ),

      # Group formation
      counter("sig.agent.group.formation",
        description: "Group Formations",
        tags: [:group_type, :formation_reason],
        ui_options: [unit: " groups"]
      ),
      summary("sig.agent.group.stability",
        description: "Group Stability",
        tags: [:group_type],
        ui_options: [unit: "%"]
      ),

      # Emergent behaviors
      counter("sig.agent.emergence.behavior",
        description: "Emergent Behaviors",
        tags: [:behavior_type, :complexity_level],
        ui_options: [unit: " behaviors"]
      ),

      # Social learning
      counter("sig.agent.social.learning",
        description: "Social Learning Events",
        tags: [:learner_type, :teacher_type, :knowledge_type],
        ui_options: [unit: " events"]
      ),

      # Conflict and resolution
      counter("sig.agent.conflict.occurrence",
        description: "Conflicts",
        tags: [:conflict_type, :participants],
        ui_options: [unit: " conflicts"]
      ),
      counter("sig.agent.conflict.resolution",
        description: "Conflict Resolutions",
        tags: [:resolution_method, :outcome],
        ui_options: [unit: " resolutions"]
      ),

      # Cultural evolution
      value_over_time("sig.agent.culture.evolution",
        description: "Cultural Trait Evolution",
        tags: [:culture_trait],
        ui_options: [unit: " trait_strength"]
      ),

      # System-wide metrics
      summary("sig.agent.system.complexity",
        description: "System Complexity Score",
        ui_options: [unit: "/100"]
      ),
      summary("sig.agent.system.harmony",
        description: "System Harmony Score",
        ui_options: [unit: "/100"]
      ),
      last_value("sig.agent.system.emergent_intelligence",
        description: "Emergent Intelligence Level",
        ui_options: [unit: "/100"]
      )
    ]
  end
end
