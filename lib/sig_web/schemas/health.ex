defmodule SigWeb.Schemas.Health do
  @moduledoc """
  OpenAPI schemas for health check endpoints.

  This module defines the response schemas used by the health monitoring
  API endpoints, providing comprehensive documentation and validation for
  system status and readiness checks.
  """

  alias OpenApiSpex.Schema

  defmodule HealthResponse do
    @moduledoc """
    Schema for system health check responses.

    Provides comprehensive system status including component health,
    uptime, and diagnostic information.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "HealthResponse",
        description: "System health status information",
        type: :object,
        properties: %{
          status: %Schema{
            type: :string,
            enum: ["ok", "degraded", "critical"],
            description: "Overall system health status",
            example: "ok"
          },
          timestamp: %Schema{
            type: :string,
            format: :datetime,
            description: "ISO8601 timestamp of health check",
            example: "2024-01-15T10:30:00Z"
          },
          version: %Schema{
            type: :string,
            description: "Application version",
            example: "0.2.3"
          },
          environment: %Schema{
            type: :string,
            description: "Current runtime environment",
            example: "production"
          },
          uptime: %Schema{
            type: :integer,
            description: "System uptime in seconds",
            example: 3600
          },
          node: %Schema{
            type: :string,
            description: "Erlang node identifier",
            example: "sig@localhost"
          },
          checks: %Schema{
            type: :object,
            description: "Individual component health checks",
            properties: %{
              database: %Schema{
                type: :string,
                enum: ["ok", "error"],
                description: "Database connectivity status",
                example: "ok"
              },
              cache: %Schema{
                type: :string,
                enum: ["ok", "error"],
                description: "Cache system status",
                example: "ok"
              },
              external_services: %Schema{
                type: :string,
                enum: ["ok", "error"],
                description: "External service dependencies status",
                example: "ok"
              }
            },
            required: [:database]
          }
        },
        required: [:status, :timestamp, :version, :environment, :uptime, :checks],
        example: %{
          status: "ok",
          timestamp: "2024-01-15T10:30:00Z",
          version: "0.2.3",
          environment: "production",
          uptime: 3600,
          node: "sig@localhost",
          checks: %{
            database: "ok",
            cache: "ok",
            external_services: "ok"
          }
        }
      }
    end
  end

  defmodule ReadinessResponse do
    @moduledoc """
    Schema for readiness probe responses.

    Used by deployment platforms to determine if the application
    is ready to receive traffic.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "ReadinessResponse",
        description: "Application readiness status",
        type: :object,
        properties: %{
          status: %Schema{
            type: :string,
            enum: ["ready", "not_ready"],
            description: "Readiness status",
            example: "ready"
          },
          timestamp: %Schema{
            type: :string,
            format: :datetime,
            description: "ISO8601 timestamp of readiness check",
            example: "2024-01-15T10:30:00Z"
          },
          checks: %Schema{
            type: :object,
            description: "Readiness checks for critical dependencies",
            properties: %{
              database: %Schema{
                type: :string,
                enum: ["ok", "error"],
                description: "Database connectivity",
                example: "ok"
              },
              application: %Schema{
                type: :string,
                enum: ["ok", "error"],
                description: "Application startup completion",
                example: "ok"
              }
            },
            required: [:database, :application]
          }
        },
        required: [:status, :timestamp, :checks],
        example: %{
          status: "ready",
          timestamp: "2024-01-15T10:30:00Z",
          checks: %{
            database: "ok",
            application: "ok"
          }
        }
      }
    end
  end

  defmodule LivenessResponse do
    @moduledoc """
    Schema for liveness probe responses.

    Used by deployment platforms to determine if the application
    is still running and responsive.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "LivenessResponse",
        description: "Application liveness status",
        type: :object,
        properties: %{
          status: %Schema{
            type: :string,
            enum: ["alive"],
            description: "Liveness status (always 'alive' if responding)",
            example: "alive"
          },
          timestamp: %Schema{
            type: :string,
            format: :datetime,
            description: "ISO8601 timestamp of liveness check",
            example: "2024-01-15T10:30:00Z"
          },
          pid: %Schema{
            type: :string,
            description: "Operating system process ID",
            example: "12345"
          },
          node: %Schema{
            type: :string,
            description: "Erlang node identifier",
            example: "sig@localhost"
          }
        },
        required: [:status, :timestamp, :pid, :node],
        example: %{
          status: "alive",
          timestamp: "2024-01-15T10:30:00Z",
          pid: "12345",
          node: "sig@localhost"
        }
      }
    end
  end

  defmodule ErrorResponse do
    @moduledoc """
    Schema for health endpoint error responses.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "HealthErrorResponse",
        description: "Error response from health endpoints",
        type: :object,
        properties: %{
          error: %Schema{
            type: :object,
            properties: %{
              code: %Schema{
                type: :string,
                description: "Error code identifier",
                example: "health_check_failed"
              },
              message: %Schema{
                type: :string,
                description: "Human-readable error message",
                example: "Database connection failed"
              },
              details: %Schema{
                type: :object,
                description: "Additional error context",
                additionalProperties: true,
                example: %{
                  component: "database",
                  reason: "connection_timeout"
                }
              }
            },
            required: [:code, :message]
          }
        },
        required: [:error],
        example: %{
          error: %{
            code: "health_check_failed",
            message: "One or more system components are unhealthy",
            details: %{
              failed_checks: ["database", "external_services"]
            }
          }
        }
      }
    end
  end
end
