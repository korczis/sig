defmodule Sig.Orchestration.AgentSocietyCoordinator do
  @moduledoc """
  Creates agent societies and runs their investigations across the platform's systems
  (ADR-0055):

  - A society is persisted when it is created (`Sig.Persistence.SocietyPersistence`), with
    its agents and its IRC channels.
  - Its agents join the society's channels in `Sig.Chat`. Every message the coordinator
    sends there is also recorded with `SocietyPersistence.persist_irc_message/4`, so the
    society's conversation can be searched and restored.
  - An investigation searches OSINT (`Sig.OSINT.Coordinator.enhanced_search/3`), posts its
    results, semantic matches and report to the society's blackboard, and announces its
    progress on the society's channels.
  - `semantic_search_across_systems/2` searches the recorded conversations and the OSINT
    index.

  Agent prompts come from `Sig.Agents.PromptLibrary`.
  """

  use GenServer
  require Logger

  alias Sig.Agents.PromptLibrary
  alias Sig.Chat
  alias Sig.OSINT.Coordinator, as: OSINTCoordinator
  alias Sig.Persistence.SocietyPersistence

  @type society_id :: String.t()
  @type investigation_spec :: %{
          query: String.t(),
          agents: list(),
          capabilities: list(),
          priority: :low | :medium | :high | :critical
        }

  @type agent_capability ::
          :intelligence_gathering
          | :semantic_analysis
          | :pattern_recognition
          | :coordination
          | :reporting
          | :threat_analysis
          | :compliance_monitoring

  # Configuration
  @default_vector_dimensions 768
  @semantic_similarity_threshold 0.75
  @coordination_timeout 30_000

  # The sources semantic_search_across_systems/2 can search
  @searchable_sources [:irc_messages, :osint_data]

  # Agent society types for different scenarios
  @society_types %{
    osint_investigation: %{
      name: "OSINT Investigation Society",
      agents: [:coordinator, :intelligence_gatherer, :semantic_analyzer, :reporter],
      capabilities: [:osint_search, :semantic_analysis, :pattern_recognition, :report_generation],
      blackboard_schema: "osint_investigation_v1"
    },
    threat_analysis: %{
      name: "Threat Analysis Society",
      agents: [:coordinator, :threat_hunter, :risk_assessor, :incident_responder],
      capabilities: [:threat_detection, :risk_assessment, :incident_response, :security_analysis],
      blackboard_schema: "threat_analysis_v1"
    },
    compliance_monitoring: %{
      name: "Compliance Monitoring Society",
      agents: [:coordinator, :compliance_auditor, :policy_analyzer, :report_generator],
      capabilities: [
        :compliance_checking,
        :policy_analysis,
        :regulatory_monitoring,
        :audit_reporting
      ],
      blackboard_schema: "compliance_monitoring_v1"
    }
  }

  defstruct [
    :society_id,
    :investigation_spec,
    :blackboard_id,
    :agents,
    :irc_channels,
    :semantic_context,
    :coordination_state,
    :created_at,
    :updated_at
  ]

  ## Client API

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Creates a new investigation society with full system integration.

  The society's blackboard receives its investigation context, its agents join its IRC
  channels, and the society is persisted with its agents and channels. Returns
  `{:ok, society}` or `{:error, reason}`.
  """
  def create_investigation_society(query, opts \\ []) do
    society_type = Keyword.get(opts, :society_type, :osint_investigation)
    priority = Keyword.get(opts, :priority, :medium)

    investigation_spec = %{
      query: query,
      society_type: society_type,
      priority: priority,
      capabilities: get_society_capabilities(society_type),
      providers: Keyword.get(opts, :providers, [:ares, :companies_house, :sec_edgar]),
      semantic_search: Keyword.get(opts, :semantic_search, true),
      real_time_coordination: true
    }

    GenServer.call(__MODULE__, {:create_society, investigation_spec}, @coordination_timeout)
  end

  @doc """
  Executes an investigation for an active society.

  Searches OSINT for the society's query, posts the results, their semantic matches, the
  progress update (with `investigation_plan`) and the final report to the society's
  blackboard, and announces the progress and the completion on the society's coordination
  and reporting channels. Returns `{:ok, report}`; `{:error, reason}` for an unknown
  society or a message that could not be recorded. A failed OSINT search does not fail the
  investigation: the report carries it as `intelligence_summary.search_error`.
  """
  def execute_investigation(society_id, investigation_plan) do
    GenServer.call(
      __MODULE__,
      {:execute_investigation, society_id, investigation_plan},
      @coordination_timeout
    )
  end

  @doc """
  Searches the recorded IRC conversations and the OSINT index for `query`.

  Options:

  - `:search_across` - the sources to search, of `#{inspect(@searchable_sources)}`
    (default: both). Any other source is refused.
  - `:societies` - restrict the search to these societies: their conversations, and OSINT
    entities from their providers. Without it every conversation is searched, and only
    OSINT entities that name no provider match.
  - `:similarity_threshold` (default `0.7`) and `:limit` (default `20`), per source.

  Returns `{:ok, %{source => results}}` for the requested sources, conversation results
  as `SocietyPersistence.semantic_search_conversations/2` returns them;
  `{:error, {source, reason}}` when a source fails.
  """
  def semantic_search_across_systems(query, opts \\ []) do
    GenServer.call(__MODULE__, {:semantic_search_systems, query, opts})
  end

  @doc """
  Sends `message` from the society's coordinator agent to the society's IRC channels in
  `Sig.Chat`, and records it on each of them.

  Options: `:broadcast_channels` - the channels by purpose, of `:coordination`,
  `:intelligence`, `:analysis` and `:reporting` (default `[:coordination]`);
  `:message_type` (default `:coordination`); `:priority` (default `:medium`), stored in the
  message's metadata.

  Returns `{:ok, messages}` with the recorded message for each channel, or
  `{:error, reason}` for an unknown society or channel or a message that could not be
  recorded.
  """
  def coordinate_real_time_communication(society_id, message, opts \\ []) do
    GenServer.call(__MODULE__, {:coordinate_communication, society_id, message, opts})
  end

  ## GenServer Callbacks

  def init(_opts) do
    # The societies created since the coordinator started, by society_id
    state = %{active_societies: %{}}

    Logger.info("Agent Society Coordinator started with comprehensive system integration")
    {:ok, state}
  end

  def handle_call({:create_society, investigation_spec}, _from, state) do
    case create_society_with_integration(investigation_spec, state) do
      {:ok, society, new_state} ->
        Logger.info("Created investigation society: #{society.society_id}")
        {:reply, {:ok, society}, new_state}

      {:error, reason} ->
        Logger.error("Failed to create society: #{inspect(reason)}")
        {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:execute_investigation, society_id, investigation_plan}, _from, state) do
    case get_society(society_id, state) do
      {:ok, society} ->
        result = execute_comprehensive_investigation(society, investigation_plan)
        {:reply, result, state}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:semantic_search_systems, query, opts}, _from, state) do
    result = perform_cross_system_semantic_search(query, opts, state)
    {:reply, result, state}
  end

  def handle_call({:coordinate_communication, society_id, message, opts}, _from, state) do
    result =
      with {:ok, society} <- get_society(society_id, state) do
        coordinate_multi_channel_communication(society, message, opts)
      end

    {:reply, result, state}
  end

  ## Implementation Functions

  defp create_society_with_integration(investigation_spec, state) do
    society_id = generate_society_id(investigation_spec.society_type)

    with {:ok, society_config} <- fetch_society_config(investigation_spec.society_type),
         {:ok, _blackboard} <- create_investigation_blackboard(society_id, society_config),
         agents = initialize_agent_society(society_id, society_config, investigation_spec),
         {:ok, irc_channels} <- setup_irc_coordination_channels(society_id, agents),
         semantic_context = initialize_semantic_context(investigation_spec),
         society = %__MODULE__{
           society_id: society_id,
           investigation_spec: investigation_spec,
           blackboard_id: society_id,
           agents: agents,
           irc_channels: irc_channels,
           semantic_context: semantic_context,
           coordination_state: :initialized,
           created_at: DateTime.utc_now(),
           updated_at: DateTime.utc_now()
         },
         {:ok, _persisted} <- persist_society_state(society, society_config) do
      {:ok, society, put_in(state, [:active_societies, society_id], society)}
    end
  end

  # The society, its agents and its channels, as SocietyPersistence stores them
  defp persist_society_state(society, society_config) do
    SocietyPersistence.persist_society(%{
      society_id: society.society_id,
      name: society_config.name,
      society_type: Atom.to_string(society.investigation_spec.society_type),
      investigation_spec: society.investigation_spec,
      coordination_state: Atom.to_string(society.coordination_state),
      semantic_context: society.semantic_context,
      created_by: "agent_society_coordinator",
      agents:
        Enum.map(society.agents, fn agent ->
          %{
            agent_id: agent.id,
            agent_type: agent.type,
            capabilities: agent.capabilities,
            prompt_library: agent.prompt_library
          }
        end),
      irc_channels:
        Enum.map(society.irc_channels, fn channel ->
          %{
            channel_name: channel.channel_name,
            purpose: channel.purpose,
            participants: channel.agents,
            semantic_logging_enabled: channel.semantic_logging
          }
        end),
      investigations: []
    })
  end

  defp fetch_society_config(society_type) do
    case Map.fetch(@society_types, society_type) do
      {:ok, society_config} -> {:ok, society_config}
      :error -> {:error, "Unknown society type: #{inspect(society_type)}"}
    end
  end

  # A blackboard comes into existence with its first message, so the society's
  # blackboard is created by posting its investigation context to it.
  defp create_investigation_blackboard(society_id, society_config) do
    initial_context = %{
      society_type: society_config.name,
      blackboard_schema: society_config.blackboard_schema,
      capabilities: society_config.capabilities,
      agents: society_config.agents,
      created_at: DateTime.utc_now(),
      status: :active
    }

    Blackboard.post_message(society_id, initial_context,
      kind: "investigation_context",
      actor: "system"
    )
  end

  # Every society type names its agents, so a society always has some
  defp initialize_agent_society(society_id, society_config, investigation_spec) do
    Enum.map(society_config.agents, fn agent_type ->
      %{
        id: "#{society_id}_#{agent_type}",
        type: agent_type,
        society_id: society_id,
        capabilities: get_agent_capabilities(agent_type),
        blackboard_id: society_id,
        investigation_spec: investigation_spec,
        prompt_library: get_agent_prompts(agent_type),
        semantic_model: "sentence-transformers/all-MiniLM-L12-v2"
      }
    end)
  end

  defp setup_irc_coordination_channels(society_id, agents) do
    channels = [
      # General coordination
      "##{society_id}_coordination",
      # Intelligence sharing
      "##{society_id}_intelligence",
      # Analysis discussion
      "##{society_id}_analysis",
      # Report generation
      "##{society_id}_reporting"
    ]

    agent_ids = Enum.map(agents, & &1.id)

    # Create IRC channels with agent access: Sig.Chat creates a channel when it is joined
    created_channels =
      Enum.map(channels, fn channel ->
        Enum.each(agent_ids, &Chat.join_channel(&1, channel))

        %{
          channel_name: channel,
          society_id: society_id,
          agents: agent_ids,
          purpose: get_channel_purpose(channel),
          semantic_logging: true
        }
      end)

    {:ok, created_channels}
  end

  defp initialize_semantic_context(investigation_spec) do
    %{
      query_embedding: generate_investigation_embedding(investigation_spec.query),
      semantic_threshold: @semantic_similarity_threshold,
      vector_dimensions: @default_vector_dimensions,
      search_strategy: :hybrid,
      similarity_boost: calculate_priority_boost(investigation_spec.priority)
    }
  end

  defp execute_comprehensive_investigation(society, investigation_plan) do
    Logger.info("Executing comprehensive investigation for society: #{society.society_id}")
    started_at = System.monotonic_time(:millisecond)

    # Phase 1: Intelligence Gathering with Semantic Enhancement
    intelligence_result = execute_enhanced_osint_search(society)

    # Phase 2: the results whose semantic score reaches the society's threshold
    semantic_analysis = perform_semantic_correlation_analysis(intelligence_result, society)

    # Phase 3: progress update, then the report
    results_found = count_intelligence_results(intelligence_result)

    with {:ok, _update} <-
           broadcast_investigation_update(society, investigation_plan, results_found),
         report =
           generate_comprehensive_report(society, %{
             intelligence: intelligence_result,
             semantic_analysis: semantic_analysis,
             results_found: results_found,
             started_at: started_at
           }),
         {:ok, _completion} <- publish_final_report(society, report) do
      {:ok, report}
    end
  end

  defp execute_enhanced_osint_search(society) do
    query = society.investigation_spec.query
    providers = society.investigation_spec.providers

    search_opts = [
      search_type: :hybrid,
      semantic_search: true,
      embedding: society.semantic_context.query_embedding,
      similarity_threshold: society.semantic_context.semantic_threshold,
      providers: providers,
      limit: 50,
      include_metadata: true
    ]

    case OSINTCoordinator.enhanced_search(query, providers, search_opts) do
      {:ok, results} ->
        # Store results in blackboard for agent access
        Blackboard.post_message(
          society.blackboard_id,
          %{results: results, metadata: %{providers: providers, search_type: :enhanced}},
          kind: "intelligence_results",
          actor: "osint_coordinator"
        )

        {:ok, results}

      error ->
        Logger.error("OSINT search failed for society #{society.society_id}: #{inspect(error)}")
        error
    end
  end

  defp perform_semantic_correlation_analysis({:ok, %{results: results}}, society) do
    threshold = society.semantic_context.semantic_threshold
    matches = Enum.filter(results, &(Map.get(&1, :semantic_score, 0.0) >= threshold))

    analysis = %{
      match_count: length(matches),
      similarity_threshold: threshold,
      matches: Enum.map(matches, & &1.entity)
    }

    # Store semantic analysis in blackboard
    Blackboard.post_message(society.blackboard_id, analysis,
      kind: "correlation_analysis",
      actor: "semantic_analyzer"
    )

    {:ok, analysis}
  end

  defp perform_semantic_correlation_analysis(_failed_search, _society),
    do: {:error, "No intelligence results to analyze"}

  defp broadcast_investigation_update(society, investigation_plan, results_found) do
    update_message = %{
      society_id: society.society_id,
      investigation_status: :in_progress,
      plan: investigation_plan,
      results_found: results_found,
      timestamp: DateTime.utc_now()
    }

    # Update blackboard with progress
    Blackboard.post_message(society.blackboard_id, update_message,
      kind: "investigation_update",
      actor: "communication_system"
    )

    announce(
      society,
      :coordination,
      "Investigation update: intelligence gathering returned #{results_found} results"
    )
  end

  defp generate_comprehensive_report(society, investigation_data) do
    %{
      society_id: society.society_id,
      investigation_query: society.investigation_spec.query,
      report_generated_at: DateTime.utc_now(),

      # Intelligence Summary
      intelligence_summary: %{
        providers_queried: length(society.investigation_spec.providers),
        results_found: investigation_data.results_found,
        semantic_matches: count_semantic_matches(investigation_data.semantic_analysis),
        search_error: search_error(investigation_data.intelligence)
      },

      # The entities found, best first
      key_findings: extract_key_findings(investigation_data.intelligence),

      # System Performance
      performance_metrics: %{
        investigation_duration_ms:
          System.monotonic_time(:millisecond) - investigation_data.started_at
      }
    }
  end

  defp publish_final_report(society, report) do
    # Store final report in blackboard
    Blackboard.post_message(society.blackboard_id, report,
      kind: "final_report",
      actor: "reporting_system"
    )

    announce(society, :reporting, "Investigation completed. Final report generated.")
  end

  ## Communication

  defp coordinate_multi_channel_communication(society, message, opts) do
    message_opts = [
      sender: "#{society.society_id}_coordinator",
      sender_type: "agent",
      message_type: Keyword.get(opts, :message_type, :coordination),
      metadata: %{priority: Keyword.get(opts, :priority, :medium)}
    ]

    purposes = Keyword.get(opts, :broadcast_channels, [:coordination])

    with {:ok, channels} <- society_channels(society, purposes) do
      results = Enum.map(channels, &send_and_record(&1, message, message_opts))

      case Enum.find(results, &match?({:error, _}, &1)) do
        nil -> {:ok, Enum.map(results, fn {:ok, recorded} -> recorded end)}
        error -> error
      end
    end
  end

  # The society's channels for the purposes, all of which must exist before any is used
  defp society_channels(society, purposes) do
    existing = MapSet.new(society.irc_channels, & &1.channel_name)

    case Enum.reject(purposes, &MapSet.member?(existing, channel_name(society, &1))) do
      [] -> {:ok, Enum.map(purposes, &channel_name(society, &1))}
      unknown -> {:error, "Society #{society.society_id} has no #{inspect(unknown)} channels"}
    end
  end

  defp channel_name(society, purpose), do: "##{society.society_id}_#{purpose}"

  # A system message on one of the society's channels
  defp announce(society, purpose, content) do
    send_and_record(channel_name(society, purpose), content,
      sender: "system",
      sender_type: "system",
      message_type: :system,
      metadata: %{}
    )
  end

  # Sends a message to a channel in Sig.Chat and records it there
  defp send_and_record(channel, content, message_opts) do
    sender = Keyword.fetch!(message_opts, :sender)
    message_type = Keyword.fetch!(message_opts, :message_type)
    metadata = Keyword.fetch!(message_opts, :metadata)

    {:ok, chat_message} =
      Chat.send_message(sender, content, channel, type: message_type, metadata: metadata)

    SocietyPersistence.persist_irc_message(channel, sender, content,
      sender_type: Keyword.fetch!(message_opts, :sender_type),
      message_type: to_string(message_type),
      metadata: Map.put(metadata, :chat_message_id, chat_message.id)
    )
  end

  ## Cross-system semantic search

  defp perform_cross_system_semantic_search(query, opts, state) do
    sources = Keyword.get(opts, :search_across, @searchable_sources)

    case sources -- @searchable_sources do
      [] ->
        Enum.reduce_while(sources, {:ok, %{}}, fn source, {:ok, found} ->
          case search_source(source, query, opts, state) do
            {:ok, results} -> {:cont, {:ok, Map.put(found, source, results)}}
            {:error, reason} -> {:halt, {:error, {source, reason}}}
          end
        end)

      unsupported ->
        {:error,
         "Cannot search #{inspect(unsupported)}; searchable: #{inspect(@searchable_sources)}"}
    end
  end

  # The recorded conversations, ranked by similarity to the query's embedding
  defp search_source(:irc_messages, query, opts, _state) do
    embedding = generate_investigation_embedding(query)
    limit = Keyword.get(opts, :limit, 20)
    search_opts = [similarity_threshold: similarity_threshold(opts), limit: limit]

    # A society_id of nil searches every conversation
    matches =
      opts
      |> Keyword.get(:societies, [nil])
      |> Enum.flat_map(fn society_id ->
        {:ok, matches} =
          SocietyPersistence.semantic_search_conversations(
            embedding,
            [society_id: society_id] ++ search_opts
          )

        matches
      end)
      |> Enum.sort_by(& &1.similarity, :desc)
      |> Enum.take(limit)

    {:ok, matches}
  end

  # The OSINT index, through the OSINT coordinator's semantic search
  defp search_source(:osint_data, query, opts, state) do
    providers =
      opts
      |> Keyword.get(:societies, [])
      |> Enum.flat_map(fn society_id ->
        case get_society(society_id, state) do
          {:ok, society} -> society.investigation_spec.providers
          {:error, _reason} -> []
        end
      end)
      |> Enum.uniq()

    search_opts = [
      search_type: :semantic,
      similarity_threshold: similarity_threshold(opts),
      limit: Keyword.get(opts, :limit, 20)
    ]

    with {:ok, %{results: results}} <-
           OSINTCoordinator.enhanced_search(query, providers, search_opts) do
      {:ok, results}
    end
  end

  defp similarity_threshold(opts), do: Keyword.get(opts, :similarity_threshold, 0.7)

  ## Helper Functions

  defp generate_society_id(society_type) do
    timestamp = System.unique_integer([:positive])
    "#{society_type}_#{timestamp}"
  end

  defp get_society_capabilities(society_type) do
    Map.get(@society_types, society_type, %{})
    |> Map.get(:capabilities, [])
  end

  defp get_agent_capabilities(agent_type) do
    case agent_type do
      :coordinator ->
        [:task_assignment, :progress_tracking, :resource_management, :decision_making]

      :intelligence_gatherer ->
        [:osint_search, :data_collection, :source_validation, :information_extraction]

      :semantic_analyzer ->
        [:semantic_analysis, :pattern_recognition, :relationship_mapping, :context_understanding]

      :reporter ->
        [:report_generation, :data_visualization, :executive_summary, :documentation]

      :threat_hunter ->
        [:threat_detection, :indicator_analysis, :risk_assessment, :security_monitoring]

      :risk_assessor ->
        [:risk_analysis, :impact_assessment, :mitigation_planning, :compliance_checking]

      :incident_responder ->
        [:incident_analysis, :response_coordination, :containment_strategy, :recovery_planning]

      _ ->
        [:general_analysis, :information_processing]
    end
  end

  # PromptLibrary falls back to its default prompts for agent types it has none for
  defp get_agent_prompts(agent_type), do: PromptLibrary.get_agent_prompts(agent_type)

  defp get_channel_purpose(channel) do
    cond do
      String.contains?(channel, "coordination") -> "General coordination and task assignment"
      String.contains?(channel, "intelligence") -> "Intelligence sharing and validation"
      String.contains?(channel, "analysis") -> "Analysis discussion and correlation"
      String.contains?(channel, "reporting") -> "Report generation and dissemination"
      true -> "General communication"
    end
  end

  # A deterministic placeholder embedding, not a model's: the one SocietyPersistence gives
  # recorded messages, so a query matches a message with the same text exactly
  defp generate_investigation_embedding(query) do
    query
    |> String.codepoints()
    |> Enum.take(@default_vector_dimensions)
    |> Enum.map(&(String.to_charlist(&1) |> hd() |> :math.sin()))
    |> Enum.concat(
      List.duplicate(
        0.1,
        @default_vector_dimensions - min(String.length(query), @default_vector_dimensions)
      )
    )
    |> Enum.take(@default_vector_dimensions)
  end

  defp calculate_priority_boost(priority) do
    case priority do
      :critical -> 1.5
      :high -> 1.2
      :medium -> 1.0
      :low -> 0.8
    end
  end

  # enhanced_search/3 answers with a search result map whose :results are the entities found
  defp count_intelligence_results({:ok, %{results: results}}), do: length(results)
  defp count_intelligence_results({:error, _reason}), do: 0

  defp count_semantic_matches({:ok, analysis}), do: analysis.match_count
  defp count_semantic_matches({:error, _reason}), do: 0

  defp search_error({:ok, _results}), do: nil
  defp search_error({:error, reason}), do: reason

  # The names of the entities found, best first
  defp extract_key_findings({:ok, %{results: results}}) do
    results
    |> Enum.take(10)
    |> Enum.map(fn result -> Map.get(result.entity, :name) || Map.get(result.entity, :id) end)
  end

  defp extract_key_findings({:error, _reason}), do: []

  defp get_society(society_id, state) do
    case Map.fetch(state.active_societies, society_id) do
      {:ok, society} -> {:ok, society}
      :error -> {:error, "Society not found"}
    end
  end
end
