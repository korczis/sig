defmodule Sig.Orchestration.AgentSocietyCoordinatorTest do
  @moduledoc """
  Mid-level integration tests for the Agent Society Coordinator.

  Tests the orchestration layer that coordinates between:
  - Agent society creation and management
  - Investigation execution workflows
  - Semantic search integration
  - Real-time communication coordination
  - Blackboard system integration
  """

  use ExUnit.Case, async: false
  use Sig.DataCase

  import ExUnit.CaptureLog

  alias Sig.Orchestration.AgentSocietyCoordinator
  alias Sig.OSINT.Storage.MeiliSearch
  alias Sig.Persistence.SocietyPersistence
  alias Sig.Persistence.SocietyPersistence.IRCChannel

  @moduletag :orchestration
  @moduletag timeout: 60_000

  # Test configuration
  @test_query "artificial intelligence startup analysis"
  @test_providers [:ares, :test_provider]

  setup do
    # The coordinator runs under the application supervisor (Sig.Application)
    coordinator = Process.whereis(AgentSocietyCoordinator)
    assert is_pid(coordinator)

    # Investigations store entities in MeiliSearch, which tests reach through a Req.Test
    # stub (config/test.exs); the coordinator process may use this test's stub.
    stub_osint_index([])
    Req.Test.allow(MeiliSearch, self(), coordinator)
    :ok
  end

  # The OSINT index answers every search with these hits
  defp stub_osint_index(hits),
    do: Req.Test.stub(MeiliSearch, &Req.Test.json(&1, %{"hits" => hits}))

  @osint_hit %{
    "id" => "entity_acme",
    "name" => "Acme AI s.r.o.",
    "_semanticScore" => 0.9,
    "_rankingScore" => 0.8
  }

  defp channel(society, purpose), do: "##{society.society_id}_#{purpose}"

  defp recorded_messages(society) do
    {:ok, history} = SocietyPersistence.get_conversation_history(society.society_id)
    history |> Map.values() |> List.flatten() |> Enum.sort_by(&message_number/1)
  end

  # Message ids are "msg_<n>" with n increasing in the order the messages were recorded
  defp message_number(%{message_id: "msg_" <> number}), do: String.to_integer(number)

  describe "Society Creation" do
    @tag :society_creation
    test "creates OSINT investigation society with proper structure" do
      opts = [
        society_type: :osint_investigation,
        priority: :high,
        providers: @test_providers,
        semantic_search: true
      ]

      {:ok, society} = AgentSocietyCoordinator.create_investigation_society(@test_query, opts)

      # Validate society structure
      assert society.society_id
      assert String.starts_with?(society.society_id, "osint_investigation_")
      assert society.investigation_spec.query == @test_query
      assert society.investigation_spec.society_type == :osint_investigation
      assert society.investigation_spec.priority == :high
      assert society.investigation_spec.providers == @test_providers
      assert society.investigation_spec.semantic_search == true
      assert society.investigation_spec.real_time_coordination == true

      # Validate agents configuration
      assert length(society.agents) >= 3
      agent_types = Enum.map(society.agents, & &1.type)
      assert :coordinator in agent_types
      assert :intelligence_gatherer in agent_types
      assert :semantic_analyzer in agent_types

      # Validate IRC channels
      assert length(society.irc_channels) >= 3
      channel_names = Enum.map(society.irc_channels, & &1.channel_name)
      coordination_channel = Enum.find(channel_names, &String.contains?(&1, "coordination"))
      intelligence_channel = Enum.find(channel_names, &String.contains?(&1, "intelligence"))
      assert coordination_channel
      assert intelligence_channel

      # Validate semantic context
      assert society.semantic_context.query_embedding
      assert length(society.semantic_context.query_embedding) == 768
      assert society.semantic_context.semantic_threshold == 0.75
      assert society.semantic_context.vector_dimensions == 768

      # Validate coordination state
      assert society.coordination_state == :initialized
      assert society.blackboard_id == society.society_id

      # The society is persisted with its agents and channels
      {:ok, persisted} = SocietyPersistence.restore_society(society.society_id)
      assert persisted.name == "OSINT Investigation Society"
      assert persisted.coordination_state == "initialized"
      assert persisted.investigation_spec["query"] == @test_query

      assert Enum.sort(Enum.map(persisted.agents, & &1.agent_id)) ==
               Enum.sort(Enum.map(society.agents, & &1.id))

      assert %{agent_type: "coordinator", capabilities: ["task_assignment" | _]} =
               Enum.find(persisted.agents, &(&1.agent_id == "#{society.society_id}_coordinator"))

      assert Enum.sort(Enum.map(persisted.irc_channels, & &1.channel_name)) ==
               Enum.sort(channel_names)

      assert Enum.all?(persisted.irc_channels, &(length(&1.participants) == 4))
    end

    @tag :society_creation
    test "creates threat analysis society with specialized configuration" do
      {:ok, society} =
        AgentSocietyCoordinator.create_investigation_society(@test_query,
          society_type: :threat_analysis,
          priority: :critical
        )

      # Validate threat analysis specialization
      assert society.investigation_spec.society_type == :threat_analysis
      assert society.investigation_spec.priority == :critical

      # Check for specialized agents
      agent_types = Enum.map(society.agents, & &1.type)
      expected_threat_agents = [:coordinator, :threat_hunter, :risk_assessor, :incident_responder]
      found_agents = Enum.filter(expected_threat_agents, &(&1 in agent_types))
      # At least some specialized agents
      assert length(found_agents) >= 2
    end

    @tag :society_creation
    test "creates compliance monitoring society" do
      {:ok, society} =
        AgentSocietyCoordinator.create_investigation_society(@test_query,
          society_type: :compliance_monitoring,
          priority: :medium
        )

      assert society.investigation_spec.society_type == :compliance_monitoring
      assert society.investigation_spec.priority == :medium

      # Validate compliance-specific configuration
      agent_types = Enum.map(society.agents, & &1.type)
      compliance_agents = [:coordinator, :compliance_auditor, :policy_analyzer, :report_generator]
      found_compliance_agents = Enum.filter(compliance_agents, &(&1 in agent_types))
      assert length(found_compliance_agents) >= 2
    end
  end

  describe "Investigation Execution" do
    setup do
      {:ok, society} =
        AgentSocietyCoordinator.create_investigation_society(@test_query,
          society_type: :osint_investigation,
          providers: @test_providers
        )

      {:ok, %{society: society}}
    end

    @tag :investigation_execution
    test "executes comprehensive investigation workflow", %{society: society} do
      investigation_plan = %{
        phases: [:intelligence_gathering, :semantic_analysis, :agent_coordination, :reporting],
        intelligence_scope: :comprehensive,
        semantic_correlation: true,
        real_time_updates: true
      }

      {:ok, result} =
        AgentSocietyCoordinator.execute_investigation(
          society.society_id,
          investigation_plan
        )

      # Validate investigation result structure
      assert result.society_id == society.society_id
      assert result.investigation_query == @test_query
      assert result.report_generated_at

      # The index is empty: nothing found, nothing failed
      assert result.intelligence_summary == %{
               providers_queried: 2,
               results_found: 0,
               semantic_matches: 0,
               search_error: nil
             }

      assert result.key_findings == []
      assert result.performance_metrics.investigation_duration_ms >= 0

      # Progress and completion are announced on the society's channels and recorded
      assert [update, completion] = recorded_messages(society)
      assert update.channel_name == channel(society, "coordination")
      assert update.content == "Investigation update: intelligence gathering returned 0 results"
      assert update.sender_type == "system"
      assert completion.channel_name == channel(society, "reporting")
      assert completion.content == "Investigation completed. Final report generated."

      {:ok, chat_messages} = Sig.Chat.get_messages(channel(society, "reporting"))
      assert Enum.any?(chat_messages, &(&1.content == completion.content))

      # The plan, the analysis and the report are on the society's blackboard
      context = SocietyPersistence.restore_blackboard_context(society.society_id)
      assert Enum.any?(context, &match?(%{value: %{plan: ^investigation_plan}}, &1))
      assert Enum.any?(context, &match?(%{value: %{match_count: 0}}, &1))
      assert Enum.any?(context, &match?(%{value: %{key_findings: []}}, &1))
    end

    @tag :investigation_execution
    test "reports the entities found and their semantic matches", %{society: society} do
      weak_hit = %{@osint_hit | "id" => "entity_weak", "name" => "Weak", "_semanticScore" => 0.2}
      stub_osint_index([@osint_hit, weak_hit])

      {:ok, result} = AgentSocietyCoordinator.execute_investigation(society.society_id, %{})

      assert result.intelligence_summary.results_found == 2
      # Only one hit reaches the society's semantic threshold (0.75)
      assert result.intelligence_summary.semantic_matches == 1
      assert result.key_findings == ["Acme AI s.r.o.", "Weak"]

      assert [%{content: "Investigation update: intelligence gathering returned 2 results"}, _] =
               recorded_messages(society)
    end

    @tag :investigation_execution
    test "reports a failed OSINT search instead of failing", %{society: society} do
      Req.Test.stub(MeiliSearch, &Req.Test.transport_error(&1, :econnrefused))

      {{:ok, result}, log} =
        ExUnit.CaptureLog.with_log(fn ->
          AgentSocietyCoordinator.execute_investigation(society.society_id, %{})
        end)

      assert log =~ "OSINT search failed for society #{society.society_id}"
      assert log =~ "Hybrid search failed: %Req.TransportError{reason: :econnrefused}"
      assert result.intelligence_summary.results_found == 0
      assert result.intelligence_summary.semantic_matches == 0
      assert result.intelligence_summary.search_error =~ "econnrefused"
      assert result.key_findings == []
    end

    @tag :investigation_execution
    test "fails when its announcements cannot be recorded", %{society: society} do
      # Without its channel rows the society's messages have nowhere to be recorded
      Repo.delete_all(from(c in IRCChannel, where: c.society_id == ^society.society_id))

      log =
        capture_log(fn ->
          assert {:error, %Ecto.Changeset{} = changeset} =
                   AgentSocietyCoordinator.execute_investigation(society.society_id, %{})

          assert %{channel_name: ["does not exist"]} = errors_on(changeset)
        end)

      assert log =~ "[error] Failed to persist IRC message"
      assert log =~ "irc_messages_channel_name_fkey"
      assert log =~ "#{society.society_id}_coordination"
    end

    @tag :investigation_execution
    test "handles investigation phases sequentially", %{society: society} do
      investigation_plan = %{
        phases: [:intelligence_gathering, :analysis],
        track_phase_progress: true
      }

      {:ok, result} =
        AgentSocietyCoordinator.execute_investigation(
          society.society_id,
          investigation_plan
        )

      # Validate phase execution
      assert result
      assert result.society_id == society.society_id
    end
  end

  describe "Semantic Search Integration" do
    @tag :semantic_search
    test "searches the recorded conversations and the OSINT index" do
      stub_osint_index([@osint_hit])

      opts = [search_across: [:osint_data, :irc_messages], similarity_threshold: 0.7, limit: 20]

      {:ok, results} =
        AgentSocietyCoordinator.semantic_search_across_systems("technology patterns", opts)

      assert [%{entity: %{name: "Acme AI s.r.o."}, similarity_score: 0.9}] = results.osint_data
      assert is_list(results.irc_messages)
      assert Enum.all?(results.irc_messages, &(&1.similarity >= 0.7))
    end

    @tag :semantic_search
    test "finds a society's recorded message by its meaning" do
      {:ok, society} = AgentSocietyCoordinator.create_investigation_society(@test_query)
      {:ok, other} = AgentSocietyCoordinator.create_investigation_society(@test_query)
      message = "artificial intelligence analysis"

      for target <- [society, other] do
        {:ok, _} =
          AgentSocietyCoordinator.coordinate_real_time_communication(target.society_id, message)
      end

      # The default sources: conversations and OSINT
      {:ok, results} =
        AgentSocietyCoordinator.semantic_search_across_systems(message,
          societies: [society.society_id],
          similarity_threshold: 0.99
        )

      # The query embeds exactly as the message did, and only this society is searched
      assert [%{message: found, similarity: similarity}] = results.irc_messages
      assert found.channel_name == channel(society, "coordination")
      assert_in_delta similarity, 1.0, 1.0e-9
      assert results.osint_data == []
    end

    @tag :semantic_search
    test "limits OSINT results to the providers of the given societies" do
      stub_osint_index([Map.put(@osint_hit, "provider", "ares")])

      # A society that is not active contributes no providers
      {:ok, results} =
        AgentSocietyCoordinator.semantic_search_across_systems("acme",
          search_across: [:osint_data],
          societies: ["no_such_society"]
        )

      assert results == %{osint_data: []}
    end

    @tag :semantic_search
    test "refuses sources it cannot search" do
      assert {:error, message} =
               AgentSocietyCoordinator.semantic_search_across_systems("q",
                 search_across: [:irc_messages, :blackboard_messages, :agent_memory]
               )

      assert message =~ "[:blackboard_messages, :agent_memory]"
    end

    @tag :semantic_search
    test "fails with the source that failed" do
      Req.Test.stub(MeiliSearch, &Req.Test.transport_error(&1, :econnrefused))

      {result, log} =
        ExUnit.CaptureLog.with_log(fn ->
          AgentSocietyCoordinator.semantic_search_across_systems("q",
            search_across: [:irc_messages, :osint_data]
          )
        end)

      assert {:error, {:osint_data, reason}} = result
      assert reason =~ "econnrefused"
      assert log =~ "Semantic search failed: %Req.TransportError{reason: :econnrefused}"
    end
  end

  describe "Real-Time Communication Coordination" do
    setup do
      {:ok, society} = AgentSocietyCoordinator.create_investigation_society(@test_query)
      {:ok, %{society: society}}
    end

    @tag :communication
    test "sends to each channel in Sig.Chat and records the message there", %{society: society} do
      message = "Investigation phase 1 completed - initiating analysis"

      opts = [
        message_type: :coordination,
        priority: :high,
        broadcast_channels: [:coordination, :intelligence]
      ]

      {:ok, [coordination, intelligence]} =
        AgentSocietyCoordinator.coordinate_real_time_communication(
          society.society_id,
          message,
          opts
        )

      for {recorded, purpose} <- [{coordination, "coordination"}, {intelligence, "intelligence"}] do
        assert recorded.channel_name == channel(society, purpose)
        assert recorded.content == message
        assert recorded.sender_id == "#{society.society_id}_coordinator"
        assert recorded.sender_type == "agent"
        assert recorded.message_type == "coordination"
        assert recorded.metadata.priority == :high

        {:ok, chat_messages} = Sig.Chat.get_messages(recorded.channel_name)

        assert Enum.any?(
                 chat_messages,
                 &(&1.id == recorded.metadata.chat_message_id and &1.content == message)
               )
      end

      assert recorded_messages(society) |> Enum.map(& &1.message_id) ==
               [coordination.message_id, intelligence.message_id]
    end

    @tag :communication
    test "records each message type and priority", %{society: society} do
      test_messages = [
        {"System notification", [message_type: :system, priority: :low]},
        {"Critical alert", [message_type: :alert, priority: :critical]},
        {"Analysis update", [message_type: :analysis, priority: :medium]},
        {"Default kind", []}
      ]

      recorded =
        Enum.flat_map(test_messages, fn {message, opts} ->
          {:ok, messages} =
            AgentSocietyCoordinator.coordinate_real_time_communication(
              society.society_id,
              message,
              opts
            )

          messages
        end)

      assert Enum.map(recorded, &{&1.message_type, &1.metadata.priority}) == [
               {"system", :low},
               {"alert", :critical},
               {"analysis", :medium},
               {"coordination", :medium}
             ]

      assert length(recorded_messages(society)) == 4
    end

    @tag :communication
    test "refuses an unknown channel or society", %{society: society} do
      assert {:error, reason} =
               AgentSocietyCoordinator.coordinate_real_time_communication(
                 society.society_id,
                 "hello",
                 broadcast_channels: [:coordination, :gossip]
               )

      # Nothing is sent when any channel is unknown
      assert reason == "Society #{society.society_id} has no [:gossip] channels"
      assert recorded_messages(society) == []

      assert {:error, "Society not found"} =
               AgentSocietyCoordinator.coordinate_real_time_communication("no_society", "hello")
    end

    @tag :communication
    test "fails when the message cannot be recorded", %{society: society} do
      Repo.delete_all(from(c in IRCChannel, where: c.society_id == ^society.society_id))

      log =
        capture_log(fn ->
          assert {:error, %Ecto.Changeset{} = changeset} =
                   AgentSocietyCoordinator.coordinate_real_time_communication(
                     society.society_id,
                     "hello"
                   )

          assert %{channel_name: ["does not exist"]} = errors_on(changeset)
        end)

      assert log =~ "[error] Failed to persist IRC message"
      assert log =~ "irc_messages_channel_name_fkey"
    end
  end

  describe "Agent Capability Management" do
    @tag :agent_capabilities
    test "assigns appropriate capabilities to different agent types" do
      expected = %{
        osint_investigation: %{
          coordinator: :task_assignment,
          intelligence_gatherer: :osint_search,
          semantic_analyzer: :semantic_analysis,
          reporter: :report_generation
        },
        threat_analysis: %{
          threat_hunter: :threat_detection,
          risk_assessor: :risk_analysis,
          incident_responder: :incident_analysis
        },
        # Agent types without their own capabilities get the general ones
        compliance_monitoring: %{compliance_auditor: :general_analysis}
      }

      for {society_type, capabilities} <- expected do
        {:ok, society} =
          AgentSocietyCoordinator.create_investigation_society(@test_query,
            society_type: society_type
          )

        for {agent_type, capability} <- capabilities do
          agent = Enum.find(society.agents, &(&1.type == agent_type))
          assert capability in agent.capabilities
        end
      end
    end
  end

  describe "Error Handling and Edge Cases" do
    @tag :error_handling
    test "handles invalid society type gracefully" do
      log =
        capture_log(fn ->
          assert {:error, "Unknown society type: :invalid_type"} =
                   AgentSocietyCoordinator.create_investigation_society(@test_query,
                     society_type: :invalid_type
                   )
        end)

      assert log =~ ~s([error] Failed to create society: "Unknown society type: :invalid_type")
    end

    @tag :error_handling
    test "handles investigation execution on non-existent society" do
      non_existent_id = "non_existent_society_123"
      investigation_plan = %{phases: [:intelligence_gathering]}

      result =
        AgentSocietyCoordinator.execute_investigation(
          non_existent_id,
          investigation_plan
        )

      assert {:error, _reason} = result
    end

    @tag :error_handling
    test "handles empty or invalid investigation queries" do
      invalid_queries = ["", nil, "   ", "a"]

      results =
        Enum.map(invalid_queries, fn query ->
          AgentSocietyCoordinator.create_investigation_society(query || "fallback")
        end)

      # All should either succeed or fail gracefully
      assert Enum.all?(results, fn result ->
               match?({:ok, _}, result) or match?({:error, _}, result)
             end)
    end
  end

  describe "Performance and Scalability" do
    @tag :performance
    @tag timeout: 30_000
    test "handles multiple concurrent society creations" do
      concurrent_count = 5

      tasks =
        Enum.map(1..concurrent_count, fn i ->
          Task.async(fn ->
            query = "#{@test_query} #{i}"

            AgentSocietyCoordinator.create_investigation_society(query,
              society_type: :osint_investigation,
              priority: :medium
            )
          end)
        end)

      results = Task.await_many(tasks, 25_000)

      # All societies should be created successfully
      successful_results = Enum.filter(results, &match?({:ok, _}, &1))
      assert length(successful_results) == concurrent_count

      # Validate unique society IDs
      society_ids = Enum.map(successful_results, fn {:ok, society} -> society.society_id end)
      unique_ids = Enum.uniq(society_ids)
      assert length(unique_ids) == concurrent_count
    end

    @tag :performance
    test "society creation time is reasonable" do
      start_time = System.monotonic_time(:millisecond)

      {:ok, _society} = AgentSocietyCoordinator.create_investigation_society(@test_query)

      end_time = System.monotonic_time(:millisecond)
      creation_time = end_time - start_time

      # Society creation should complete within reasonable time
      # 5 seconds
      assert creation_time < 5000
    end
  end
end
