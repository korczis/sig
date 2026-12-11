defmodule Sig.OSINT.StorageTest do
  @moduledoc """
  Tests for `Sig.OSINT.Storage`, the facade over PostgreSQL (primary), MeiliSearch (text
  search) and KuzuDB (graph). PostgreSQL runs in the SQL sandbox, MeiliSearch is a
  `Req.Test` stub and KuzuDB runs through `Sig.KuzuExecutorStub`. That executor is global
  configuration, so these tests run synchronously.
  """

  use Sig.DataCase, async: false

  alias Sig.OSINT.Storage
  alias Sig.OSINT.Storage.MeiliSearch

  @moduletag :capture_log

  @company %{ico: "12345678", name: "Test Company s.r.o.", legal_form: "s.r.o."}

  @related [
    %{
      "target" => %{"id" => "2", "name" => "Subsidiary"},
      "r" => %{
        :type => "SUBSIDIARY_OF",
        "subtype" => nil,
        "percentage" => 100,
        "valid_from" => nil,
        "valid_to" => nil
      }
    }
  ]

  setup do
    Sig.KuzuExecutorStub.install()
    meili(fn conn, _method -> Req.Test.json(conn, %{"taskUid" => 1}) end)
    :ok
  end

  # Answers MeiliSearch requests with `fun.(conn, method)` and reports them to the test
  defp meili(fun) do
    test_pid = self()

    Req.Test.stub(MeiliSearch, fn conn ->
      send(test_pid, {:meili, conn.method, conn.request_path})
      fun.(conn, conn.method)
    end)
  end

  defp meili_status(conn, status, body),
    do: conn |> Plug.Conn.put_status(status) |> Req.Test.json(body)

  defp kuzu_rows(rows), do: Process.put(:kuzu_rows, rows)

  defp store_company(_context) do
    {:ok, _} = Storage.store_entity("ares", @company, sync: false)
    :ok
  end

  describe "store_entity/3" do
    test "stores in PostgreSQL and indexes the entity in MeiliSearch" do
      assert {:ok, "12345678"} = Storage.store_entity("ares", @company)

      assert {:ok, %{name: "Test Company s.r.o."}} = Storage.get_entity("12345678")
      assert_receive {:meili, "POST", "/indexes/osint_entities/documents"}
    end

    test "skips the secondary databases with sync: false" do
      assert {:ok, "12345678"} = Storage.store_entity("ares", @company, sync: false)

      refute_receive {:meili, _, _}, 100
    end

    test "returns the PostgreSQL error" do
      assert {:error, "Entity must have an :id or :ico field"} =
               Storage.store_entity("ares", %{name: "Nameless"})
    end
  end

  describe "get_entity/2" do
    setup :store_company

    test "reads PostgreSQL by default and on request" do
      assert {:ok, %{id: "12345678"}} = Storage.get_entity("12345678")
      assert {:ok, %{id: "12345678"}} = Storage.get_entity("12345678", source: :postgres)
    end

    test "reads MeiliSearch on request and falls back to PostgreSQL" do
      meili(fn conn, "GET" -> Req.Test.json(conn, %{"id" => "12345678", "name" => "Indexed"}) end)
      assert {:ok, %{name: "Indexed"}} = Storage.get_entity("12345678", source: :meilisearch)

      meili(fn conn, "GET" -> meili_status(conn, 404, %{"message" => "not found"}) end)

      assert {:ok, %{name: "Test Company s.r.o."}} =
               Storage.get_entity("12345678", source: :meilisearch)
    end

    test "reads KuzuDB on request and falls back to PostgreSQL" do
      kuzu_rows([%{"n" => %{"id" => "12345678", "name" => "Graph node"}}])
      assert {:ok, %{name: "Graph node"}} = Storage.get_entity("12345678", source: :kuzudb)

      kuzu_rows([])

      assert {:ok, %{name: "Test Company s.r.o."}} =
               Storage.get_entity("12345678", source: :kuzudb)
    end
  end

  describe "search/2" do
    setup :store_company

    test "sends text searches to MeiliSearch and falls back to PostgreSQL" do
      meili(fn conn, "POST" -> Req.Test.json(conn, %{"hits" => [%{"id" => "1"}]}) end)
      assert {:ok, [%{id: "1"}]} = Storage.search(%{name: "Test"})

      meili(fn conn, "POST" -> Req.Test.transport_error(conn, :econnrefused) end)
      assert {:ok, [%{id: "12345678"}]} = Storage.search(%{name: "Test"})
    end

    test "sends relationship searches to KuzuDB and falls back to PostgreSQL" do
      kuzu_rows([%{"n" => %{"id" => "2", "name" => "Related"}}])
      assert {:ok, [%{id: "2"}]} = Storage.search(%{related_to: "12345678"})
      assert_received {:cypher, _query, _params}

      kuzu_rows([%{"n" => :not_a_node}])
      assert {:ok, [_ | _]} = Storage.search(%{relationship: :ownership})
    end

    test "sends identifier and other searches to PostgreSQL" do
      assert {:ok, [%{id: "12345678"}]} = Storage.search(%{ico: "12345678"})
      assert {:ok, [_ | _]} = Storage.search(%{legal_form: "s.r.o."})
      assert {:ok, [%{id: "12345678"}]} = Storage.search(%{name: "Test"}, source: :postgres)
    end
  end

  describe "get_related_entities/2" do
    setup :store_company

    test "reads KuzuDB by default and on request" do
      kuzu_rows(@related)

      assert {:ok, [%{id: "2", relationship: :subsidiary}]} =
               Storage.get_related_entities("12345678")

      assert {:ok, [%{id: "2"}]} = Storage.get_related_entities("12345678", source: :kuzudb)
    end

    test "falls back to PostgreSQL when KuzuDB fails" do
      kuzu_rows([%{"target" => :not_a_node, "r" => nil}])

      assert {:ok, []} = Storage.get_related_entities("12345678")
      assert {:ok, []} = Storage.get_related_entities("12345678", source: :kuzudb)
      assert {:ok, []} = Storage.get_related_entities("12345678", source: :postgres)
    end
  end

  describe "synchronize_entity/2" do
    test "indexes a stored entity again" do
      {:ok, _} = Storage.store_entity("ares", @company, sync: false)

      assert :ok = Storage.synchronize_entity("12345678")
      assert_receive {:meili, "POST", "/indexes/osint_entities/documents"}
    end

    test "returns the error for an unknown entity" do
      assert {:error, :not_found} = Storage.synchronize_entity("00000000")
    end
  end
end
