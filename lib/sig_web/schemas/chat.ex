defmodule SigWeb.Schemas.Chat do
  @moduledoc """
  OpenAPI schemas for chat endpoints with LLM backend integration.

  This module defines the request and response schemas used by the chat
  API endpoints, providing comprehensive documentation and validation for
  multi-backend LLM conversations.

  ## Design Philosophy

  - **Single Source of Truth**: Reuses base schema components
  - **Forward Compatible**: Designed to work with future GraphQL (Absinthe) 
  - **Callback Support**: Includes webhook/callback schemas for async operations
  - **Rich Examples**: Multiple realistic examples for great DX
  - **Validation Ready**: Comprehensive validation rules and patterns

  ## Future GraphQL Integration

  These schemas are designed to be easily convertible to GraphQL types
  when we implement Absinthe. The structure supports both REST and GraphQL
  paradigms with shared validation and documentation.
  """

  alias OpenApiSpex.Schema
  alias SigWeb.Schemas.Base

  defmodule ChatRequest do
    @moduledoc """
    Schema for chat message requests with comprehensive validation and examples.

    Uses base schema components for consistency and forward compatibility
    with GraphQL. Includes webhook callback support for async operations.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "ChatRequest",
        description: """
        **Chat message request with LLM backend selection**

        Supports synchronous and asynchronous processing modes with comprehensive
        configuration options and callback support for long-running operations.
        """,
        type: :object,
        properties: %{
          backend: Base.backend_field(),
          message: %Schema{
            type: :string,
            description: """
            **Message content to send to the LLM**

            Supports plain text, markdown, and structured prompts. Consider these guidelines:
            - **Questions**: Be specific and provide context
            - **Instructions**: Use clear, actionable language  
            - **Code**: Include language and context
            - **Creative**: Specify tone, style, and format desired
            """,
            example:
              "Explain the benefits of using Elixir for web development, focusing on concurrency and fault tolerance.",
            minLength: 1,
            maxLength: 10_000,
            examples: [
              "What are the key benefits of using Elixir for web development?",
              "Write a Python function that processes user input and validates email addresses.",
              "Create a marketing email subject line for a new SaaS product launch.",
              "Explain quantum computing in simple terms for a high school student.",
              "Review this code for potential security issues:\n\n```python\ndef login(username, password):\n  if username == 'admin' and password == 'password123':\n    return True\n```"
            ]
          },
          opts: %Schema{
            type: :object,
            description: "**Optional LLM configuration parameters**",
            properties: %{
              max_tokens: %Schema{
                type: :integer,
                minimum: 1,
                maximum: 4000,
                default: 1000,
                description: """
                **Maximum tokens to generate in response**

                - **Short answers**: 100-300 tokens
                - **Detailed explanations**: 500-1000 tokens  
                - **Long-form content**: 1000-4000 tokens
                - **Code generation**: 500-2000 tokens
                """,
                example: 1000
              },
              temperature: %Schema{
                type: :number,
                minimum: 0.0,
                maximum: 2.0,
                default: 0.8,
                description: """
                **Sampling temperature for response creativity**

                - **0.0-0.3**: Deterministic, factual responses
                - **0.4-0.7**: Balanced creativity and accuracy
                - **0.8-1.2**: Creative, varied responses
                - **1.3-2.0**: Highly creative, experimental
                """,
                example: 0.8
              },
              model: %Schema{
                type: :string,
                description: """
                **Specific model to use (backend-dependent)**

                Leave empty to use the default model for the backend.
                Available models vary by backend - see backend documentation.
                """,
                example: "claude-sonnet-5-5",
                examples: [
                  "claude-sonnet-5-5",
                  "claude-haiku-5-5",
                  "gpt-4",
                  "gpt-3.5-turbo",
                  "llama2:7b",
                  "mistral:7b"
                ]
              },
              timeout: %Schema{
                type: :integer,
                minimum: 1_000,
                maximum: 120_000,
                default: 30_000,
                description: """
                **Request timeout in milliseconds**

                - **Quick responses**: 5,000-15,000ms
                - **Standard processing**: 15,000-30,000ms
                - **Complex tasks**: 30,000-60,000ms
                - **Long-form generation**: 60,000-120,000ms
                """,
                example: 30_000
              },
              stream: %Schema{
                type: :boolean,
                default: false,
                description: """
                **Enable streaming response (future feature)**

                When enabled, response will be streamed back in real-time
                chunks as the LLM generates content.
                """,
                example: false
              },
              callback_url: %Schema{
                type: :string,
                format: :uri,
                description: """
                **Webhook URL for async processing notifications (future feature)**

                If provided, the request will be processed asynchronously and
                results will be posted to this URL when complete.
                """,
                example: "https://your-app.com/webhooks/chat-completion",
                nullable: true
              }
            },
            additionalProperties: false
          },
          request_id: %Schema{
            type: :string,
            description: """
            **Optional request ID for tracking and correlation**

            If not provided, one will be generated automatically.
            Useful for correlating requests with logs and callbacks.
            """,
            example: "req_123456789",
            pattern: "^[a-zA-Z0-9_-]+$",
            minLength: 1,
            maxLength: 100,
            nullable: true
          }
        },
        required: [:backend, :message],
        additionalProperties: false,
        examples: [
          %{
            backend: "claude",
            message: "What are the benefits of using Elixir for web development?",
            opts: %{
              max_tokens: 500,
              temperature: 0.7
            }
          },
          %{
            backend: "chatgpt",
            message: "Write a Python function that validates email addresses using regex",
            opts: %{
              max_tokens: 300,
              temperature: 0.3,
              model: "gpt-4"
            },
            request_id: "code_gen_001"
          },
          %{
            backend: "ollama",
            message:
              "Review this SQL query for potential security issues:\\nSELECT * FROM users WHERE id = '\" + params[\"id\"] + \"'\";",
            opts: %{
              max_tokens: 400,
              temperature: 0.2,
              timeout: 45_000
            }
          }
        ]
      }
    end
  end

  defmodule ChatResponse do
    @moduledoc """
    Schema for successful chat responses.

    Contains the LLM-generated response along with metadata
    about the request processing and token usage.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "ChatResponse",
        description: "Successful response from LLM backend",
        type: :object,
        properties: %{
          content: %Schema{
            type: :string,
            description: "Generated response content",
            example:
              "Elixir is excellent for web development due to its actor model concurrency..."
          },
          channel: %Schema{
            type: :string,
            description: "Channel where the conversation took place",
            example: "general"
          },
          backend: %Schema{
            type: :string,
            enum: ["claude", "chatgpt", "ollama", "lm-studio"],
            description: "LLM backend that processed the request",
            example: "claude"
          },
          metadata: %Schema{
            type: :object,
            description: "Response metadata and processing information",
            properties: %{
              model: %Schema{
                type: :string,
                description: "Specific model used",
                example: "claude-sonnet-5-5"
              },
              tokens_used: %Schema{
                type: :integer,
                description: "Total tokens consumed (input + output)",
                example: 342
              },
              input_tokens: %Schema{
                type: :integer,
                description: "Input tokens consumed",
                example: 28
              },
              output_tokens: %Schema{
                type: :integer,
                description: "Output tokens generated",
                example: 314
              },
              processing_time_ms: %Schema{
                type: :integer,
                description: "Processing time in milliseconds",
                example: 1250
              },
              finish_reason: %Schema{
                type: :string,
                enum: ["stop", "length", "content_filter", "tool_calls"],
                description: "Reason why generation stopped",
                example: "stop"
              },
              estimated_cost_usd: %Schema{
                type: :number,
                description: "Estimated cost in USD",
                example: 0.0068
              }
            },
            required: [:model, :tokens_used, :processing_time_ms, :finish_reason]
          },
          timestamp: %Schema{
            type: :string,
            format: :datetime,
            description: "Response generation timestamp",
            example: "2024-01-15T10:30:00Z"
          }
        },
        required: [:content, :channel, :backend, :metadata, :timestamp],
        example: %{
          content:
            "Elixir is excellent for web development because it combines the fault-tolerance of Erlang with modern syntax and powerful abstractions like GenServers and Phoenix LiveView.",
          channel: "general",
          backend: "claude",
          metadata: %{
            model: "claude-sonnet-5-5",
            tokens_used: 342,
            input_tokens: 28,
            output_tokens: 314,
            processing_time_ms: 1250,
            finish_reason: "stop",
            estimated_cost_usd: 0.003196
          },
          timestamp: "2024-01-15T10:30:00Z"
        }
      }
    end
  end

  defmodule ChatErrorResponse do
    @moduledoc """
    Schema for chat error responses: what `SigWeb.ChatController` answers when it refuses a
    request (`invalid_request`, `invalid_backend`), when the backend's quota is used up
    (`quota_exceeded`, with the circuit breaker state and a static fallback), when the
    channel's rate limit is hit (`rate_limit_exceeded`, with `retry_after`) and when the
    request crashed (`server_error`). A backend that times out or cannot be reached is
    answered with a `FallbackResponse` (202) instead.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "ChatErrorResponse",
        description: "Error response from chat endpoints",
        type: :object,
        properties: %{
          error: %Schema{
            type: :object,
            properties: %{
              code: %Schema{
                type: :string,
                enum: [
                  "invalid_request",
                  "invalid_backend",
                  "rate_limit_exceeded",
                  "quota_exceeded",
                  "server_error"
                ],
                description: "Error code identifier",
                example: "quota_exceeded"
              },
              message: %Schema{
                type: :string,
                description: "Human-readable error message",
                example: "I've reached my usage limit. Please try again later."
              },
              backend: %Schema{
                type: :string,
                description:
                  "Backend named in the request (as given, also when it is not supported)",
                example: "claude"
              },
              circuit_breaker_state: %Schema{
                type: :string,
                enum: ["closed", "open", "half_open", "unknown"],
                description: "Current circuit breaker state for the backend",
                example: "closed"
              },
              retry_after: %Schema{
                type: :integer,
                description: "Seconds to wait before retrying (for rate limits)",
                example: 60
              },
              fallback_available: %Schema{
                type: :boolean,
                description: "Whether a fallback response is available",
                example: true
              },
              details: %Schema{
                type: :object,
                description: "The fields a request without all required fields was missing",
                additionalProperties: true,
                example: %{
                  required_fields: ["backend", "message"],
                  provided_fields: ["channel", "message"]
                }
              }
            },
            required: [:code, :message]
          },
          fallback: %Schema{
            type: :object,
            description: "Optional fallback response when primary backend fails",
            properties: %{
              content: %Schema{
                type: :string,
                description: "Fallback message content",
                example: "The language model is not reachable right now. Please try again later."
              },
              type: %Schema{
                type: :string,
                enum: ["static", "cached", "alternative_backend"],
                description: "Type of fallback response",
                example: "static"
              }
            }
          }
        },
        required: [:error],
        example: %{
          error: %{
            code: "quota_exceeded",
            message: "I've reached my usage limit. Please try again later.",
            backend: "claude",
            circuit_breaker_state: "closed",
            fallback_available: true
          },
          fallback: %{
            content: "I've reached my usage limit. Please try again later.",
            type: "static"
          }
        }
      }
    end
  end

  defmodule FallbackResponse do
    @moduledoc """
    Schema for fallback responses when primary LLM backends fail.

    Provides structured fallback content to maintain user experience
    during backend outages or circuit breaker activation.
    """

    @behaviour OpenApiSpex.Schema

    @impl true
    def schema do
      %Schema{
        title: "FallbackResponse",
        description: "Fallback response when primary backend is unavailable",
        type: :object,
        properties: %{
          content: %Schema{
            type: :string,
            description: "Fallback message content",
            example: "The language model is not reachable right now. Please try again later."
          },
          channel: %Schema{
            type: :string,
            description: "Channel where the conversation took place",
            example: "general"
          },
          backend: %Schema{
            type: :string,
            description: "Backend that was requested (but failed)",
            example: "claude"
          },
          fallback_type: %Schema{
            type: :string,
            enum: ["static", "cached", "alternative_backend"],
            description: "Type of fallback response provided",
            example: "static"
          },
          original_error: %Schema{
            type: :string,
            enum: ["timeout", "unavailable", "server_error"],
            description: """
            Why the backend did not answer: `timeout`, `unavailable` (the model is not
            reachable: no usable API key, the backend is not configured, its circuit breaker
            is open, the provider is down or the connection failed) or `server_error`
            (anything else)
            """,
            example: "unavailable"
          },
          timestamp: %Schema{
            type: :string,
            format: :datetime,
            description: "Fallback response timestamp",
            example: "2024-01-15T10:30:00Z"
          }
        },
        required: [:content, :channel, :backend, :fallback_type, :timestamp],
        example: %{
          content: "The language model is not reachable right now. Please try again later.",
          channel: "general",
          backend: "claude",
          fallback_type: "static",
          original_error: "unavailable",
          timestamp: "2024-01-15T10:30:00Z"
        }
      }
    end
  end
end
