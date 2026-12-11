defmodule Sig.Storage.KuzuAdapterTest do
  # KuzuAdapter is registered under its module name; the database is simulated
  use ExUnit.Case, async: false

  alias Sig.Storage.KuzuAdapter

  @moduletag :capture_log

  setup do
    start_supervised!({KuzuAdapter, database_path: "simulated_test_db"})
    :ok
  end

  test "initializes the simulated connection and schema" do
    health = KuzuAdapter.get_system_health_metrics()

    assert health.connection_status == :healthy
    assert health.database_path == "simulated_test_db"
    assert health.schema_version == "schema_v1.0"
    assert health.transaction_log_size == 0
  end

  test "creates nodes and relationships" do
    assert {:ok, %{nodes_created: 1}} = KuzuAdapter.create_node("Agent", %{id: "a1"})

    assert {:ok, %{nodes_created: 1, relationships_created: 0}} =
             KuzuAdapter.create_relationship(%{id: "a1"}, %{id: "a2"}, "KNOWS", %{since: 2026})
  end

  test "runs MATCH queries and other statements" do
    assert {:ok, [%{"type" => "cognitive_agent"}]} =
             KuzuAdapter.query("MATCH (a:Agent) RETURN a", %{limit: 1})

    assert {:ok, %{query_executed: true}} = KuzuAdapter.query("RETURN 1")

    health = KuzuAdapter.get_system_health_metrics()
    assert health.total_queries >= 2
  end
end
