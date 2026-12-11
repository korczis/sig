defmodule SigWeb.Schemas.Base do
  @moduledoc """
  Base schema definitions for Single Source of Truth (SSoT) across REST and GraphQL.

  This module provides shared schema components that can be used by:
  - OpenAPI/REST endpoints (via OpenApiSpex)
  - GraphQL endpoints (via Absinthe) - future implementation
  - JSON Schema validation
  - Client SDK generation

  ## Design Principles

  1. **Single Source of Truth**: Schema definitions live here and are reused everywhere
  2. **Forward Compatible**: Designed to work with future GraphQL (Absinthe) implementation
  3. **Validation Ready**: Includes comprehensive validation rules and examples
  4. **Documentation First**: Rich descriptions and examples for great DX
  """

  alias OpenApiSpex.Schema

  @doc """
  Common field definitions that can be reused across schemas.
  These will also be used for GraphQL type definitions later.
  """

  def timestamp_field(description, example \\ "2024-01-15T10:30:00Z") do
    %Schema{
      type: :string,
      format: :"date-time",
      description: description,
      example: example,
      pattern: "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}(\\.\\d{3})?Z$"
    }
  end

  def id_field(description, example) do
    %Schema{
      type: :string,
      description: description,
      example: example,
      minLength: 1,
      maxLength: 255,
      pattern: "^[a-zA-Z0-9_~-]+$"
    }
  end

  def backend_field do
    %Schema{
      type: :string,
      enum: ["claude", "chatgpt", "ollama", "lm-studio"],
      description: """
      **LLM backend to use for processing**

      | Backend | Provider | Speed | Quality | Use Case |
      |---------|----------|-------|---------|----------|
      | `claude` | Anthropic | ⚡️ Fast | ⭐️⭐️⭐️⭐️⭐️ | General purpose, reasoning |
      | `chatgpt` | OpenAI | ⚡️ Fast | ⭐️⭐️⭐️⭐️ | Creative writing, coding |
      | `ollama` | Local | 🐌 Slow | ⭐️⭐️⭐️ | Private/sensitive data |
      | `lm-studio` | Local | 🐌 Slow | ⭐️⭐️⭐️ | Development/testing |
      """,
      example: "claude"
    }
  end

  def channel_field do
    %Schema{
      type: :string,
      description: """
      **Channel name for grouping conversations**

      Channels provide logical separation and are used for:
      - Rate limiting (per channel limits)  
      - Access control (channel permissions)
      - Analytics and monitoring
      - Message organization
      """,
      example: "general",
      pattern: "^[a-zA-Z0-9_-]+$",
      minLength: 1,
      maxLength: 50,
      examples: [
        "general",
        "support",
        "development",
        "marketing",
        "team-alpha",
        "project-xyz"
      ]
    }
  end

  def status_field(allowed_values, description) do
    %Schema{
      type: :string,
      enum: allowed_values,
      description: description,
      example: List.first(allowed_values)
    }
  end

  def metadata_field(description) do
    %Schema{
      type: :object,
      description: description,
      additionalProperties: true,
      examples: [
        %{
          model: "claude-sonnet-5-5",
          tokens_used: 156,
          processing_time_ms: 1247,
          finish_reason: "stop"
        }
      ]
    }
  end

  @doc """
  Standard pagination fields used across all paginated endpoints.
  Forward-compatible with GraphQL cursor-based pagination.
  """
  def pagination_fields do
    %{
      limit: %Schema{
        type: :integer,
        description: """
        **Maximum number of items to return**

        - Minimum: 1
        - Maximum: 100 (to prevent abuse)
        - Default: 10
        """,
        minimum: 1,
        maximum: 100,
        default: 10,
        example: 10
      },
      cursor: %Schema{
        type: :string,
        description: """
        **Pagination cursor for fetching next page**

        Use the `next_cursor` from the previous response.
        Opaque string that should not be parsed by clients.
        """,
        example: "eyJ0cyI6MTY0MjI0NzQwMDAwMH0=",
        nullable: true
      },
      next_cursor: %Schema{
        type: :string,
        description: "Cursor for the next page of results",
        example: "eyJ0cyI6MTY0MjI0NzQwMDAwMH0=",
        nullable: true
      },
      has_more: %Schema{
        type: :boolean,
        description: "Whether more results are available",
        example: true
      },
      total_count: %Schema{
        type: :integer,
        description: """
        **Approximate total count of items**

        Note: This is an estimate and may not be exact for large datasets.
        Use for UI pagination indicators only.
        """,
        example: 1500,
        minimum: 0
      }
    }
  end

  @doc """
  Rate limiting headers that appear in response headers.
  These will also be useful for GraphQL extensions.
  """
  def rate_limit_headers do
    %{
      "X-RateLimit-Limit" => %Schema{
        type: :integer,
        description: "Number of requests allowed per time window",
        example: 60
      },
      "X-RateLimit-Remaining" => %Schema{
        type: :integer,
        description: "Number of requests remaining in current time window",
        example: 45
      },
      "X-RateLimit-Reset" => %Schema{
        type: :integer,
        description: "Unix timestamp when the rate limit resets",
        example: 1_642_252_800
      },
      "Retry-After" => %Schema{
        type: :integer,
        description: "Seconds to wait before retrying (when rate limited)",
        example: 60
      }
    }
  end

  @doc """
  Common callback schemas for async operations and webhooks.
  These provide a foundation for future event-driven features.
  """
  def callback_schemas do
    %{
      "chatCompletionCallback" => %{
        "{$request.body#/callback_url}" => %{
          "post" => %{
            "requestBody" => %{
              "required" => true,
              "content" => %{
                "application/json" => %{
                  "schema" => %{
                    "type" => "object",
                    "properties" => %{
                      "event" => %{
                        "type" => "string",
                        "enum" => ["completion", "error", "progress"],
                        "description" => "Type of callback event"
                      },
                      "request_id" => %{
                        "type" => "string",
                        "description" => "Original request identifier"
                      },
                      "data" => %{
                        "type" => "object",
                        "description" => "Event-specific data payload"
                      },
                      "timestamp" => %{
                        "type" => "string",
                        "format" => "date-time",
                        "description" => "When the event occurred"
                      }
                    },
                    "required" => ["event", "request_id", "timestamp"]
                  }
                }
              }
            },
            "responses" => %{
              "200" => %{
                "description" => "Callback received and processed successfully"
              }
            }
          }
        }
      }
    }
  end

  @doc """
  Security schemes that will be used across REST and GraphQL.
  """
  def security_schemes do
    %{
      "bearerAuth" => %{
        "type" => "http",
        "scheme" => "bearer",
        "description" => """
        **Bearer token authentication**

        Include your API token in the Authorization header:
        ```
        Authorization: Bearer your-api-token
        ```

        To obtain a token, contact your system administrator or use the authentication endpoint.
        """
      },
      "apiKeyAuth" => %{
        "type" => "apiKey",
        "in" => "header",
        "name" => "X-API-Key",
        "description" => """
        **API Key authentication** 

        Include your API key in the X-API-Key header:
        ```
        X-API-Key: your-api-key
        ```
        """
      }
    }
  end

  @doc """
  Links between operations - shows relationships for better API discovery.
  This will be especially useful for GraphQL where relationships are first-class.
  """
  def operation_links do
    %{
      "GetChatFollowUp" => %{
        "operationId" => "getChat",
        "parameters" => %{
          "channel" => "$response.body#/channel"
        },
        "description" => "Get more messages from the same channel"
      },
      "RetryWithDifferentBackend" => %{
        "operationId" => "createChatMessage",
        "parameters" => %{
          "channel" => "$response.body#/channel"
        },
        "requestBody" => %{
          "backend" => "chatgpt",
          "message" => "$request.body#/message"
        },
        "description" => "Retry the same message with a different backend if the first one fails"
      }
    }
  end

  @doc """
  Forward-compatible field definitions that work with both OpenAPI and GraphQL.
  When we add Absinthe, these can be converted to GraphQL types.
  """
  def graphql_compatible_type(openapi_schema) do
    # This is a placeholder for future GraphQL integration
    # We'll expand this when implementing Absinthe
    %{
      openapi: openapi_schema
      # Future: graphql: convert_to_graphql_type(openapi_schema)
    }
  end

  @doc """
  Validation rules that can be shared between REST and GraphQL.
  """
  def shared_validations do
    %{
      message_content: [
        min_length: 1,
        max_length: 10_000,
        pattern: ~r/^.+$/,
        description: "Message content cannot be empty and must be reasonable length"
      ],
      channel_name: [
        pattern: ~r/^[a-zA-Z0-9_-]+$/,
        min_length: 1,
        max_length: 50,
        description: "Channel names must be alphanumeric with hyphens/underscores only"
      ],
      backend_timeout: [
        minimum: 1_000,
        maximum: 120_000,
        description: "Timeout must be between 1 second and 2 minutes"
      ]
    }
  end
end
