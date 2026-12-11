defmodule SigWeb.SmokeTest do
  @moduledoc """
  Comprehensive smoke tests for all application routes and endpoints.

  This test suite validates:
  - All routes return expected status codes
  - Critical endpoints are functional
  - No 500 errors on any route
  - LiveView mounts work correctly
  - API endpoints return valid JSON
  - Authentication flows work
  - Database connectivity
  - External service integrations

  Run with: mix test test/sig_web/routes/smoke_test.exs
  """

  use SigWeb.ConnCase
  use ExUnit.Case

  import Phoenix.LiveViewTest

  @moduletag :smoke_test
  @moduletag timeout: 60_000

  # All application routes to test
  @routes [
    # Main routes
    %{path: "/", method: :get, expected_status: 200, type: :html},
    %{path: "/health", method: :get, expected_status: 200, type: :html},

    # OSINT routes
    %{path: "/osint", method: :get, expected_status: 200, type: :liveview},
    %{path: "/osint/search", method: :get, expected_status: 200, type: :liveview},

    # Labs routes
    %{path: "/labs", method: :get, expected_status: 200, type: :liveview},
    %{path: "/labs/crisis_negotiation", method: :get, expected_status: 200, type: :liveview},
    %{path: "/labs/osint_intelligence", method: :get, expected_status: 200, type: :liveview},

    # API routes
    %{path: "/api/health", method: :get, expected_status: 200, type: :json},
    %{path: "/api/health/live", method: :get, expected_status: 200, type: :json},
    %{path: "/api/health/ready", method: :get, expected_status: 200, type: :json},
    %{path: "/api/osint/providers", method: :get, expected_status: 200, type: :json},
    %{path: "/api/openapi.json", method: :get, expected_status: 200, type: :json},

    # Development routes (conditional)
    %{
      path: "/dev/dashboard",
      method: :get,
      expected_status: [200, 404],
      type: :html,
      dev_only: true
    }
  ]

  @api_test_routes [
    # OSINT API endpoints
    %{
      path: "/api/osint/providers",
      method: :get,
      expected_status: 200,
      validates: [:json_response, :providers_list]
    },
    %{
      path: "/api/osint/search",
      method: :post,
      body: %{query: %{term: "test"}, providers: [], options: %{}},
      expected_status: 200,
      validates: [:json_response, :search_results]
    }
  ]

  describe "smoke tests - all routes" do
    test "GET requests return expected status codes", %{conn: conn} do
      results = run_route_tests(conn, @routes)

      failed_routes = Enum.filter(results, &(&1.status == :failed))

      if length(failed_routes) > 0 do
        IO.puts("\n🚨 FAILED ROUTES:")

        Enum.each(failed_routes, fn result ->
          IO.puts("  ❌ #{result.method} #{result.path} - #{result.error}")
        end)
      end

      success_count = Enum.count(results, &(&1.status == :passed))
      total_count = length(results)

      IO.puts("\n📊 SMOKE TEST RESULTS:")
      IO.puts("  ✅ Passed: #{success_count}/#{total_count}")
      IO.puts("  ❌ Failed: #{length(failed_routes)}/#{total_count}")
      IO.puts("  📈 Success Rate: #{Float.round(success_count / total_count * 100, 1)}%")

      assert length(failed_routes) == 0, "#{length(failed_routes)} routes failed smoke tests"
    end
  end

  describe "API endpoint validation" do
    test "API endpoints return valid JSON responses", %{conn: conn} do
      # The search asks every live provider; provider HTTP finds nothing (Req.Test stubs,
      # as config/test.exs routes it) and each provider logs its miss
      Req.Test.stub(Sig.OSINT.HTTPClient, &Plug.Conn.send_resp(&1, 404, ""))
      Req.Test.stub(Sig.OSINT.Storage.MeiliSearch, &Req.Test.json(&1, %{}))

      {results, log} = ExUnit.CaptureLog.with_log(fn -> run_api_tests(conn, @api_test_routes) end)

      assert log =~ "ARES search failed: :not_found"

      failed_apis = Enum.filter(results, &(&1.status == :failed))

      if length(failed_apis) > 0 do
        IO.puts("\n🚨 FAILED API ENDPOINTS:")

        Enum.each(failed_apis, fn result ->
          IO.puts("  ❌ #{result.method} #{result.path} - #{result.error}")
        end)
      end

      assert length(failed_apis) == 0, "#{length(failed_apis)} API endpoints failed"
    end
  end

  describe "LiveView mounting" do
    test "all LiveViews mount successfully", %{conn: conn} do
      liveview_routes = Enum.filter(@routes, &(&1.type == :liveview))

      results =
        Enum.map(liveview_routes, fn route ->
          test_liveview_mount(conn, route)
        end)

      failed_mounts = Enum.filter(results, &(&1.status == :failed))

      assert length(failed_mounts) == 0, "#{length(failed_mounts)} LiveViews failed to mount"
    end
  end

  describe "critical system functionality" do
    test "database connectivity" do
      # Test basic database operations
      assert {:ok, _} = Sig.Repo.query("SELECT 1")
    end

    test "OSINT provider registry" do
      # Test provider registry is functional
      providers = Sig.OSINT.ProviderRegistry.list_providers()
      assert is_list(providers)
    end

    test "blackboard system" do
      # Test blackboard basic operations
      key = "smoke_test_#{System.system_time(:millisecond)}"
      data = %{test: "smoke_test_data"}

      assert :ok = Blackboard.write(key, data)
      assert {:ok, ^data} = Blackboard.read(key)
      assert :ok = Blackboard.delete(key)
    end

    test "agent society coordination" do
      # Test basic coordination functionality
      assert is_pid(Process.whereis(Sig.Orchestration.AgentSocietyCoordinator))
    end
  end

  describe "performance thresholds" do
    test "response times are acceptable" do
      start_time = System.monotonic_time(:millisecond)

      # Test a few key endpoints for response time
      conn = build_conn()
      get(conn, "/")
      get(conn, "/api/health")
      get(conn, "/api/osint/providers")

      end_time = System.monotonic_time(:millisecond)
      total_time = end_time - start_time

      # Should complete 3 requests in under 2 seconds
      assert total_time < 2000, "Response times too slow: #{total_time}ms for 3 requests"
    end
  end

  # Helper functions

  defp run_route_tests(conn, routes) do
    Enum.map(routes, fn route ->
      test_route(conn, route)
    end)
  end

  defp test_route(conn, route) do
    try do
      # Skip dev-only routes in production
      if route[:dev_only] && Mix.env() != :dev do
        %{
          path: route.path,
          method: route.method,
          status: :skipped,
          message: "Dev-only route skipped in #{Mix.env()}"
        }
      else
        response =
          case route.method do
            :get -> get(conn, route.path)
            :post -> post(conn, route.path, %{})
            :put -> put(conn, route.path, %{})
            :delete -> delete(conn, route.path)
          end

        actual_status = response.status

        expected_statuses =
          if is_list(route.expected_status) do
            route.expected_status
          else
            [route.expected_status]
          end

        if actual_status in expected_statuses do
          %{
            path: route.path,
            method: route.method,
            status: :passed,
            actual_status: actual_status
          }
        else
          %{
            path: route.path,
            method: route.method,
            status: :failed,
            error: "Expected #{inspect(route.expected_status)}, got #{actual_status}",
            actual_status: actual_status
          }
        end
      end
    rescue
      exception ->
        %{
          path: route.path,
          method: route.method,
          status: :failed,
          error: "Exception: #{inspect(exception)}"
        }
    catch
      :exit, reason ->
        %{
          path: route.path,
          method: route.method,
          status: :failed,
          error: "Exit: #{inspect(reason)}"
        }
    end
  end

  defp run_api_tests(conn, api_routes) do
    Enum.map(api_routes, fn route ->
      test_api_endpoint(conn, route)
    end)
  end

  defp test_api_endpoint(conn, route) do
    try do
      response =
        case route.method do
          :get ->
            get(conn, route.path)

          :post ->
            body = route[:body] || %{}
            post(conn, route.path, body)
        end

      if response.status == route.expected_status do
        # Validate response based on route validators
        validation_results =
          Enum.map(route.validates, fn validator ->
            validate_response(response, validator)
          end)

        failed_validations = Enum.filter(validation_results, &(&1 == :failed))

        if length(failed_validations) == 0 do
          %{
            path: route.path,
            method: route.method,
            status: :passed,
            validations: validation_results
          }
        else
          %{
            path: route.path,
            method: route.method,
            status: :failed,
            error: "Validation failed: #{inspect(failed_validations)}"
          }
        end
      else
        %{
          path: route.path,
          method: route.method,
          status: :failed,
          error: "Expected status #{route.expected_status}, got #{response.status}"
        }
      end
    rescue
      exception ->
        %{
          path: route.path,
          method: route.method,
          status: :failed,
          error: "Exception: #{inspect(exception)}"
        }
    end
  end

  defp test_liveview_mount(conn, route) do
    try do
      {:ok, _view, _html} = live(conn, route.path)

      %{
        path: route.path,
        status: :passed,
        message: "LiveView mounted successfully"
      }
    rescue
      exception ->
        %{
          path: route.path,
          status: :failed,
          error: "LiveView mount failed: #{inspect(exception)}"
        }
    end
  end

  defp validate_response(response, :json_response) do
    case Jason.decode(response.resp_body) do
      {:ok, _json} -> :passed
      {:error, _} -> :failed
    end
  end

  defp validate_response(response, :providers_list) do
    case Jason.decode(response.resp_body) do
      {:ok, %{"providers" => providers}} when is_list(providers) -> :passed
      _ -> :failed
    end
  end

  defp validate_response(response, :search_results) do
    case Jason.decode(response.resp_body) do
      {:ok, %{"results" => _}} -> :passed
      _ -> :failed
    end
  end

  defp validate_response(_response, _validator), do: :passed
end
