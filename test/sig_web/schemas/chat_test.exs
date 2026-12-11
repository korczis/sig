defmodule SigWeb.Schemas.ChatTest do
  @moduledoc """
  Tests for chat schemas ensuring comprehensive OpenAPI specification.

  Validates that all chat-related schemas conform to their specifications
  and maintain consistency with the actual controller responses and
  LLM backend integration requirements.
  """

  use ExUnit.Case

  alias OpenApiSpex.Schema

  alias SigWeb.Schemas.Chat.{
    ChatErrorResponse,
    ChatRequest,
    ChatResponse,
    FallbackResponse
  }

  describe "ChatRequest schema" do
    test "has correct structure and required fields" do
      schema = ChatRequest.schema()

      assert %Schema{
               title: "ChatRequest",
               type: :object,
               additionalProperties: false
             } = schema

      assert schema.description =~ "Chat message request with LLM backend selection"
      assert Map.has_key?(schema.properties, :backend)
      assert Map.has_key?(schema.properties, :message)
      assert Map.has_key?(schema.properties, :opts)
      assert Map.has_key?(schema.properties, :request_id)

      assert schema.required == [:backend, :message]
    end

    test "backend field uses base schema component" do
      schema = ChatRequest.schema()
      backend_field = schema.properties.backend

      assert backend_field.type == :string
      assert backend_field.enum == ["claude", "chatgpt", "ollama", "lm-studio"]
      assert backend_field.example == "claude"
      assert backend_field.description =~ "LLM backend to use for processing"
    end

    test "message field has proper validation constraints" do
      schema = ChatRequest.schema()
      message_field = schema.properties.message

      assert message_field.type == :string
      assert message_field.minLength == 1
      assert message_field.maxLength == 10_000
      assert is_binary(message_field.example)
      assert is_list(message_field.examples)
      assert length(message_field.examples) > 0
    end

    test "opts field has comprehensive configuration options" do
      schema = ChatRequest.schema()
      opts_field = schema.properties.opts

      assert opts_field.type == :object
      assert opts_field.additionalProperties == false

      # Check all configuration options
      assert Map.has_key?(opts_field.properties, :max_tokens)
      assert Map.has_key?(opts_field.properties, :temperature)
      assert Map.has_key?(opts_field.properties, :model)
      assert Map.has_key?(opts_field.properties, :timeout)
      assert Map.has_key?(opts_field.properties, :stream)
      assert Map.has_key?(opts_field.properties, :callback_url)
    end

    test "max_tokens option has correct constraints" do
      schema = ChatRequest.schema()
      opts_field = schema.properties.opts
      max_tokens_field = opts_field.properties.max_tokens

      assert max_tokens_field.type == :integer
      assert max_tokens_field.minimum == 1
      assert max_tokens_field.maximum == 4000
      assert max_tokens_field.default == 1000
      assert is_integer(max_tokens_field.example)
    end

    test "temperature option has correct constraints" do
      schema = ChatRequest.schema()
      opts_field = schema.properties.opts
      temperature_field = opts_field.properties.temperature

      assert temperature_field.type == :number
      assert temperature_field.minimum == 0.0
      assert temperature_field.maximum == 2.0
      assert temperature_field.default == 0.8
      assert is_number(temperature_field.example)
    end

    test "timeout option has correct constraints" do
      schema = ChatRequest.schema()
      opts_field = schema.properties.opts
      timeout_field = opts_field.properties.timeout

      assert timeout_field.type == :integer
      assert timeout_field.minimum == 1_000
      assert timeout_field.maximum == 120_000
      assert timeout_field.default == 30_000
      assert is_integer(timeout_field.example)
    end

    test "callback_url option supports webhooks" do
      schema = ChatRequest.schema()
      opts_field = schema.properties.opts
      callback_field = opts_field.properties.callback_url

      assert callback_field.type == :string
      assert callback_field.format == :uri
      assert callback_field.nullable == true
      assert callback_field.example =~ "https://"
    end

    test "request_id field has proper validation" do
      schema = ChatRequest.schema()
      request_id_field = schema.properties.request_id

      assert request_id_field.type == :string
      assert request_id_field.nullable == true
      assert request_id_field.minLength == 1
      assert request_id_field.maxLength == 100
      assert request_id_field.pattern == "^[a-zA-Z0-9_-]+$"
    end

    test "has multiple comprehensive examples" do
      schema = ChatRequest.schema()

      assert is_list(schema.examples)
      assert length(schema.examples) >= 3

      # Verify each example has required fields
      Enum.each(schema.examples, fn example ->
        assert Map.has_key?(example, :backend)
        assert Map.has_key?(example, :message)
        assert example[:backend] in ["claude", "chatgpt", "ollama", "lm-studio"]
        assert is_binary(example[:message])
      end)
    end
  end

  describe "ChatResponse schema" do
    test "has correct structure and required fields" do
      schema = ChatResponse.schema()

      assert %Schema{
               title: "ChatResponse",
               type: :object
             } = schema

      assert schema.description =~ "Successful response from LLM backend"
      assert Map.has_key?(schema.properties, :content)
      assert Map.has_key?(schema.properties, :channel)
      assert Map.has_key?(schema.properties, :backend)
      assert Map.has_key?(schema.properties, :metadata)
      assert Map.has_key?(schema.properties, :timestamp)

      expected_required = [:content, :channel, :backend, :metadata, :timestamp]
      assert schema.required == expected_required
    end

    test "backend field has correct enum values" do
      schema = ChatResponse.schema()
      backend_field = schema.properties.backend

      assert backend_field.type == :string
      assert backend_field.enum == ["claude", "chatgpt", "ollama", "lm-studio"]
      assert backend_field.example == "claude"
    end

    test "metadata field has comprehensive structure" do
      schema = ChatResponse.schema()
      metadata_field = schema.properties.metadata

      assert metadata_field.type == :object
      assert Map.has_key?(metadata_field.properties, :model)
      assert Map.has_key?(metadata_field.properties, :tokens_used)
      assert Map.has_key?(metadata_field.properties, :input_tokens)
      assert Map.has_key?(metadata_field.properties, :output_tokens)
      assert Map.has_key?(metadata_field.properties, :processing_time_ms)
      assert Map.has_key?(metadata_field.properties, :finish_reason)
      assert Map.has_key?(metadata_field.properties, :estimated_cost_usd)

      expected_required = [:model, :tokens_used, :processing_time_ms, :finish_reason]
      assert metadata_field.required == expected_required
    end

    test "finish_reason has correct enum values" do
      schema = ChatResponse.schema()
      metadata_field = schema.properties.metadata
      finish_reason_field = metadata_field.properties.finish_reason

      assert finish_reason_field.type == :string
      expected_reasons = ["stop", "length", "content_filter", "tool_calls"]
      assert finish_reason_field.enum == expected_reasons
      assert finish_reason_field.example == "stop"
    end

    test "has realistic example" do
      schema = ChatResponse.schema()
      example = schema.example

      assert is_map(example)
      assert is_binary(example[:content])
      assert is_binary(example[:channel])
      assert example[:backend] in ["claude", "chatgpt", "ollama", "lm-studio"]
      assert is_map(example[:metadata])
      assert is_binary(example[:timestamp])

      metadata = example[:metadata]
      assert is_binary(metadata[:model])
      assert is_integer(metadata[:tokens_used])
      assert is_integer(metadata[:input_tokens])
      assert is_integer(metadata[:output_tokens])
      assert is_integer(metadata[:processing_time_ms])
      assert metadata[:finish_reason] in ["stop", "length", "content_filter", "tool_calls"]
      assert is_number(metadata[:estimated_cost_usd])
    end
  end

  describe "ChatErrorResponse schema" do
    test "has correct structure and required fields" do
      schema = ChatErrorResponse.schema()

      assert %Schema{
               title: "ChatErrorResponse",
               type: :object
             } = schema

      assert schema.description =~ "Error response from chat endpoints"
      assert Map.has_key?(schema.properties, :error)
      assert Map.has_key?(schema.properties, :fallback)
      assert schema.required == [:error]
    end

    test "error field has comprehensive structure" do
      schema = ChatErrorResponse.schema()
      error_field = schema.properties.error

      assert error_field.type == :object
      assert Map.has_key?(error_field.properties, :code)
      assert Map.has_key?(error_field.properties, :message)
      assert Map.has_key?(error_field.properties, :backend)
      assert Map.has_key?(error_field.properties, :circuit_breaker_state)
      assert Map.has_key?(error_field.properties, :retry_after)
      assert Map.has_key?(error_field.properties, :fallback_available)
      assert Map.has_key?(error_field.properties, :details)

      assert error_field.required == [:code, :message]
    end

    test "error code has all expected values" do
      schema = ChatErrorResponse.schema()
      error_field = schema.properties.error
      code_field = error_field.properties.code

      # The codes SigWeb.ChatController answers with
      expected_codes = [
        "invalid_request",
        "invalid_backend",
        "rate_limit_exceeded",
        "quota_exceeded",
        "server_error"
      ]

      assert code_field.enum == expected_codes
      assert code_field.example in expected_codes
    end

    test "circuit_breaker_state has correct enum values" do
      schema = ChatErrorResponse.schema()
      error_field = schema.properties.error
      circuit_breaker_field = error_field.properties.circuit_breaker_state

      assert circuit_breaker_field.enum == ["closed", "open", "half_open", "unknown"]
      assert circuit_breaker_field.example in circuit_breaker_field.enum
    end

    test "fallback field has correct structure" do
      schema = ChatErrorResponse.schema()
      fallback_field = schema.properties.fallback

      assert fallback_field.type == :object
      assert Map.has_key?(fallback_field.properties, :content)
      assert Map.has_key?(fallback_field.properties, :type)

      type_field = fallback_field.properties.type
      assert type_field.enum == ["static", "cached", "alternative_backend"]
    end

    test "has comprehensive error example" do
      schema = ChatErrorResponse.schema()
      example = schema.example

      # What the controller answers when a backend's quota is used up
      assert example == %{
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
    end
  end

  describe "FallbackResponse schema" do
    test "has correct structure and required fields" do
      schema = FallbackResponse.schema()

      assert %Schema{
               title: "FallbackResponse",
               type: :object
             } = schema

      assert schema.description =~ "Fallback response when primary backend is unavailable"
      assert Map.has_key?(schema.properties, :content)
      assert Map.has_key?(schema.properties, :channel)
      assert Map.has_key?(schema.properties, :backend)
      assert Map.has_key?(schema.properties, :fallback_type)
      assert Map.has_key?(schema.properties, :original_error)
      assert Map.has_key?(schema.properties, :timestamp)

      expected_required = [:content, :channel, :backend, :fallback_type, :timestamp]
      assert schema.required == expected_required
    end

    test "fallback_type has correct enum values" do
      schema = FallbackResponse.schema()
      fallback_type_field = schema.properties.fallback_type

      assert fallback_type_field.type == :string
      assert fallback_type_field.enum == ["static", "cached", "alternative_backend"]
      assert fallback_type_field.example in ["static", "cached", "alternative_backend"]
    end

    test "has appropriate fallback example" do
      schema = FallbackResponse.schema()
      example = schema.example

      assert is_map(example)
      assert is_binary(example[:content])
      assert example[:content] =~ "not reachable right now"
      assert is_binary(example[:channel])
      assert example[:backend] in ["claude", "chatgpt", "ollama", "lm-studio"]
      assert example[:fallback_type] in ["static", "cached", "alternative_backend"]
      assert example[:original_error] in schema.properties.original_error.enum
      assert schema.properties.original_error.enum == ["timeout", "unavailable", "server_error"]
      assert is_binary(example[:timestamp])
    end
  end

  describe "schema consistency and integration" do
    test "all schemas follow consistent patterns" do
      schemas = [ChatRequest, ChatResponse, ChatErrorResponse, FallbackResponse]

      Enum.each(schemas, fn schema_module ->
        schema = schema_module.schema()

        # All schemas should be objects with titles and descriptions
        assert schema.type == :object
        assert is_binary(schema.title)
        assert is_binary(schema.description)

        # All schemas should have examples
        assert Map.has_key?(schema, :example) or Map.has_key?(schema, :examples)

        # All schemas should have required fields
        assert is_list(schema.required)
        assert length(schema.required) > 0
      end)
    end

    test "backend fields are consistent across schemas" do
      response_schemas = [ChatResponse, FallbackResponse]
      error_schema = ChatErrorResponse.schema()

      # Response schemas should have backend as string with enum
      Enum.each(response_schemas, fn schema_module ->
        schema = schema_module.schema()
        backend_field = schema.properties.backend

        assert backend_field.type == :string

        assert backend_field.enum == ["claude", "chatgpt", "ollama", "lm-studio"] or
                 is_binary(backend_field.description)
      end)

      # The error names the backend as the request gave it, also an unsupported one
      # (`invalid_backend`), so it has no enum
      error_field = error_schema.properties.error
      backend_field = error_field.properties.backend
      assert backend_field.type == :string
      assert backend_field.enum == nil
      assert backend_field.description =~ "also when it is not supported"
    end

    test "timestamp fields use consistent format" do
      timestamp_schemas = [ChatResponse, FallbackResponse]

      Enum.each(timestamp_schemas, fn schema_module ->
        schema = schema_module.schema()
        timestamp_field = schema.properties.timestamp

        assert timestamp_field.type == :string
        assert timestamp_field.format == :datetime
        assert timestamp_field.example =~ ~r/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/
      end)
    end

    test "channel fields use consistent pattern" do
      channel_schemas = [ChatResponse, FallbackResponse]

      Enum.each(channel_schemas, fn schema_module ->
        schema = schema_module.schema()
        channel_field = schema.properties.channel

        assert channel_field.type == :string
        assert is_binary(channel_field.example)
      end)
    end
  end
end
