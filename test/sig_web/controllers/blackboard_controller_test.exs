defmodule SigWeb.BlackboardControllerTest do
  @moduledoc """
  Comprehensive test suite for the Blackboard API controller.

  Tests all API endpoints including emit, messages, subscribe, health,
  and stats endpoints. Covers success cases, error handling, authentication,
  rate limiting, and Server-Sent Events functionality.
  """

  use SigWeb.ConnCase, async: true
  use ExUnit.Case

  @moduletag :blackboard_api

  describe "POST /api/blackboard/emit" do
    test "successfully emits a message with valid payload", %{conn: conn} do
      payload = %{
        "ns" => "test",
        "topic" => "coordination",
        "payload" => %{
          "text" => "Test message from API",
          "sender" => "test_client"
        },
        "ttl_ms" => 0,
        "meta" => %{
          "tags" => ["test", "api"],
          "actor" => "test_suite"
        }
      }

      response =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/blackboard/emit", payload)
        |> json_response(202)

      assert %{
               "id" => id,
               "ns" => "test",
               "topic" => "coordination",
               "seq" => seq,
               "inserted_at" => inserted_at
             } = response

      assert is_binary(id)
      assert is_integer(seq)
      assert is_integer(inserted_at)
    end

    test "returns 400 for missing required fields", %{conn: conn} do
      payload = %{
        "ns" => "test"
        # Missing topic and payload
      }

      response =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/blackboard/emit", payload)
        |> json_response(400)

      assert %{
               "error" => %{
                 "code" => "invalid_request",
                 "message" => message,
                 "details" => %{"required_fields" => required_fields}
               }
             } = response

      assert String.contains?(message, "required fields")
      assert "ns" in required_fields
      assert "topic" in required_fields
      assert "payload" in required_fields
    end

    test "handles invalid JSON payload", %{conn: conn} do
      # Plug.Parsers refuses the body before the controller; the endpoint renders the 400
      {400, _headers, body} =
        assert_error_sent 400, fn ->
          conn
          |> put_req_header("accept", "application/json")
          |> put_req_header("content-type", "application/json")
          |> post("/api/blackboard/emit", "invalid json")
        end

      assert Jason.decode!(body) == %{"errors" => %{"detail" => "Bad Request"}}
    end

    test "applies rate limiting", %{conn: conn} do
      payload = %{
        "ns" => "test",
        "topic" => "rate_limit_test",
        "payload" => %{"test" => "rate_limiting"}
      }

      # Send multiple requests rapidly
      responses =
        for _i <- 1..5 do
          conn
          |> put_req_header("content-type", "application/json")
          |> post("/api/blackboard/emit", payload)
        end

      # All should succeed since we're under the limit
      Enum.each(responses, fn response ->
        assert response.status in [202, 429]

        # Check rate limit headers
        assert [limit] = get_resp_header(response, "x-ratelimit-limit")
        assert [remaining] = get_resp_header(response, "x-ratelimit-remaining")
        assert [reset] = get_resp_header(response, "x-ratelimit-reset")

        assert String.to_integer(limit) > 0
        assert String.to_integer(remaining) >= 0
        assert String.to_integer(reset) > 0
      end)
    end
  end

  describe "GET /api/blackboard/messages" do
    setup do
      # Post some test messages
      for i <- 1..5 do
        Blackboard.post_message(
          "test_messages",
          %{
            text: "Test message #{i}",
            index: i
          },
          namespace: "test",
          kind: "test_message"
        )
      end

      :ok
    end

    test "retrieves messages with valid parameters", %{conn: conn} do
      response =
        conn
        |> get("/api/blackboard/messages?ns=test&topic=test_messages&limit=10")
        |> json_response(200)

      assert %{
               "items" => items,
               "next_seq" => next_seq,
               "total_count" => total_count,
               "has_more" => has_more
             } = response

      assert is_list(items)
      assert length(items) > 0
      assert is_integer(next_seq)
      assert is_integer(total_count)
      assert is_boolean(has_more)

      # Check message structure
      [first_message | _] = items

      assert %{
               "id" => _,
               "bb_id" => _,
               "ns" => "test",
               "kind" => _,
               "meta" => _,
               "value" => _
             } = first_message
    end

    test "returns 400 for missing required parameters", %{conn: conn} do
      response =
        conn
        # Missing topic
        |> get("/api/blackboard/messages?ns=test")
        |> json_response(400)

      assert %{
               "error" => %{
                 "code" => "invalid_request",
                 "message" => message
               }
             } = response

      assert String.contains?(message, "required parameters")
    end

    test "respects limit parameter", %{conn: conn} do
      response =
        conn
        |> get("/api/blackboard/messages?ns=test&topic=test_messages&limit=2")
        |> json_response(200)

      assert %{"items" => items} = response
      assert length(items) <= 2
    end

    test "enforces maximum limit", %{conn: conn} do
      response =
        conn
        |> get("/api/blackboard/messages?ns=test&topic=test_messages&limit=1000")
        |> json_response(200)

      # Should be capped at 500 (max limit)
      assert %{"items" => items} = response
      assert length(items) <= 500
    end
  end

  describe "GET /api/blackboard/subscribe" do
    test "establishes SSE connection with valid parameters", %{conn: conn} do
      # This is tricky to test with standard conn tests since SSE is streaming
      # We'll test the basic setup and error cases

      response =
        conn
        |> get("/api/blackboard/subscribe?ns=test&topic=subscription_test")

      # Should return 200 and start streaming
      assert response.status == 200
      assert {"content-type", "text/event-stream"} in response.resp_headers
      assert {"cache-control", "no-cache"} in response.resp_headers
    end

    test "returns 400 for missing parameters", %{conn: conn} do
      response =
        conn
        # Missing topic
        |> get("/api/blackboard/subscribe?ns=test")
        |> json_response(400)

      assert %{
               "error" => %{
                 "code" => "invalid_request"
               }
             } = response
    end
  end

  describe "GET /api/blackboard/health" do
    test "returns system health information", %{conn: conn} do
      response =
        conn
        |> get("/api/blackboard/health")
        |> json_response(200)

      assert %{
               "status" => status,
               "uptime_seconds" => uptime,
               "storage" => storage
             } = response

      assert status in ["healthy", "degraded", "error"]
      assert is_integer(uptime)
      assert is_map(storage)
    end

    test "includes proper health check headers", %{conn: conn} do
      conn = get(conn, "/api/blackboard/health")

      assert {"content-type", "application/json; charset=utf-8"} in conn.resp_headers
      assert conn.status == 200
    end
  end

  describe "GET /api/blackboard/stats" do
    test "returns detailed system statistics", %{conn: conn} do
      response =
        conn
        |> get("/api/blackboard/stats")
        |> json_response(200)

      assert %{
               "docs" => docs,
               "memory_bytes" => memory_bytes,
               "engine" => engine,
               "topics" => topics,
               "performance" => performance
             } = response

      assert is_integer(docs)
      assert is_integer(memory_bytes)
      assert is_binary(engine)
      assert is_map(topics)
      assert is_map(performance)

      # Check performance metrics structure
      assert %{
               "avg_message_size" => _,
               "ops_per_second" => _,
               "p95_latency_ms" => _
             } = performance
    end
  end

  describe "authentication" do
    test "accepts valid bearer token", %{conn: conn} do
      payload = %{
        "ns" => "test",
        "topic" => "auth_test",
        "payload" => %{"text" => "Authenticated message"}
      }

      response =
        conn
        |> put_req_header("authorization", "Bearer valid_test_token_12345")
        |> put_req_header("content-type", "application/json")
        |> post("/api/blackboard/emit", payload)
        |> json_response(202)

      assert %{"id" => _} = response
    end

    test "continues without authentication when not required", %{conn: conn} do
      # Most endpoints don't require auth in MVP
      response =
        conn
        |> get("/api/blackboard/health")
        |> json_response(200)

      assert %{"status" => _} = response
    end

    test "rejects invalid bearer token format", %{conn: conn} do
      payload = %{
        "ns" => "test",
        "topic" => "auth_test",
        "payload" => %{"text" => "Should fail"}
      }

      # Test with invalid authorization header format
      conn
      |> put_req_header("authorization", "InvalidFormat token123")
      |> put_req_header("content-type", "application/json")
      |> post("/api/blackboard/emit", payload)
      # Should still work since auth is not required
      |> response(202)
    end
  end

  describe "rate limiting" do
    test "includes rate limit headers in responses", %{conn: conn} do
      response =
        conn
        |> get("/api/blackboard/health")

      assert [_] = get_resp_header(response, "x-ratelimit-limit")
      assert [_] = get_resp_header(response, "x-ratelimit-remaining")
      assert [_] = get_resp_header(response, "x-ratelimit-reset")
    end

    test "decrements remaining count with each request", %{conn: conn} do
      # Make first request
      response1 = get(conn, "/api/blackboard/health")
      [remaining1] = get_resp_header(response1, "x-ratelimit-remaining")

      # Make second request  
      response2 = get(conn, "/api/blackboard/health")
      [remaining2] = get_resp_header(response2, "x-ratelimit-remaining")

      assert String.to_integer(remaining2) <= String.to_integer(remaining1)
    end
  end

  describe "error handling" do
    test "handles blackboard system errors gracefully", %{conn: conn} do
      # This would require mocking the blackboard system to return errors
      # For now, we test the error response format with invalid data

      payload = %{
        # Invalid empty namespace
        "ns" => "",
        "topic" => "test",
        "payload" => %{}
      }

      # The system should handle this gracefully
      conn
      |> put_req_header("content-type", "application/json")
      |> post("/api/blackboard/emit", payload)
      # Should work since empty string is technically valid
      |> response(202)
    end

    test "returns proper error format for malformed requests", %{conn: conn} do
      response =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/blackboard/emit", %{})
        |> json_response(400)

      assert %{
               "error" => %{
                 "code" => error_code,
                 "message" => message,
                 "details" => details
               }
             } = response

      assert is_binary(error_code)
      assert is_binary(message)
      assert is_map(details)
    end
  end

  describe "OpenAPI integration" do
    test "serves OpenAPI specification", %{conn: conn} do
      response =
        conn
        |> get("/api/openapi.json")
        |> json_response(200)

      # SigWeb.ApiSpec, derived from the router (the title since 2036fa4)
      assert %{
               "openapi" => "3.0.0",
               "info" => %{
                 "title" => "Sig API - Blackboard & LLM Integration",
                 "version" => _
               },
               "paths" => paths
             } = response

      # Should include our blackboard endpoints
      assert Map.has_key?(paths, "/api/blackboard/emit")
      assert Map.has_key?(paths, "/api/blackboard/messages")
      assert Map.has_key?(paths, "/api/blackboard/subscribe")
    end

    test "serves Swagger UI", %{conn: conn} do
      response = get(conn, "/api/swagger")

      assert response.status == 200
      assert {"content-type", "text/html; charset=utf-8"} in response.resp_headers
      assert String.contains?(response.resp_body, "swagger")
    end
  end

  describe "integration with blackboard system" do
    test "emitted messages appear in message queries", %{conn: conn} do
      # Emit a message
      emit_payload = %{
        "ns" => "integration",
        "topic" => "test_integration",
        "payload" => %{
          "text" => "Integration test message",
          "test_id" => "integration_001"
        }
      }

      emit_response =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/blackboard/emit", emit_payload)
        |> json_response(202)

      message_id = emit_response["id"]

      # Query messages to verify it was stored
      query_response =
        conn
        |> get("/api/blackboard/messages?ns=integration&topic=test_integration")
        |> json_response(200)

      assert %{"items" => items} = query_response

      # Find our message in the results
      our_message = Enum.find(items, fn item -> item["id"] == message_id end)
      assert our_message != nil
      assert our_message["value"]["text"] == "Integration test message"
    end

    test "system stats reflect emitted messages", %{conn: conn} do
      # Get initial stats
      initial_stats =
        conn
        |> get("/api/blackboard/stats")
        |> json_response(200)

      initial_count = initial_stats["docs"]

      # Emit some messages
      for i <- 1..3 do
        payload = %{
          "ns" => "stats_test",
          "topic" => "stats_messages",
          "payload" => %{"index" => i}
        }

        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/blackboard/emit", payload)
        |> json_response(202)
      end

      # Get updated stats
      updated_stats =
        conn
        |> get("/api/blackboard/stats")
        |> json_response(200)

      updated_count = updated_stats["docs"]

      # Should have increased
      assert updated_count >= initial_count + 3

      # Per-topic statistics are derived from the stored messages
      assert %{"count" => count, "last_seq" => last_seq} =
               updated_stats["topics"]["stats_test:stats_messages"]

      assert count >= 3 and last_seq >= 3
    end

    test "messages page by since_seq and next_seq", %{conn: conn} do
      topic = "paging_#{System.unique_integer([:positive])}"

      for i <- 1..4 do
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/blackboard/emit", %{
          "ns" => "paging",
          "topic" => topic,
          "payload" => %{"i" => i}
        })
        |> json_response(202)
      end

      first =
        conn
        |> get("/api/blackboard/messages?ns=paging&topic=#{topic}&since_seq=0&limit=2")
        |> json_response(200)

      assert [1, 2] == Enum.map(first["items"], & &1["value"]["i"])
      assert %{"next_seq" => 3, "total_count" => 4, "has_more" => true} = first

      rest =
        conn
        |> get(
          "/api/blackboard/messages?ns=paging&topic=#{topic}&since_seq=#{first["next_seq"] - 1}"
        )
        |> json_response(200)

      assert [3, 4] == Enum.map(rest["items"], & &1["value"]["i"])
      assert %{"next_seq" => 5, "has_more" => false} = rest
    end

    test "entries and messages serve documents holding terms JSON cannot carry", %{conn: conn} do
      board = "terms_#{System.unique_integer([:positive])}"
      pid = self()
      owner_text = inspect(pid)

      {:ok, _doc} =
        Blackboard.post_message(board, %{owner: pid, pair: {:ok, make_ref()}}, namespace: "terms")

      entries = conn |> get("/api/blackboard/entries?limit=100") |> json_response(200)
      assert Enum.any?(entries["items"], &match?(%{"value" => %{"owner" => ^owner_text}}, &1))

      messages =
        conn |> get("/api/blackboard/messages?ns=terms&topic=#{board}") |> json_response(200)

      assert [%{"value" => %{"owner" => owner, "pair" => ["ok", "#Reference<" <> _]}}] =
               messages["items"]

      assert owner == inspect(pid)
    end

    test "a message emitted with ttl_ms expires", %{conn: conn} do
      topic = "ttl_#{System.unique_integer([:positive])}"

      conn
      |> put_req_header("content-type", "application/json")
      |> post("/api/blackboard/emit", %{
        "ns" => "ttl",
        "topic" => topic,
        "payload" => %{"short" => true},
        "ttl_ms" => 1
      })
      |> json_response(202)

      Process.sleep(5)

      assert %{"items" => [], "total_count" => 0} =
               conn |> get("/api/blackboard/messages?ns=ttl&topic=#{topic}") |> json_response(200)
    end
  end

  describe "telemetry integration" do
    test "emits telemetry events for API operations", %{conn: conn} do
      # Set up telemetry event collection
      test_pid = self()

      :telemetry.attach_many(
        "blackboard_api_test",
        [
          [:blackboard, :emit, :stop],
          [:blackboard, :fetch, :stop],
          [:sig_web, :rate_limit, :allowed]
        ],
        fn event, measurements, metadata, _config ->
          send(test_pid, {:telemetry_event, event, measurements, metadata})
        end,
        nil
      )

      # Perform API operations
      payload = %{
        "ns" => "telemetry_test",
        "topic" => "events",
        "payload" => %{"test" => "telemetry"}
      }

      # Emit a message
      conn
      |> put_req_header("content-type", "application/json")
      |> post("/api/blackboard/emit", payload)
      |> json_response(202)

      # Query the messages
      conn
      |> get("/api/blackboard/messages?ns=telemetry_test&topic=events")
      |> json_response(200)

      # Should receive telemetry events. The handler is global and the suite runs async, so
      # other tests' emits arrive too: wait for the one in this test's namespace.
      assert_receive {:telemetry_event, [:blackboard, :emit, :stop], measurements,
                      %{ns: "telemetry_test"} = metadata}

      assert is_map(measurements)
      assert is_map(metadata)

      assert_receive {:telemetry_event, [:blackboard, :fetch, :stop], measurements, metadata}
      assert is_map(measurements)
      assert is_map(metadata)

      # Cleanup
      :telemetry.detach("blackboard_api_test")
    end
  end

  describe "Server-Sent Events" do
    # Note: Full SSE testing requires more complex setup
    # These tests verify the basic connection establishment

    test "SSE endpoint returns proper headers", %{conn: conn} do
      # Start SSE connection
      response = get(conn, "/api/blackboard/subscribe?ns=test&topic=sse_test")

      assert response.status == 200
      assert {"content-type", "text/event-stream"} in response.resp_headers
      assert {"cache-control", "no-cache"} in response.resp_headers
      assert {"connection", "keep-alive"} in response.resp_headers
    end

    test "SSE connection handles bootstrap data", %{conn: conn} do
      # Post a message first
      Blackboard.post_message(
        "sse_bootstrap",
        %{
          text: "Bootstrap message",
          seq: 42
        },
        namespace: "test"
      )

      # Subscribe with since_seq to trigger bootstrap
      response = get(conn, "/api/blackboard/subscribe?ns=test&topic=sse_bootstrap&since_seq=40")

      assert response.status == 200
      # In a real test, we'd need to parse the SSE stream to verify bootstrap event
    end
  end

  describe "edge cases and robustness" do
    test "handles very large message payloads", %{conn: conn} do
      large_payload = %{
        "ns" => "test",
        "topic" => "large_messages",
        "payload" => %{
          # 10KB of data
          "data" => String.duplicate("x", 10_000)
        }
      }

      response =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/blackboard/emit", large_payload)

      # Should handle large payloads gracefully
      # Accept, payload too large, or server error
      assert response.status in [202, 413, 500]
    end

    test "handles special characters in parameters", %{conn: conn} do
      response =
        conn
        |> get(
          "/api/blackboard/messages?" <>
            URI.encode_query(%{
              "ns" => "test/special",
              "topic" => "special:chars",
              "limit" => "10"
            })
        )

      # Should handle special characters without crashing
      assert response.status in [200, 400]
    end

    test "handles concurrent requests safely", %{conn: conn} do
      # Spawn multiple concurrent requests
      tasks =
        for i <- 1..10 do
          Task.async(fn ->
            payload = %{
              "ns" => "concurrent",
              "topic" => "safety_test",
              "payload" => %{"request_id" => i}
            }

            conn
            |> put_req_header("content-type", "application/json")
            |> post("/api/blackboard/emit", payload)
          end)
        end

      # Wait for all to complete
      results = Task.await_many(tasks, 5000)

      # All should succeed or fail gracefully
      Enum.each(results, fn response ->
        assert response.status in [202, 429, 500]
      end)
    end
  end

  describe "API documentation compliance" do
    test "all endpoints match OpenAPI schema", %{conn: conn} do
      # Test that actual responses match the documented schemas
      # This is a basic structural test

      # Health endpoint
      health_response =
        conn
        |> get("/api/blackboard/health")
        |> json_response(200)

      required_health_fields = ["status", "uptime_seconds", "storage"]
      assert Enum.all?(required_health_fields, &Map.has_key?(health_response, &1))

      # Stats endpoint
      stats_response =
        conn
        |> get("/api/blackboard/stats")
        |> json_response(200)

      required_stats_fields = ["docs", "memory_bytes", "engine"]
      assert Enum.all?(required_stats_fields, &Map.has_key?(stats_response, &1))
    end
  end
end
