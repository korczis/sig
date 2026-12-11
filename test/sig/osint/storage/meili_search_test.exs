defmodule Sig.OSINT.Storage.MeiliSearchTest do
  @moduledoc """
  Tests for `Sig.OSINT.Storage.MeiliSearch` against a `Req.Test` stub of the MeiliSearch HTTP
  API (config/test.exs). The module logs at debug level here, so the log calls run too;
  that level is global, so these tests run synchronously.
  """

  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Sig.OSINT.Storage.MeiliSearch

  @embedding List.duplicate(0.1, 768)

  setup do
    Logger.put_module_level(MeiliSearch, :debug)
    on_exit(fn -> Logger.delete_module_level(MeiliSearch) end)
  end

  # Answers every request with `fun.(conn, body)` and reports the request to the test
  defp stub(fun) do
    test_pid = self()

    Req.Test.stub(MeiliSearch, fn conn ->
      {:ok, raw, conn} = Plug.Conn.read_body(conn)
      body = if raw == "", do: nil, else: Jason.decode!(raw)
      send(test_pid, {:meili, conn.method, conn.request_path, body})
      fun.(conn, body)
    end)
  end

  defp json(conn, status, body), do: conn |> Plug.Conn.put_status(status) |> Req.Test.json(body)

  defp hits(hits), do: stub(fn conn, _body -> json(conn, 200, %{"hits" => hits}) end)

  test "store_entity_with_embedding/3 refuses an embedding with a value that is not a number" do
    embedding = List.replace_at(@embedding, 5, "x")

    assert {:error, "Invalid embedding: every value must be a number"} =
             MeiliSearch.store_entity_with_embedding("ares", %{id: "1"}, embedding)
  end

  test "store_entity_with_embedding/3 indexes the entity with its embedding" do
    stub(fn conn, _body -> json(conn, 202, %{"taskUid" => 7}) end)

    capture_log(fn ->
      assert {:ok, "1"} =
               MeiliSearch.store_entity_with_embedding("ares", %{id: "1", ico: "1"}, @embedding)
    end)

    assert_received {:meili, "POST", "/indexes/osint_entities/documents", document}
    assert document["entity_type"] == "organization"
    assert document["provider"] == "ares"
    assert length(document["content_embedding"]) == 768
  end

  describe "semantic_search/2 and hybrid_search/3" do
    test "send the filter and keep hits above the threshold" do
      hits([
        %{"id" => "1", "name" => "Close", "_semanticScore" => 0.95},
        %{"id" => "2", "name" => "Far", "_semanticScore" => 0.2}
      ])

      capture_log(fn ->
        assert {:ok, [%{entity: %{name: "Close"}, similarity_score: 0.95}]} =
                 MeiliSearch.semantic_search(@embedding, provider: "ares", entity_type: "company")
      end)

      assert_received {:meili, "POST", "/indexes/osint_entities/search", %{"filter" => filter}}
      assert filter =~ ~s(provider = "ares")
      assert filter =~ ~s(entity_type = "company")
    end

    test "hybrid search fuses the scores with every strategy" do
      hits([
        %{
          "id" => "1",
          "_rankingScore" => 0.8,
          "_semanticScore" => 0.4,
          "_rankingScoreDetails" => %{"rank" => 1},
          "_semanticScoreDetails" => %{"rank" => 2}
        }
      ])

      expected = [
        weighted: 0.8 * 0.3 + 0.4 * 0.7,
        rrf: 1.0 / 61 + 1.0 / 62,
        linear_combination: (0.8 + 0.4) / 2,
        unknown: 0.8 * 0.3 + 0.4 * 0.7
      ]

      capture_log(fn ->
        for {strategy, score} <- expected do
          assert {:ok, [result]} =
                   MeiliSearch.hybrid_search("software", @embedding,
                     fusion_strategy: strategy,
                     provider: "ares"
                   )

          assert_in_delta result.composite_score, score, 1.0e-9
        end
      end)

      assert_received {:meili, "POST", _path, %{"q" => "software", "filter" => _}}
    end
  end

  describe "similarity_search/2" do
    defp reference_and_hits(reference, hits) do
      stub(fn
        %{method: "GET"} = conn, _body -> json(conn, 200, reference)
        conn, _body -> json(conn, 200, %{"hits" => hits})
      end)
    end

    test "searches with the reference embedding and leaves the reference out" do
      reference_and_hits(%{"id" => "ref", "content_embedding" => @embedding}, [
        %{"id" => "ref", "_semanticScore" => 1.0},
        %{"id" => "a", "_semanticScore" => 0.9},
        %{"id" => "b", "_semanticScore" => 0.8}
      ])

      capture_log(fn ->
        assert {:ok, [%{entity: %{id: "a"}}]} = MeiliSearch.similarity_search("ref", limit: 1)

        assert {:ok, [_, _, _]} =
                 MeiliSearch.similarity_search("ref", limit: 5, exclude_self: false)
      end)
    end

    test "returns the search error" do
      test_pid = self()

      Req.Test.stub(MeiliSearch, fn
        %{method: "GET"} = conn ->
          Req.Test.json(conn, %{"id" => "ref", "content_embedding" => @embedding})

        conn ->
          send(test_pid, :searched)
          Req.Test.transport_error(conn, :timeout)
      end)

      capture_log(fn ->
        assert {:error, %Req.TransportError{reason: :timeout}} =
                 MeiliSearch.similarity_search("ref")
      end)

      assert_received :searched
    end

    test "needs a reference with an embedding" do
      reference_and_hits(%{"id" => "ref"}, [])

      capture_log(fn ->
        assert {:error, "Reference entity ref has no embedding vector"} =
                 MeiliSearch.similarity_search("ref")
      end)
    end
  end

  describe "search/2" do
    test "searches entities, and documents for a document query" do
      hits([
        %{
          "id" => "1",
          "name" => "Example",
          "address" => %{"city" => "Praha"},
          "documents" => [%{"title" => "Report"}, "plain"],
          "field_this_application_does_not_know_#{System.unique_integer([:positive])}" => 1
        }
      ])

      capture_log(fn ->
        assert {:ok, [entity]} = MeiliSearch.search(%{q: "Example"}, limit: 5)
        assert entity.address == %{city: "Praha"}
        assert entity.documents == [%{title: "Report"}, "plain"]
        assert Enum.any?(Map.keys(entity), &is_binary/1)

        assert {:ok, [_document]} = MeiliSearch.search(%{content: "report"})
      end)

      assert_received {:meili, "POST", "/indexes/osint_entities/search", %{"limit" => 5}}
      assert_received {:meili, "POST", "/indexes/osint_documents/search", %{"q" => "report"}}
    end
  end

  describe "event handlers" do
    test "index stored entities and documents and delete entities" do
      stub(fn conn, _body -> json(conn, 202, %{"taskUid" => 1}) end)

      capture_log(fn ->
        assert :ok =
                 MeiliSearch.handle_entity_stored(%{
                   provider_id: "ares",
                   entity_id: "1",
                   entity: %{name: "Example"}
                 })

        assert :ok =
                 MeiliSearch.handle_document_stored(%{
                   provider_id: "justice",
                   entity_id: "1",
                   document: %{document_type: "annual_report", title: "Report", content: "Text"}
                 })

        assert :ok = MeiliSearch.handle_entity_deleted(%{entity_id: "1"})
      end)

      assert_received {:meili, "POST", "/indexes/osint_entities/documents", %{"id" => "1"}}
      assert_received {:meili, "POST", "/indexes/osint_documents/documents", document}
      assert document["id"] =~ ~r/^1_annual_report_[0-9a-f]{8}$/
      assert document["_searchable_text"] == "Report Text"
      assert_received {:meili, "DELETE", "/indexes/osint_entities/documents/1", nil}
    end
  end
end
