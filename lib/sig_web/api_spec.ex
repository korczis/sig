defmodule SigWeb.ApiSpec do
  @moduledoc """
  OpenAPI specification for the Sig Blackboard API.

  This module defines the complete OpenAPI 3.0 specification for the
  blackboard REST API, including all endpoints, schemas, security
  definitions, and documentation metadata.

  ## Features

  - Complete OpenAPI 3.0 specification
  - Automatic schema resolution from controller operations
  - Security definitions for bearer token authentication
  - Comprehensive endpoint documentation
  - Integration with Swagger UI for interactive documentation

  ## Usage

  This module is automatically used by OpenApiSpex to generate:
  - JSON API specification at `/api/openapi.json`
  - Interactive Swagger UI at `/api/swagger`
  - Client SDK generation support

  ## Integration

  The specification is built from:
  - Controller operation definitions in `SigWeb.BlackboardController`
  - Schema definitions in `SigWeb.Schemas.Blackboard`
  - Router-based path discovery
  - Automatic security requirement inference

  ## Endpoints Documented

  - `POST /api/blackboard/emit` - Emit messages to blackboard
  - `GET /api/blackboard/messages` - Query blackboard messages
  - `GET /api/blackboard/subscribe` - Subscribe to real-time events
  - `GET /api/blackboard/health` - System health check
  - `GET /api/blackboard/stats` - Detailed system statistics
  """

  alias OpenApiSpex.{OpenApi, Info, Server, Components, SecurityScheme}
  alias OpenApiSpex.Tag

  @behaviour OpenApi

  @impl OpenApi
  def spec do
    %OpenApi{
      info: %Info{
        title: "Sig API - Blackboard & LLM Integration",
        description: """
        REST API for the Sig multi-agent system with blackboard coordination and LLM integration.

        The API provides unified access to:
        - **Health Monitoring**: System status and readiness checks
        - **Blackboard System**: Multi-agent coordination and messaging
        - **LLM Chat**: Multi-backend AI conversation endpoints

        ## Key Features

        - **Health Checks**: Monitor system status and readiness
        - **Blackboard Entries**: Query coordination messages and tasks
        - **LLM Chat**: Multi-backend AI conversations (claude, chatgpt, ollama, lm-studio)
        - **Circuit Breaker**: Fault-tolerant LLM request handling
        - **Rate Limiting**: Per-user and per-backend request limiting
        - **Comprehensive Telemetry**: Request tracking and performance monitoring

        ## Authentication

        API endpoints support bearer token authentication. Include your token
        in the Authorization header:

        ```
        Authorization: Bearer your-api-token
        ```

        ## Rate Limiting

        API endpoints are rate limited to prevent abuse:
        - Default: 60 requests per minute per user/channel/backend
        - Headers include current limit status  
        - HTTP 429 returned with Retry-After header when limits exceeded

        ## LLM Backend Support

        Chat endpoints support multiple LLM backends:
        - **claude**: Anthropic Claude models
        - **chatgpt**: OpenAI GPT models  
        - **ollama**: Local Ollama models
        - **lm-studio**: Local LM Studio models

        Each backend includes circuit breaker protection with retry logic and fallback responses.
        """,
        version: "1.0.0",
        contact: %{
          name: "Sig Development Team",
          url: "https://github.com/korczis/sig",
          email: "support@sig-platform.dev"
        },
        license: %{
          name: "MIT",
          url: "https://opensource.org/licenses/MIT"
        }
      },
      # Paths come from the router and already start with /api, so servers are the hosts.
      # Only the Phoenix app serves this API, and it has no public host while Fly.io is
      # dormant (.ai/repo/adrs/0003): the copy published on GitHub Pages documents it only.
      servers: [
        %Server{url: "/", description: "The Phoenix app serving this document"},
        %Server{url: "http://localhost:4000", description: "Local development (mix phx.server)"}
      ],
      paths: OpenApiSpex.Paths.from_router(SigWeb.Router),
      components: %Components{
        securitySchemes: %{
          "bearerAuth" => %SecurityScheme{
            type: "http",
            scheme: "bearer",
            bearerFormat: "JWT",
            description: """
            Bearer token authentication for API access.

            Include your token in the Authorization header:
            `Authorization: Bearer your-api-token`

            Tokens can be obtained through the web interface or
            by contacting the system administrator.
            """
          }
        }
      },
      security: [
        %{"bearerAuth" => []}
      ],
      tags: [
        %Tag{
          name: "health",
          description: """
          System health monitoring and status endpoints.

          Provides information about:
          - Overall system health status
          - Component readiness and availability
          - Performance metrics and uptime
          - Database connectivity status
          """
        },
        %Tag{
          name: "blackboard",
          description: """
          Blackboard system operations for multi-agent coordination.

          The blackboard serves as the communication backbone for the
          Sig multi-agent system, providing:

          - **Message Exchange**: Real-time messaging between agents
          - **Task Coordination**: Work distribution and claiming
          - **Event Distribution**: Live updates via Server-Sent Events
          - **Entry Queries**: Simple message and task listing
          """
        },
        %Tag{
          name: "chat",
          description: """
          LLM-powered chat endpoints with multi-backend support.

          Provides AI conversation capabilities with:
          - **Multi-backend Support**: claude, chatgpt, ollama, lm-studio
          - **Circuit Breaker**: Fault-tolerant request handling
          - **Rate Limiting**: Per-user/channel/backend limits
          - **Fallback Responses**: Graceful error handling
          - **Comprehensive Telemetry**: Request tracking and monitoring
          """
        }
      ],
      externalDocs: %{
        description: "Sig Blackboard Documentation",
        url:
          "https://github.com/korczis/sig/blob/main/docs/adrs/adr-0010-blackboard-system-architecture.md"
      }
    }
    |> OpenApiSpex.resolve_schema_modules()
  end

  @doc """
  Generate the OpenAPI specification as JSON.

  This function is used by the `/api/openapi.json` endpoint
  to serve the machine-readable API specification.
  """
  @spec json_spec() :: String.t()
  def json_spec do
    spec() |> Jason.encode!(pretty: true)
  end

  @doc """
  Get API version information.

  Returns version metadata for the API specification
  and related system components.
  """
  @spec version_info() :: map()
  def version_info do
    spec = spec()

    %{
      api_version: spec.info.version,
      openapi_version: "3.0.3",
      last_updated: DateTime.utc_now() |> DateTime.to_iso8601(),
      endpoints: count_endpoints(spec),
      schemas: count_schemas(spec)
    }
  end

  # Private functions

  defp count_endpoints(spec) do
    spec.paths
    |> Enum.reduce(0, fn {_path, path_item}, acc ->
      operations =
        Map.keys(path_item) |> Enum.reject(&(&1 in [:summary, :description, :parameters]))

      acc + length(operations)
    end)
  end

  defp count_schemas(spec) do
    case spec.components do
      %{schemas: schemas} when is_map(schemas) -> map_size(schemas)
      _ -> 0
    end
  end
end
