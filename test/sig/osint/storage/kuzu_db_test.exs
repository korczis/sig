defmodule Sig.OSINT.Storage.KuzuDBTest do
  @moduledoc """
  Tests for `Sig.OSINT.Storage.KuzuDB`. No KuzuDB client exists, so the queries run through
  `Sig.KuzuExecutorStub`, which records them and returns prepared rows. The executor is
  global configuration, so these tests run synchronously.
  """

  use ExUnit.Case, async: false

  alias Sig.OSINT.Storage.KuzuDB

  # The debug messages are built too, and captured
  @moduletag :capture_log

  setup do
    Sig.KuzuExecutorStub.install()
    Logger.put_module_level(KuzuDB, :debug)
    on_exit(fn -> Logger.delete_module_level(KuzuDB) end)
  end

  defp rows(rows), do: Process.put(:kuzu_rows, rows)

  test "without an executor every query succeeds with no rows" do
    # Sig.KuzuExecutorStub.install/0 restores the configuration on exit
    Application.put_env(:sig, KuzuDB, [])

    assert {:ok, []} = KuzuDB.get_related_entities("12345678")
    refute_received {:cypher, _query, _params}
  end

  test "initialize/0 creates the database directory and the schema" do
    assert :ok = KuzuDB.initialize()

    assert_received {:cypher, "CREATE NODE LABEL Organization" <> _, _}
    assert_received {:cypher, "CREATE NODE LABEL Person" <> _, _}
    assert File.dir?(Path.join(System.tmp_dir!(), "sig_kuzu_db_test"))
  end

  describe "store_entity/3" do
    test "merges an organization node with its properties" do
      assert {:ok, "12345678"} =
               KuzuDB.store_entity("12345678", %{ico: "12345678", name: "Example s.r.o."})

      assert_received {:cypher, query, %{id: "12345678", properties: properties}}
      assert query =~ "MERGE (n:Organization {id: $id})"
      assert properties.name == "Example s.r.o."
      assert properties.type == "company"
    end

    test "merges a person node" do
      assert {:ok, "p1"} = KuzuDB.store_entity("p1", %{first_name: "Jan", last_name: "Novák"})

      assert_received {:cypher, query, %{properties: %{last_name: "Novák"}}}
      assert query =~ "MERGE (n:Person"
    end

    test "returns the error when the entity cannot be prepared" do
      assert {:error, %BadMapError{}} = KuzuDB.store_entity("x", nil)
    end
  end

  describe "store_relationship/4" do
    test "maps each relationship type to its edge type and properties" do
      expectations = [
        {%{type: :ownership, percentage: 60}, "OWNS", :percentage},
        {%{type: :management, role: "CEO"}, "MANAGES", :role},
        {%{type: :member, role: "member"}, "MEMBER_OF", :role},
        {%{type: :partner, subtype: "joint venture"}, "PARTNERS_WITH", :partnership_type},
        {%{type: :family, subtype: "sibling"}, "FAMILY_RELATION", :relation_type},
        {%{type: :transaction, amount: 10, currency: "CZK"}, "TRANSACTS_WITH", :amount},
        {%{type: :subsidiary}, "SUBSIDIARY_OF", :subtype},
        {%{type: :parent}, "SUBSIDIARY_OF", :subtype},
        {%{}, "RELATED_TO", :subtype}
      ]

      for {relationship, edge_type, property} <- expectations do
        assert {:ok, id} = KuzuDB.store_relationship("1", "2", relationship)
        assert id == "1_2_#{edge_type}"

        assert_received {:cypher, query, %{source_id: "1", target_id: "2", properties: props}}
        assert query =~ "MERGE (source)-[r:#{edge_type}]->(target)"
        assert Map.has_key?(props, property)
      end
    end

    test "returns the error when the relationship cannot be prepared" do
      assert {:error, %BadMapError{}} = KuzuDB.store_relationship("1", "2", nil)
    end
  end

  describe "get_entity/2" do
    test "returns the first row with a node" do
      rows([%{"count" => 1}, %{"n" => %{"id" => "1", "name" => "Example", created_at: :x}}])

      assert {:ok, %{id: "1", name: "Example"} = entity} = KuzuDB.get_entity("1")
      refute Map.has_key?(entity, :created_at)
      assert_received {:cypher, _query, %{id: "1"}}
    end

    test "returns :not_found without a node" do
      assert {:error, :not_found} = KuzuDB.get_entity("1")
    end
  end

  describe "search/2" do
    test "filters by every supported field and returns the nodes" do
      rows([%{"n" => %{"id" => "1"}}, %{"other" => 2}])

      query = %{name: "Ex", id: "1", ico: "123", type: :company, provider_id: "ares", x: 1}
      assert {:ok, [%{id: "1"}]} = KuzuDB.search(query, limit: 5, offset: 10)

      assert_received {:cypher, cypher, params}
      assert cypher =~ "n.name CONTAINS $name"
      assert cypher =~ "SKIP 10"
      assert cypher =~ "LIMIT 5"
      assert params == %{name: "Ex", id: "1", ico: "123", type: "company", provider_id: "ares"}
    end

    test "matches every node without filters" do
      assert {:ok, []} = KuzuDB.search(%{})

      assert_received {:cypher, cypher, %{}}
      refute cypher =~ "WHERE"
    end
  end

  describe "get_related_entities/2" do
    test "merges each target with its relationship" do
      rows([
        %{
          "target" => %{
            "id" => "2",
            "name" => "Subsidiary",
            "address" => %{"city" => "Praha"},
            "tags" => [%{"name" => "listed"}, "audited"]
          },
          "r" => %{
            :type => "SUBSIDIARY_OF",
            "subtype" => "full",
            "percentage" => 100,
            "valid_from" => nil,
            "valid_to" => nil
          }
        }
      ])

      assert {:ok, [related]} = KuzuDB.get_related_entities("1")
      assert related.id == "2"
      assert related.relationship == :subsidiary
      assert related.relationship_subtype == "full"
      assert related.relationship_percentage == 100
      assert related.address == %{city: "Praha"}
      assert related.tags == [%{name: "listed"}, "audited"]
    end

    test "builds the pattern from types, depth and direction" do
      for {direction, pattern} <- [
            outgoing: "-[r:OWNS|:MANAGES*1..3]->",
            incoming: "<-[r:OWNS|:MANAGES*1..3]-",
            both: "-[r:OWNS|:MANAGES*1..3]-"
          ] do
        assert {:ok, []} =
                 KuzuDB.get_related_entities("1",
                   relationship_types: [:ownership, :management],
                   max_depth: 3,
                   direction: direction
                 )

        assert_received {:cypher, cypher, %{id: "1"}}
        assert cypher =~ "(source {id: $id})#{pattern}(target)"
      end

      assert {:ok, []} = KuzuDB.get_related_entities("1", limit: 7)
      assert_received {:cypher, cypher, _}
      assert cypher =~ "-[r]-"
      assert cypher =~ "LIMIT 7"
    end
  end

  describe "deletes" do
    test "delete_entity/2 detaches and deletes the node" do
      assert :ok = KuzuDB.delete_entity("1")
      assert_received {:cypher, query, %{id: "1"}}
      assert query =~ "DETACH DELETE n"
    end

    test "delete_relationship/4 deletes the edge of the type" do
      assert :ok = KuzuDB.delete_relationship("1", "2", :ownership)
      assert_received {:cypher, query, %{source_id: "1", target_id: "2"}}
      assert query =~ "[r:OWNS]"
    end
  end

  describe "find_shortest_path/3" do
    test "returns the path as nodes and relationships" do
      path = %{
        nodes: [%{"id" => "1"}, %{"id" => "2"}],
        relationships: [%{:type => "OWNS", "percentage" => 50}]
      }

      rows([%{"other" => 1}, %{"path" => path}])

      assert {:ok, elements} =
               KuzuDB.find_shortest_path("1", "2", relationship_types: [:ownership])

      assert %{id: "1"} in elements
      assert %{type: :ownership, percentage: 50} in elements

      assert_received {:cypher, cypher, %{source_id: "1", target_id: "2"}}
      assert cypher =~ "[r:OWNS*..4]"
    end

    test "returns :no_path_found without a path" do
      assert {:error, :no_path_found} = KuzuDB.find_shortest_path("1", "2", max_depth: 2)
      assert_received {:cypher, cypher, _}
      assert cypher =~ "[r*..2]"
    end
  end

  describe "event handlers" do
    test "store and delete entities and relationships" do
      assert :ok = KuzuDB.handle_entity_stored(%{entity_id: "1", entity: %{ico: "1"}})
      assert :ok = KuzuDB.handle_entity_deleted(%{entity_id: "1"})

      assert :ok =
               KuzuDB.handle_relationship_stored(%{
                 source_id: "1",
                 target_id: "2",
                 relationship: %{type: :ownership}
               })

      assert :ok =
               KuzuDB.handle_relationship_deleted(%{
                 source_id: "1",
                 target_id: "2",
                 relationship_type: :ownership
               })
    end

    test "return the storage error" do
      assert {:error, _} = KuzuDB.handle_entity_stored(%{entity_id: "1", entity: nil})

      assert {:error, _} =
               KuzuDB.handle_relationship_stored(%{
                 source_id: "1",
                 target_id: "2",
                 relationship: nil
               })
    end
  end
end
