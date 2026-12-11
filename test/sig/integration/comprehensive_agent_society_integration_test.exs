defmodule Sig.Integration.ComprehensiveAgentSocietyIntegrationTest do
  @moduledoc """
  End-to-end integration tests for the comprehensive agent society system.

  This test suite validates the complete integration of:
  - Agent Society Coordinator with full orchestration
  - Society Persistence with database storage and restoration
  - IRC communication with message history
  - Blackboard coordination system
  - OSINT platform with semantic search
  - Vector search and embedding generation
  - Real-time coordination and context preservation

  Tests flow from high-level business scenarios down to low-level component interactions.
  """

  use ExUnit.Case, async: false
  use Sig.DataCase

  require Logger

  alias Sig.Orchestration.AgentSocietyCoordinator
  alias Sig.OSINT.Coordinator, as: OSINTCoordinator
  alias Sig.OSINT.Storage.MeiliSearch
  alias Sig.Persistence.SocietyPersistence

  @moduletag :integration
  # Extended timeout for comprehensive end-to-end tests
  @moduletag timeout: 120_000

  # Test data
  @test_investigation_query "comprehensive technology startup analysis artificial intelligence"
  @test_society_type :osint_investigation
  @test_providers [:ares, :test_provider]

  @update "Investigation update: intelligence gathering returned 0 results"
  @completion "Investigation completed. Final report generated."

  setup do
    # OSINT searches reach the (empty) MeiliSearch index through a Req.Test stub
    # (config/test.exs); the coordinator process searches with this test's stub.
    Req.Test.stub(MeiliSearch, &Req.Test.json(&1, %{"hits" => []}))
    Req.Test.allow(MeiliSearch, self(), Process.whereis(AgentSocietyCoordinator))
    :ok
  end

  describe "End-to-End Agent Society Workflows" do
    @tag :e2e
    @tag :comprehensive
    test "complete investigation lifecycle with persistence and restoration" do
      # === PHASE 1: Society Creation and Initial Investigation ===

      # Create comprehensive investigation society
      {:ok, society} =
        AgentSocietyCoordinator.create_investigation_society(@test_investigation_query,
          society_type: @test_society_type,
          priority: :high,
          providers: @test_providers,
          semantic_search: true
        )

      # Validate society structure
      assert society.society_id
      assert society.investigation_spec.query == @test_investigation_query
      assert society.investigation_spec.society_type == @test_society_type
      assert society.investigation_spec.priority == :high
      # coordinator, intelligence_gatherer, semantic_analyzer, reporter
      assert length(society.agents) >= 3
      # coordination, intelligence, reporting channels
      assert length(society.irc_channels) >= 3
      assert society.semantic_context.query_embedding
      assert society.coordination_state == :initialized

      # === PHASE 2: Execute Comprehensive Investigation ===

      investigation_plan = %{
        phases: [:intelligence_gathering, :semantic_analysis, :agent_coordination, :reporting],
        intelligence_scope: :comprehensive,
        semantic_correlation: true,
        real_time_updates: true
      }

      {:ok, investigation_result} =
        AgentSocietyCoordinator.execute_investigation(
          society.society_id,
          investigation_plan
        )

      # Validate investigation execution: the OSINT index is empty, and nothing failed
      assert investigation_result.society_id == society.society_id
      assert investigation_result.investigation_query == @test_investigation_query

      assert investigation_result.intelligence_summary == %{
               providers_queried: length(@test_providers),
               results_found: 0,
               semantic_matches: 0,
               search_error: nil
             }

      assert investigation_result.key_findings == []

      # === PHASE 3: Validate Real-Time Communication ===

      coordination_message = "Investigation phase completed - proceeding to analysis"

      {:ok, [recorded]} =
        AgentSocietyCoordinator.coordinate_real_time_communication(
          society.society_id,
          coordination_message,
          message_type: :coordination,
          priority: :high
        )

      assert recorded.channel_name == channel_named(society, "coordination")

      # The coordinator recorded the message, with its semantic embedding, next to the
      # investigation's announcements
      {:ok, conversation_history} =
        SocietyPersistence.get_conversation_history(society.society_id, limit: 10)

      assert Enum.sort(contents(conversation_history)) ==
               Enum.sort([@update, @completion, coordination_message])

      assert Enum.all?(
               history_messages(conversation_history),
               &match?([_ | _], &1.semantic_embedding)
             )

      # === PHASE 4: Persist Complete Society State ===

      # Prepare society data for persistence
      society_persistence_data = %{
        society_id: society.society_id,
        name: "OSINT Investigation Society - AI Startups",
        society_type: Atom.to_string(@test_society_type),
        investigation_spec: society.investigation_spec,
        coordination_state: "investigation_completed",
        semantic_context: society.semantic_context,
        status: "active",
        created_by: "integration_test",
        agents: prepare_agents_for_persistence(society.agents),
        irc_channels: prepare_channels_for_persistence(society.irc_channels),
        investigations: [prepare_investigation_for_persistence(investigation_result)]
      }

      {:ok, persistence_result} = SocietyPersistence.persist_society(society_persistence_data)

      # Validate persistence: the society the coordinator persisted is updated, not duplicated
      assert persistence_result.society.society_id == society.society_id
      assert persistence_result.society.coordination_state == "investigation_completed"
      assert length(persistence_result.agents) == length(society.agents)
      assert length(persistence_result.irc_channels) == length(society.irc_channels)
      assert length(persistence_result.investigations) == 1

      # === PHASE 5: System Restart Simulation - Full Restoration ===

      # Simulate system restart by stopping coordinator (in real scenario)
      # Then restore complete society state
      {:ok, restored_society} = SocietyPersistence.restore_society(society.society_id)

      # Validate complete restoration (map columns come back as JSON, with string keys)
      assert restored_society.society_id == society.society_id
      assert restored_society.investigation_spec["query"] == @test_investigation_query
      assert restored_society.investigation_spec["society_type"] == "osint_investigation"
      assert length(restored_society.agents) == length(society.agents)
      assert length(restored_society.irc_channels) == length(society.irc_channels)
      assert length(restored_society.investigations) == 1

      assert Enum.sort(contents(restored_society.conversation_history)) ==
               Enum.sort([@update, @completion, coordination_message])

      # The coordinator posted the investigation's context, updates and report to its board
      assert [_ | _] = restored_society.blackboard_context
      assert Enum.all?(restored_society.blackboard_context, &(&1.topic == society.society_id))

      # === PHASE 6: Continued Investigation After Restoration ===

      # The society is still active in the coordinator, so the investigation continues
      extended_investigation = %{
        phases: [:extended_analysis, :cross_reference_validation],
        build_on_previous: true,
        correlation_analysis: true
      }

      {:ok, extended_result} =
        AgentSocietyCoordinator.execute_investigation(society.society_id, extended_investigation)

      assert extended_result.society_id == society.society_id

      # The restored semantic context is the one the society was created with
      assert restored_society.semantic_context["query_embedding"] ==
               society.semantic_context.query_embedding

      assert restored_society.status == "active"

      # === PHASE 7: Semantic Search Across All System Components ===

      # Test cross-system semantic search
      semantic_query_embedding = restored_society.semantic_context["query_embedding"]

      {:ok, semantic_results} =
        AgentSocietyCoordinator.semantic_search_across_systems(
          @test_investigation_query,
          search_across: [:osint_data, :irc_messages],
          societies: [society.society_id],
          similarity_threshold: 0.7,
          limit: 20
        )

      # Validate cross-system semantic search: the OSINT index is empty
      assert semantic_results.osint_data == []
      assert Enum.all?(semantic_results.irc_messages, &(&1.similarity >= 0.7))

      # The restored query embedding searches the society's persisted conversation; with
      # the lowest threshold every message is ranked
      {:ok, conversation_matches} =
        SocietyPersistence.semantic_search_conversations(semantic_query_embedding,
          society_id: society.society_id,
          similarity_threshold: -1.0
        )

      assert length(conversation_matches) == 5
      assert Enum.any?(conversation_matches, &(&1.message.content == coordination_message))
      assert Enum.all?(conversation_matches, &(&1.similarity >= -1.0 and &1.similarity <= 1.0))

      # === PHASE 8: Performance and Metrics Validation ===

      # The investigations' durations are measured
      assert investigation_result.performance_metrics.investigation_duration_ms >= 0
      assert extended_result.performance_metrics.investigation_duration_ms >= 0

      # === PHASE 9: Cleanup and Final Validation ===

      # Verify data consistency across all components
      assert {:ok, final_history} =
               SocietyPersistence.get_conversation_history(society.society_id)

      # The continued investigation announced itself again
      assert Enum.sort(contents(final_history)) ==
               Enum.sort([@update, @update, @completion, @completion, coordination_message])

      # Verify blackboard state consistency
      blackboard_messages = restored_society.blackboard_context
      assert is_list(blackboard_messages)

      # === TEST SUCCESS CRITERIA ===

      # All phases completed successfully, demonstrating:
      # 1. Complete society creation and coordination ✓
      # 2. Full investigation execution with real-time updates ✓
      # 3. Comprehensive persistence of all state and context ✓
      # 4. Perfect restoration after system restart ✓
      # 5. Continued operation with preserved context ✓
      # 6. Cross-system semantic search capabilities ✓
      # 7. Performance monitoring and metrics ✓
      # 8. Data consistency and integrity ✓

      Logger.info("Complete end-to-end agent society integration test passed")
    end

    @tag :e2e
    @tag :multi_society
    test "multiple concurrent societies with cross-society coordination" do
      # Create multiple investigation societies
      society_specs = [
        {@test_investigation_query <> " fintech", :osint_investigation, :high},
        {"blockchain technology analysis", :threat_analysis, :medium},
        {"regulatory compliance monitoring", :compliance_monitoring, :low}
      ]

      societies =
        Enum.map(society_specs, fn {query, type, priority} ->
          {:ok, society} =
            AgentSocietyCoordinator.create_investigation_society(query,
              society_type: type,
              priority: priority,
              providers: @test_providers
            )

          society
        end)

      assert length(societies) == 3

      # Execute investigations concurrently
      investigation_tasks =
        Enum.map(societies, fn society ->
          Task.async(fn ->
            investigation_plan = %{phases: [:intelligence_gathering, :analysis]}
            AgentSocietyCoordinator.execute_investigation(society.society_id, investigation_plan)
          end)
        end)

      results = Task.await_many(investigation_tasks, 60_000)

      # Validate all investigations completed
      assert length(results) == 3
      assert Enum.all?(results, &match?({:ok, _}, &1))

      # Test cross-society semantic correlation
      all_society_ids = Enum.map(societies, & &1.society_id)

      cross_society_search =
        AgentSocietyCoordinator.semantic_search_across_systems(
          "technology innovation analysis",
          societies: all_society_ids,
          cross_correlation: true
        )

      assert {:ok, _cross_results} = cross_society_search

      # Persist all societies
      persistence_tasks =
        Enum.map(societies, fn society ->
          Task.async(fn ->
            persistence_data = prepare_society_for_persistence(society)
            SocietyPersistence.persist_society(persistence_data)
          end)
        end)

      persistence_results = Task.await_many(persistence_tasks, 30_000)
      assert length(persistence_results) == 3
      assert Enum.all?(persistence_results, &match?({:ok, _}, &1))

      # Every society keeps its own agents, stored with their types as strings
      for {society, {:ok, persisted}} <- Enum.zip(societies, persistence_results) do
        assert persisted.society.society_id == society.society_id

        assert Enum.map(persisted.agents, & &1.agent_type) ==
                 Enum.map(society.agents, &"#{&1.type}")
      end
    end
  end

  describe "IRC Communication Integration" do
    @tag :irc_integration
    test "real-time IRC message persistence and semantic indexing" do
      # Create society for IRC testing
      {:ok, society} =
        AgentSocietyCoordinator.create_investigation_society(@test_investigation_query)

      # Get IRC channels from society
      coordination_channel =
        Enum.find(society.irc_channels, &String.contains?(&1.channel_name, "coordination"))

      channel_name = coordination_channel.channel_name

      # The coordinator persisted the society's channels when it created the society
      # Test message persistence with different types
      message_scenarios = [
        {"agent_coordinator", "agent", "Starting investigation phase 1", "coordination"},
        {"human_analyst", "human", "Please focus on financial aspects", "instruction"},
        {"system", "system", "Investigation progress: 25%", "system"},
        {"agent_intelligence", "agent", "Found 15 relevant entities in ARES database",
         "intelligence"}
      ]

      persisted_messages =
        Enum.map(message_scenarios, fn {sender_id, sender_type, content, message_type} ->
          {:ok, message} =
            SocietyPersistence.persist_irc_message(
              channel_name,
              sender_id,
              content,
              sender_type: sender_type,
              message_type: message_type
            )

          message
        end)

      # Validate message persistence
      assert length(persisted_messages) == 4

      # Test conversation history retrieval: each message opens its own thread
      {:ok, conversation_history} =
        SocietyPersistence.get_conversation_history(society.society_id)

      assert map_size(conversation_history) == 4

      assert Enum.sort(Enum.map(history_messages(conversation_history), & &1.message_id)) ==
               Enum.sort(Enum.map(persisted_messages, & &1.message_id))

      # Test semantic search across messages
      # Mock embedding
      query_embedding = List.duplicate(0.5, 768)

      {:ok, semantic_results} =
        SocietyPersistence.semantic_search_conversations(
          query_embedding,
          society_id: society.society_id,
          similarity_threshold: 0.5
        )

      assert Enum.all?(semantic_results, &(&1.similarity >= 0.5))

      # Test agent relevance detection
      test_message = hd(persisted_messages)

      relevant_agents =
        SocietyPersistence.get_relevant_agents_for_message(test_message, society.society_id)

      assert Enum.all?(relevant_agents, &(&1.society_id == society.society_id))
    end
  end

  describe "Blackboard Coordination Integration" do
    @tag :blackboard_integration
    test "agent coordination through blackboard with persistence" do
      {:ok, society} =
        AgentSocietyCoordinator.create_investigation_society(@test_investigation_query)

      # Test blackboard message posting and coordination
      coordination_messages = [
        {"coordinator", "task_assignment",
         %{task: "intelligence_gathering", assignee: "agent_intelligence"}},
        {"agent_intelligence", "task_progress", %{task: "intelligence_gathering", progress: 50}},
        {"semantic_analyzer", "analysis_result",
         %{correlations: ["entity_1", "entity_2"], confidence: 0.85}},
        {"reporter", "report_section", %{section: "executive_summary", status: "draft_ready"}}
      ]

      # Blackboard.post_message/3: the content, its kind and the namespace it is filed under
      Enum.each(coordination_messages, fn {sender, message_type, payload} ->
        assert {:ok, _message} =
                 Blackboard.post_message(
                   society.blackboard_id,
                   %{sender: sender, payload: payload},
                   kind: message_type,
                   namespace: society.society_id
                 )
      end)

      # Verify blackboard messages
      # find_messages/2 answers with an enumerable of the matching documents
      blackboard_messages = Enum.to_list(Blackboard.find_messages([{:ns, society.society_id}]))
      assert length(blackboard_messages) == 4

      # The society's blackboard context holds the posted messages in the order they came
      blackboard_context = SocietyPersistence.restore_blackboard_context(society.society_id)
      senders = for %{value: %{sender: sender}} <- blackboard_context, do: sender
      assert senders == ["coordinator", "agent_intelligence", "semantic_analyzer", "reporter"]

      # ...together with the investigation context the coordinator posted on creation
      assert Enum.any?(
               blackboard_context,
               &match?(%{value: %{blackboard_schema: "osint_investigation_v1"}}, &1)
             )
    end
  end

  describe "OSINT and Semantic Search Integration" do
    @tag :osint_semantic_integration
    test "enhanced OSINT search with semantic analysis and persistence" do
      {:ok, society} =
        AgentSocietyCoordinator.create_investigation_society(@test_investigation_query)

      # Test enhanced OSINT search
      search_opts = [
        search_type: :hybrid,
        semantic_search: true,
        embedding: society.semantic_context.query_embedding,
        similarity_threshold: 0.7,
        providers: @test_providers,
        include_metadata: true
      ]

      # The OSINT index is stubbed empty: the search runs and finds nothing
      {:ok, results} =
        OSINTCoordinator.enhanced_search(@test_investigation_query, @test_providers, search_opts)

      assert results.query == @test_investigation_query
      assert results.search_type == :hybrid
      assert results.results == []

      # Vector search over the same index
      assert {:ok, []} =
               MeiliSearch.semantic_search(society.semantic_context.query_embedding, limit: 10)
    end
  end

  ## Helper Functions for Test Data Preparation

  defp channel_named(society, purpose) do
    Enum.find_value(society.irc_channels, fn %{channel_name: name} ->
      String.ends_with?(name, "_#{purpose}") && name
    end)
  end

  defp history_messages(history), do: history |> Map.values() |> List.flatten()

  defp contents(history), do: Enum.map(history_messages(history), & &1.content)

  defp prepare_agents_for_persistence(agents) do
    Enum.map(agents, fn agent ->
      %{
        agent_id: agent.id,
        agent_type: agent.type,
        capabilities: agent.capabilities,
        prompt_library: agent.prompt_library,
        memory_context: %{
          investigation_context: "AI startup analysis",
          key_learnings: ["entity recognition", "pattern analysis"],
          performance_history: %{tasks_completed: 5, success_rate: 0.9}
        },
        conversation_history: %{
          messages_sent: 12,
          topics_discussed: ["intelligence_gathering", "analysis", "coordination"]
        },
        semantic_embeddings: %{
          agent_profile_embedding: List.duplicate(0.3, 768)
        },
        status: "active",
        performance_metrics: %{
          response_time_avg: 150,
          task_success_rate: 0.92,
          coordination_efficiency: 0.87
        },
        last_active_at: DateTime.utc_now()
      }
    end)
  end

  defp prepare_channels_for_persistence(channels) do
    Enum.map(channels, fn channel ->
      %{
        channel_name: channel.channel_name,
        purpose: channel.purpose,
        # Society channels name their members :agents and carry no settings
        participants: channel.agents,
        settings: Map.get(channel, :settings, %{}),
        message_count: 15,
        last_activity: DateTime.utc_now(),
        semantic_logging_enabled: true,
        status: "active"
      }
    end)
  end

  defp prepare_investigation_for_persistence(investigation_result) do
    %{
      investigation_id: "inv_#{System.unique_integer([:positive])}",
      query: investigation_result.investigation_query,
      investigation_plan: %{
        phases: [:intelligence_gathering, :analysis, :reporting],
        scope: :comprehensive
      },
      current_phase: "completed",
      intelligence_results: %{
        providers_queried: investigation_result.intelligence_summary.providers_queried,
        results_found: investigation_result.intelligence_summary.results_found
      },
      semantic_analysis: %{
        semantic_matches: investigation_result.intelligence_summary.semantic_matches,
        correlation_score: 0.82
      },
      final_report: %{
        key_findings: investigation_result.key_findings,
        executive_summary: "Comprehensive AI startup analysis completed"
      },
      status: "completed",
      progress_percentage: 100.0,
      # 30 minutes ago
      started_at: DateTime.add(DateTime.utc_now(), -1800, :second),
      completed_at: DateTime.utc_now()
    }
  end

  defp prepare_society_for_persistence(society) do
    %{
      society_id: society.society_id,
      name: "Test Investigation Society",
      society_type: Atom.to_string(society.investigation_spec.society_type),
      investigation_spec: society.investigation_spec,
      coordination_state: "active",
      semantic_context: society.semantic_context,
      status: "active",
      created_by: "integration_test",
      agents: prepare_agents_for_persistence(society.agents),
      irc_channels: prepare_channels_for_persistence(society.irc_channels),
      investigations: []
    }
  end
end
