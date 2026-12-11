defmodule Blackboard.IntegrationTest do
  @moduledoc """
  Comprehensive integration tests for the Blackboard system (ADR-0010).

  These tests verify the complete blackboard system including:
  - System initialization and supervision
  - Core CRUD operations with WAL persistence
  - Pattern matching and filtering
  - PubSub event distribution
  - High-level API functions
  - Multi-agent coordination patterns
  - Regression prevention for known issues

  All tests follow AGENTS.md requirements for regression testing.
  """

  use ExUnit.Case, async: false

  alias Blackboard.Core.Ets
  alias Blackboard.Envelope

  require Logger

  # Test timeout for async operations
  @timeout 5_000

  # The application starts Blackboard.Server and Blackboard.Storage.Ets (and Sig.PubSub);
  # the tests use those processes, as every caller does.
  setup do
    server_pid = Process.whereis(Blackboard.Server)
    assert is_pid(server_pid), "Blackboard.Server is not running"
    %{server_pid: server_pid}
  end

  describe "system initialization and supervision" do
    test "blackboard server starts and initializes properly", %{server_pid: server_pid} do
      assert Process.alive?(server_pid)

      # Server should respond to state requests
      assert {:ok, state} = Blackboard.Server.get_state()
      assert %{adapters: adapters} = state
      assert adapters.storage == Blackboard.Storage.Ets
      assert adapters.wal == Blackboard.Wal.Memory
    end

    test "system provides health statistics" do
      assert {:ok, stats} = Blackboard.Server.get_stats()
      assert %{started_at: started_at, uptime_seconds: uptime} = stats
      assert is_struct(started_at, DateTime)
      assert is_integer(uptime) and uptime >= 0
      assert %{storage: storage_stats} = stats
      assert Map.has_key?(storage_stats, :docs)
    end

    test "system survives server restart" do
      # Post a message
      {:ok, message} =
        Blackboard.post_message("test_board", %{
          text: "Persistence test",
          important: true
        })

      # Restart the server: the application's supervisor starts a new one
      old_pid = Process.whereis(Blackboard.Server)
      :ok = GenServer.stop(Blackboard.Server)
      new_pid = wait_for_restart(Blackboard.Server, old_pid)
      assert new_pid != old_pid

      # Documents live in Blackboard.Storage.Ets's tables, not in the server
      assert {:ok, retrieved} = Blackboard.get_message(message.id)
      assert retrieved.value.text == "Persistence test"
    end
  end

  describe "core CRUD operations with durability" do
    test "put operation creates document with proper envelope" do
      doc = %{
        bb_id: "test_board",
        ns: "test_namespace",
        kind: "test_message",
        value: %{text: "Hello World", priority: :high},
        indexes: %{sender: "alice", category: "greeting"}
      }

      assert {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      assert {:ok, saved_doc} = Ets.put(doc, opts)

      # Verify envelope structure
      assert is_binary(saved_doc.id)
      assert saved_doc.bb_id == "test_board"
      assert saved_doc.ns == "test_namespace"
      assert saved_doc.kind == "test_message"
      assert saved_doc.value.text == "Hello World"
      assert saved_doc.indexes.sender == "alice"
      assert saved_doc.meta.rev == 0
      assert is_struct(saved_doc.meta.created_at, DateTime)
      assert is_struct(saved_doc.meta.updated_at, DateTime)
    end

    test "get operation retrieves document correctly" do
      # Create document
      doc = %{bb_id: "test", ns: "test", kind: "message", value: %{data: "test"}}
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      {:ok, saved_doc} = Ets.put(doc, opts)

      # Retrieve document
      assert {:ok, retrieved_doc} = Ets.get(saved_doc.id, opts)
      assert retrieved_doc.id == saved_doc.id
      assert retrieved_doc.value.data == "test"
    end

    test "get operation returns :not_found for non-existent document" do
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      assert :not_found = Ets.get("non_existent_id_#{:rand.uniform(1_000_000)}", opts)
    end

    test "update operation modifies document and increments revision" do
      # Create initial document
      doc = %{bb_id: "test", ns: "test", kind: "message", value: %{counter: 1, status: "initial"}}
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      {:ok, saved_doc} = Ets.put(doc, opts)
      initial_rev = saved_doc.meta.rev

      # updated_at has millisecond precision
      Process.sleep(2)

      # Update document
      patch = %{value: %{counter: 2, status: "updated"}}
      assert {:ok, updated_doc} = Ets.update(saved_doc.id, patch, opts)

      # Verify changes
      assert updated_doc.value.counter == 2
      assert updated_doc.value.status == "updated"
      assert updated_doc.meta.rev == initial_rev + 1
      assert DateTime.compare(updated_doc.meta.updated_at, saved_doc.meta.updated_at) == :gt
    end

    test "update with CAS (Compare-And-Swap) prevents concurrent modifications" do
      doc = %{bb_id: "test", ns: "test", kind: "message", value: %{counter: 1}}
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      {:ok, saved_doc} = Ets.put(doc, opts)

      # Update with correct revision
      patch = %{value: %{counter: 2}}
      opts_with_cas = Map.put(opts, :precondition_rev, saved_doc.meta.rev)
      assert {:ok, updated_doc} = Ets.update(saved_doc.id, patch, opts_with_cas)
      assert updated_doc.meta.rev == saved_doc.meta.rev + 1

      # Update with stale revision should fail
      stale_opts = Map.put(opts, :precondition_rev, saved_doc.meta.rev)
      assert {:error, :conflict, _ctx} = Ets.update(saved_doc.id, patch, stale_opts)
    end

    test "delete operation removes document" do
      doc = %{bb_id: "test", ns: "test", kind: "message", value: %{data: "to_delete"}}
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      {:ok, saved_doc} = Ets.put(doc, opts)

      # Delete document
      assert :ok = Ets.delete(saved_doc.id, opts)

      # Verify deletion
      assert :not_found = Ets.get(saved_doc.id, opts)
    end

    test "delete operation returns :not_found for non-existent document" do
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      assert :not_found = Ets.delete("non_existent_#{:rand.uniform(1_000_000)}", opts)
    end
  end

  describe "pattern matching and filtering" do
    setup do
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      # The store is the application's, shared by every test: unique names keep these
      # documents apart from everything else in it
      u = System.unique_integer([:positive])

      names = %{
        messages: "messages_#{u}",
        work: "work_#{u}",
        task: "task_#{u}",
        alice: "alice_#{u}",
        pending: "pending_#{u}",
        complete: "complete_#{u}"
      }

      # Create test documents with varied attributes
      docs = [
        %{
          bb_id: "chat",
          ns: names.messages,
          kind: "text",
          value: %{content: "Hello"},
          indexes: %{author: names.alice, priority: 1}
        },
        %{
          bb_id: "chat",
          ns: names.messages,
          kind: "text",
          value: %{content: "World"},
          indexes: %{author: "bob", priority: 2}
        },
        %{
          bb_id: "tasks",
          ns: names.work,
          kind: names.task,
          value: %{title: "Review"},
          indexes: %{assignee: names.alice, status: names.pending}
        },
        %{
          bb_id: "tasks",
          ns: names.work,
          kind: names.task,
          value: %{title: "Deploy"},
          indexes: %{assignee: "bob", status: names.complete}
        },
        %{
          bb_id: "system",
          ns: "logs",
          kind: "error",
          value: %{message: "Failed"},
          indexes: %{level: "error", component: "db"}
        }
      ]

      saved_docs =
        for doc <- docs do
          {:ok, saved} = Ets.put(doc, opts)
          saved
        end

      %{opts: opts, test_docs: saved_docs, names: names}
    end

    test "filters by namespace", %{opts: opts, names: n} do
      results = Ets.match([{:ns, n.messages}], opts)
      assert length(results) == 2
      assert Enum.all?(results, &(&1.ns == n.messages))
    end

    test "filters by kind", %{opts: opts, names: n} do
      results = Ets.match([{:kind, n.task}], opts)
      assert length(results) == 2
      assert Enum.all?(results, &(&1.kind == n.task))
    end

    test "filters by index value", %{opts: opts, names: n} do
      results = Ets.match([{:index, "author", n.alice}], opts)
      assert length(results) == 1
      assert hd(results).indexes.author == n.alice
    end

    test "filters by index in list", %{opts: opts, names: n} do
      results = Ets.match([{:index_in, "status", [n.pending, n.complete]}], opts)
      assert length(results) == 2
      statuses = Enum.map(results, & &1.indexes.status)
      assert Enum.all?(statuses, &(&1 in [n.pending, n.complete]))
    end

    test "combines multiple filters (AND logic)", %{opts: opts, names: n} do
      results = Ets.match([{:ns, n.work}, {:index, "assignee", n.alice}], opts)
      assert length(results) == 1
      result = hd(results)
      assert result.ns == n.work
      assert result.indexes.assignee == n.alice
    end

    test "respects limit parameter", %{opts: opts} do
      opts_with_limit = Map.put(opts, :limit, 2)
      results = Ets.match([], opts_with_limit)
      assert length(results) == 2
    end

    test "handles empty filter list", %{opts: opts} do
      results = Ets.match([], opts)
      # At least our test documents
      assert length(results) >= 5
    end
  end

  describe "high-level API functions" do
    test "post_message creates properly structured message" do
      assert {:ok, message} =
               Blackboard.post_message("chat_room", %{
                 text: "Hello from API",
                 sender: "test_user",
                 timestamp: DateTime.utc_now()
               })

      assert message.bb_id == "chat_room"
      assert message.ns == "default"
      assert message.kind == "message"
      assert message.value.text == "Hello from API"
      assert message.value.sender == "test_user"
      assert is_binary(message.id)
    end

    test "post_message with custom options" do
      assert {:ok, message} =
               Blackboard.post_message(
                 "work_board",
                 %{
                   title: "Important Task",
                   description: "Complete by Friday"
                 },
                 namespace: "tasks",
                 kind: "urgent_task",
                 tags: ["urgent", "deadline"]
               )

      assert message.bb_id == "work_board"
      assert message.ns == "tasks"
      assert message.kind == "urgent_task"
      assert message.meta.tags == ["urgent", "deadline"]
    end

    # Regression: storage dropped the document's kind (2b559fb), so {:kind, ...} never matched
    test "a message posted with a kind, tags and indexes is found by each of them" do
      u = System.unique_integer([:positive])
      kind = "finding_#{u}"

      {:ok, posted} =
        Blackboard.post_message("kind_board", %{text: "kind round trip"},
          namespace: "kinds",
          kind: kind,
          tags: ["tag_#{u}"],
          indexes: %{owner: "owner_#{u}"}
        )

      {:ok, _other} =
        Blackboard.post_message("kind_board", %{text: "another kind"},
          namespace: "kinds",
          kind: "other_#{u}"
        )

      for filters <- [
            [{:kind, kind}],
            [{:ns, "kinds"}, {:kind, kind}],
            [{:tags_in, ["tag_#{u}"]}],
            [{:index, :owner, "owner_#{u}"}],
            [{:bb_id, "kind_board"}, {:index_in, "owner", ["owner_#{u}", "nobody"]}]
          ] do
        assert [%{id: id, kind: ^kind}] = Blackboard.find_messages(filters)
        assert id == posted.id
      end

      assert {:ok, %{kind: ^kind}} = Blackboard.get_message(posted.id)
    end

    test "find_messages honours limit and since_seq" do
      ns = "paging_#{System.unique_integer([:positive])}"

      docs =
        for i <- 1..5 do
          {:ok, doc} = Blackboard.post_message("paging", %{i: i}, namespace: ns)
          doc
        end

      assert Enum.map(docs, & &1.seq) == [1, 2, 3, 4, 5]

      # The latest `limit`, oldest first
      assert [4, 5] == [{:ns, ns}] |> Blackboard.find_messages(limit: 2) |> Enum.map(& &1.value.i)

      # With since_seq: the first `limit` after it
      assert [3, 4] ==
               [{:ns, ns}, {:since_seq, 2}]
               |> Blackboard.find_messages(limit: 2)
               |> Enum.map(& &1.value.i)
    end

    test "post_task creates task with proper defaults" do
      assert {:ok, task} =
               Blackboard.post_task("work_queue", %{
                 type: :data_processing,
                 input_file: "/path/to/data.csv",
                 priority: :high
               })

      assert task.kind == "task"
      assert task.value.status == :pending
      assert task.value.assigned_to == nil
      assert is_struct(task.value.created_at, DateTime)
      assert task.value.type == :data_processing
    end

    test "claim_task updates task assignment" do
      # Create a task
      {:ok, task} =
        Blackboard.post_task("work_queue", %{
          type: :file_processing,
          input: "data.json"
        })

      # Claim the task
      assert {:ok, claimed_task} = Blackboard.claim_task(task.id, agent_id: "worker_1")

      assert claimed_task.value.status == :in_progress
      assert claimed_task.value.assigned_to == "worker_1"
      assert is_struct(claimed_task.value.claimed_at, DateTime)
      assert claimed_task.meta.rev == task.meta.rev + 1
    end

    test "get_message retrieves by ID" do
      {:ok, original} = Blackboard.post_message("test_board", %{content: "Test message"})

      assert {:ok, retrieved} = Blackboard.get_message(original.id)
      assert retrieved.id == original.id
      assert retrieved.value.content == "Test message"
    end

    test "get_message returns :not_found for invalid ID" do
      assert :not_found = Blackboard.get_message("invalid_id_#{:rand.uniform(1_000_000)}")
    end

    test "find_messages with filters" do
      # Create test messages
      {:ok, _msg1} = Blackboard.post_message("test", %{type: "alert", level: "warning"})
      {:ok, _msg2} = Blackboard.post_message("test", %{type: "alert", level: "error"})
      {:ok, _msg3} = Blackboard.post_message("test", %{type: "info", level: "info"})

      # Find alert messages
      results = Blackboard.find_messages([{:kind, "message"}])
      assert is_list(results)
      assert length(results) >= 3
    end

    test "agent status management" do
      agent_id = "test_agent_#{:rand.uniform(1000)}"

      # Update agent status
      assert {:ok, status_doc} =
               Blackboard.update_agent_status(agent_id, %{
                 status: :active,
                 current_task: "processing_data",
                 cpu_usage: 45.2,
                 memory_usage: 78.1
               })

      assert status_doc.ns == "agent_status"
      assert status_doc.kind == "agent_status"
      assert status_doc.value.agent_id == agent_id
      assert status_doc.value.status == :active

      # Get active agents
      active_agents = Blackboard.get_active_agents()
      assert is_list(active_agents)

      agent_ids = Enum.map(active_agents, & &1.agent_id)
      assert agent_id in agent_ids
    end

    test "system statistics" do
      stats = Blackboard.stats()
      assert Map.has_key?(stats, :docs)
      assert Map.has_key?(stats, :memory_bytes)
      assert Map.has_key?(stats, :engine)
      assert is_integer(stats.docs)
    end
  end

  describe "PubSub event distribution" do
    test "subscribe to blackboard events" do
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      # Subscribe to events
      assert {:ok, ref} = Ets.subscribe("test_board", opts)
      assert is_reference(ref)

      # Create a document to trigger events
      doc = %{bb_id: "test_board", ns: "test", kind: "message", value: %{text: "Event test"}}
      {:ok, saved_doc} = Ets.put(doc, opts)

      # The bus is Sig.PubSub: the subscriber receives the write
      doc_id = saved_doc.id
      assert_receive {:blackboard_event, %{op: :upsert, doc: %{id: ^doc_id}}}, @timeout
    end
  end

  describe "multi-agent coordination patterns" do
    test "task coordination workflow" do
      # Agent 1 posts a task
      {:ok, task} =
        Blackboard.post_task("coordination_board", %{
          type: :data_analysis,
          dataset: "customer_data.csv",
          deadline: DateTime.add(DateTime.utc_now(), 3600, :second)
        })

      assert task.value.status == :pending
      assert task.value.assigned_to == nil

      # Agent 2 claims the task
      {:ok, claimed_task} = Blackboard.claim_task(task.id, agent_id: "analyst_agent")
      assert claimed_task.value.status == :in_progress
      assert claimed_task.value.assigned_to == "analyst_agent"

      # Agent 2 updates progress
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      progress_update = %{
        value:
          Map.merge(claimed_task.value, %{
            progress: 50.0,
            current_step: "feature_extraction",
            estimated_completion: DateTime.add(DateTime.utc_now(), 1800, :second)
          })
      }

      {:ok, updated_task} = Ets.update(task.id, progress_update, opts)
      assert updated_task.value.progress == 50.0
      assert updated_task.value.current_step == "feature_extraction"
    end

    test "knowledge sharing between agents" do
      # Agent 1 shares knowledge
      {:ok, knowledge} =
        Blackboard.post_message(
          "knowledge_base",
          %{
            topic: "machine_learning",
            insight: "Feature scaling improves convergence",
            confidence: 0.95,
            source: "experiment_2024_01"
          },
          namespace: "knowledge",
          kind: "insight"
        )

      # Agent 2 searches for relevant knowledge
      insights =
        Blackboard.find_messages([
          {:ns, "knowledge"},
          {:kind, "insight"}
        ])

      assert length(insights) >= 1
      assert knowledge.id in Enum.map(insights, & &1.id)
      insight_topics = Enum.map(insights, & &1.value.topic)
      assert "machine_learning" in insight_topics
    end

    test "agent status monitoring" do
      agents = ["worker_1", "worker_2", "supervisor_1"]

      # Multiple agents update their status
      for {agent_id, i} <- Enum.with_index(agents) do
        {:ok, _status} =
          Blackboard.update_agent_status(agent_id, %{
            status: if(rem(i, 2) == 0, do: :active, else: :idle),
            load: rem(i * 17, 100) / 100.0,
            tasks_completed: i * 3,
            last_heartbeat: DateTime.utc_now()
          })
      end

      # Check system-wide agent status
      active_agents = Blackboard.get_active_agents()
      assert length(active_agents) >= 3

      # Verify status data structure
      agent = hd(active_agents)
      assert Map.has_key?(agent, :agent_id)
      assert Map.has_key?(agent, :status)
      assert agent.status in [:active, :idle]
    end
  end

  describe "error handling and edge cases" do
    test "handles malformed documents gracefully" do
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      # Missing required fields
      assert {:error, :invalid, _ctx} = Ets.put("not_a_map", opts)
      assert {:error, :invalid, _ctx} = Ets.put(%{incomplete: true}, opts)
    end

    test "handles invalid updates" do
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      doc = %{bb_id: "test", ns: "test", kind: "message", value: %{data: "test"}}
      {:ok, saved_doc} = Ets.put(doc, opts)

      # Invalid patch format
      assert {:error, :invalid, _ctx} = Ets.update(saved_doc.id, "not_a_map", opts)
    end

    test "handles storage failures gracefully" do
      # This test would be more meaningful with a storage backend that can fail
      # For now, we test that error propagation works correctly
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      # Invalid document ID format (edge case)
      result = Ets.get("", opts)
      assert result in [:not_found] or match?({:error, :invalid, _}, result)
    end
  end

  describe "regression prevention tests" do
    @tag :regression
    test "prevents envelope validation bypass (prevent BadMapError)" do
      # This test prevents regression where invalid envelopes could bypass validation
      invalid_envelope = %{}

      assert {:error, :invalid_envelope} = Envelope.validate(invalid_envelope)

      # Ensure envelope validation is always called in put operations
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      # Should handle invalid envelope gracefully, not crash
      result = Ets.put(%{invalid: "envelope"}, opts)
      assert match?({:error, :invalid, _}, result)
    end

    @tag :regression
    test "prevents revision tracking overflow" do
      # Ensure revision numbers don't overflow or become invalid
      doc = %{bb_id: "test", ns: "test", kind: "message", value: %{counter: 0}}
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      {:ok, saved_doc} = Ets.put(doc, opts)

      # Perform many updates to test revision handling
      final_doc =
        Enum.reduce(1..100, saved_doc, fn i, current_doc ->
          patch = %{value: %{counter: i}}
          {:ok, updated_doc} = Ets.update(current_doc.id, patch, opts)
          assert updated_doc.meta.rev == current_doc.meta.rev + 1
          assert updated_doc.value.counter == i
          updated_doc
        end)

      assert final_doc.meta.rev == saved_doc.meta.rev + 100
    end

    @tag :regression
    test "prevents memory leaks in ETS storage" do
      # Test that documents are properly cleaned up
      initial_stats = Blackboard.stats()
      initial_count = initial_stats.docs

      # Create and delete many documents
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      doc_ids =
        for i <- 1..50 do
          doc = %{bb_id: "test", ns: "cleanup", kind: "temp", value: %{id: i}}
          {:ok, saved} = Ets.put(doc, opts)
          saved.id
        end

      # Delete all created documents
      for doc_id <- doc_ids do
        :ok = Ets.delete(doc_id, opts)
      end

      final_stats = Blackboard.stats()
      final_count = final_stats.docs

      # Document count should return to initial level (or close)
      assert abs(final_count - initial_count) <= 1
    end

    @tag :regression
    test "prevents concurrent access issues" do
      # Test concurrent read/write operations don't cause crashes
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      doc = %{bb_id: "concurrent", ns: "test", kind: "message", value: %{counter: 0}}
      {:ok, saved_doc} = Ets.put(doc, opts)

      # Spawn multiple processes doing concurrent updates
      parent = self()

      tasks =
        for i <- 1..10 do
          Task.async(fn ->
            try do
              patch = %{value: %{counter: i, worker: self()}}
              result = Ets.update(saved_doc.id, patch, opts)
              send(parent, {:update_result, i, result})
              result
            rescue
              e ->
                send(parent, {:error, i, e})
                {:error, :exception}
            end
          end)
        end

      results = Task.await_many(tasks, @timeout)

      # At least some updates should succeed (others may conflict)
      successful_updates =
        Enum.count(results, fn
          {:ok, _} -> true
          # Conflicts are expected
          {:error, :conflict, _} -> true
          _ -> false
        end)

      assert successful_updates >= 5

      # Receive all messages to clean up
      for _ <- 1..10 do
        receive do
          {:update_result, _, _} -> :ok
          {:error, _, _} -> :ok
        after
          100 -> :ok
        end
      end
    end
  end

  describe "performance and scalability" do
    @tag :performance
    test "handles large number of documents efficiently" do
      {:ok, state} = Blackboard.Server.get_state()
      opts = %{__core__: state}

      # Measure time for bulk operations
      start_time = System.monotonic_time(:millisecond)

      # Create many documents
      doc_count = 1000

      for i <- 1..doc_count do
        doc = %{
          bb_id: "perf_test",
          ns: "bulk",
          kind: "test_doc",
          value: %{id: i, data: "bulk_test_#{i}"},
          indexes: %{batch: "performance_test", sequence: i}
        }

        {:ok, _} = Ets.put(doc, opts)
      end

      creation_time = System.monotonic_time(:millisecond) - start_time

      # Test bulk query performance
      query_start = System.monotonic_time(:millisecond)
      results = Ets.match([{:ns, "bulk"}], Map.put(opts, :limit, doc_count))
      query_time = System.monotonic_time(:millisecond) - query_start

      assert length(results) == doc_count

      # Performance assertions (adjust thresholds as needed)
      # Under 10 seconds for 1000 docs
      assert creation_time < 10_000
      # Under 1 second for query
      assert query_time < 1_000

      Logger.info(
        "Performance test: #{doc_count} docs created in #{creation_time}ms, queried in #{query_time}ms"
      )
    end
  end

  defp wait_for_restart(name, old_pid, attempts \\ 100) do
    case Process.whereis(name) do
      pid when is_pid(pid) and pid != old_pid ->
        pid

      _ when attempts > 0 ->
        Process.sleep(10)
        wait_for_restart(name, old_pid, attempts - 1)

      _ ->
        flunk("#{inspect(name)} was not restarted")
    end
  end
end
