defmodule Sig.Persistence.SocietyPersistenceTest do
  @moduledoc """
  Tests for the Society Persistence layer against the database (Ecto SQL sandbox):

  - society state persistence, update, rollback and restoration
  - IRC message persistence, channel activity and reply threading
  - conversation history and its filters
  - semantic search over the persisted message embeddings
  - agent memory deep merge and JSON normalisation
  - agent relevance and schema constraints
  """

  use Sig.DataCase, async: false

  alias Sig.Persistence.SocietyPersistence

  alias Sig.Persistence.SocietyPersistence.{
    Agent,
    ConversationContext,
    Investigation,
    IRCChannel,
    IRCMessage,
    Society
  }

  @moduletag :persistence
  @moduletag :capture_log
  @moduletag timeout: 60_000

  @channel "#test_coordination"

  @test_society_data %{
    society_id: "test_osint_investigation_123",
    name: "Test OSINT Investigation Society",
    society_type: "osint_investigation",
    investigation_spec: %{
      query: "artificial intelligence startup analysis",
      society_type: :osint_investigation,
      priority: :high,
      providers: [:ares, :test_provider],
      semantic_search: true
    },
    coordination_state: "active",
    semantic_context: %{
      query_embedding: List.duplicate(0.5, 768),
      semantic_threshold: 0.75,
      vector_dimensions: 768
    },
    status: "active",
    created_by: "test_user",
    metadata: %{test: true},
    agents: [
      %{
        agent_id: "coordinator_123",
        agent_type: "coordinator",
        capabilities: [:task_assignment, :progress_tracking],
        prompt_library: %{system_prompt: "You are a coordinator agent"},
        memory_context: %{active_investigations: 1},
        conversation_history: %{messages_sent: 5},
        semantic_embeddings: %{profile: List.duplicate(0.3, 768)},
        status: "active",
        performance_metrics: %{response_time: 150},
        last_active_at: ~U[2026-01-01 12:00:00Z]
      }
    ],
    irc_channels: [
      %{
        channel_name: "#test_coordination",
        purpose: "Test coordination channel",
        participants: ["coordinator_123", "human_analyst"],
        settings: %{logging: true},
        message_count: 10,
        last_activity: ~U[2026-01-01 12:00:00Z],
        semantic_logging_enabled: true,
        status: "active"
      }
    ],
    investigations: [
      %{
        investigation_id: "inv_123",
        query: "test investigation query",
        investigation_plan: %{phases: [:planning, :execution]},
        current_phase: "planning",
        intelligence_results: %{results_found: 15},
        semantic_analysis: %{correlation_score: 0.85},
        agent_contributions: %{coordinator: "task planning"},
        final_report: nil,
        status: "active",
        progress_percentage: 25.0,
        started_at: ~U[2026-01-01 12:00:00Z],
        completed_at: nil
      }
    ]
  }

  # A second society with its own channel, to check that filters keep societies apart
  @other_society_data %{
    society_id: "other_society_456",
    society_type: "osint_investigation",
    investigation_spec: %{query: "other"},
    agents: [],
    irc_channels: [%{channel_name: "#other_channel"}],
    investigations: []
  }

  defp persist_society!(data \\ @test_society_data) do
    {:ok, result} = SocietyPersistence.persist_society(data)
    result
  end

  defp persist_message!(sender_id, content, opts \\ [], channel \\ @channel) do
    {:ok, message} = SocietyPersistence.persist_irc_message(channel, sender_id, content, opts)
    message
  end

  defp history_messages(history), do: history |> Map.values() |> List.flatten()

  describe "Society Persistence" do
    @describetag :society_persistence

    test "persists and restores complete society state" do
      result = persist_society!()

      society = result.society
      assert society.society_id == @test_society_data.society_id
      assert society.name == @test_society_data.name
      assert society.society_type == @test_society_data.society_type
      assert society.status == "active"

      # Agents carry atom capabilities; they are stored as strings
      assert [agent] = result.agents
      assert agent.agent_id == "coordinator_123"
      assert agent.agent_type == "coordinator"
      assert agent.capabilities == ["task_assignment", "progress_tracking"]

      assert [%{channel_name: @channel, status: "active"}] = result.irc_channels
      assert [%{investigation_id: "inv_123", status: "active"}] = result.investigations

      {:ok, restored} = SocietyPersistence.restore_society(@test_society_data.society_id)

      assert restored.society_id == @test_society_data.society_id
      assert restored.investigation_spec["query"] == "artificial intelligence startup analysis"
      assert restored.semantic_context["vector_dimensions"] == 768

      assert [%{agent_id: "coordinator_123", capabilities: ["task_assignment", _]}] =
               restored.agents

      assert [%{channel_name: @channel, message_count: 10}] = restored.irc_channels
      assert [%{investigation_id: "inv_123", progress_percentage: 25.0}] = restored.investigations
      assert is_list(restored.blackboard_context)
      assert restored.conversation_history == %{}
    end

    test "updates an existing society in place" do
      persist_society!()

      updated_data = %{
        @test_society_data
        | coordination_state: "investigation_completed",
          status: "completed",
          metadata: %{test: true, completed: true}
      }

      updated = persist_society!(updated_data)

      assert updated.society.coordination_state == "investigation_completed"
      assert updated.society.status == "completed"
      assert updated.society.metadata == %{test: true, completed: true}
      assert Repo.aggregate(Society, :count) == 1
      assert Repo.aggregate(Agent, :count) == 1
    end

    test "persists an agent without capabilities" do
      data = %{
        @test_society_data
        | agents: [%{agent_id: "bare_agent", agent_type: "worker"}]
      }

      assert [%{agent_id: "bare_agent", capabilities: nil}] = persist_society!(data).agents
    end

    test "rejects a society without a society_id" do
      malformed = Map.put(@test_society_data, :society_id, nil)

      assert {:error, %Ecto.Changeset{} = changeset} =
               SocietyPersistence.persist_society(malformed)

      assert %{society_id: ["can't be blank"]} = errors_on(changeset)
      assert Repo.aggregate(Society, :count) == 0
    end

    test "rolls the society back when an agent cannot be persisted" do
      data = %{
        @test_society_data
        | agents: [
            %{agent_id: "typed_agent", agent_type: "worker"},
            %{agent_id: "typeless_agent"}
          ]
      }

      # The first record that fails is returned, and nothing after it is written
      assert {:error, %Ecto.Changeset{data: %Agent{}} = changeset} =
               SocietyPersistence.persist_society(data)

      assert %{agent_type: ["can't be blank"]} = errors_on(changeset)
      assert changeset.changes.agent_id == "typeless_agent"
      assert Repo.aggregate(Society, :count) == 0
      assert Repo.aggregate(Agent, :count) == 0
    end

    test "returns the failing channel or investigation changeset" do
      no_channel_name = %{@test_society_data | irc_channels: [%{purpose: "nameless"}]}

      assert {:error, %Ecto.Changeset{data: %IRCChannel{}} = changeset} =
               SocietyPersistence.persist_society(no_channel_name)

      assert %{channel_name: ["can't be blank"]} = errors_on(changeset)

      no_query = %{@test_society_data | investigations: [%{investigation_id: "inv_no_query"}]}

      assert {:error, %Ecto.Changeset{data: %Investigation{}} = changeset} =
               SocietyPersistence.persist_society(no_query)

      assert %{query: ["can't be blank"]} = errors_on(changeset)
      assert Repo.aggregate(Society, :count) == 0
    end

    test "stores agents built by the coordinator, with atom types and capabilities" do
      coordinator_agent = %{
        agent_id: "society_1_semantic_analyzer",
        agent_type: :semantic_analyzer,
        capabilities: [:semantic_analysis, :pattern_recognition]
      }

      result = persist_society!(%{@test_society_data | agents: [coordinator_agent]})

      assert [%Agent{agent_type: "semantic_analyzer"} = agent] = result.agents
      assert agent.capabilities == ["semantic_analysis", "pattern_recognition"]
    end

    test "restores the society's blackboard, oldest first, across namespaces" do
      society_id = "bb_society_#{System.unique_integer([:positive])}"
      other_id = "bb_other_#{System.unique_integer([:positive])}"

      # The society's board is its society_id; messages land in any namespace on it. The
      # store stamps messages in milliseconds, so the posts are spaced to order them.
      posts = [
        {society_id, %{step: 1}, [kind: "investigation_context"]},
        {other_id, %{step: :other}, []},
        {society_id, %{step: 2}, [namespace: society_id]},
        {society_id, %{step: 3}, []}
      ]

      for {board, content, opts} <- posts do
        {:ok, _} = Blackboard.post_message(board, content, opts)
        Process.sleep(2)
      end

      context = SocietyPersistence.restore_blackboard_context(society_id)

      assert Enum.map(context, & &1.value) == [%{step: 1}, %{step: 2}, %{step: 3}]
      assert Enum.all?(context, &(&1.topic == society_id))
      assert SocietyPersistence.restore_blackboard_context("no_such_board") == []
    end

    test "handles non-existent society restoration" do
      assert {:error, "Society not found: non_existent_society_456"} =
               SocietyPersistence.restore_society("non_existent_society_456")
    end
  end

  describe "IRC Message Persistence" do
    @describetag :irc_persistence

    setup do
      persist_society!()
      :ok
    end

    test "persists IRC messages with embeddings and counts channel activity" do
      scenarios = [
        {"agent_coordinator", "Starting investigation phase 1",
         [sender_type: "agent", message_type: "coordination"]},
        {"human_analyst", "Please focus on financial data",
         [sender_type: "human", message_type: "instruction"]},
        {"system", "Investigation progress: 30%",
         [sender_type: "system", message_type: "system"]},
        {"agent_intelligence", "Found 20 entities in database",
         [sender_type: "agent", message_type: "intelligence"]}
      ]

      [first | _] =
        messages =
        Enum.map(scenarios, fn {sender, content, opts} ->
          persist_message!(sender, content, opts)
        end)

      assert length(messages) == 4
      assert "msg_" <> _ = first.message_id
      assert first.channel_name == @channel
      assert first.sender_type == "agent"
      assert first.content == "Starting investigation phase 1"
      assert first.message_type == "coordination"
      assert first.metadata == %{}
      assert length(first.semantic_embedding) == 768
      assert %{thread_id: "thread_" <> _} = first.conversation_context

      assert %IRCChannel{message_count: 14, last_activity: %DateTime{}} =
               Repo.get_by(IRCChannel, channel_name: @channel)
    end

    test "keeps caller metadata" do
      message =
        persist_message!("analyst", "cc coordinator", metadata: %{mentioned_agents: ["c1"]})

      assert Repo.get_by(IRCMessage, message_id: message.message_id).metadata ==
               %{"mentioned_agents" => ["c1"]}
    end

    test "threads a reply into the conversation of the message it answers" do
      initial = persist_message!("agent_coordinator", "Starting new investigation thread")

      reply =
        persist_message!("human_analyst", "Acknowledged, proceeding with analysis",
          reply_to: initial.message_id
        )

      other = persist_message!("system", "Unrelated notice")
      orphan = persist_message!("system", "Reply to nothing", reply_to: "msg_missing")

      assert reply.reply_to_message_id == initial.message_id
      assert reply.conversation_context.thread_id == initial.conversation_context.thread_id
      refute other.conversation_context.thread_id == initial.conversation_context.thread_id
      refute orphan.conversation_context.thread_id == initial.conversation_context.thread_id
    end

    test "returns an error for a channel that does not exist" do
      assert {:error, %Ecto.Changeset{} = changeset} =
               SocietyPersistence.persist_irc_message("#nonexistent_channel", "user", "hello")

      assert %{channel_name: ["does not exist"]} = errors_on(changeset)
    end
  end

  describe "Conversation History Management" do
    @describetag :conversation_history

    setup do
      persist_society!()
      opening = persist_message!("coordinator", "Investigation started")
      persist_message!("analyst", "Reviewing requirements", reply_to: opening.message_id)
      persist_message!("intelligence", "Data collection initiated")

      persist_message!("analyst", "Waiting on the coordinator",
        metadata: %{mentioned_agents: ["coordinator"]}
      )

      %{society_id: @test_society_data.society_id, opening: opening}
    end

    test "groups messages by conversation thread", %{society_id: society_id, opening: opening} do
      {:ok, history} = SocietyPersistence.get_conversation_history(society_id)

      assert map_size(history) == 3
      assert length(history_messages(history)) == 4

      thread = history[opening.conversation_context.thread_id]

      assert thread |> Enum.map(& &1.content) |> Enum.sort() == [
               "Investigation started",
               "Reviewing requirements"
             ]
    end

    test "limits the history to the most recent messages", %{society_id: society_id} do
      {:ok, history} = SocietyPersistence.get_conversation_history(society_id, limit: 2)
      assert length(history_messages(history)) == 2
    end

    test "filters conversation history by channel", %{society_id: society_id} do
      {:ok, history} = SocietyPersistence.get_conversation_history(society_id, channel: @channel)
      assert length(history_messages(history)) == 4

      assert {:ok, %{}} =
               SocietyPersistence.get_conversation_history(society_id, channel: "#elsewhere")
    end

    test "filters by agent: messages it sent or that mention it", %{society_id: society_id} do
      {:ok, history} =
        SocietyPersistence.get_conversation_history(society_id, agent_id: "coordinator")

      assert history |> history_messages() |> Enum.map(& &1.content) |> Enum.sort() ==
               ["Investigation started", "Waiting on the coordinator"]
    end

    test "keeps societies apart", %{society_id: society_id} do
      persist_society!(@other_society_data)
      persist_message!("someone", "Other society talk", [], "#other_channel")

      {:ok, history} = SocietyPersistence.get_conversation_history(society_id)
      refute "Other society talk" in Enum.map(history_messages(history), & &1.content)
    end
  end

  describe "Semantic Search Integration" do
    @describetag :semantic_search

    setup do
      persist_society!()
      persist_society!(@other_society_data)

      messages =
        for content <- [
              "artificial intelligence machine learning analysis",
              "financial data processing and validation",
              "threat assessment and security evaluation"
            ] do
          persist_message!("agent", content)
        end

      other = persist_message!("agent", "artificial intelligence elsewhere", [], "#other_channel")

      %{messages: messages, other: other, society_id: @test_society_data.society_id}
    end

    test "ranks messages by similarity to the query embedding", %{
      messages: [target | _],
      society_id: society_id
    } do
      {:ok, results} =
        SocietyPersistence.semantic_search_conversations(target.semantic_embedding,
          society_id: society_id,
          similarity_threshold: 0.0
        )

      assert [%{message: best, similarity: top} | _] = results
      assert best.message_id == target.message_id
      assert_in_delta top, 1.0, 1.0e-9
      assert length(results) == 3

      similarities = Enum.map(results, & &1.similarity)
      assert similarities == Enum.sort(similarities, :desc)
    end

    test "filters by society, channel, threshold and limit", %{
      messages: [target | _],
      other: other,
      society_id: society_id
    } do
      query = target.semantic_embedding

      {:ok, everywhere} =
        SocietyPersistence.semantic_search_conversations(query, similarity_threshold: 0.0)

      assert other.message_id in Enum.map(everywhere, & &1.message.message_id)
      assert length(everywhere) == 4

      assert {:ok, [_]} =
               SocietyPersistence.semantic_search_conversations(query,
                 society_id: society_id,
                 similarity_threshold: 0.0,
                 limit: 1
               )

      assert {:ok, [%{message: %{channel_name: "#other_channel"}}]} =
               SocietyPersistence.semantic_search_conversations(query,
                 channel_name: "#other_channel",
                 similarity_threshold: 0.0
               )

      assert {:ok, [%{message: exact}]} =
               SocietyPersistence.semantic_search_conversations(query,
                 similarity_threshold: 0.9999999
               )

      assert exact.message_id == target.message_id
    end

    test "a zero query vector matches nothing" do
      assert {:ok, []} =
               SocietyPersistence.semantic_search_conversations(List.duplicate(0.0, 768),
                 similarity_threshold: 0.1
               )
    end
  end

  describe "Agent Memory Management" do
    @describetag :agent_memory

    setup do
      %{agent_id: hd(persist_society!().agents).agent_id}
    end

    test "updates agent memory context as stored JSON", %{agent_id: agent_id} do
      memory_update = %{
        recent_findings: ["entity_1", "entity_2", "entity_3"],
        analysis_patterns: %{
          financial_indicators: ["revenue_growth", "debt_ratio"],
          risk_factors: ["market_volatility", "regulatory_changes"]
        },
        seen_at: ~U[2026-01-02 03:04:05Z],
        mood: :focused
      }

      {:ok, updated} = SocietyPersistence.update_agent_memory(agent_id, memory_update)

      assert updated.memory_context["recent_findings"] == ["entity_1", "entity_2", "entity_3"]

      assert updated.memory_context["analysis_patterns"]["financial_indicators"] == [
               "revenue_growth",
               "debt_ratio"
             ]

      assert updated.memory_context["seen_at"] == "2026-01-02T03:04:05Z"
      assert updated.memory_context["mood"] == "focused"
      assert updated.memory_context["active_investigations"] == 1
      assert %DateTime{} = updated.last_active_at

      # What the call returns is what was stored
      assert Repo.get_by(Agent, agent_id: agent_id).memory_context == updated.memory_context
    end

    test "handles memory update for non-existent agent" do
      assert {:error, "Agent not found: non_existent_agent"} =
               SocietyPersistence.update_agent_memory("non_existent_agent", %{test: "data"})
    end

    test "deep-merges memory: nested maps merge, other values are replaced", %{agent_id: agent_id} do
      {:ok, _} =
        SocietyPersistence.update_agent_memory(agent_id, %{
          task_history: ["task_1", "task_2"],
          performance_metrics: %{success_rate: 0.95}
        })

      {:ok, final} =
        SocietyPersistence.update_agent_memory(agent_id, %{
          task_history: ["task_3", "task_4"],
          performance_metrics: %{latency_ms: 120},
          new_capabilities: ["semantic_analysis"]
        })

      assert final.memory_context == %{
               "active_investigations" => 1,
               "task_history" => ["task_3", "task_4"],
               "performance_metrics" => %{"success_rate" => 0.95, "latency_ms" => 120},
               "new_capabilities" => ["semantic_analysis"]
             }
    end

    test "refuses memory that cannot be stored as JSON", %{agent_id: agent_id} do
      assert {:error, "Memory update is not JSON-serializable: " <> _} =
               SocietyPersistence.update_agent_memory(agent_id, %{blob: <<0xFF, 0xFE>>})

      assert Repo.get_by(Agent, agent_id: agent_id).memory_context == %{
               "active_investigations" => 1
             }
    end
  end

  describe "Agent Relevance Detection" do
    @describetag :agent_relevance

    setup do
      persist_society!()

      message =
        persist_message!("human_analyst", "Need coordination assistance for financial analysis")

      %{society_id: @test_society_data.society_id, message: message}
    end

    test "returns the society's agents above the relevance threshold", %{
      society_id: society_id,
      message: message
    } do
      assert [%Agent{agent_id: "coordinator_123"}] =
               SocietyPersistence.get_relevant_agents_for_message(message, society_id)
    end

    test "embeds a message that has no embedding yet", %{society_id: society_id} do
      message = %IRCMessage{content: "", semantic_embedding: nil}

      assert [%Agent{agent_id: "coordinator_123"}] =
               SocietyPersistence.get_relevant_agents_for_message(message, society_id)

      assert [] = SocietyPersistence.get_relevant_agents_for_message(message, "unknown_society")
    end
  end

  describe "Database Schema Validation" do
    @describetag :schema_validation

    test "validates Society schema constraints" do
      changeset = Society.changeset(%Society{}, %{})

      refute changeset.valid?
      assert changeset.errors[:society_id]
      assert changeset.errors[:society_type]
    end

    test "validates Agent schema constraints" do
      changeset = Agent.changeset(%Agent{}, %{})

      refute changeset.valid?
      assert changeset.errors[:agent_id]
      assert changeset.errors[:society_id]
      assert changeset.errors[:agent_type]
    end

    test "validates IRCChannel schema constraints" do
      changeset = IRCChannel.changeset(%IRCChannel{}, %{})

      refute changeset.valid?
      assert changeset.errors[:channel_name]
    end

    test "validates IRCMessage schema constraints" do
      changeset = IRCMessage.changeset(%IRCMessage{}, %{})

      refute changeset.valid?
      assert changeset.errors[:message_id]
      assert changeset.errors[:channel_name]
      assert changeset.errors[:sender_id]
      assert changeset.errors[:content]
    end

    test "validates Investigation schema constraints" do
      changeset = Investigation.changeset(%Investigation{}, %{})

      refute changeset.valid?
      assert changeset.errors[:investigation_id]
      assert changeset.errors[:society_id]
      assert changeset.errors[:query]
    end

    test "validates ConversationContext schema constraints" do
      changeset = ConversationContext.changeset(%ConversationContext{}, %{})

      refute changeset.valid?
      assert changeset.errors[:context_id]
      assert changeset.errors[:context_type]
    end
  end

  describe "Concurrency and volume" do
    @describetag :performance

    test "persists 50 concurrent messages and counts every one" do
      persist_society!()

      results =
        1..50
        |> Enum.map(fn i ->
          Task.async(fn ->
            SocietyPersistence.persist_irc_message(@channel, "agent_#{rem(i, 5)}", "Message #{i}")
          end)
        end)
        |> Task.await_many(25_000)

      assert Enum.all?(results, &match?({:ok, %IRCMessage{}}, &1))
      assert Repo.aggregate(IRCMessage, :count) == 50
      assert Repo.get_by(IRCChannel, channel_name: @channel).message_count == 60

      assert {:ok, results} =
               SocietyPersistence.semantic_search_conversations(List.duplicate(0.5, 768),
                 similarity_threshold: 0.3,
                 limit: 20
               )

      assert length(results) == 20
    end

    test "concurrent persistence of the same society converges on one record" do
      results =
        1..3
        |> Enum.map(fn _ ->
          Task.async(fn -> SocietyPersistence.persist_society(@test_society_data) end)
        end)
        |> Task.await_many(10_000)

      assert Enum.all?(results, &match?({:ok, %{society: %Society{}}}, &1))
      assert Repo.aggregate(Society, :count) == 1
      assert Repo.aggregate(Agent, :count) == 1
    end
  end
end
