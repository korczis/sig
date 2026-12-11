defmodule SigWeb.Schemas.HealthTest do
  @moduledoc """
  Tests for health check schemas ensuring proper OpenAPI specification.

  Validates that all health response schemas conform to their specifications
  and maintain consistency with the actual controller responses.
  """

  use ExUnit.Case

  alias OpenApiSpex.Schema

  alias SigWeb.Schemas.Health.{
    HealthResponse,
    ReadinessResponse,
    LivenessResponse,
    ErrorResponse
  }

  describe "HealthResponse schema" do
    test "has correct structure and required fields" do
      schema = HealthResponse.schema()

      assert %Schema{
               title: "HealthResponse",
               type: :object
             } = schema

      assert schema.description =~ "System health status information"
      assert Map.has_key?(schema.properties, :status)
      assert Map.has_key?(schema.properties, :timestamp)
      assert Map.has_key?(schema.properties, :version)
      assert Map.has_key?(schema.properties, :environment)
      assert Map.has_key?(schema.properties, :uptime)
      assert Map.has_key?(schema.properties, :node)
      assert Map.has_key?(schema.properties, :checks)

      required_fields = [:status, :timestamp, :version, :environment, :uptime, :checks]
      assert schema.required == required_fields
    end

    test "status field has correct enum values" do
      schema = HealthResponse.schema()
      status_field = schema.properties.status

      assert status_field.enum == ["ok", "degraded", "critical"]
      assert status_field.example == "ok"
    end

    test "timestamp field has correct format" do
      schema = HealthResponse.schema()
      timestamp_field = schema.properties.timestamp

      assert timestamp_field.type == :string
      assert timestamp_field.format == :datetime
      assert timestamp_field.example =~ ~r/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/
    end

    test "checks field has expected component schemas" do
      schema = HealthResponse.schema()
      checks_field = schema.properties.checks

      assert checks_field.type == :object
      assert Map.has_key?(checks_field.properties, :database)
      assert Map.has_key?(checks_field.properties, :cache)
      assert Map.has_key?(checks_field.properties, :external_services)

      # Each check should have enum values
      Enum.each([:database, :cache, :external_services], fn check_name ->
        check_schema = checks_field.properties[check_name]
        assert check_schema.enum == ["ok", "error"]
      end)

      assert checks_field.required == [:database]
    end

    test "has comprehensive example" do
      schema = HealthResponse.schema()
      example = schema.example

      assert is_map(example)
      assert example[:status] in ["ok", "degraded", "critical"]
      assert is_binary(example[:timestamp])
      assert is_binary(example[:version])
      assert is_binary(example[:environment])
      assert is_integer(example[:uptime])
      assert is_binary(example[:node])
      assert is_map(example[:checks])
    end
  end

  describe "ReadinessResponse schema" do
    test "has correct structure and required fields" do
      schema = ReadinessResponse.schema()

      assert %Schema{
               title: "ReadinessResponse",
               type: :object
             } = schema

      assert schema.description =~ "Application readiness status"
      assert Map.has_key?(schema.properties, :status)
      assert Map.has_key?(schema.properties, :timestamp)
      assert Map.has_key?(schema.properties, :checks)

      assert schema.required == [:status, :timestamp, :checks]
    end

    test "status field has readiness-specific enum values" do
      schema = ReadinessResponse.schema()
      status_field = schema.properties.status

      assert status_field.enum == ["ready", "not_ready"]
      assert status_field.example == "ready"
    end

    test "checks field has readiness-specific components" do
      schema = ReadinessResponse.schema()
      checks_field = schema.properties.checks

      assert checks_field.type == :object
      assert Map.has_key?(checks_field.properties, :database)
      assert Map.has_key?(checks_field.properties, :application)

      # Both checks are required for readiness
      assert checks_field.required == [:database, :application]
    end

    test "has valid example" do
      schema = ReadinessResponse.schema()
      example = schema.example

      assert is_map(example)
      assert example[:status] in ["ready", "not_ready"]
      assert is_binary(example[:timestamp])
      assert is_map(example[:checks])
      assert Map.has_key?(example[:checks], :database)
      assert Map.has_key?(example[:checks], :application)
    end
  end

  describe "LivenessResponse schema" do
    test "has correct structure and required fields" do
      schema = LivenessResponse.schema()

      assert %Schema{
               title: "LivenessResponse",
               type: :object
             } = schema

      assert schema.description =~ "Application liveness status"
      assert Map.has_key?(schema.properties, :status)
      assert Map.has_key?(schema.properties, :timestamp)
      assert Map.has_key?(schema.properties, :pid)
      assert Map.has_key?(schema.properties, :node)

      assert schema.required == [:status, :timestamp, :pid, :node]
    end

    test "status field is always alive" do
      schema = LivenessResponse.schema()
      status_field = schema.properties.status

      assert status_field.enum == ["alive"]
      assert status_field.example == "alive"
      assert status_field.description =~ "always 'alive' if responding"
    end

    test "pid field has correct type" do
      schema = LivenessResponse.schema()
      pid_field = schema.properties.pid

      assert pid_field.type == :string
      assert pid_field.description =~ "Operating system process ID"
      assert is_binary(pid_field.example)
    end

    test "has valid example" do
      schema = LivenessResponse.schema()
      example = schema.example

      assert is_map(example)
      assert example[:status] == "alive"
      assert is_binary(example[:timestamp])
      assert is_binary(example[:pid])
      assert is_binary(example[:node])
    end
  end

  describe "ErrorResponse schema" do
    test "has correct structure and required fields" do
      schema = ErrorResponse.schema()

      assert %Schema{
               title: "HealthErrorResponse",
               type: :object
             } = schema

      assert schema.description =~ "Error response from health endpoints"
      assert Map.has_key?(schema.properties, :error)
      assert schema.required == [:error]
    end

    test "error field has correct structure" do
      schema = ErrorResponse.schema()
      error_field = schema.properties.error

      assert error_field.type == :object
      assert Map.has_key?(error_field.properties, :code)
      assert Map.has_key?(error_field.properties, :message)
      assert Map.has_key?(error_field.properties, :details)
      assert error_field.required == [:code, :message]
    end

    test "details field allows additional properties" do
      schema = ErrorResponse.schema()
      error_field = schema.properties.error
      details_field = error_field.properties.details

      assert details_field.type == :object
      assert details_field.additionalProperties == true
      assert is_map(details_field.example)
    end

    test "has comprehensive example" do
      schema = ErrorResponse.schema()
      example = schema.example

      assert is_map(example)
      assert Map.has_key?(example, :error)

      error = example[:error]
      assert is_binary(error[:code])
      assert is_binary(error[:message])
      assert is_map(error[:details])
      assert Map.has_key?(error[:details], :failed_checks)
    end
  end

  describe "schema consistency" do
    test "all schemas follow consistent patterns" do
      schemas = [HealthResponse, ReadinessResponse, LivenessResponse, ErrorResponse]

      Enum.each(schemas, fn schema_module ->
        schema = schema_module.schema()

        # All schemas should be objects with titles and descriptions
        assert schema.type == :object
        assert is_binary(schema.title)
        assert is_binary(schema.description)

        # All schemas should have examples
        assert Map.has_key?(schema, :example)
        assert is_map(schema.example)

        # All schemas should have required fields
        assert is_list(schema.required)
        assert length(schema.required) > 0
      end)
    end

    test "timestamp format consistency" do
      schemas = [HealthResponse, ReadinessResponse, LivenessResponse]

      Enum.each(schemas, fn schema_module ->
        schema = schema_module.schema()
        timestamp_field = schema.properties.timestamp

        assert timestamp_field.type == :string
        assert timestamp_field.format == :datetime
        assert timestamp_field.example =~ ~r/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/
      end)
    end

    test "status field consistency" do
      # Each schema has appropriate status values
      health_schema = HealthResponse.schema()
      readiness_schema = ReadinessResponse.schema()
      liveness_schema = LivenessResponse.schema()

      assert health_schema.properties.status.enum == ["ok", "degraded", "critical"]
      assert readiness_schema.properties.status.enum == ["ready", "not_ready"]
      assert liveness_schema.properties.status.enum == ["alive"]
    end
  end
end
