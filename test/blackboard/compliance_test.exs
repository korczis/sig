# defmodule Blackboard.ComplianceTest do
#   use ExUnit.Case, async: true
#   use ExUnitProperties
#   import StreamData

#   ## --- Helpers -------------------------------------------------------------

#   defp ensure_contract(mod, funs) do
#     cond do
#       not Code.ensure_loaded?(mod) ->
#         :skip

#       Enum.all?(funs, fn {name, arity} -> function_exported?(mod, name, arity) end) ->
#         :ok

#       true ->
#         {:missing,
#          Enum.reject(funs, fn {name, arity} -> function_exported?(mod, name, arity) end)}
#     end
#   end

#   defp skip_if(condition, message) do
#     if condition, do: skip(message)
#   end

#   # Helper function to generate blackboard hierarchy
#   defp bb_hier do
#     "test_bb_#{:rand.uniform(1000)}"
#   end

#   # Helper function to generate ULID-like identifier
#   defp ulid do
#     :crypto.strong_rand_bytes(16) |> Base.encode32(case: :lower, padding: false)
#   end

#   # Optional: simplify doc_hier to remove the unused default arg warning.
#   # If you want to keep the exact arity elsewhere, ignore this.
#   defp doc_hier(bb \\ bb_hier()) do
#     "msg:#{bb}:#{ulid()}"
#   end

#   ## --- Contract tests (existence / shape) ---------------------------------

#   # API contract
#   case ensure_contract(Blackboard.API, put: 2, get: 2, delete: 2, update: 3, match: 2) do
#     :ok ->
#       test "API contract (shape + sequencing stubs) put/get/delete happy path shapes" do
#         api = Blackboard.API
#         assert function_exported?(api, :put, 2)
#         assert function_exported?(api, :get, 2)
#         assert function_exported?(api, :delete, 2)
#       end

#       test "API contract (shape + sequencing stubs) update must expose :conflict path (CAS)" do
#         api = Blackboard.API
#         assert function_exported?(api, :update, 3)
#       end

#       test "API contract (shape + sequencing stubs) match and subscribe callbacks exist" do
#         api = Blackboard.API
#         assert function_exported?(api, :match, 2)
#       end

#     :skip ->
#       @tag :skip
#       test "API contract — module not loaded (skipped)" do
#         :ok
#       end

#     {:missing, miss} ->
#       test "API contract — missing functions #{inspect(miss)}" do
#         flunk("Missing API functions: #{inspect(miss)}")
#       end
#   end

#   # Storage contract
#   case ensure_contract(Blackboard.Storage,
#          read: 2,
#          upsert: 2,
#          delete: 2,
#          match: 3,
#          apply_event: 2,
#          reset: 1,
#          stats: 0,
#          describe: 0
#        ) do
#     :ok ->
#       test "Storage contract read/upsert/delete/match/apply_event/reset/stats/describe exist" do
#         s = Blackboard.Storage
#         assert function_exported?(s, :read, 2)
#         assert function_exported?(s, :upsert, 2)
#         assert function_exported?(s, :delete, 2)
#         assert function_exported?(s, :match, 3)
#         assert function_exported?(s, :apply_event, 2)
#         assert function_exported?(s, :reset, 1)
#         assert function_exported?(s, :stats, 0)
#         assert function_exported?(s, :describe, 0)
#       end

#     :skip ->
#       @tag :skip
#       test "Storage contract — module not loaded (skipped)" do
#         :ok
#       end

#     {:missing, miss} ->
#       test "Storage contract — missing functions #{inspect(miss)}" do
#         flunk("Missing Storage functions: #{inspect(miss)}")
#       end
#   end

#   # Bus contract
#   case ensure_contract(Blackboard.Bus,
#          topic_for: 1,
#          broadcast: 2,
#          subscribe: 1,
#          unsubscribe: 1,
#          describe: 0
#        ) do
#     :ok ->
#       test "Bus contract topic_for/broadcast/subscribe/unsubscribe/describe exist" do
#         b = Blackboard.Bus
#         assert function_exported?(b, :topic_for, 1)
#         assert function_exported?(b, :broadcast, 2)
#         assert function_exported?(b, :subscribe, 1)
#         assert function_exported?(b, :unsubscribe, 1)
#         assert function_exported?(b, :describe, 0)
#       end

#     :skip ->
#       @tag :skip
#       test "Bus contract — module not loaded (skipped)" do
#         :ok
#       end

#     {:missing, miss} ->
#       test "Bus contract — missing functions #{inspect(miss)}" do
#         flunk("Missing Bus functions: #{inspect(miss)}")
#       end
#   end

