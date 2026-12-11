defmodule SigWeb.Schemas.BaseTest do
  @moduledoc """
  Tests for base schema components ensuring Single Source of Truth.

  Validates that all reusable schema components work correctly
  and maintain consistency across the API specification.
  """

  use ExUnit.Case

  alias OpenApiSpex.Schema
  alias SigWeb.Schemas.Base

  describe "timestamp_field/2" do
    test "creates valid timestamp field schema with default example" do
      schema = Base.timestamp_field("Test timestamp")

      assert %Schema{
               type: :string,
               format: :"date-time",
               description: "Test timestamp",
               example: "2024-01-15T10:30:00Z",
               pattern: "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}(\\.\\d{3})?Z$"
             } = schema
    end

    test "creates valid timestamp field schema with custom example" do
      custom_example = "2025-01-01T00:00:00Z"
      schema = Base.timestamp_field("Custom timestamp", custom_example)

      assert schema.example == custom_example
      assert schema.description == "Custom timestamp"
    end

    test "pattern validates ISO8601 format" do
      schema = Base.timestamp_field("Test")
      pattern = Regex.compile!(schema.pattern)

      # Valid formats
      assert Regex.match?(pattern, "2024-01-15T10:30:00Z")
      assert Regex.match?(pattern, "2024-12-31T23:59:59Z")
      assert Regex.match?(pattern, "2024-01-01T00:00:00.123Z")

      # Invalid formats
      refute Regex.match?(pattern, "2024-01-15 10:30:00Z")
      refute Regex.match?(pattern, "2024-01-15T10:30:00")
      refute Regex.match?(pattern, "invalid-timestamp")
    end
  end

  describe "id_field/2" do
    test "creates valid ID field schema" do
      schema = Base.id_field("Test ID", "test-123")

      assert %Schema{
               type: :string,
               description: "Test ID",
               example: "test-123",
               minLength: 1,
               maxLength: 255,
               pattern: "^[a-zA-Z0-9_~-]+$"
             } = schema
    end

    test "pattern validates allowed characters" do
      schema = Base.id_field("Test", "example")
      pattern = Regex.compile!(schema.pattern)

      # Valid IDs
      assert Regex.match?(pattern, "test123")
      assert Regex.match?(pattern, "test_id")
      assert Regex.match?(pattern, "test-id")
      assert Regex.match?(pattern, "test~id")
      assert Regex.match?(pattern, "TestID123")

      # Invalid IDs
      refute Regex.match?(pattern, "test id")
      refute Regex.match?(pattern, "test@id")
      refute Regex.match?(pattern, "test.id")
      refute Regex.match?(pattern, "")
    end
  end

  describe "backend_field/0" do
    test "creates valid backend field schema" do
      schema = Base.backend_field()

      assert %Schema{
               type: :string,
               enum: ["claude", "chatgpt", "ollama", "lm-studio"],
               example: "claude"
             } = schema

      assert schema.description =~ "LLM backend to use for processing"
      assert schema.description =~ "claude"
      assert schema.description =~ "chatgpt"
      assert schema.description =~ "ollama"
      assert schema.description =~ "lm-studio"
    end

    test "includes all supported backends" do
      schema = Base.backend_field()
      expected_backends = ["claude", "chatgpt", "ollama", "lm-studio"]

      assert schema.enum == expected_backends
      assert Enum.all?(expected_backends, &(&1 in schema.enum))
    end
  end

  describe "channel_field/0" do
    test "creates valid channel field schema" do
      schema = Base.channel_field()

      assert %Schema{
               type: :string,
               example: "general",
               pattern: "^[a-zA-Z0-9_-]+$",
               minLength: 1,
               maxLength: 50
             } = schema

      assert schema.description =~ "Channel name for grouping conversations"
    end

    test "includes example channels" do
      schema = Base.channel_field()

      expected_examples = [
        "general",
        "support",
        "development",
        "marketing",
        "team-alpha",
        "project-xyz"
      ]

      assert schema.examples == expected_examples
    end

    test "pattern validates channel names" do
      schema = Base.channel_field()
      pattern = Regex.compile!(schema.pattern)

      # Valid channels
      assert Regex.match?(pattern, "general")
      assert Regex.match?(pattern, "team-alpha")
      assert Regex.match?(pattern, "project_xyz")
      assert Regex.match?(pattern, "Channel123")

      # Invalid channels
      refute Regex.match?(pattern, "team alpha")
      refute Regex.match?(pattern, "team@alpha")
      refute Regex.match?(pattern, "team.alpha")
      refute Regex.match?(pattern, "")
    end
  end

  describe "status_field/2" do
    test "creates valid status field schema" do
      allowed_values = ["active", "inactive", "pending"]
      schema = Base.status_field(allowed_values, "Status description")

      assert %Schema{
               type: :string,
               enum: ["active", "inactive", "pending"],
               description: "Status description",
               example: "active"
             } = schema
    end

    test "uses first value as default example" do
      allowed_values = ["beta", "alpha", "stable"]
      schema = Base.status_field(allowed_values, "Version status")

      assert schema.example == "beta"
    end
  end

  describe "metadata_field/1" do
    test "creates valid metadata field schema" do
      schema = Base.metadata_field("Metadata description")

      assert %Schema{
               type: :object,
               description: "Metadata description",
               additionalProperties: true
             } = schema

      assert is_list(schema.examples)
      assert length(schema.examples) > 0
    end

    test "includes realistic examples" do
      schema = Base.metadata_field("Test metadata")
      [example | _] = schema.examples

      assert is_map(example)
      assert Map.has_key?(example, :model)
      assert Map.has_key?(example, :tokens_used)
      assert Map.has_key?(example, :processing_time_ms)
    end
  end

  describe "pagination_fields/0" do
    test "creates valid pagination fields" do
      fields = Base.pagination_fields()

      assert Map.has_key?(fields, :limit)
      assert Map.has_key?(fields, :cursor)
      assert Map.has_key?(fields, :next_cursor)
      assert Map.has_key?(fields, :has_more)
      assert Map.has_key?(fields, :total_count)
    end

    test "limit field has correct constraints" do
      fields = Base.pagination_fields()
      limit_field = fields.limit

      assert limit_field.minimum == 1
      assert limit_field.maximum == 100
      assert limit_field.default == 10
    end

    test "cursor fields are nullable" do
      fields = Base.pagination_fields()

      assert fields.cursor.nullable == true
      assert fields.next_cursor.nullable == true
    end
  end

  describe "rate_limit_headers/0" do
    test "creates valid rate limit headers" do
      headers = Base.rate_limit_headers()

      assert Map.has_key?(headers, "X-RateLimit-Limit")
      assert Map.has_key?(headers, "X-RateLimit-Remaining")
      assert Map.has_key?(headers, "X-RateLimit-Reset")
      assert Map.has_key?(headers, "Retry-After")
    end

    test "all headers are integer type" do
      headers = Base.rate_limit_headers()

      Enum.each(headers, fn {_name, schema} ->
        assert schema.type == :integer
        assert is_integer(schema.example)
      end)
    end
  end

  describe "callback_schemas/0" do
    test "creates valid callback schemas" do
      schemas = Base.callback_schemas()

      assert Map.has_key?(schemas, "chatCompletionCallback")
      callback = schemas["chatCompletionCallback"]

      assert Map.has_key?(callback, "{$request.body#/callback_url}")
    end
  end

  describe "security_schemes/0" do
    test "creates valid security schemes" do
      schemes = Base.security_schemes()

      assert Map.has_key?(schemes, "bearerAuth")
      assert Map.has_key?(schemes, "apiKeyAuth")

      bearer = schemes["bearerAuth"]
      api_key = schemes["apiKeyAuth"]

      assert bearer["type"] == "http"
      assert bearer["scheme"] == "bearer"
      assert api_key["type"] == "apiKey"
      assert api_key["in"] == "header"
      assert api_key["name"] == "X-API-Key"
    end
  end

  describe "operation_links/0" do
    test "creates valid operation links" do
      links = Base.operation_links()

      assert Map.has_key?(links, "GetChatFollowUp")
      assert Map.has_key?(links, "RetryWithDifferentBackend")

      follow_up = links["GetChatFollowUp"]
      retry = links["RetryWithDifferentBackend"]

      assert follow_up["operationId"] == "getChat"
      assert retry["operationId"] == "createChatMessage"
    end
  end

  describe "shared_validations/0" do
    test "creates valid validation rules" do
      validations = Base.shared_validations()

      assert Map.has_key?(validations, :message_content)
      assert Map.has_key?(validations, :channel_name)
      assert Map.has_key?(validations, :backend_timeout)

      message_rules = validations.message_content
      channel_rules = validations.channel_name
      timeout_rules = validations.backend_timeout

      assert Keyword.has_key?(message_rules, :min_length)
      assert Keyword.has_key?(message_rules, :max_length)
      assert Keyword.has_key?(channel_rules, :pattern)
      assert Keyword.has_key?(timeout_rules, :minimum)
      assert Keyword.has_key?(timeout_rules, :maximum)
    end
  end

  describe "graphql_compatible_type/1" do
    test "wraps OpenAPI schema for future GraphQL compatibility" do
      openapi_schema = %Schema{type: :string, description: "Test"}
      result = Base.graphql_compatible_type(openapi_schema)

      assert Map.has_key?(result, :openapi)
      assert result.openapi == openapi_schema
    end
  end
end
