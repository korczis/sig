defmodule SigWeb.API.OSINTControllerTest do
  # The provider tests put an entry into the application's ProviderRegistry
  use SigWeb.ConnCase, async: false

  import ExUnit.CaptureLog

  # Provider HTTP finds nothing here (a 404 stub, below), and the providers log each miss at
  # warning or error level; every test asserts its response, and the tests where the
  # failure is the point assert the log too
  @moduletag :capture_log

  alias Sig.OSINT.ProviderRegistry

  # Provider info as a provider's provider_info/0 gives it; registered for the provider tests
  @provider %{
    id: :test_api_provider,
    name: "Test API Provider",
    description: "A provider registered by the test",
    country: "CZ",
    region: "Central Europe",
    category: :business,
    reliability: 0.9,
    primary: true,
    features: [:entity_search],
    data_types: [:entity],
    live: false
  }

  defp register_test_provider(_context) do
    original = :sys.get_state(ProviderRegistry)

    entry = %{
      id: @provider.id,
      module: __MODULE__,
      adapted_provider: {:provider, __MODULE__},
      metadata: @provider,
      status: :active,
      health_status: :unknown,
      registered_at: DateTime.utc_now(),
      last_health_check: nil,
      total_searches: 0,
      total_entity_lookups: 0,
      average_response_time: 0.0,
      last_activity: nil
    }

    :sys.replace_state(ProviderRegistry, &put_in(&1, [:providers, @provider.id], entry))
    on_exit(fn -> :sys.replace_state(ProviderRegistry, fn _ -> original end) end)
  end

  setup %{conn: conn} do
    # Provider HTTP goes through Req.Test stubs (config/test.exs) that find nothing
    Req.Test.stub(Sig.OSINT.HTTPClient, &Plug.Conn.send_resp(&1, 404, ""))
    Req.Test.stub(Sig.OSINT.Storage.MeiliSearch, &Req.Test.json(&1, %{}))

    conn =
      conn
      |> put_req_header("accept", "application/json")
      |> put_req_header("content-type", "application/json")

    {:ok, conn: conn}
  end

  describe "GET /api/osint/providers" do
    setup :register_test_provider

    test "returns all providers with proper structure", %{conn: conn} do
      conn = get(conn, ~p"/api/osint/providers")

      assert json_response(conn, 200)
      response = json_response(conn, 200)

      # Verify response structure
      assert Map.has_key?(response, "providers")
      assert Map.has_key?(response, "total_count")
      assert Map.has_key?(response, "filtered_count")
      assert Map.has_key?(response, "regions")

      # Every registered provider, however many discovery found
      assert response["total_count"] == length(ProviderRegistry.list_providers())
      assert response["filtered_count"] == response["total_count"]

      # Provider fields come from its provider info
      provider = Enum.find(response["providers"], &(&1["id"] == "test_api_provider"))
      assert provider["name"] == "Test API Provider"
      assert provider["category"] == "business"
      assert Map.has_key?(provider, "id")
      assert Map.has_key?(provider, "name")
      assert Map.has_key?(provider, "country")
      assert Map.has_key?(provider, "category")
      assert Map.has_key?(provider, "reliability")
      assert Map.has_key?(provider, "primary")
    end

    test "says whether each provider is live, as its metadata does", %{conn: conn} do
      providers =
        conn |> get(~p"/api/osint/providers") |> json_response(200) |> Map.get("providers")

      live_by_id = Map.new(providers, &{&1["id"], &1["live"]})

      for entry <- ProviderRegistry.list_providers() do
        assert live_by_id[to_string(entry.id)] == (Map.get(entry.metadata, :live) != false),
               "#{entry.id}: live should follow its metadata"
      end

      assert live_by_id["test_api_provider"] == false
      assert true in Map.values(live_by_id), "no live provider is registered"
    end

    test "the OpenAPI Provider schema documents live", %{conn: conn} do
      spec = conn |> get("/api/openapi.json") |> json_response(200)
      provider = spec["components"]["schemas"]["OSINT Provider"]

      assert provider["properties"]["live"]["type"] == "boolean"
      assert "live" in provider["required"]
    end

    test "filters by country correctly", %{conn: conn} do
      conn = get(conn, ~p"/api/osint/providers", %{"country" => "CZ"})

      assert json_response(conn, 200)
      response = json_response(conn, 200)

      # All returned providers should be from Czech Republic
      czech_providers = response["providers"]
      assert Enum.all?(czech_providers, fn provider -> provider["country"] == "CZ" end)
      assert response["filtered_count"] == length(czech_providers)
    end

    test "filters by category correctly", %{conn: conn} do
      conn = get(conn, ~p"/api/osint/providers", %{"category" => "business"})

      assert json_response(conn, 200)
      response = json_response(conn, 200)

      # All returned providers should be business category
      business_providers = response["providers"]
      assert Enum.all?(business_providers, fn provider -> provider["category"] == "business" end)
      assert response["filtered_count"] == length(business_providers)
    end

    test "filters by primary status correctly", %{conn: conn} do
      conn = get(conn, ~p"/api/osint/providers", %{"primary" => "true"})

      assert json_response(conn, 200)
      response = json_response(conn, 200)

      # All returned providers should be primary
      primary_providers = response["providers"]
      assert Enum.all?(primary_providers, fn provider -> provider["primary"] == true end)
      assert response["filtered_count"] == length(primary_providers)
      assert Enum.any?(primary_providers, &(&1["id"] == "test_api_provider"))

      conn = get(build_conn(), ~p"/api/osint/providers", %{"primary" => "false"})
      others = json_response(conn, 200)["providers"]
      assert Enum.all?(others, fn provider -> provider["primary"] == false end)
      refute Enum.any?(others, &(&1["id"] == "test_api_provider"))
    end

    test "returns proper cache headers", %{conn: conn} do
      conn = get(conn, ~p"/api/osint/providers")

      assert json_response(conn, 200)
      assert get_resp_header(conn, "cache-control") == ["public, max-age=3600"]
    end

    test "returns region statistics", %{conn: conn} do
      conn = get(conn, ~p"/api/osint/providers")

      assert json_response(conn, 200)
      response = json_response(conn, 200)

      # Every provider is counted once, under its region
      regions = response["regions"]
      assert Enum.sum(Map.values(regions)) == response["total_count"]
      assert regions["Central Europe"] >= 1
    end
  end

  describe "GET /api/osint/providers/:provider_id" do
    setup :register_test_provider

    test "returns detailed provider information for valid provider", %{conn: conn} do
      conn = get(conn, ~p"/api/osint/providers/test_api_provider")

      # OSINTSchemas.ProviderDetail: the provider fields plus details
      response = json_response(conn, 200)
      assert response["id"] == "test_api_provider"
      assert response["name"] == "Test API Provider"
      assert response["description"] == "A provider registered by the test"
      assert response["country"] == "CZ"
      assert response["category"] == "business"
      assert response["reliability"] == 0.9
      assert response["features"] == ["entity_search"]
      assert response["live"] == false
      assert is_list(response["example_queries"])
      assert get_resp_header(conn, "cache-control") == ["public, max-age=1800"]
    end

    test "returns 404 for non-existent provider", %{conn: conn} do
      conn = get(conn, ~p"/api/osint/providers/non_existent_provider")

      assert json_response(conn, 404)
      response = json_response(conn, 404)
      assert response["error"] == "provider_not_found"
    end

    test "returns 404 for invalid provider ID format", %{conn: conn} do
      conn = get(conn, ~p"/api/osint/providers/invalid-id-format!")

      assert json_response(conn, 404)
    end
  end

  describe "POST /api/osint/search" do
    # The contract is OSINTSearchRequest/OSINTSearchResponse in /api/openapi.json.

    test "performs search with valid query", %{conn: conn} do
      search_params = %{
        "query" => %{
          "name" => "České dráhy"
        },
        "providers" => ["ares", "justice_cz"],
        "max_results" => 5
      }

      conn = post(conn, ~p"/api/osint/search", search_params)

      response = json_response(conn, 200)

      assert response["query"] == %{"name" => "České dráhy"}
      assert is_list(response["results"])
      assert response["total_results"] == length(response["results"])
      assert is_list(response["providers_searched"])
      assert response["providers_searched"] -- ["ares", "justice_cz"] == []
      assert is_integer(response["search_time_ms"])

      assert %{"providers_queried" => queried, "providers_failed" => failed} =
               response["search_metadata"]

      assert queried == length(response["providers_searched"])
      assert failed <= queried
    end

    test "accepts a search string as the query", %{conn: conn} do
      conn = post(conn, ~p"/api/osint/search", %{"query" => "Škoda", "providers" => ["ares"]})

      assert %{"query" => "Škoda", "results" => results} = json_response(conn, 200)
      assert is_list(results)
    end

    test "validates required query parameters", %{conn: conn} do
      for query <- [%{}, "  ", nil, 42] do
        params = %{"providers" => ["ares"]}
        params = if query, do: Map.put(params, "query", query), else: params

        conn = post(conn, ~p"/api/osint/search", params)

        response = json_response(conn, 400)
        assert response["error"] == "invalid_request"
        assert response["message"] =~ "Query"
      end
    end

    test "validates provider list", %{conn: conn} do
      for providers <- ["ares", [1, 2]] do
        conn =
          post(conn, ~p"/api/osint/search", %{
            "query" => %{"name" => "test"},
            "providers" => providers
          })

        assert json_response(conn, 400)["message"] =~ "Providers"
      end
    end

    test "an empty provider list searches every provider", %{conn: conn} do
      {conn, log} =
        with_log(fn ->
          post(conn, ~p"/api/osint/search", %{"query" => %{"term" => "test"}, "providers" => []})
        end)

      assert %{"providers_searched" => providers} = json_response(conn, 200)
      assert is_list(providers)

      # Every live provider was asked, and each logged that it found nothing
      assert log =~ "ARES search failed: :not_found"
      assert log =~ ~s(Justice.cz search failed: {:http_status, 404, ""})
      assert log =~ ~s(CUZK WMS capabilities failed: {:http_status, 404, ""})
    end

    test "unknown provider IDs are not searched", %{conn: conn} do
      conn =
        post(conn, ~p"/api/osint/search", %{
          "query" => %{"term" => "test"},
          "providers" => ["no_such_provider_anywhere"]
        })

      assert json_response(conn, 200)["providers_searched"] == []
    end

    test "validates options", %{conn: conn} do
      invalid = [
        {%{"options" => "fast"}, "Options"},
        {%{"options" => %{"max_results" => 0}}, "max_results"},
        {%{"max_results" => "ten"}, "max_results"},
        {%{"options" => %{"timeout" => -1}}, "timeout"},
        {%{"search_type" => "people"}, "search_type"}
      ]

      for {params, message} <- invalid do
        params = Map.merge(%{"query" => "test", "providers" => ["ares"]}, params)

        conn = post(conn, ~p"/api/osint/search", params)

        assert json_response(conn, 400)["message"] =~ message
      end
    end

    test "handles search with multiple query parameters", %{conn: conn} do
      search_params = %{
        "query" => %{
          "name" => "Škoda",
          "id" => "49240901"
        },
        "providers" => ["ares", "justice_cz"],
        "max_results" => 10,
        "search_type" => "entity"
      }

      conn = post(conn, ~p"/api/osint/search", search_params)

      response = json_response(conn, 200)
      assert is_list(response["results"])
      assert length(response["providers_searched"]) <= 2
    end

    test "respects max_results parameter", %{conn: conn} do
      for params <- [%{"max_results" => 3}, %{"options" => %{"max_results" => 3}}] do
        params = Map.merge(%{"query" => %{"name" => "a"}, "providers" => ["ares"]}, params)

        conn = post(conn, ~p"/api/osint/search", params)

        assert length(json_response(conn, 200)["results"]) <= 3
      end
    end
  end

  # Entities are looked up in ARES by IČO; ARES answers through the Req.Test stub
  @ico "45274649"

  defp stub_ares_entity do
    Req.Test.stub(Sig.OSINT.HTTPClient, fn conn ->
      # ARES answers a subject lookup with the subject itself
      Req.Test.json(conn, %{
        "ico" => @ico,
        "obchodniJmeno" => "ČEZ, a. s.",
        "pravniForma" => "121"
      })
    end)
  end

  describe "GET /api/osint/entity/:entity_id" do
    test "returns entity details for an IČO", %{conn: conn} do
      stub_ares_entity()

      conn = get(conn, ~p"/api/osint/entity/#{@ico}")

      response = json_response(conn, 200)
      assert response["id"] == @ico
      assert response["name"] == "ČEZ, a. s."
      assert response["legal_form"] == "121"
      assert response["provider"] == "ares"
      assert Map.has_key?(response, "relationships")
      assert get_resp_header(conn, "cache-control") == ["public, max-age=900"]
    end

    test "returns 404 for an identifier no provider holds", %{conn: conn} do
      conn = get(conn, ~p"/api/osint/entity/non-existent-entity")

      assert json_response(conn, 404)["error"] == "entity_not_found"
    end

    test "returns 404 when ARES does not know the IČO", %{conn: conn} do
      {conn, log} = with_log(fn -> get(conn, ~p"/api/osint/entity/#{@ico}") end)

      assert json_response(conn, 404)["error"] == "entity_not_found"
      assert log =~ "HTTP request returned non-2xx status: 404"
    end

    test "uses the requested provider", %{conn: conn} do
      stub_ares_entity()

      conn = get(conn, ~p"/api/osint/entity/#{@ico}", %{"provider" => "ares"})
      assert json_response(conn, 200)["id"] == @ico

      conn = get(build_conn(), ~p"/api/osint/entity/#{@ico}", %{"provider" => "nope_nope"})
      assert json_response(conn, 404)["error"] == "provider_not_found"
    end

    test "a provider failure is a server error", %{conn: conn} do
      Req.Test.stub(Sig.OSINT.HTTPClient, &Plug.Conn.send_resp(&1, 503, ""))

      {conn, log} = with_log(fn -> get(conn, ~p"/api/osint/entity/#{@ico}") end)

      assert json_response(conn, 500)["error"] == "entity_error"
      assert log =~ ~s(Failed to get entity #{@ico}: {:http_status, 503, ""})
    end
  end

  describe "GET /api/osint/entity/:entity_id/relationships" do
    test "returns entity relationships", %{conn: conn} do
      stub_ares_entity()

      conn =
        get(conn, ~p"/api/osint/entity/#{@ico}/relationships", %{"relationship_types" => "owner"})

      response = json_response(conn, 200)
      assert response["entity_id"] == @ico
      assert is_list(response["relationships"])
      assert response["total_count"] == length(response["relationships"])
    end

    test "supports a limit", %{conn: conn} do
      stub_ares_entity()

      conn = get(conn, ~p"/api/osint/entity/#{@ico}/relationships", %{"limit" => "5"})

      assert length(json_response(conn, 200)["relationships"]) <= 5
    end

    test "returns 404 for an unknown entity", %{conn: conn} do
      conn = get(conn, ~p"/api/osint/entity/unknown/relationships", %{"limit" => "x"})

      assert json_response(conn, 404)["error"] == "entity_not_found"
    end
  end

  describe "GET /api/osint/entity/:entity_id/documents" do
    test "returns entity documents", %{conn: conn} do
      stub_ares_entity()

      conn = get(conn, ~p"/api/osint/entity/#{@ico}/documents")

      response = json_response(conn, 200)
      assert response["entity_id"] == @ico
      assert is_list(response["documents"])
      assert response["total_count"] == length(response["documents"])
    end

    test "filters by document type", %{conn: conn} do
      stub_ares_entity()

      conn =
        get(conn, ~p"/api/osint/entity/#{@ico}/documents", %{"type" => "financial_statement"})

      documents = json_response(conn, 200)["documents"]
      assert Enum.all?(documents, &(&1["type"] == "financial_statement"))
    end

    test "returns 404 for an unknown entity", %{conn: conn} do
      conn = get(conn, ~p"/api/osint/entity/unknown/documents")

      assert json_response(conn, 404)["error"] == "entity_not_found"
    end
  end

  # Performance and stress tests
  describe "API Performance Tests" do
    @tag timeout: 30_000
    test "handles concurrent requests efficiently", %{conn: _conn} do
      # Create 10 concurrent requests
      tasks =
        for _i <- 1..10 do
          Task.async(fn ->
            test_conn = build_conn() |> put_req_header("accept", "application/json")
            get(test_conn, ~p"/api/osint/providers")
          end)
        end

      # Wait for all tasks to complete
      responses = Task.await_many(tasks, 25_000)

      # All requests should succeed
      assert Enum.all?(responses, fn conn -> conn.status == 200 end)
    end

    test "search response time is reasonable", %{conn: conn} do
      search_params = %{
        "query" => %{"name" => "test"},
        "providers" => ["ares"],
        "max_results" => 5
      }

      start_time = System.monotonic_time(:millisecond)
      conn = post(conn, ~p"/api/osint/search", search_params)
      end_time = System.monotonic_time(:millisecond)

      assert json_response(conn, 200)

      # Response should be under 5 seconds for basic search
      response_time = end_time - start_time
      assert response_time < 5000
    end

    test "provider list caching works correctly", %{conn: conn} do
      # First request
      conn1 = get(conn, ~p"/api/osint/providers")
      assert json_response(conn1, 200)

      # Second request should have cache header
      conn2 = build_conn() |> put_req_header("accept", "application/json")
      conn2 = get(conn2, ~p"/api/osint/providers")

      assert json_response(conn2, 200)
      assert get_resp_header(conn2, "cache-control") == ["public, max-age=3600"]
    end
  end

  # Edge case and error handling tests
  describe "Error Handling" do
    test "handles malformed JSON gracefully", %{conn: conn} do
      # Plug.Parsers refuses the body before the controller; Phoenix renders it as a 400
      assert_error_sent 400, fn ->
        conn
        |> put_req_header("content-type", "application/json")
        |> post(~p"/api/osint/search", "{invalid json}")
      end
    end

    test "handles very large search results", %{conn: conn} do
      search_params = %{
        # Very broad query
        "query" => %{"name" => "a"},
        "providers" => ["ares", "justice_cz"],
        "max_results" => 1000
      }

      conn = post(conn, ~p"/api/osint/search", search_params)

      assert json_response(conn, 200)
      response = json_response(conn, 200)

      # Should handle large result sets
      assert is_list(response["results"])
      assert length(response["results"]) <= 1000
    end

    test "handles special characters in queries", %{conn: conn} do
      search_params = %{
        "query" => %{"name" => "Škoda & Čedok (Test) \"Company\" <script>"},
        "providers" => ["ares"]
      }

      conn = post(conn, ~p"/api/osint/search", search_params)

      # Should not crash with special characters
      # Either success or proper validation error
      assert conn.status in [200, 400]
    end

    test "handles timeout scenarios gracefully", %{conn: conn} do
      # This test would require mocking slow providers
      # For now, just verify the endpoint exists
      search_params = %{
        "query" => %{"name" => "test"},
        "providers" => ["ares"],
        # Very short timeout
        "timeout" => 1
      }

      conn = post(conn, ~p"/api/osint/search", search_params)

      # Should return a response (success or timeout error)
      assert conn.status in [200, 408, 500]
    end
  end
end
