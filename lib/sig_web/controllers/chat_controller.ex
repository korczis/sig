defmodule SigWeb.ChatController do
  @moduledoc """
  REST API controller for LLM-powered chat with multi-backend support.

  This controller provides HTTP endpoints for conversing with various LLM backends
  including Claude (Anthropic), ChatGPT (OpenAI), Ollama, and LM Studio. It integrates
  with the existing chat system and includes comprehensive error handling, circuit breaker
  protection, and telemetry tracking.

  ## API Endpoints

  - `POST /api/chat/:channel/message` - Send message to LLM backend and get response

  ## Features

  - **Multi-backend Support**: claude, chatgpt, ollama, lm-studio
  - **Circuit Breaker Protection**: Fault-tolerant request handling with fallback
  - **Rate Limiting**: Per-user/channel/backend request limits
  - **Comprehensive Telemetry**: Request tracking and performance monitoring
  - **Graceful Fallback**: Static responses when backends are unavailable
  - **Integration**: Works with existing Sig.Chat and Sig.LLM.Client systems

  ## Backend Mapping

  - `claude` -> :anthropic backend
  - `chatgpt` -> :openai backend  
  - `ollama` -> :ollama backend
  - `lm-studio` -> :lm_studio backend

  ## Error Handling

  The controller implements a unified LLM failure policy:
  - Timeout with configurable limits
  - 2x retry with jitter for 5xx/unavailable errors
  - Circuit breaker protection per backend
  - Fallback responses for better UX
  """

  use SigWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias Sig.{Chat, LLM}

  alias SigWeb.Schemas.Chat.{
    ChatErrorResponse,
    ChatRequest,
    ChatResponse,
    FallbackResponse
  }

  require Logger

  # Backend name mapping from API to internal
  @backend_mapping %{
    "claude" => :anthropic,
    "chatgpt" => :openai,
    "ollama" => :ollama,
    "lm-studio" => :lm_studio
  }

  # Static fallback messages for when backends are down
  @fallback_messages %{
    timeout: "I'm taking longer than usual to respond. Please try again in a moment.",
    unavailable: "The language model is not reachable right now. Please try again later.",
    quota_exceeded: "I've reached my usage limit. Please try again later.",
    invalid_request: "I couldn't understand your request. Please try rephrasing.",
    server_error: "I encountered an unexpected error. Please try again."
  }

  # OpenAPI operation definitions

  operation(:create,
    summary: "💬 Send message to LLM backend",
    description: """
    🚀 **Send a message to any of our supported LLM backends and get an intelligent response**

    This powerful endpoint supports multiple LLM backends with comprehensive error handling, 
    circuit breaker protection, and graceful fallback responses for maximum reliability.

    ## 🎯 Supported Backends

    | Backend | Provider | Models | Speed | Quality |
    |---------|----------|--------|-------|---------|
    | `claude` | Anthropic | Claude-3 Sonnet/Haiku | ⚡️ Fast | ⭐️⭐️⭐️⭐️⭐️ |
    | `chatgpt` | OpenAI | GPT-4/3.5 Turbo | ⚡️ Fast | ⭐️⭐️⭐️⭐️ |
    | `ollama` | Local | Llama2/Mistral | 🐌 Slow | ⭐️⭐️⭐️ |
    | `lm-studio` | Local | Various | 🐌 Slow | ⭐️⭐️⭐️ |

    ## 🔧 Advanced Features

    - **Circuit Breaker Protection**: Automatic failover when backends are down
    - **Rate Limiting**: Per-user/channel/backend limits prevent abuse
    - **Graceful Fallbacks**: Static responses when backends are unavailable
    - **Comprehensive Telemetry**: Full request tracking and performance monitoring
    - **Channel-based Organization**: Group conversations for better organization

    ## 💡 Example Use Cases

    - **Customer Support**: Use Claude for sophisticated support responses
    - **Content Generation**: Use GPT-4 for creative writing and marketing copy
    - **Code Review**: Use local models for privacy-sensitive code analysis
    - **Research**: Use multiple backends and compare responses
    """,
    tags: ["chat"],
    parameters: [
      channel: [
        in: :path,
        description:
          "**Channel name for the conversation** - Used for grouping and rate limiting",
        required: true,
        schema: %OpenApiSpex.Schema{
          type: :string,
          pattern: "^[a-zA-Z0-9_-]+$",
          minLength: 1,
          maxLength: 50,
          example: "general",
          examples: ["general", "support", "development", "marketing", "team-alpha"]
        }
      ]
    ],
    request_body: {
      "Chat message request",
      "application/json",
      ChatRequest,
      examples: %{
        "simple_question" => %OpenApiSpex.Example{
          summary: "Simple question to Claude",
          description: "Basic question asking for information",
          value: %{
            backend: "claude",
            message: "What are the key benefits of using Elixir for web development?"
          }
        },
        "creative_writing" => %OpenApiSpex.Example{
          summary: "Creative writing with GPT-4",
          description: "Generate creative content with specific parameters",
          value: %{
            backend: "chatgpt",
            message: "Write a short story about a robot learning to feel emotions",
            opts: %{
              max_tokens: 500,
              temperature: 0.9,
              model: "gpt-4"
            }
          }
        },
        "code_review" => %OpenApiSpex.Example{
          summary: "Code review with local model",
          description: "Private code analysis using local Ollama",
          value: %{
            backend: "ollama",
            message:
              "Review this Python function for potential issues:\n\ndef process_user_data(data):\n    return data.strip().lower()",
            opts: %{
              max_tokens: 300,
              temperature: 0.3
            }
          }
        },
        "technical_explanation" => %OpenApiSpex.Example{
          summary: "Technical explanation",
          description: "Detailed technical explanation with specific tone",
          value: %{
            backend: "claude",
            message: "Explain how PostgreSQL MVCC works in simple terms",
            opts: %{
              max_tokens: 800,
              temperature: 0.5
            }
          }
        }
      }
    },
    responses: [
      ok: {
        "✅ **Successful LLM response** - Backend processed request successfully",
        "application/json",
        ChatResponse,
        examples: %{
          "claude_success" => %OpenApiSpex.Example{
            summary: "Claude successful response",
            description: "Example of a successful response from Claude backend",
            value: %{
              content:
                "Elixir offers several key benefits for web development:\n\n1. **Concurrency**: Built on the Actor model with lightweight processes\n2. **Fault Tolerance**: \"Let it crash\" philosophy with supervisor trees\n3. **Performance**: Handles millions of concurrent connections\n4. **Real-time Features**: Excellent support for WebSockets and LiveView\n5. **Functional Programming**: Immutable data and pattern matching\n\nThese features make Elixir particularly well-suited for applications requiring high availability and real-time communication.",
              channel: "general",
              backend: "claude",
              metadata: %{
                model: "claude-sonnet-5-5",
                tokens_used: 156,
                input_tokens: 28,
                output_tokens: 128,
                processing_time_ms: 1247,
                finish_reason: "stop",
                estimated_cost_usd: 0.001336
              },
              timestamp: "2024-01-15T10:30:00Z"
            }
          }
        }
      },
      accepted: {
        "⚡️ **Fallback response** - Backend unavailable, fallback provided",
        "application/json",
        FallbackResponse,
        examples: %{
          "circuit_breaker_fallback" => %OpenApiSpex.Example{
            summary: "Circuit breaker fallback",
            description: "When the primary backend is down, we provide a helpful fallback",
            value: %{
              content: "The language model is not reachable right now. Please try again later.",
              channel: "general",
              backend: "claude",
              fallback_type: "static",
              original_error: "unavailable",
              timestamp: "2024-01-15T10:30:00Z"
            }
          }
        }
      },
      bad_request: {
        "❌ **Invalid request** - Missing required fields or invalid format",
        "application/json",
        ChatErrorResponse,
        examples: %{
          "missing_fields" => %OpenApiSpex.Example{
            summary: "Missing required fields",
            description: "Request missing backend or message fields",
            value: %{
              error: %{
                code: "invalid_request",
                message: "Missing required fields: backend, message",
                details: %{
                  required_fields: ["backend", "message"],
                  provided_fields: ["channel"]
                }
              }
            }
          }
        }
      },
      too_many_requests: {
        "⏰ **Rate limit exceeded** - Too many requests, try again later",
        "application/json",
        ChatErrorResponse,
        examples: %{
          "rate_limited" => %OpenApiSpex.Example{
            summary: "Rate limit hit",
            description: "User has exceeded the rate limit for this channel/backend",
            value: %{
              error: %{
                code: "rate_limit_exceeded",
                message: "Rate limit exceeded for this channel and backend",
                backend: "claude",
                retry_after: 60
              }
            }
          }
        }
      },
      internal_server_error: {
        "🚨 **Server error** - Unexpected server error occurred",
        "application/json",
        ChatErrorResponse,
        examples: %{
          "server_error" => %OpenApiSpex.Example{
            summary: "Internal server error",
            description: "Unexpected error on the server side",
            value: %{
              error: %{
                code: "server_error",
                message: "Internal server error occurred",
                backend: "claude",
                circuit_breaker_state: "half_open",
                fallback_available: true
              },
              fallback: %{
                content: "I encountered an unexpected error. Please try again.",
                type: "static"
              }
            }
          }
        }
      }
    ]
  )

  # Request content type restrictions
  plug :accepts, ["json"] when action in [:create]

  @doc """
  Send a message to an LLM backend and get a response.

  Handles backend switching, circuit breaker protection, and fallback responses.
  Integrates with the existing chat system for message history and context.
  """
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(
        conn,
        %{"channel" => channel, "backend" => backend_name, "message" => message} = params
      ) do
    # Emit telemetry for request start
    request_start_time = System.monotonic_time(:millisecond)

    :telemetry.execute(
      [:http, :request, :start],
      %{timestamp: request_start_time},
      %{path: "/api/chat/#{channel}/message", method: "POST", backend: backend_name}
    )

    try do
      with {:ok, backend_atom} <- validate_backend(backend_name),
           {:ok, opts} <- parse_chat_opts(Map.get(params, "opts", %{})),
           {:ok, response} <- process_chat_request(channel, message, backend_atom, opts) do
        duration = System.monotonic_time(:millisecond) - request_start_time

        # Emit success telemetry
        :telemetry.execute(
          [:http, :request, :stop],
          %{duration: duration},
          %{
            path: "/api/chat/#{channel}/message",
            status: 200,
            backend: backend_name,
            tokens_used: get_in(response, [:metadata, :tokens_used]),
            processing_time_ms: get_in(response, [:metadata, :processing_time_ms])
          }
        )

        # Format response for API
        api_response = %{
          content: response.content,
          channel: channel,
          backend: backend_name,
          metadata: response.metadata,
          timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
        }

        json(conn, api_response)
      else
        {:error, :invalid_backend} ->
          handle_error(
            conn,
            channel,
            backend_name,
            request_start_time,
            :invalid_backend,
            "Unsupported backend: #{backend_name}"
          )

        {:error, :invalid_opts} ->
          handle_error(
            conn,
            channel,
            backend_name,
            request_start_time,
            :invalid_request,
            "Invalid options provided"
          )

        {:error, :rate_limit_exceeded} ->
          handle_rate_limit_error(conn, channel, backend_name, request_start_time)

        {:error, reason} ->
          handle_llm_error(conn, channel, backend_name, request_start_time, reason)
      end
    catch
      kind, reason ->
        duration = System.monotonic_time(:millisecond) - request_start_time

        :telemetry.execute(
          [:http, :request, :stop],
          %{duration: duration},
          %{path: "/api/chat/#{channel}/message", status: 500, error: {kind, reason}}
        )

        Logger.error("Chat request crashed", %{
          channel: channel,
          backend: backend_name,
          kind: kind,
          reason: inspect(reason)
        })

        conn
        |> put_status(:internal_server_error)
        |> json(%{
          error: %{
            code: "server_error",
            message: "Internal server error occurred",
            backend: backend_name
          }
        })
    end
  end

  def create(conn, params) do
    missing_fields =
      ["channel", "backend", "message"]
      |> Enum.reject(&Map.has_key?(params, &1))

    conn
    |> put_status(:bad_request)
    |> json(%{
      error: %{
        code: "invalid_request",
        message: "Missing required fields: #{Enum.join(missing_fields, ", ")}",
        details: %{
          required_fields: ["backend", "message"],
          provided_fields: Map.keys(params)
        }
      }
    })
  end

  # Private helper functions

  defp validate_backend(backend_name) when is_binary(backend_name) do
    case Map.get(@backend_mapping, backend_name) do
      nil -> {:error, :invalid_backend}
      backend_atom -> {:ok, backend_atom}
    end
  end

  defp validate_backend(_), do: {:error, :invalid_backend}

  defp parse_chat_opts(opts) when is_map(opts) do
    parsed_opts =
      %{
        max_tokens: Map.get(opts, "max_tokens", 1000),
        temperature: Map.get(opts, "temperature", 0.8),
        timeout: Map.get(opts, "timeout", 30_000),
        model: Map.get(opts, "model")
      }
      |> Enum.reject(fn {_k, v} -> is_nil(v) end)
      |> Enum.into(%{})

    {:ok, parsed_opts}
  end

  defp parse_chat_opts(_), do: {:error, :invalid_opts}

  defp process_chat_request(channel, message, backend_atom, _opts) do
    # Use the existing Chat.chat_with_llm function but adapt for API
    # Could be extracted from auth token in the future
    user_name = "api_client"

    case Chat.chat_with_llm(message, "##{channel}", backend_atom, user_name) do
      {:ok, chat_message} ->
        # Convert chat message format to API response format
        response = %{
          content: chat_message.content,
          metadata:
            Map.get(chat_message, :metadata, %{
              model: "unknown",
              tokens_used: 0,
              processing_time_ms: 0,
              finish_reason: "stop"
            })
        }

        {:ok, response}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp handle_error(conn, channel, backend_name, start_time, error_code, message) do
    duration = System.monotonic_time(:millisecond) - start_time
    status_code = get_status_code(error_code)

    :telemetry.execute(
      [:http, :request, :stop],
      %{duration: duration},
      %{
        path: "/api/chat/#{channel}/message",
        status: status_code,
        error: error_code,
        backend: backend_name
      }
    )

    conn
    |> put_status(status_code)
    |> json(%{
      error: %{
        code: to_string(error_code),
        message: message,
        backend: backend_name
      }
    })
  end

  defp handle_rate_limit_error(conn, channel, backend_name, start_time) do
    duration = System.monotonic_time(:millisecond) - start_time
    # seconds
    retry_after = 60

    :telemetry.execute(
      [:http, :ratelimit, :hit],
      %{retry_after: retry_after},
      %{
        key: "#{channel}/#{backend_name}",
        limit: 60,
        backend: backend_name
      }
    )

    :telemetry.execute(
      [:http, :request, :stop],
      %{duration: duration},
      %{
        path: "/api/chat/#{channel}/message",
        status: 429,
        backend: backend_name
      }
    )

    conn
    |> put_status(:too_many_requests)
    |> put_resp_header("retry-after", to_string(retry_after))
    |> json(%{
      error: %{
        code: "rate_limit_exceeded",
        message: "Rate limit exceeded for this channel and backend",
        backend: backend_name,
        retry_after: retry_after
      }
    })
  end

  defp handle_llm_error(conn, channel, backend_name, start_time, reason) do
    duration = System.monotonic_time(:millisecond) - start_time

    # Determine error type and whether to provide fallback
    {error_code, fallback_type} = classify_llm_error(reason)
    fallback_content = get_fallback_message(error_code)

    :telemetry.execute(
      [:llm, :request, :stop],
      %{duration: duration},
      %{
        backend: backend_name,
        status: :error,
        error: error_code
      }
    )

    response =
      case fallback_type do
        :fallback ->
          # Return 202 Accepted with fallback response
          conn
          |> put_status(:accepted)
          |> json(%{
            content: fallback_content,
            channel: channel,
            backend: backend_name,
            fallback_type: "static",
            original_error: to_string(error_code),
            timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
          })

        :error ->
          # Return error response
          status_code = get_status_code(error_code)

          conn
          |> put_status(status_code)
          |> json(%{
            error: %{
              code: to_string(error_code),
              message: fallback_content,
              backend: backend_name,
              circuit_breaker_state: get_circuit_breaker_state(backend_name),
              fallback_available: true
            },
            fallback: %{
              content: fallback_content,
              type: "static"
            }
          })
      end

    response
  end

  # Reasons for which the model cannot be reached: no usable API key, a backend that is not
  # configured, an open circuit breaker, a provider that is down, or a failed connection
  @unreachable_reasons [
    :unavailable,
    :missing_api_key,
    :circuit_breaker_open,
    :service_unavailable,
    :connection_refused
  ]

  @doc false
  # The error code a failed LLM request answers with, and whether a fallback answers it
  def classify_llm_error(:timeout), do: {:timeout, :fallback}

  def classify_llm_error(reason) when reason in @unreachable_reasons,
    do: {:unavailable, :fallback}

  def classify_llm_error({:invalid_api_key_format, _message}), do: {:unavailable, :fallback}
  def classify_llm_error({:unknown_backend, _backend}), do: {:unavailable, :fallback}
  def classify_llm_error({:network_error, _reason}), do: {:unavailable, :fallback}
  def classify_llm_error(%Req.TransportError{}), do: {:unavailable, :fallback}
  def classify_llm_error(:quota_exceeded), do: {:quota_exceeded, :error}
  # A provider's billing or quota refusal (Anthropic billing_error, OpenAI 403)
  def classify_llm_error(:insufficient_quota), do: {:quota_exceeded, :error}
  def classify_llm_error(:invalid_request), do: {:invalid_request, :error}
  def classify_llm_error(_reason), do: {:server_error, :fallback}

  defp get_fallback_message(error_code) do
    Map.get(@fallback_messages, error_code, @fallback_messages.server_error)
  end

  defp get_status_code(:invalid_backend), do: 400
  defp get_status_code(:invalid_request), do: 400
  defp get_status_code(:quota_exceeded), do: 429
  defp get_status_code(:timeout), do: 504
  defp get_status_code(:unavailable), do: 503
  defp get_status_code(_), do: 500

  defp get_circuit_breaker_state(backend_name) do
    case Map.get(@backend_mapping, backend_name) do
      nil ->
        "unknown"

      backend_atom ->
        case LLM.Client.circuit_breaker_state(backend_atom) do
          state when state in [:closed, :open, :half_open] -> to_string(state)
          _ -> "unknown"
        end
    end
  end
end
