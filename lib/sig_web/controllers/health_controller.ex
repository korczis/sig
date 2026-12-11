defmodule SigWeb.HealthController do
  @moduledoc """
  Health check controller for deployment and monitoring purposes.

  Provides endpoints for verifying application health, readiness, and liveness
  checks required by deployment platforms like Gigalixir, Docker, and Kubernetes.

  ## Endpoints

  - `GET /health` - Basic health check
  - `GET /health/ready` - Readiness probe for deployment
  - `GET /health/live` - Liveness probe for runtime monitoring

  ## Health Check Responses

  All endpoints return JSON responses with standardized health information:

      {
        "status": "ok",
        "timestamp": "2024-12-19T10:30:00Z",
        "version": "0.2.1",
        "environment": "production",
        "uptime": 3600,
        "checks": {
          "database": "ok",
          "cache": "ok",
          "external_services": "ok"
        }
      }

  ## Error Responses

  When health checks fail, appropriate HTTP status codes are returned:
  - 200: All systems healthy
  - 503: Service unavailable (degraded health)
  - 500: Internal server error (critical failure)

  ## Architecture Decision Record Compliance

  This module implements requirements from:
  - ADR-0001: Core System Instructions (no fabrication, reliable operations)
  - ADR-0002: Project Instructions & Workflow (deployment safety)
  """

  use SigWeb, :controller
  use OpenApiSpex.ControllerSpecs

  require Logger
  alias Ecto.Adapters.SQL

  alias SigWeb.Schemas.Health.{
    HealthResponse,
    ReadinessResponse,
    LivenessResponse,
    ErrorResponse
  }

  # OpenAPI operation definitions

  operation(:index,
    summary: "System health check",
    description: "Get comprehensive system health status including component checks",
    tags: ["health"],
    responses: [
      ok: {"System is healthy", "application/json", HealthResponse},
      service_unavailable: {"System is degraded", "application/json", HealthResponse},
      internal_server_error: {"Critical system failure", "application/json", ErrorResponse}
    ]
  )

  operation(:ready,
    summary: "Readiness probe",
    description:
      "Check if application is ready to receive traffic (used by deployment platforms)",
    tags: ["health"],
    responses: [
      ok: {"Application is ready", "application/json", ReadinessResponse},
      service_unavailable: {"Application not ready", "application/json", ReadinessResponse}
    ]
  )

  operation(:live,
    summary: "Liveness probe",
    description: "Check if application is alive and responsive (used by deployment platforms)",
    tags: ["health"],
    responses: [
      ok: {"Application is alive", "application/json", LivenessResponse}
    ]
  )

  @doc """
  Basic health check endpoint.

  Returns application health status including version, environment,
  uptime, and basic system checks.

  ## Response Format

      {
        "status": "ok|degraded|critical",
        "timestamp": "ISO8601 timestamp",
        "version": "application version",
        "environment": "current environment",
        "uptime": "uptime in seconds",
        "checks": {
          "database": "ok|error",
          "cache": "ok|error",
          "external_services": "ok|error"
        }
      }
  """
  def index(conn, _params) do
    health_data = get_health_status()

    status_code =
      case health_data.status do
        "ok" -> 200
        "degraded" -> 503
        "critical" -> 500
        _ -> 500
      end

    conn
    |> put_status(status_code)
    |> json(health_data)
  end

  @doc """
  Readiness probe endpoint.

  Used by deployment platforms to determine if the application
  is ready to receive traffic. Checks critical dependencies
  like database connectivity.
  """
  def ready(conn, _params) do
    readiness_checks = %{
      database: check_database_connectivity(),
      application: check_application_readiness()
    }

    all_ready = Enum.all?(readiness_checks, fn {_key, status} -> status == "ok" end)

    response = %{
      status: if(all_ready, do: "ready", else: "not_ready"),
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      checks: readiness_checks
    }

    status_code = if all_ready, do: 200, else: 503

    conn
    |> put_status(status_code)
    |> json(response)
  end

  @doc """
  Liveness probe endpoint.

  Used by deployment platforms to determine if the application
  is still running and responsive. This is a minimal check
  that should always succeed unless the application is completely down.
  """
  def live(conn, _params) do
    response = %{
      status: "alive",
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      pid: System.pid(),
      node: Node.self()
    }

    json(conn, response)
  end

  # Private helper functions for health checks

  defp get_health_status do
    checks = %{
      database: check_database_connectivity(),
      cache: check_cache_connectivity(),
      external_services: check_external_services()
    }

    overall_status = determine_overall_status(checks)

    %{
      status: overall_status,
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      version: Application.spec(:sig, :vsn) |> to_string(),
      environment: get_environment(),
      uptime: get_uptime_seconds(),
      node: Node.self(),
      checks: checks
    }
  end

  defp check_database_connectivity do
    try do
      case SQL.query(Sig.Repo, "SELECT 1", []) do
        {:ok, _} -> "ok"
        {:error, _} -> "error"
      end
    rescue
      _ -> "error"
    end
  end

  defp check_cache_connectivity do
    # If using a cache like Redis or ETS, check connectivity here
    # For now, return ok as we don't have a specific cache configured
    "ok"
  end

  defp check_external_services do
    # Check any external service dependencies here
    # For now, return ok as we don't have critical external dependencies
    "ok"
  end

  defp check_application_readiness do
    # Check if all required application components are started
    case Application.started_applications() |> Enum.find(fn {app, _, _} -> app == :sig end) do
      nil -> "error"
      _ -> "ok"
    end
  end

  defp determine_overall_status(checks) do
    check_values = Map.values(checks)

    cond do
      Enum.all?(check_values, &(&1 == "ok")) ->
        "ok"

      Enum.any?(check_values, &(&1 == "error")) ->
        case Enum.count(check_values, &(&1 == "error")) do
          count when count >= length(check_values) / 2 -> "critical"
          _ -> "degraded"
        end

      true ->
        "ok"
    end
  end

  defp get_environment do
    Application.get_env(:sig, :environment, "development") |> to_string()
  end

  defp get_uptime_seconds do
    {uptime_ms, _} = :erlang.statistics(:wall_clock)
    div(uptime_ms, 1000)
  end
end