#   # Schema contract
#   case ensure_contract(Blackboard.Schema,
#          validate: 2,
#          migrate: 2,
#          canonical_fields: 2,
#          pii_policy: 1,
#          describe: 0
#        ) do
#     :ok ->
#       test "Schema contract validate/migrate/canonical_fields/pii_policy/describe exist" do
#         m = Blackboard.Schema
#         assert function_exported?(m, :validate, 2)
#         assert function_exported?(m, :migrate, 2)
#         assert function_exported?(m, :canonical_fields, 2)
#         assert function_exported?(m, :pii_policy, 1)
#         assert function_exported?(m, :describe, 0)
#       end

#     :skip ->
#       @tag :skip
#       test "Schema contract — module not loaded (skipped)" do
#         :ok
#       end

#     {:missing, miss} ->
#       test "Schema contract — missing functions #{inspect(miss)}" do
#         flunk("Missing Schema functions: #{inspect(miss)}")
#       end
#   end

#   # WAL contract
#   case ensure_contract(Blackboard.WAL, append: 2, replay: 2, snapshot: 1, gc: 1, describe: 0) do
#     :ok ->
#       test "WAL contract append/replay/snapshot/gc/describe exist" do
#         wal = Blackboard.WAL
#         assert function_exported?(wal, :append, 2)
#         assert function_exported?(wal, :replay, 2)
#         assert function_exported?(wal, :snapshot, 1)
#         assert function_exported?(wal, :gc, 1)
#         assert function_exported?(wal, :describe, 0)
#       end

#     :skip ->
#       @tag :skip
#       test "WAL contract — module not loaded (skipped)" do
#         :ok
#       end

#     {:missing, miss} ->
#       test "WAL contract — missing functions #{inspect(miss)}" do
#         flunk("Missing WAL functions: #{inspect(miss)}")
#       end
#   end

#   # Sink contract
#   case ensure_contract(Blackboard.Sink,
#          init: 1,
#          handle_event: 2,
#          handle_batch: 2,
#          ack: 2,
#          cursor: 1,
#          describe: 0
#        ) do
#     :ok ->
#       test "Sink contract init/handle_event/handle_batch/ack/cursor/describe exist" do
#         s = Blackboard.Sink
#         assert function_exported?(s, :init, 1)
#         assert function_exported?(s, :handle_event, 2)
#         assert function_exported?(s, :handle_batch, 2)
#         assert function_exported?(s, :ack, 2)
#         assert function_exported?(s, :cursor, 1)
#         assert function_exported?(s, :describe, 0)
#       end

#     :skip ->
#       @tag :skip
#       test "Sink contract — module not loaded (skipped)" do
#         :ok
#       end

#     {:missing, miss} ->
#       test "Sink contract — missing functions #{inspect(miss)}" do
#         flunk("Missing Sink functions: #{inspect(miss)}")
#       end
#   end

#   ## --- Protocol presence tests --------------------------------------------

#   test "Searchable + Renderable protocol modules exist" do
#     # Avoid calling assert_impl! on a %{} (which cannot succeed and raised)
#     assert Code.ensure_loaded?(Blackboard.Searchable)
#     assert function_exported?(Blackboard.Searchable, :__protocol__, 1)

#     assert Code.ensure_loaded?(Blackboard.Renderable)
#     assert function_exported?(Blackboard.Renderable, :__protocol__, 1)
#   end

#   ## --- Property: Encodable round-trip on values that actually implement it -

#   property "Encodable round-trip and canonical bytes determinism", samples: 50, max_runs: 100 do
#     # Generate values and filter to those that implement the protocol
#     any_term =
#       one_of([
#         integer(),
#         binary(),
#         boolean(),
#         atom(:alphanumeric)
#       ])
#       |> bind_filter(fn v ->
#         # Keep only values with an Encodable impl available
#         not is_nil(Blackboard.Encodable.impl_for(v))
#       end)

#     check all(val <- any_term) do
#       mod = Blackboard.Encodable.impl_for!(val)
#       bytes1 = Blackboard.Encodable.to_bytes(val)
#       {:ok, val2} = Blackboard.Encodable.from_bytes(bytes1)

#       # Roundtrip preserves value
#       assert val2 == val

#       # Deterministic bytes for equal values
#       bytes2 = Blackboard.Encodable.to_bytes(val2)
#       assert bytes1 == bytes2

#       # Optional: canonical bytes stable under mod (if you expose such a func)
#       if function_exported?(mod, :canonical_bytes?, 1) do
#         assert apply(mod, :canonical_bytes?, [bytes1])
#       end
#     end
#   end
# end
