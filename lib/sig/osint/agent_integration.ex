defmodule Sig.OSINT.AgentIntegration do
  @moduledoc """
  Integration layer connecting OSINT providers with Agent Society system.

  This module provides:
  - OSINT agents with specialized intelligence gathering capabilities
  - Coordinated investigations: agent and capability registrations kept in this process,
    investigation state and a shared knowledge base on the blackboard (`Sig.Blackboard`)
  - Prompt library integration for dynamic OSINT agent behavior
  - Blackboard system integration for collaborative intelligence analysis
  - Semantic search integration for enhanced data correlation

  Implements the comprehensive agent-OSINT integration from ADR-0055.
  """

  use GenServer
  require Logger

  alias Sig.OSINT.{Coordinator, ProviderRegistry}
  alias Sig.Agents.PromptLibrary
  alias Sig.CallerBoundTask
  alias Blackboard

  # An agent search is cut off before `agent_enhanced_search/3`'s 60 s call timeout, so the
  # caller gets an answer
  @agent_search_timeout 55_000

  @type agent_role ::
          :intelligence_gatherer | :semantic_analyzer | :pattern_recognizer | :threat_analyst
  @type investigation_context :: %{
          target: String.t(),
          scope: list(String.t()),
          priority: atom(),
          timeline: integer(),
          requirements: list(String.t())
        }

  @osint_agent_capabilities [
    :multi_source_intelligence,
    :cross_reference_analysis,
    :pattern_recognition,
    :threat_assessment,
    :compliance_monitoring,
    :entity_relationship_mapping,
    :temporal_analysis,
    :geospatial_analysis
  ]

  # Agent state management
  defstruct [
    :agent_id,
    :role,
    :capabilities,
    :current_investigation,
    :active_providers,
    :performance_metrics,
    :last_activity,
    :knowledge_graph,
    :coordination_state
  ]

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    Logger.info("Starting OSINT Agent Integration system")

    state = %{
      active_agents: %{},
      investigations: %{},
      # Register the platform's OSINT capabilities with the agent society
      society_registrations: %{osint_platform: osint_capabilities()},
      performance_tracking: %{},
      blackboard_subscriptions: [],
      prompt_cache: %{}
    }

    # Subscribe to blackboard channels
    :ok = setup_blackboard_subscriptions()

    {:ok, state}
  end

  # Public API

  @doc """
  Create an OSINT-specialized agent for investigation work.
  """
  def create_osint_agent(role, capabilities, opts \\ []) do
    GenServer.call(__MODULE__, {:create_agent, role, capabilities, opts})
  end

  @doc """
  Start a coordinated OSINT investigation using multiple agents.
  """
  def start_investigation(investigation_spec, opts \\ []) do
    GenServer.call(__MODULE__, {:start_investigation, investigation_spec, opts})
  end

  @doc """
  Execute OSINT search with agent-enhanced analysis.

  Every agent in `agents` searches through `Sig.OSINT.Coordinator.search/2`. Options:
  `:providers` (provider modules, default `:all`), `:timeout` (default `30_000` ms) and
  `:max_results` per provider (default `50`).
  """
  def agent_enhanced_search(query, agents, opts \\ []) do
    GenServer.call(__MODULE__, {:agent_enhanced_search, query, agents, opts}, 60_000)
  end

  @doc """
  Get investigation status and agent performance.
  """
  def get_investigation_status(investigation_id) do
    GenServer.call(__MODULE__, {:get_investigation_status, investigation_id})
  end

  # GenServer callbacks

  @impl true
  def handle_call({:create_agent, role, capabilities, opts}, _from, state) do
    {agent_id, new_state} = create_agent(role, capabilities, opts, state)
    {:reply, {:ok, agent_id}, new_state}
  end

  @impl true
  def handle_call({:start_investigation, investigation_spec, _opts}, _from, state) do
    investigation_id = generate_investigation_id()

    # Create investigation context
    context = %{
      id: investigation_id,
      spec: investigation_spec,
      start_time: DateTime.utc_now(),
      status: :active,
      assigned_agents: [],
      findings: [],
      intelligence_graph: %{},
      coordination_metadata: %{}
    }

    # Determine required agent roles based on investigation type
    required_roles = determine_required_roles(investigation_spec)

    # Create or assign agents
    {agent_assignments, updated_state} =
      assign_agents_for_investigation(
        required_roles,
        investigation_id,
        state
      )

    # Initialize investigation on blackboard, then start coordinated investigation
    blackboard_key = "investigation:#{investigation_id}"

    coordination_result = coordination_context(investigation_id, agent_assignments)

    # The agents coordinate through the shared knowledge base on the blackboard
    with :ok <-
           write_blackboard(blackboard_key, %{
             investigation: context,
             agents: coordination_result.agents,
             coordination_channel: coordination_result.coordination_channel
           }),
         :ok <-
           write_blackboard(coordination_result.shared_knowledge_base, initial_knowledge_base()) do
      final_state =
        put_in(updated_state.investigations[investigation_id], %{
          context: context,
          agents: agent_assignments,
          coordination: coordination_result
        })

      Logger.info(
        "Started OSINT investigation: #{investigation_id} with #{length(agent_assignments)} agents"
      )

      {:reply, {:ok, investigation_id, coordination_result}, final_state}
    else
      {:error, reason} ->
        Logger.error("Failed to start investigation #{investigation_id}: #{inspect(reason)}")
        {:reply, {:error, reason}, updated_state}
    end
  end

  @impl true
  def handle_call({:agent_enhanced_search, query, agent_ids, opts}, _from, state) do
    # Coordinate multi-agent search with semantic enhancement
    search_context = %{
      query: query,
      agents: agent_ids,
      enhancement_opts: opts,
      start_time: DateTime.utc_now()
    }

    # Get agents and their capabilities
    participating_agents = Map.take(state.active_agents, agent_ids)

    # Execute coordinated search
    case execute_coordinated_search(search_context, participating_agents) do
      {:ok, enhanced_results} ->
        # Update agent performance metrics
        updated_state = update_agent_metrics(state, agent_ids, :search_success)

        # Publish results to blackboard for collaborative analysis (best effort)
        blackboard_key = "search_results:#{search_key(query)}"

        publish_result =
          write_blackboard(blackboard_key, %{
            query: query,
            results: enhanced_results,
            agents: agent_ids,
            timestamp: DateTime.utc_now(),
            enhancement_metadata: %{
              semantic_analysis: enhanced_results.semantic_metadata,
              cross_references: enhanced_results.cross_references,
              confidence_scores: enhanced_results.confidence_matrix
            }
          })

        with {:error, reason} <- publish_result do
          Logger.warning("Could not publish search results to blackboard: #{inspect(reason)}")
        end

        {:reply, {:ok, enhanced_results}, updated_state}

      {:error, reason} ->
        Logger.error("Agent-enhanced search failed: #{inspect(reason)}")
        updated_state = update_agent_metrics(state, agent_ids, :search_failure)
        {:reply, {:error, reason}, updated_state}
    end
  end

  @impl true
  def handle_call({:get_investigation_status, investigation_id}, _from, state) do
    case Map.get(state.investigations, investigation_id) do
      nil ->
        {:reply, {:error, :not_found}, state}

      investigation ->
        # Get real-time agent status
        agent_status = get_agents_status(investigation.agents, state)

        # Get blackboard coordination state
        coordination_status = get_coordination_status(investigation_id)

        status = %{
          investigation: investigation.context,
          agents: agent_status,
          coordination: coordination_status,
          findings: length(investigation.context.findings),
          active_since: investigation.context.start_time
        }

        {:reply, {:ok, status}, state}
    end
  end

  # Private helper functions

  defp osint_capabilities do
    %{
      intelligence_gathering: @osint_agent_capabilities,
      provider_integration: provider_types(),
      semantic_analysis: [:entity_extraction, :relationship_mapping, :sentiment_analysis],
      threat_analysis: [:risk_scoring, :anomaly_detection, :pattern_matching],
      compliance_monitoring: [:regulatory_checking, :sanctions_screening, :audit_support]
    }
  end

  # Distinct categories of the providers registered in the ProviderRegistry
  defp provider_types do
    ProviderRegistry.list_providers()
    |> Enum.map(fn provider -> Map.get(provider.metadata, :category) end)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp create_agent(role, capabilities, opts, state) do
    agent_id = generate_agent_id(role)

    # Get specialized prompt from library
    prompt_context = %{
      role: role,
      capabilities: capabilities,
      investigation_type: Keyword.get(opts, :investigation_type, :general)
    }

    agent_prompt = PromptLibrary.get_osint_agent_prompt(role, prompt_context)

    agent = %__MODULE__{
      agent_id: agent_id,
      role: role,
      capabilities: capabilities,
      current_investigation: nil,
      active_providers: [],
      performance_metrics: initialize_metrics(),
      last_activity: DateTime.utc_now(),
      knowledge_graph: %{},
      coordination_state: :idle
    }

    # Register agent with the agent society
    registration = %{
      type: :osint_specialist,
      role: role,
      capabilities: capabilities,
      prompt: agent_prompt,
      integration_module: __MODULE__
    }

    new_state =
      state
      |> put_in([:active_agents, agent_id], agent)
      |> put_in([:society_registrations, agent_id], registration)

    Logger.info("Created OSINT agent: #{agent_id} with role: #{role}")

    {agent_id, new_state}
  end

  # Writes a value under `key` on the blackboard; returns :ok or {:error, reason}
  defp write_blackboard(key, value) do
    Sig.Blackboard.post(key, value)
  end

  # Blackboard key part for a search: the MD5 of a string query, or of a structured query's
  # external term format
  defp search_key(query) when is_binary(query), do: :crypto.hash(:md5, query) |> Base.encode16()
  defp search_key(query), do: query |> :erlang.term_to_binary() |> search_key()

  # Agent assignments are tuples; the blackboard stores JSON-encodable maps
  defp assignments_to_maps(agent_assignments) do
    Enum.map(agent_assignments, fn {agent_id, role, status} ->
      %{agent_id: agent_id, role: role, status: status}
    end)
  end

  defp setup_blackboard_subscriptions do
    channels = [
      "osint_coordination",
      "intelligence_sharing",
      "threat_alerts",
      "investigation_updates"
    ]

    Enum.each(channels, fn channel ->
      Blackboard.subscribe(channel)
    end)

    :ok
  end

  # The unique integer keeps ids created within the same millisecond apart
  defp generate_agent_id(role) do
    timestamp = System.system_time(:millisecond)
    "osint_#{role}_#{timestamp}_#{System.unique_integer([:positive])}"
  end

  defp generate_investigation_id do
    timestamp = System.system_time(:millisecond)
    "inv_#{timestamp}_#{System.unique_integer([:positive])}"
  end

  defp initialize_metrics do
    %{
      searches_conducted: 0,
      entities_analyzed: 0,
      relationships_discovered: 0,
      accuracy_score: 1.0,
      response_time_avg: 0,
      collaboration_score: 1.0
    }
  end

  defp determine_required_roles(%{type: :comprehensive_investigation}) do
    [:intelligence_gatherer, :semantic_analyzer, :pattern_recognizer, :threat_analyst]
  end

  defp determine_required_roles(%{type: :entity_investigation}) do
    [:intelligence_gatherer, :semantic_analyzer]
  end

  defp determine_required_roles(%{type: :threat_analysis}) do
    [:intelligence_gatherer, :threat_analyst, :pattern_recognizer]
  end

  defp determine_required_roles(_default) do
    [:intelligence_gatherer]
  end

  defp assign_agents_for_investigation(required_roles, investigation_id, state) do
    {assignments, state_with_agents} =
      Enum.map_reduce(required_roles, state, fn role, acc_state ->
        # Try to find existing idle agent or create new one
        case find_idle_agent(role, acc_state) do
          {:ok, agent_id} ->
            # Assign existing agent
            {{agent_id, role, :assigned}, acc_state}

          {:error, :no_available_agent} ->
            # Create new agent (in this process: calling the GenServer from itself would deadlock)
            {agent_id, new_state} =
              create_agent(role, get_default_capabilities(role), [], acc_state)

            {{agent_id, role, :created}, new_state}
        end
      end)

    # Update agent states
    updated_state =
      Enum.reduce(assignments, state_with_agents, fn {agent_id, _role, _status}, acc_state ->
        update_in(acc_state.active_agents[agent_id], fn agent ->
          %{
            agent
            | current_investigation: investigation_id,
              coordination_state: :investigating,
              last_activity: DateTime.utc_now()
          }
        end)
      end)

    {assignments, updated_state}
  end

  defp find_idle_agent(role, state) do
    idle_agent =
      Enum.find_value(state.active_agents, fn {agent_id, agent} ->
        if agent.role == role and agent.coordination_state == :idle do
          agent_id
        else
          nil
        end
      end)

    if idle_agent, do: {:ok, idle_agent}, else: {:error, :no_available_agent}
  end

  defp get_default_capabilities(:intelligence_gatherer) do
    [:multi_source_intelligence, :cross_reference_analysis, :entity_relationship_mapping]
  end

  defp get_default_capabilities(:semantic_analyzer) do
    [:pattern_recognition, :semantic_analysis, :temporal_analysis]
  end

  defp get_default_capabilities(:pattern_recognizer) do
    [:pattern_recognition, :anomaly_detection, :geospatial_analysis]
  end

  defp get_default_capabilities(:threat_analyst) do
    [:threat_assessment, :risk_scoring, :compliance_monitoring]
  end

  defp coordination_context(investigation_id, agent_assignments) do
    %{
      investigation_id: investigation_id,
      agents: assignments_to_maps(agent_assignments),
      coordination_channel: "osint_coordination:#{investigation_id}",
      shared_knowledge_base: "investigation_kb:#{investigation_id}",
      status: :coordinating,
      started_at: DateTime.utc_now()
    }
  end

  defp initial_knowledge_base do
    %{
      entities: %{},
      relationships: %{},
      intelligence: %{},
      analysis_results: %{},
      coordination_log: []
    }
  end

  defp execute_coordinated_search(search_context, participating_agents) do
    %{query: query, agents: agent_ids, enhancement_opts: opts} = search_context

    # Parallel search execution with different agent perspectives. The searches are not
    # linked to this GenServer (`Sig.CallerBoundTask`), so an agent search that crashes or
    # outlives the timeout is that agent's failure instead of an exit of this process.
    search_results =
      CallerBoundTask.async_stream(
        participating_agents,
        fn {agent_id, agent} -> execute_agent_search(agent_id, agent, query, opts) end,
        max_concurrency: max(map_size(participating_agents), 1),
        timeout: @agent_search_timeout,
        on_timeout: :kill_task,
        zip_input_on_exit: true
      )
      |> Enum.map(fn
        {:ok, result} ->
          result

        {:exit, {{agent_id, _agent}, reason}} ->
          Logger.warning("Agent #{agent_id} search failed: #{Exception.format_exit(reason)}")
          {:error, %{agent_id: agent_id, reason: {:exit, reason}}}
      end)

    # Aggregate and enhance results using semantic analysis
    case aggregate_search_results(search_results, query) do
      {:ok, aggregated_results} ->
        # Apply cross-agent analysis and semantic enhancement
        enhanced_results = apply_semantic_enhancement(aggregated_results, agent_ids)
        {:ok, enhanced_results}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp execute_agent_search(agent_id, agent, query, opts) do
    # Get agent-specific prompt for search interpretation
    search_prompt =
      PromptLibrary.get_search_prompt(agent.role, %{
        query: query,
        capabilities: agent.capabilities,
        context: opts
      })

    # Execute OSINT search with agent specialization
    search_opts = [
      agent_context: %{
        agent_id: agent_id,
        role: agent.role,
        capabilities: agent.capabilities,
        prompt: search_prompt
      },
      providers: Keyword.get(opts, :providers, :all),
      timeout: Keyword.get(opts, :timeout, 30_000),
      max_results_per_provider: Keyword.get(opts, :max_results, 50)
    ]

    case Coordinator.search(query, search_opts) do
      {:ok, results} ->
        {:ok,
         %{
           agent_id: agent_id,
           role: agent.role,
           results: results,
           analysis: analyze_results_with_agent_perspective(results, agent),
           timestamp: DateTime.utc_now()
         }}

      {:error, reason} ->
        Logger.warning("Agent #{agent_id} search failed: #{inspect(reason)}")
        {:error, %{agent_id: agent_id, reason: reason}}
    end
  end

  defp analyze_results_with_agent_perspective(results, agent) do
    # Apply agent-specific analysis based on role and capabilities
    case agent.role do
      :intelligence_gatherer ->
        %{
          information_quality: assess_information_quality(results),
          source_reliability: assess_source_reliability(results),
          completeness: assess_completeness(results)
        }

      :semantic_analyzer ->
        %{
          semantic_patterns: extract_semantic_patterns(results),
          entity_relationships: map_entity_relationships(results),
          temporal_patterns: analyze_temporal_patterns(results)
        }

      :pattern_recognizer ->
        %{
          anomalies: detect_anomalies(results),
          patterns: identify_patterns(results),
          correlations: find_correlations(results)
        }

      :threat_analyst ->
        %{
          risk_indicators: identify_risk_indicators(results),
          threat_level: assess_threat_level(results),
          mitigation_suggestions: suggest_mitigations(results)
        }

      # Roles without an OSINT perspective of their own (the labs scenarios create agents
      # such as :crisis_negotiator) get the general assessment
      _other ->
        %{
          information_quality: assess_information_quality(results),
          completeness: assess_completeness(results)
        }
    end
  end

  defp aggregate_search_results(search_results, query) do
    successful_results =
      Enum.filter(search_results, fn
        {:ok, _} -> true
        _ -> false
      end)
      |> Enum.map(fn {:ok, result} -> result end)

    if length(successful_results) > 0 do
      aggregated = %{
        query: query,
        agent_results: successful_results,
        combined_entities: combine_entities(successful_results),
        cross_references: find_cross_references(successful_results),
        confidence_matrix: build_confidence_matrix(successful_results),
        timestamp: DateTime.utc_now()
      }

      {:ok, aggregated}
    else
      {:error, :no_successful_searches}
    end
  end

  defp apply_semantic_enhancement(aggregated_results, agent_ids) do
    # Semantic enhancement using multiple agent perspectives
    enhanced =
      Map.merge(aggregated_results, %{
        semantic_metadata: %{
          cross_agent_consensus: calculate_consensus(aggregated_results),
          semantic_clustering: cluster_results_semantically(aggregated_results),
          knowledge_gaps: identify_knowledge_gaps(aggregated_results),
          follow_up_queries: generate_follow_up_queries(aggregated_results)
        },
        enhancement_agents: agent_ids,
        processing_time: DateTime.utc_now()
      })

    enhanced
  end

  defp update_agent_metrics(state, agent_ids, outcome) do
    Enum.reduce(agent_ids, state, fn agent_id, acc_state ->
      if Map.has_key?(acc_state.active_agents, agent_id) do
        update_in(acc_state.active_agents[agent_id].performance_metrics, fn metrics ->
          case outcome do
            :search_success ->
              %{metrics | searches_conducted: metrics.searches_conducted + 1}

            :search_failure ->
              %{metrics | accuracy_score: max(0.1, metrics.accuracy_score - 0.1)}

            _ ->
              metrics
          end
        end)
      else
        acc_state
      end
    end)
  end

  defp get_agents_status(agent_assignments, state) do
    Enum.map(agent_assignments, fn {agent_id, role, _status} ->
      agent = Map.get(state.active_agents, agent_id)

      %{
        agent_id: agent_id,
        role: role,
        state: if(agent, do: agent.coordination_state, else: :unknown),
        last_activity: if(agent, do: agent.last_activity, else: nil),
        performance: if(agent, do: agent.performance_metrics, else: %{})
      }
    end)
  end

  defp get_coordination_status(investigation_id) do
    case Sig.Blackboard.read("investigation:#{investigation_id}") do
      {:ok, %{coordination_channel: channel}} -> channel
      _ -> :unknown
    end
  end

  # Placeholder implementations for analysis functions
  defp assess_information_quality(_results), do: 0.8
  defp assess_source_reliability(_results), do: 0.7
  defp assess_completeness(_results), do: 0.6
  defp extract_semantic_patterns(_results), do: []
  defp map_entity_relationships(_results), do: %{}
  defp analyze_temporal_patterns(_results), do: %{}
  defp detect_anomalies(_results), do: []
  defp identify_patterns(_results), do: []
  defp find_correlations(_results), do: []
  defp identify_risk_indicators(_results), do: []
  defp assess_threat_level(_results), do: :low
  defp suggest_mitigations(_results), do: []
  defp combine_entities(_results), do: []
  defp find_cross_references(_results), do: []
  defp build_confidence_matrix(_results), do: %{}
  defp calculate_consensus(_results), do: 0.5
  defp cluster_results_semantically(_results), do: []
  defp identify_knowledge_gaps(_results), do: []
  defp generate_follow_up_queries(_results), do: []
end
