defmodule SigWeb.Schemas.Blackboard do
  @moduledoc """
  OpenAPI schemas for the Blackboard API endpoints.

  This module defines the request and response schemas used by the Blackboard
  REST API, providing comprehensive documentation and validation for all
  blackboard operations including emit, fetch, and subscribe endpoints.

  These schemas integrate with OpenApiSpex to generate automatic API
  documentation and enable client SDK generation.

  ## Schema Overview

  - `BbMessage` - Complete blackboard message structure with envelope
  - `EmitRequest` - Request schema for posting messages
  - `EmitResponse` - Response schema for emit operations
  - `MessagesResponse` - Response schema for message queries
  - `SubscribeRequest` - Parameters for SSE subscriptions
  - `ErrorResponse` - Standardized error response format

  ## Integration

  These schemas are used by:
  - `SigWeb.BlackboardController` for request/response validation
  - OpenApiSpex for automatic documentation generation
  - Client SDKs for type-safe API interactions
  """

  alias OpenApiSpex.Schema

  defmodule BbMessage do
    @moduledoc """
    Schema for a complete blackboard message with envelope structure.

    Represents a message stored in the blackboard system, including
    all metadata, indexing information, and the actual payload.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "BbMessage",
        description: "A complete blackboard message with envelope metadata",
        type: :object,
        properties: %{
          id: %Schema{
            type: :string,
            description: "Unique message identifier",
            example: "msg~bb~default~board~1k7x8p9q2w"
          },
          bb_id: %Schema{
            type: :string,
            description: "Blackboard identifier containing this message",
            example: "agent_coordination"
          },
          ns: %Schema{
            type: :string,
            description: "Namespace for message organization",
            example: "default"
          },
          kind: %Schema{
            type: :string,
            description: "Message type/category",
            example: "message"
          },
          meta: %Schema{
            type: :object,
            description: "Message metadata including versioning and timestamps",
            properties: %{
              rev: %Schema{type: :integer, description: "Revision number", example: 1},
              created_at: %Schema{
                type: :string,
                format: :datetime,
                description: "Creation timestamp"
              },
              updated_at: %Schema{
                type: :string,
                format: :datetime,
                description: "Last update timestamp"
              },
              ttl: %Schema{
                type: :integer,
                description: "Time-to-live in seconds (null for permanent)",
                nullable: true
              },
              tags: %Schema{
                type: :array,
                items: %Schema{type: :string},
                description: "Message tags for categorization"
              },
              provenance: %Schema{
                type: :object,
                description: "Message origin and authorship information",
                properties: %{
                  origin: %Schema{type: :string, example: "blackboard_api"},
                  actor: %Schema{type: :string, example: "user_123"},
                  timestamp: %Schema{type: :string, format: :datetime}
                }
              }
            },
            required: [:rev, :created_at, :updated_at]
          },
          value: %Schema{
            type: :object,
            description: "Message payload/content",
            additionalProperties: true
          },
          indexes: %Schema{
            type: :object,
            description: "Indexed fields for efficient querying",
            additionalProperties: true
          },
          refs: %Schema{
            type: :array,
            items: %Schema{type: :string},
            description: "References to other messages or entities"
          }
        },
        required: [:id, :bb_id, :ns, :kind, :meta, :value],
        example: %{
          id: "msg~bb~default~board~1k7x8p9q2w",
          bb_id: "agent_coordination",
          ns: "default",
          kind: "message",
          meta: %{
            rev: 1,
            created_at: "2024-01-15T10:30:00Z",
            updated_at: "2024-01-15T10:30:00Z",
            ttl: nil,
            tags: ["urgent", "task"],
            provenance: %{
              origin: "blackboard_api",
              actor: "agent_worker_1",
              timestamp: "2024-01-15T10:30:00Z"
            }
          },
          value: %{
            text: "Task completed successfully",
            agent_id: "worker_1",
            result: %{status: "success", data_processed: 1000}
          },
          indexes: %{
            agent_id: "worker_1",
            status: "completed"
          },
          refs: []
        }
      }
    end
  end

  defmodule EmitRequest do
    @moduledoc """
    Schema for blackboard message emit requests.

    Defines the structure for posting new messages to the blackboard,
    including required fields and optional metadata.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "EmitRequest",
        description: "Request to emit a message to the blackboard",
        type: :object,
        properties: %{
          ns: %Schema{
            type: :string,
            description: "Namespace for message organization",
            example: "agents"
          },
          topic: %Schema{
            type: :string,
            description: "Topic/blackboard identifier",
            example: "coordination"
          },
          payload: %Schema{
            type: :object,
            description: "Message content/payload",
            additionalProperties: true,
            example: %{
              text: "Hello from the API!",
              sender: "api_client",
              priority: "normal"
            }
          },
          ttl_ms: %Schema{
            type: :integer,
            minimum: 0,
            description: "Time-to-live in milliseconds (0 for permanent)",
            example: 0
          },
          meta: %Schema{
            type: :object,
            description: "Additional metadata for the message",
            additionalProperties: true,
            example: %{
              tags: ["api", "external"],
              actor: "api_client_123"
            }
          }
        },
        required: [:ns, :topic, :payload],
        example: %{
          ns: "agents",
          topic: "coordination",
          payload: %{
            text: "New task available",
            task_type: "data_processing",
            priority: "high"
          },
          ttl_ms: 3_600_000,
          meta: %{
            tags: ["task", "urgent"],
            actor: "system_scheduler"
          }
        }
      }
    end
  end

  defmodule EmitResponse do
    @moduledoc """
    Schema for blackboard message emit responses.

    Provides confirmation details for successfully posted messages,
    including the assigned ID and key metadata.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "EmitResponse",
        description: "Response from a successful emit operation",
        type: :object,
        properties: %{
          id: %Schema{
            type: :string,
            description: "Assigned message identifier",
            example: "msg~bb~default~board~1k7x8p9q2w"
          },
          ns: %Schema{
            type: :string,
            description: "Message namespace",
            example: "agents"
          },
          topic: %Schema{
            type: :string,
            description: "Target topic/blackboard",
            example: "coordination"
          },
          seq: %Schema{
            type: :integer,
            description: "Sequence number in the topic",
            example: 42
          },
          inserted_at: %Schema{
            type: :integer,
            description: "Insertion timestamp (Unix milliseconds)",
            example: 1_642_247_400_000
          }
        },
        required: [:id, :ns, :topic, :seq, :inserted_at],
        example: %{
          id: "msg~bb~default~board~1k7x8p9q2w",
          ns: "agents",
          topic: "coordination",
          seq: 42,
          inserted_at: 1_642_247_400_000
        }
      }
    end
  end

  defmodule MessagesResponse do
    @moduledoc """
    Schema for blackboard message query responses.

    Contains an array of messages matching the query criteria,
    along with pagination information for large result sets.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "MessagesResponse",
        description: "Response containing an array of blackboard messages",
        type: :object,
        properties: %{
          items: %Schema{
            type: :array,
            items: BbMessage.schema(),
            description: "Array of messages matching the query"
          },
          next_seq: %Schema{
            type: :integer,
            description: "Sequence number for pagination (next page starts here)",
            example: 100
          },
          total_count: %Schema{
            type: :integer,
            description: "Total number of messages in the topic",
            example: 1500
          },
          has_more: %Schema{
            type: :boolean,
            description: "Whether more messages are available",
            example: true
          }
        },
        required: [:items, :next_seq],
        example: %{
          items: [
            %{
              id: "msg~bb~default~board~1k7x8p9q2w",
              bb_id: "agent_coordination",
              ns: "default",
              kind: "message",
              meta: %{
                rev: 1,
                created_at: "2024-01-15T10:30:00Z",
                updated_at: "2024-01-15T10:30:00Z"
              },
              value: %{text: "Hello from blackboard!"},
              indexes: %{},
              refs: []
            }
          ],
          next_seq: 43,
          total_count: 150,
          has_more: true
        }
      }
    end
  end

  defmodule SubscribeRequest do
    @moduledoc """
    Schema for blackboard subscription parameters.

    Defines the parameters for establishing SSE subscriptions
    to blackboard topics with optional filtering.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "SubscribeRequest",
        description: "Parameters for subscribing to blackboard events",
        type: :object,
        properties: %{
          ns: %Schema{
            type: :string,
            description: "Namespace to subscribe to",
            example: "agents"
          },
          topic: %Schema{
            type: :string,
            description: "Topic/blackboard to subscribe to",
            example: "coordination"
          },
          since_seq: %Schema{
            type: :integer,
            description: "Start from this sequence number (for historical replay)",
            nullable: true,
            example: 100
          },
          pattern: %Schema{
            type: :object,
            description: "Optional filter pattern for selective subscriptions",
            additionalProperties: true,
            example: %{kind: "task", status: "pending"}
          }
        },
        required: [:ns, :topic]
      }
    end
  end

  defmodule ErrorResponse do
    @moduledoc """
    Schema for standardized API error responses.

    Provides consistent error reporting across all blackboard
    API endpoints with structured error codes and context.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "ErrorResponse",
        description: "Standardized error response",
        type: :object,
        properties: %{
          error: %Schema{
            type: :object,
            properties: %{
              code: %Schema{
                type: :string,
                description: "Error code identifier",
                example: "invalid_request"
              },
              message: %Schema{
                type: :string,
                description: "Human-readable error message",
                example: "Invalid namespace format"
              },
              details: %Schema{
                type: :object,
                description: "Additional error context",
                additionalProperties: true,
                example: %{
                  field: "ns",
                  expected_format: "alphanumeric_with_underscores"
                }
              }
            },
            required: [:code, :message]
          }
        },
        required: [:error],
        example: %{
          error: %{
            code: "invalid_request",
            message: "Missing required field: payload",
            details: %{
              field: "payload",
              required: true
            }
          }
        }
      }
    end
  end

  defmodule HealthResponse do
    @moduledoc """
    Schema for blackboard system health responses.

    Provides structured health check information including
    system status, statistics, and diagnostic data.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        # Distinct from SigWeb.Schemas.Health.HealthResponse: OpenApiSpex keys schemas by title
        title: "BlackboardHealthResponse",
        description: "Blackboard system health information",
        type: :object,
        properties: %{
          status: %Schema{
            type: :string,
            enum: ["healthy", "degraded", "error"],
            description: "Overall system health status",
            example: "healthy"
          },
          uptime_seconds: %Schema{
            type: :integer,
            description: "System uptime in seconds",
            example: 86400
          },
          storage: %Schema{
            type: :object,
            description: "Storage backend statistics",
            properties: %{
              docs: %Schema{type: :integer, description: "Total documents", example: 1250},
              memory_bytes: %Schema{type: :integer, description: "Memory usage", example: 45678},
              engine: %Schema{type: :string, description: "Storage engine type", example: "ets"}
            }
          },
          description: %Schema{
            type: :object,
            description: "System description and configuration",
            additionalProperties: true
          }
        },
        required: [:status, :uptime_seconds, :storage],
        example: %{
          status: "healthy",
          uptime_seconds: 86400,
          storage: %{
            docs: 1250,
            memory_bytes: 45678,
            engine: "ets"
          },
          description: %{
            engine: "ets+wal",
            adapters: %{},
            sinks: [],
            labels: %{}
          }
        }
      }
    end
  end

  defmodule SubscriptionEvent do
    @moduledoc """
    Schema for Server-Sent Events sent to blackboard subscribers.

    Defines the structure of events pushed to clients via SSE,
    including operation type and message data.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "SubscriptionEvent",
        description: "Event sent via Server-Sent Events to subscribers",
        type: :object,
        properties: %{
          event: %Schema{
            type: :string,
            enum: ["message", "bootstrap", "ping", "error"],
            description: "Event type",
            example: "message"
          },
          data: %Schema{
            oneOf: [
              BbMessage.schema(),
              %Schema{
                type: :object,
                properties: %{
                  items: %Schema{type: :array, items: BbMessage.schema()}
                }
              },
              %Schema{type: :object, additionalProperties: true}
            ],
            description: "Event payload (varies by event type)"
          },
          id: %Schema{
            type: :string,
            description: "Event identifier for client tracking",
            example: "evt_123456"
          }
        },
        required: [:event, :data],
        example: %{
          event: "message",
          data: %{
            id: "msg~bb~default~board~1k7x8p9q2w",
            bb_id: "agent_coordination",
            ns: "default",
            kind: "message",
            value: %{text: "New message arrived"}
          },
          id: "evt_123456"
        }
      }
    end
  end

  defmodule StatsResponse do
    @moduledoc """
    Schema for blackboard statistics responses.

    Provides detailed performance and usage statistics
    for monitoring and debugging purposes.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "StatsResponse",
        description: "Blackboard system statistics",
        type: :object,
        properties: %{
          docs: %Schema{
            type: :integer,
            description: "Total number of documents",
            example: 1250
          },
          memory_bytes: %Schema{
            type: :integer,
            description: "Memory usage in bytes",
            example: 45678
          },
          engine: %Schema{
            type: :string,
            description: "Storage engine type",
            example: "ets"
          },
          topics: %Schema{
            type: :object,
            description: "Per-topic statistics, keyed `ns:topic`",
            additionalProperties: %Schema{
              type: :object,
              properties: %{
                count: %Schema{type: :integer, description: "Message count"},
                last_seq: %Schema{type: :integer, description: "Last sequence number"}
              }
            }
          },
          performance: %Schema{
            type: :object,
            description: "Performance metrics",
            properties: %{
              avg_message_size: %Schema{
                type: :number,
                description: "Average message size in bytes"
              },
              ops_per_second: %Schema{type: :number, description: "Operations per second"},
              p95_latency_ms: %Schema{type: :number, description: "95th percentile latency"}
            }
          }
        },
        required: [:docs, :memory_bytes, :engine],
        example: %{
          docs: 1250,
          memory_bytes: 45678,
          engine: "ets",
          topics: %{
            "agents:agent_coordination" => %{count: 500, last_seq: 500},
            "agents:task_queue" => %{count: 750, last_seq: 750}
          },
          performance: %{
            avg_message_size: 128.5,
            ops_per_second: 150.2,
            p95_latency_ms: 5.8
          }
        }
      }
    end
  end
end
