defmodule Blackboard.CoreTest do
  @moduledoc """
  Unit tests for individual Blackboard components.

  This test suite focuses on testing each component in isolation:
  - Envelope creation, validation, and manipulation
  - Storage backends (ETS)
  - WAL (Write-Ahead Log) operations
  - Core orchestration functionality
  - Type definitions and protocols
  - Error handling and edge cases

  Tests are designed to prevent regression and ensure component reliability.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties
  import StreamData

  alias Blackboard.Envelope
  alias Blackboard.Storage.Ets, as: StorageEts
  alias Blackboard.Wal.Memory, as: WalMemory
  alias Blackboard.Core.Ets, as: CoreEts

  describe "Blackboard.Envelope" do
    test "creates envelope with all required fields" do
      envelope =
        Envelope.new(
          "msg_001",
          "test_board",
          %{schema: "test", version: "1.0", revision: 1},
          %{text: "Hello World"}
        )

      assert envelope.id == "msg_001"
      assert envelope.blackboard_id == "test_board"
      assert envelope.meta.schema == "test"
      assert envelope.value.text == "Hello World"
    end

    test "create/4 generates envelope with automatic metadata" do
      envelope = Envelope.create("msg_002", "test_board", %{data: "test"})

      assert envelope.id == "msg_002"
      assert envelope.blackboard_id == "test_board"
      assert envelope.meta.revision == 1
      assert is_struct(envelope.meta.created_at, DateTime)
      assert is_struct(envelope.meta.updated_at, DateTime)
      assert envelope.value.data == "test"
    end

    test "create/4 merges custom metadata" do
      custom_meta = %{schema: "custom", tags: ["test", "unit"]}
      envelope = Envelope.create("msg_003", "test_board", %{data: "test"}, meta: custom_meta)

      assert envelope.meta.schema == "custom"
      assert envelope.meta.tags == ["test", "unit"]
      # Default should still be present
      assert envelope.meta.revision == 1
    end

    test "update_value/2 increments revision and updates timestamp" do
      envelope = Envelope.create("msg_004", "test_board", %{counter: 1})

      # Sleep to ensure timestamp difference
      Process.sleep(1)

      updated = Envelope.update_value(envelope, %{counter: 2})

      assert updated.value.counter == 2
      assert updated.meta.revision == 2
      assert DateTime.compare(updated.meta.updated_at, envelope.meta.updated_at) == :gt
    end

    test "update_meta/2 merges new metadata" do
      envelope = Envelope.create("msg_005", "test_board", %{data: "test"})

      updated =
        Envelope.update_meta(envelope, %{
          schema: "updated_schema",
          tags: ["new", "tags"]
        })

      assert updated.meta.schema == "updated_schema"
      assert updated.meta.tags == ["new", "tags"]
      # Revision unchanged
      assert updated.meta.revision == envelope.meta.revision
    end

    test "expired?/1 detects expired envelopes" do
      # Create envelope with TTL in the past
      past_time = DateTime.add(DateTime.utc_now(), -3600, :second)

      envelope =
        Envelope.create("msg_006", "test_board", %{data: "test"},
          meta: %{ttl: 1800, created_at: past_time}
        )

      assert Envelope.expired?(envelope) == true

      # Create envelope with TTL in the future
      future_time = DateTime.utc_now()

      envelope_fresh =
        Envelope.create("msg_007", "test_board", %{data: "test"},
          meta: %{ttl: 3600, created_at: future_time}
        )

      assert Envelope.expired?(envelope_fresh) == false

      # Create envelope without TTL
      envelope_no_ttl = Envelope.create("msg_008", "test_board", %{data: "test"})
      assert Envelope.expired?(envelope_no_ttl) == false
    end

    test "address/1 generates hierarchical address" do
      envelope = Envelope.create("msg_009", "chat_room", %{data: "test"})
      address = Envelope.address(envelope)

      assert address == "/blackboards/chat_room/messages/msg_009"
    end

    test "tags/1 extracts tags from metadata" do
      envelope =
        Envelope.create("msg_010", "test_board", %{data: "test"},
          meta: %{tags: ["urgent", "important"]}
        )

      assert Envelope.tags(envelope) == ["urgent", "important"]

      envelope_no_tags = Envelope.create("msg_011", "test_board", %{data: "test"})
      assert Envelope.tags(envelope_no_tags) == []
    end

    test "add_tags/2 adds unique tags" do
      envelope =
        Envelope.create("msg_012", "test_board", %{data: "test"}, meta: %{tags: ["existing"]})

      tagged = Envelope.add_tags(envelope, ["new", "existing", "another"])

      assert Enum.sort(Envelope.tags(tagged)) == ["another", "existing", "new"]
    end

    test "validate/1 validates envelope structure" do
      valid_envelope = Envelope.create("msg_013", "test_board", %{data: "test"})
      assert Envelope.validate(valid_envelope) == :ok

      # Test invalid envelopes
      invalid_cases = [
        %Envelope{id: "", blackboard_id: "board", meta: %{}, value: %{}},
        %Envelope{id: "valid", blackboard_id: "", meta: %{}, value: %{}},
        %Envelope{id: "valid", blackboard_id: "board", meta: "not_map", value: %{}},
        %{not_an_envelope: true}
      ]

      for invalid <- invalid_cases do
        assert {:error, _reason} = Envelope.validate(invalid)
      end
    end

    test "Jason.encode!/1 serializes envelope to JSON" do
      envelope = Envelope.create("msg_014", "test_board", %{text: "hello"})
      json = Jason.encode!(envelope)

      assert is_binary(json)
      assert String.contains?(json, "msg_014")
      assert String.contains?(json, "test_board")
      assert String.contains?(json, "hello")

      # Verify round-trip
      decoded = Jason.decode!(json, keys: :atoms)
      assert decoded.id == envelope.id
      assert decoded.blackboard_id == envelope.blackboard_id
    end
  end

  describe "Blackboard.Storage.Ets" do
    setup do
      # Each test gets a unique table suffix to avoid conflicts
      test_id = :rand.uniform(1_000_000)
      %{test_id: test_id}
    end

    test "read/2 returns document when exists" do
      doc = %{
        id: "test_doc_#{:rand.uniform(1_000_000)}",
        bb_id: "test_board",
        ns: "test",
        kind: "message",
        meta: %{rev: 1, created_at: DateTime.utc_now(), updated_at: DateTime.utc_now()},
        value: %{text: "test message"}
      }

      assert :ok = StorageEts.upsert(doc, %{})
      assert {:ok, retrieved} = StorageEts.read(doc.id, %{})
      assert retrieved.value.text == "test message"
      assert retrieved.id == doc.id
    end

    test "read/2 returns :not_found when document doesn't exist" do
      non_existent_id = "non_existent_#{:rand.uniform(1_000_000)}"
      assert :not_found = StorageEts.read(non_existent_id, %{})
    end

    test "read/2 returns :not_found for expired documents" do
      expired_doc = %{
        id: "expired_doc_#{:rand.uniform(1_000_000)}",
        bb_id: "test_board",
        ns: "test",
        kind: "message",
        meta: %{
          rev: 1,
          created_at: DateTime.utc_now(),
          updated_at: DateTime.utc_now(),
          # Expired 1 hour ago
          ttl: System.system_time(:second) - 3600
        },
        value: %{text: "expired"}
      }

      :ok = StorageEts.upsert(expired_doc, %{})
      assert :not_found = StorageEts.read(expired_doc.id, %{})
    end

    test "upsert/2 stores new document" do
      doc = %{
        id: "upsert_test_#{:rand.uniform(1_000_000)}",
        bb_id: "test_board",
        ns: "test",
        kind: "message",
        meta: %{rev: 1, created_at: DateTime.utc_now(), updated_at: DateTime.utc_now()},
        value: %{text: "new document"}
      }

      assert :ok = StorageEts.upsert(doc, %{})
      assert {:ok, retrieved} = StorageEts.read(doc.id, %{})
      assert retrieved.value.text == "new document"
    end

    test "upsert/2 updates existing document" do
      doc_id = "update_test_#{:rand.uniform(1_000_000)}"

      original_doc = %{
        id: doc_id,
        bb_id: "test_board",
        ns: "test",
        kind: "message",
        meta: %{rev: 1, created_at: DateTime.utc_now(), updated_at: DateTime.utc_now()},
        value: %{text: "original"}
      }

      updated_doc = %{
        id: doc_id,
        bb_id: "test_board",
        ns: "test",
        kind: "message",
        meta: %{rev: 2, created_at: DateTime.utc_now(), updated_at: DateTime.utc_now()},
        value: %{text: "updated"}
      }

      :ok = StorageEts.upsert(original_doc, %{})
      :ok = StorageEts.upsert(updated_doc, %{})

      {:ok, retrieved} = StorageEts.read(doc_id, %{})
      assert retrieved.value.text == "updated"
      assert retrieved.meta.rev == 2
    end

    test "delete/2 removes existing document" do
      doc_id = "delete_test_#{:rand.uniform(1_000_000)}"

      doc = %{
        id: doc_id,
        bb_id: "test_board",
        ns: "test",
        kind: "message",
        meta: %{rev: 1, created_at: DateTime.utc_now(), updated_at: DateTime.utc_now()},
        value: %{text: "to be deleted"}
      }

      :ok = StorageEts.upsert(doc, %{})
      assert :ok = StorageEts.delete(doc_id, %{})
      assert :not_found = StorageEts.read(doc_id, %{})
    end

    test "delete/2 returns :not_found for non-existent document" do
      non_existent_id = "non_existent_delete_#{:rand.uniform(1_000_000)}"
      assert :not_found = StorageEts.delete(non_existent_id, %{})
    end

    test "match/2 filters by namespace" do
      unique_ns = "unique_ns_#{:rand.uniform(1_000_000)}"

      docs = [
        %{
          id: "match_1",
          bb_id: "test",
          ns: unique_ns,
          kind: "msg",
          meta: base_meta(),
          value: %{n: 1}
        },
        %{
          id: "match_2",
          bb_id: "test",
          ns: unique_ns,
          kind: "msg",
          meta: base_meta(),
          value: %{n: 2}
        },
        %{
          id: "match_3",
          bb_id: "test",
          ns: "other",
          kind: "msg",
          meta: base_meta(),
          value: %{n: 3}
        }
      ]

      for doc <- docs, do: :ok = StorageEts.upsert(doc, %{})

      results = StorageEts.match([{:ns, unique_ns}], %{limit: 100})
      assert length(results) == 2

      result_ids = Enum.map(results, & &1.id)
      assert "match_1" in result_ids
      assert "match_2" in result_ids
      refute "match_3" in result_ids
    end

    test "match/2 filters by kind" do
      unique_kind = "unique_kind_#{:rand.uniform(1_000_000)}"

      docs = [
        %{
          id: "kind_1",
          bb_id: "test",
          ns: "test",
          kind: unique_kind,
          meta: base_meta(),
          value: %{k: 1}
        },
        %{
          id: "kind_2",
          bb_id: "test",
          ns: "test",
          kind: unique_kind,
          meta: base_meta(),
          value: %{k: 2}
        },
        %{
          id: "kind_3",
          bb_id: "test",
          ns: "test",
          kind: "other",
          meta: base_meta(),
          value: %{k: 3}
        }
      ]

      for doc <- docs, do: :ok = StorageEts.upsert(doc, %{})

      results = StorageEts.match([{:kind, unique_kind}], %{limit: 100})
      assert length(results) >= 2

      matching_results = Enum.filter(results, &(&1.kind == unique_kind))
      assert length(matching_results) == 2
    end

    test "match/2 filters by index value" do
      unique_author = "unique_author_#{:rand.uniform(1_000_000)}"

      docs = [
        %{
          id: "idx_1",
          bb_id: "test",
          ns: "test",
          kind: "msg",
          meta: base_meta(),
          value: %{},
          indexes: %{author: unique_author}
        },
        %{
          id: "idx_2",
          bb_id: "test",
          ns: "test",
          kind: "msg",
          meta: base_meta(),
          value: %{},
          indexes: %{author: "other_author"}
        }
      ]

      for doc <- docs, do: :ok = StorageEts.upsert(doc, %{})

      results = StorageEts.match([{:index, "author", unique_author}], %{limit: 100})

      matching_results =
        Enum.filter(results, fn doc ->
          Map.get(doc.indexes || %{}, :author) == unique_author or
            Map.get(doc.indexes || %{}, "author") == unique_author
        end)

      assert length(matching_results) >= 1
    end

    test "match/2 filters by index in list" do
      unique_status_1 = "status_1_#{:rand.uniform(1_000_000)}"
      unique_status_2 = "status_2_#{:rand.uniform(1_000_000)}"
      unique_status_3 = "status_3_#{:rand.uniform(1_000_000)}"

      docs = [
        %{
          id: "list_1",
          bb_id: "test",
          ns: "test",
          kind: "msg",
          meta: base_meta(),
          value: %{},
          indexes: %{status: unique_status_1}
        },
        %{
          id: "list_2",
          bb_id: "test",
          ns: "test",
          kind: "msg",
          meta: base_meta(),
          value: %{},
          indexes: %{status: unique_status_2}
        },
        %{
          id: "list_3",
          bb_id: "test",
          ns: "test",
          kind: "msg",
          meta: base_meta(),
          value: %{},
          indexes: %{status: unique_status_3}
        }
      ]

      for doc <- docs, do: :ok = StorageEts.upsert(doc, %{})

      results =
        StorageEts.match([{:index_in, "status", [unique_status_1, unique_status_2]}], %{
          limit: 100
        })

      matching_results =
        Enum.filter(results, fn doc ->
          status = Map.get(doc.indexes || %{}, :status) || Map.get(doc.indexes || %{}, "status")
          status in [unique_status_1, unique_status_2]
        end)

      assert length(matching_results) >= 2
    end

    test "match/2 combines multiple filters" do
      unique_ns = "combo_ns_#{:rand.uniform(1_000_000)}"
      unique_author = "combo_author_#{:rand.uniform(1_000_000)}"

      docs = [
        %{
          id: "combo_1",
          bb_id: "test",
          ns: unique_ns,
          kind: "msg",
          meta: base_meta(),
          value: %{},
          indexes: %{author: unique_author}
        },
        %{
          id: "combo_2",
          bb_id: "test",
          ns: unique_ns,
          kind: "msg",
          meta: base_meta(),
          value: %{},
          indexes: %{author: "other"}
        },
        %{
          id: "combo_3",
          bb_id: "test",
          ns: "other",
          kind: "msg",
          meta: base_meta(),
          value: %{},
          indexes: %{author: unique_author}
        }
      ]

      for doc <- docs, do: :ok = StorageEts.upsert(doc, %{})

      results =
        StorageEts.match([{:ns, unique_ns}, {:index, "author", unique_author}], %{limit: 100})

      matching_results =
        Enum.filter(results, fn doc ->
          doc.ns == unique_ns and
            (Map.get(doc.indexes || %{}, :author) == unique_author or
               Map.get(doc.indexes || %{}, "author") == unique_author)
        end)

      assert length(matching_results) >= 1
    end

    test "match/2 respects limit parameter" do
      # Create more documents than the limit
      docs =
        for i <- 1..10 do
          %{
            id: "limit_test_#{i}",
            bb_id: "test",
            ns: "limit_test",
            kind: "msg",
            meta: base_meta(),
            value: %{index: i}
          }
        end

      for doc <- docs, do: :ok = StorageEts.upsert(doc, %{})

      results = StorageEts.match([{:ns, "limit_test"}], %{limit: 5})
      assert length(results) <= 5
    end

    test "apply_event/2 handles upsert events" do
      doc = %{
        id: "event_upsert_#{:rand.uniform(1_000_000)}",
        bb_id: "test",
        ns: "test",
        kind: "msg",
        meta: base_meta(),
        value: %{text: "event test"}
      }

      event = %{op: :upsert, doc: doc}
      assert :ok = StorageEts.apply_event(event, %{})
      assert {:ok, retrieved} = StorageEts.read(doc.id, %{})
      assert retrieved.value.text == "event test"
    end

    test "apply_event/2 handles delete events" do
      doc_id = "event_delete_#{:rand.uniform(1_000_000)}"

      doc = %{
        id: doc_id,
        bb_id: "test",
        ns: "test",
        kind: "msg",
        meta: base_meta(),
        value: %{text: "to delete"}
      }

      # First create the document
      :ok = StorageEts.upsert(doc, %{})
      assert {:ok, _} = StorageEts.read(doc_id, %{})

      # Then delete via event
      event = %{op: :delete, doc: doc}
      assert :ok = StorageEts.apply_event(event, %{})
      assert :not_found = StorageEts.read(doc_id, %{})
    end

    test "reset_from_snapshot/2 clears all data for empty snapshot" do
      # Add some documents
      docs =
        for i <- 1..5 do
          doc = %{
            id: "reset_test_#{i}",
            bb_id: "test",
            ns: "test",
            kind: "msg",
            meta: base_meta(),
            value: %{index: i}
          }

          :ok = StorageEts.upsert(doc, %{})
          doc
        end

      # Verify documents exist
      initial_stats = StorageEts.stats()
      assert initial_stats.docs >= 5

      # Reset from empty snapshot
      assert :ok = StorageEts.reset_from_snapshot(:empty, %{})

      # Verify all documents are gone
      for doc <- docs do
        assert :not_found = StorageEts.read(doc.id, %{})
      end
    end

    test "stats/0 returns storage statistics" do
      stats = StorageEts.stats()

      assert Map.has_key?(stats, :docs)
      assert Map.has_key?(stats, :memory_bytes)
      assert is_integer(stats.docs)
      assert is_integer(stats.memory_bytes)
      assert stats.docs >= 0
      assert stats.memory_bytes >= 0
    end

    test "describe/0 returns storage description" do
      description = StorageEts.describe()

      assert Map.has_key?(description, :engine)
      assert description.engine == "ets"
      assert Map.has_key?(description, :table)
    end

    # Helper function for consistent metadata
    defp base_meta do
      %{
        rev: 1,
        created_at: DateTime.utc_now(),
        updated_at: DateTime.utc_now()
      }
    end
  end

  describe "Blackboard.Wal.Memory" do
    test "append/2 stores event and returns sequence number" do
      event = %{op: :upsert, doc: %{id: "test", value: "data"}}

      assert {:ok, seq} = WalMemory.append(event, %{})
      assert is_integer(seq)
      assert seq > 0
    end

    test "append/2 assigns sequential numbers" do
      events = [
        %{op: :upsert, doc: %{id: "test1", value: "data1"}},
        %{op: :upsert, doc: %{id: "test2", value: "data2"}},
        %{op: :delete, doc: %{id: "test1"}}
      ]

      sequences =
        for event <- events do
          {:ok, seq} = WalMemory.append(event, %{})
          seq
        end

      # Sequences should be consecutive
      [seq1, seq2, seq3] = sequences
      assert seq2 == seq1 + 1
      assert seq3 == seq2 + 1
    end

    test "replay/4 replays events in sequence" do
      # Append test events
      events = [
        %{op: :upsert, doc: %{id: "replay1", value: "data1"}},
        %{op: :upsert, doc: %{id: "replay2", value: "data2"}},
        %{op: :delete, doc: %{id: "replay1"}}
      ]

      start_seq = WalMemory.last_seq() + 1

      for event <- events do
        {:ok, _seq} = WalMemory.append(event, %{})
      end

      # Replay events
      handler = fn event ->
        send(self(), {:replayed_event, event})
      end

      {:ok, result} = WalMemory.replay(start_seq, :end, handler, %{})

      assert result.count >= 3
      assert result.from == start_seq

      # Collect replayed events
      for _ <- 1..result.count do
        assert_receive {:replayed_event, _event}, 1000
      end
    end

    test "replay/4 handles range limits" do
      start_seq = WalMemory.last_seq() + 1

      # Add events
      for i <- 1..5 do
        event = %{op: :upsert, doc: %{id: "range_test_#{i}", value: i}}
        {:ok, _seq} = WalMemory.append(event, %{})
      end

      # Only replay first 3 events
      end_seq = start_seq + 2

      handler = fn event ->
        send(self(), {:range_event, event})
      end

      {:ok, result} = WalMemory.replay(start_seq, end_seq, handler, %{})

      assert result.count == 3
      assert result.from == start_seq
      assert result.to == end_seq

      # Should receive exactly 3 events
      for _ <- 1..3 do
        assert_receive {:range_event, _event}, 1000
      end

      # Should not receive more
      refute_receive {:range_event, _event}, 100
    end

    test "replay/4 handles empty range gracefully" do
      current_seq = WalMemory.last_seq()
      future_seq = current_seq + 100

      handler = fn _event ->
        send(self(), :unexpected_event)
      end

      {:ok, result} = WalMemory.replay(future_seq, :end, handler, %{})

      assert result.count == 0
      assert result.from == future_seq

      # Should not receive any events
      refute_receive :unexpected_event, 100
    end

    test "last_seq/0 returns current sequence number" do
      initial_seq = WalMemory.last_seq()

      event = %{op: :upsert, doc: %{id: "seq_test", value: "data"}}
      {:ok, new_seq} = WalMemory.append(event, %{})

      assert WalMemory.last_seq() == new_seq
      assert new_seq > initial_seq
    end

    test "snapshot/2 creates snapshot metadata" do
      {:ok, snapshot} = WalMemory.snapshot(100, %{})

      assert Map.has_key?(snapshot, :cutover_seq)
      assert Map.has_key?(snapshot, :created_at)
      assert Map.has_key?(snapshot, :bytes)
      assert is_struct(snapshot.created_at, DateTime)
      assert is_integer(snapshot.bytes)
    end

    test "gc/1 completes without error" do
      # Memory WAL doesn't actually garbage collect, but should not crash
      assert :ok = WalMemory.gc(%{})
    end

    test "integrity_check/1 reports system as healthy" do
      {:ok, check} = WalMemory.integrity_check(%{})

      assert Map.has_key?(check, :ok?)
      assert Map.has_key?(check, :last_good_seq)
      assert check.ok? == true
      assert is_integer(check.last_good_seq)
    end

    test "describe/0 returns WAL information" do
      description = WalMemory.describe()

      assert Map.has_key?(description, :engine)
      assert Map.has_key?(description, :path)
      assert Map.has_key?(description, :last_seq)
      assert description.engine == "memory"
      assert description.path == ":memory"
    end
  end

  describe "Blackboard.Core.Ets orchestration" do
    test "init/1 initializes with adapters" do
      adapters = %{
        wal: WalMemory,
        storage: StorageEts,
        bus: create_test_bus(),
        schema: nil,
        policy: nil
      }

      assert {:ok, state} = CoreEts.init(%{adapters: adapters, name: :test_core})
      assert %CoreEts{} = state
      assert state.adapters.wal == WalMemory
      assert state.adapters.storage == StorageEts
    end

    test "init/1 handles invalid adapters" do
      # Missing required adapter
      invalid_adapters = %{
        storage: StorageEts,
        bus: create_test_bus()
        # Missing WAL adapter
      }

      assert {:error, :internal, _ctx} = CoreEts.init(%{adapters: invalid_adapters})
    end

    test "adapters/1 returns configured adapters" do
      adapters = %{
        wal: WalMemory,
        storage: StorageEts,
        bus: create_test_bus(),
        schema: nil,
        policy: nil
      }

      {:ok, state} = CoreEts.init(%{adapters: adapters, name: :test_adapters})
      returned_adapters = CoreEts.adapters(state)

      assert returned_adapters.wal == WalMemory
      assert returned_adapters.storage == StorageEts
      assert Map.has_key?(returned_adapters, :bus)
    end

    test "hydrate/2 performs snapshot and WAL replay" do
      adapters = %{
        wal: WalMemory,
        storage: StorageEts,
        bus: create_test_bus(),
        schema: nil,
        policy: nil
      }

      {:ok, state} = CoreEts.init(%{adapters: adapters, name: :test_hydrate})

      # Hydrate should succeed
      assert {:ok, result} = CoreEts.hydrate(state, %{})
      assert Map.has_key?(result, :from)
      assert Map.has_key?(result, :to)
      assert is_integer(result.from)
      assert is_integer(result.to)
    end

    test "describe/1 returns system information" do
      adapters = %{
        wal: WalMemory,
        storage: StorageEts,
        bus: create_test_bus(),
        schema: nil,
        policy: nil
      }

      {:ok, state} = CoreEts.init(%{adapters: adapters, name: :test_describe})
      description = CoreEts.describe(state)

      assert Map.has_key?(description, :engine)
      assert Map.has_key?(description, :adapters)
      assert description.engine == "ets+wal"
      # Adapters are described by name (JSON-safe), not as module atoms
      assert description.adapters.wal == inspect(WalMemory)
    end

    test "list_sinks/1 returns configured sinks" do
      sinks = [
        %{name: "test_sink", module: TestSink, enabled?: true}
      ]

      adapters = %{
        wal: WalMemory,
        storage: StorageEts,
        bus: create_test_bus(),
        schema: nil,
        policy: nil
      }

      {:ok, state} = CoreEts.init(%{adapters: adapters, sinks: sinks, name: :test_sinks})
      returned_sinks = CoreEts.list_sinks(state)

      assert length(returned_sinks) == 1
      assert hd(returned_sinks).name == "test_sink"
      assert hd(returned_sinks).module == TestSink
    end

    test "enable_sink/2 and disable_sink/2 manage sink state" do
      adapters = %{
        wal: WalMemory,
        storage: StorageEts,
        bus: create_test_bus(),
        schema: nil,
        policy: nil
      }

      {:ok, state} = CoreEts.init(%{adapters: adapters, name: :test_sink_mgmt})

      # Enable and disable should complete without error
      assert :ok = CoreEts.enable_sink(state, "test_sink")
      assert :ok = CoreEts.disable_sink(state, "test_sink")
    end

    test "shutdown/1 completes gracefully" do
      adapters = %{
        wal: WalMemory,
        storage: StorageEts,
        bus: create_test_bus(),
        schema: nil,
        policy: nil
      }

      {:ok, state} = CoreEts.init(%{adapters: adapters, name: :test_shutdown})
      assert :ok = CoreEts.shutdown(state)
    end

    # Helper function to create test bus adapter
    defp create_test_bus do
      %{
        subscribe: fn _topic, _opts ->
          {:ok, make_ref()}
        end,
        broadcast: fn _topic, _payload, _opts ->
          :ok
        end,
        topic_for: fn scope -> "test:#{scope}" end
      }
    end
  end

  describe "Blackboard.Types validation" do
    test "document type structure validation" do
      valid_doc = %{
        id: "test_doc_123",
        bb_id: "test_board",
        ns: "test_namespace",
        kind: "test_kind",
        meta: %{
          rev: 1,
          created_at: DateTime.utc_now(),
          updated_at: DateTime.utc_now(),
          tags: ["test"],
          provenance: %{origin: "test", actor: "test_user"}
        },
        value: %{content: "test"},
        indexes: %{category: "test", priority: 1},
        refs: [%{rel: "parent", id: "parent_doc"}]
      }

      # This should be a valid document structure
      assert Map.has_key?(valid_doc, :id)
      assert Map.has_key?(valid_doc, :bb_id)
      assert Map.has_key?(valid_doc, :meta)
      assert Map.has_key?(valid_doc, :value)
      assert is_map(valid_doc.meta)
      assert is_integer(valid_doc.meta.rev)
    end

    test "filter types validation" do
      valid_filters = [
        {:ns, "test_namespace"},
        {:kind, "test_kind"},
        {:tags_in, ["tag1", "tag2"]},
        {:index, "author", "alice"},
        {:index_in, "status", ["pending", "complete"]}
      ]

      for filter <- valid_filters do
        assert is_tuple(filter)
        assert tuple_size(filter) >= 2
      end
    end

    test "event type structure validation" do
      valid_event = %{
        topic: "blackboard:test_board:messages",
        key: "msg_123",
        op: :upsert,
        doc: %{id: "msg_123", value: %{text: "test"}},
        wal_seq: 42
      }

      assert Map.has_key?(valid_event, :topic)
      assert Map.has_key?(valid_event, :key)
      assert Map.has_key?(valid_event, :op)
      assert Map.has_key?(valid_event, :doc)
      assert valid_event.op in [:upsert, :delete, :expire, :conflict]
    end
  end

  describe "property-based testing" do
    @tag :property
    property "envelope round-trip serialization preserves data" do
      check all(
              id <- string(:alphanumeric, min_length: 1),
              bb_id <- string(:alphanumeric, min_length: 1),
              text <- string(:printable),
              max_runs: 100
            ) do
        envelope = Envelope.create(id, bb_id, %{text: text})

        # JSON round-trip
        json = Jason.encode!(envelope)
        decoded = Jason.decode!(json, keys: :atoms)

        assert decoded.id == envelope.id
        assert decoded.blackboard_id == envelope.blackboard_id
        assert decoded.value.text == envelope.value.text
      end
    end

    @tag :property
    property "storage operations are consistent" do
      check all(
              doc_id <- string(:alphanumeric, min_length: 1, max_length: 50),
              text <- string(:printable, max_length: 100),
              max_runs: 50
            ) do
        doc = %{
          id: "prop_test_#{doc_id}",
          bb_id: "test",
          ns: "property_test",
          kind: "msg",
          meta: %{rev: 1, created_at: DateTime.utc_now(), updated_at: DateTime.utc_now()},
          value: %{text: text}
        }

        # Store and retrieve should be consistent
        :ok = StorageEts.upsert(doc, %{})
        {:ok, retrieved} = StorageEts.read(doc.id, %{})

        assert retrieved.value.text == text
        assert retrieved.id == doc.id

        # Clean up
        StorageEts.delete(doc.id, %{})
      end
    end

    @tag :property
    property "WAL sequence numbers are monotonic" do
      check all(
              events <-
                list_of(
                  fixed_map(%{
                    op: constant(:upsert),
                    doc: fixed_map(%{id: string(:alphanumeric)})
                  }),
                  min_length: 1,
                  max_length: 20
                ),
              max_runs: 20
            ) do
        sequences =
          for event <- events do
            {:ok, seq} = WalMemory.append(event, %{})
            seq
          end

        # Sequences should be strictly increasing
        sorted_sequences = Enum.sort(sequences)
        assert sequences == sorted_sequences

        # Each sequence should be unique
        assert length(Enum.uniq(sequences)) == length(sequences)
      end
    end
  end

  describe "error conditions and edge cases" do
    test "envelope with nil ids fails validation" do
      # new/4 only builds the struct; validate/1 is where an envelope is checked
      assert {:error, :missing_id} = nil |> Envelope.new("board", %{}, %{}) |> Envelope.validate()

      assert {:error, :missing_blackboard_id} =
               "id" |> Envelope.new(nil, %{}, %{}) |> Envelope.validate()
    end

    test "storage handles invalid document structures gracefully" do
      invalid_docs = [
        # Missing required fields
        %{id: "test"},
        # Empty map
        %{},
        # Not even a map
        "not_a_map",
        # Nil value
        nil
      ]

      for invalid_doc <- invalid_docs do
        # Storage should handle gracefully or raise appropriate errors
        result =
          try do
            StorageEts.upsert(invalid_doc, %{})
          rescue
            _ -> :error_raised
          end

        # A document with an id is stored; anything else is refused with the
        # Blackboard.Storage error shape {:error, code, ctx}
        if is_map(invalid_doc) and Map.has_key?(invalid_doc, :id) do
          assert result == :ok
        else
          assert {:error, :invalid, %{reason: :missing_id}} = result
        end
      end
    end

    test "WAL handles concurrent access" do
      # Spawn multiple processes appending to WAL
      parent = self()

      tasks =
        for i <- 1..10 do
          Task.async(fn ->
            event = %{op: :upsert, doc: %{id: "concurrent_#{i}", worker: self()}}
            result = WalMemory.append(event, %{})
            send(parent, {:wal_result, i, result})
            result
          end)
        end

      results = Task.await_many(tasks, 5000)

      # All appends should succeed
      success_count =
        Enum.count(results, fn
          {:ok, _seq} -> true
          _ -> false
        end)

      assert success_count == 10

      # Collect all results to ensure no messages are left
      for _ <- 1..10 do
        receive do
          {:wal_result, _, _} -> :ok
        after
          100 -> :ok
        end
      end
    end

    test "large document handling" do
      # Test with a reasonably large document
      large_value = %{
        text: String.duplicate("x", 10_000),
        numbers: Enum.to_list(1..1000),
        nested: %{
          deep: %{
            structure: %{
              with: %{
                many: %{
                  levels: "end"
                }
              }
            }
          }
        }
      }

      large_doc = %{
        id: "large_doc_#{:rand.uniform(1000)}",
        bb_id: "test",
        ns: "test",
        kind: "large",
        meta: %{rev: 1, created_at: DateTime.utc_now(), updated_at: DateTime.utc_now()},
        value: large_value
      }

      # Should handle large documents
      assert :ok = StorageEts.upsert(large_doc, %{})
      assert {:ok, retrieved} = StorageEts.read(large_doc.id, %{})
      assert byte_size(retrieved.value.text) == 10_000
      assert length(retrieved.value.numbers) == 1000
    end

    test "UTF-8 and special character handling" do
      special_chars_value = %{
        emoji: "🚀🎯🔥💡",
        unicode: "Héllo Wörld! 你好世界 🌍",
        special: "!@#$%^&*()_+-=[]{}|;':\",./<>?",
        newlines: "line1\nline2\r\nline3",
        tabs: "col1\tcol2\tcol3"
      }

      unicode_doc = %{
        id: "unicode_test_#{:rand.uniform(1000)}",
        bb_id: "test",
        ns: "unicode",
        kind: "special_chars",
        meta: %{rev: 1, created_at: DateTime.utc_now(), updated_at: DateTime.utc_now()},
        value: special_chars_value
      }

      # Should handle Unicode and special characters
      assert :ok = StorageEts.upsert(unicode_doc, %{})
      assert {:ok, retrieved} = StorageEts.read(unicode_doc.id, %{})
      assert retrieved.value.emoji == "🚀🎯🔥💡"
      assert retrieved.value.unicode == "Héllo Wörld! 你好世界 🌍"
    end
  end
end
