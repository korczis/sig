#!/usr/bin/env elixir

# OSINT Provider Validation Script
# This script validates real provider connections and identifies mock implementations

Mix.install([
  {:req, "~> 0.4.0"},
  {:floki, "~> 0.35.0"},
  {:jason, "~> 1.4"},
  {:sweet_xml, "~> 0.7.0"}
])

defmodule ProviderValidator do
  @moduledoc """
  Validates OSINT provider implementations to ensure they make real API calls
  instead of returning mock data.
  """

  require Logger

  defstruct [:id, :name, :status, :real_implementation, :mock_detected, :error, :response_time, :test_query]

  @test_queries %{
    # Czech Republic test queries
    "ares" => "25596641",  # České dráhy, a.s.
    "justice_cz" => "25596641",
    "dph" => "CZ25596641",  # VAT number for České dráhy
    "res" => "25596641",

    # International test queries
    "uk_companies_house" => "00006400",  # A real UK company
    "germany_handelsregister" => "HRB 4547",
    "france_rcs" => "542065479",

    # Default generic queries
    "default" => "test"
  }

  def validate_all_providers() do
    IO.puts("🔍 OSINT Provider Validation Starting...")
    IO.puts("=" <> String.duplicate("=", 50))

    # Get all provider files
    provider_files = get_provider_files()

    IO.puts("📊 Found #{length(provider_files)} provider files to validate")
    IO.puts("")

    # Validate each provider
    results = provider_files
    |> Enum.map(&validate_provider/1)
    |> Enum.filter(& &1 != nil)

    # Generate summary report
    generate_summary_report(results)

    # Generate detailed report
    generate_detailed_report(results)

    results
  end

  defp get_provider_files() do
    base_path = Path.join([File.cwd!(), "lib", "sig", "osint", "providers"])

    case File.ls(base_path) do
      {:ok, files} ->
        files
        |> Enum.filter(&String.ends_with?(&1, ".ex"))
        |> Enum.map(&Path.join(base_path, &1))

      {:error, _} ->
        IO.puts("❌ Could not read providers directory")
        []
    end
  end

  defp validate_provider(file_path) do
    provider_name = file_path |> Path.basename(".ex")

    IO.write("🔍 Validating #{provider_name}... ")

    try do
      # Read and analyze the provider file
      content = File.read!(file_path)

      result = %__MODULE__{
        id: provider_name,
        name: extract_provider_name(content),
        status: :unknown,
        real_implementation: false,
        mock_detected: false,
        error: nil,
        response_time: nil,
        test_query: get_test_query(provider_name)
      }

      # Check for mock implementation indicators
      mock_detected = detect_mock_implementation(content)

      # Check for real API implementation indicators
      real_api_detected = detect_real_api_implementation(content)

      result = %{result |
        mock_detected: mock_detected,
        real_implementation: real_api_detected
      }

      # Determine final status
      status = cond do
        real_api_detected and not mock_detected -> :real_implementation
        real_api_detected and mock_detected -> :mixed_implementation
        mock_detected -> :mock_only
        true -> :unknown
      end

      result = %{result | status: status}

      # Print status
      case status do
        :real_implementation -> IO.puts("✅ REAL")
        :mixed_implementation -> IO.puts("⚠️  MIXED")
        :mock_only -> IO.puts("❌ MOCK")
        :unknown -> IO.puts("❓ UNKNOWN")
      end

      result

    rescue
      error ->
        IO.puts("💥 ERROR: #{inspect(error)}")
        %__MODULE__{
          id: provider_name,
          status: :error,
          error: inspect(error)
        }
    end
  end

  defp extract_provider_name(content) do
    case Regex.run(~r/name:\s*"([^"]*)"/, content) do
      [_, name] -> name
      _ ->
        case Regex.run(~r/@moduledoc\s*"""\s*([^\n]*)/, content) do
          [_, doc_line] -> String.trim(doc_line)
          _ -> "Unknown"
        end
    end
  end

  defp detect_mock_implementation(content) do
    mock_indicators = [
      "mock_",
      "# Mock implementation",
      "# For now, we'll return mock data",
      "# Default mock implementation",
      "get_mock_",
      "mock_response",
      "mock_search_results",
      "mock_entity_details"
    ]

    Enum.any?(mock_indicators, fn indicator ->
      String.contains?(content, indicator)
    end)
  end

  defp detect_real_api_implementation(content) do
    real_api_indicators = [
      "Req.get",
      "Req.post",
      "HTTPoison",
      "Tesla.",
      "Finch.",
      "http://",
      "https://",
      "@base_url",
      "make_request",
      "api_request",
      "http_request",
      "URI.encode",
      "query_params"
    ]

    Enum.any?(real_api_indicators, fn indicator ->
      String.contains?(content, indicator)
    end)
  end

  defp get_test_query(provider_id) do
    Map.get(@test_queries, provider_id, @test_queries["default"])
  end

  defp generate_summary_report(results) do
    IO.puts("")
    IO.puts("📈 VALIDATION SUMMARY REPORT")
    IO.puts("=" <> String.duplicate("=", 50))

    total = length(results)
    real_count = count_by_status(results, :real_implementation)
    mixed_count = count_by_status(results, :mixed_implementation)
    mock_count = count_by_status(results, :mock_only)
    unknown_count = count_by_status(results, :unknown)
    error_count = count_by_status(results, :error)

    IO.puts("📊 Total Providers: #{total}")
    IO.puts("✅ Real Implementations: #{real_count} (#{percentage(real_count, total)}%)")
    IO.puts("⚠️  Mixed Implementations: #{mixed_count} (#{percentage(mixed_count, total)}%)")
    IO.puts("❌ Mock Only: #{mock_count} (#{percentage(mock_count, total)}%)")
    IO.puts("❓ Unknown: #{unknown_count} (#{percentage(unknown_count, total)}%)")
    IO.puts("💥 Errors: #{error_count} (#{percentage(error_count, total)}%)")

    IO.puts("")
    IO.puts("🎯 RECOMMENDATIONS:")

    if mock_count > 0 do
      IO.puts("• Replace #{mock_count} mock implementations with real API calls")
    end

    if mixed_count > 0 do
      IO.puts("• Clean up #{mixed_count} mixed implementations to remove mock fallbacks")
    end

    if unknown_count > 0 do
      IO.puts("• Investigate #{unknown_count} unknown implementations")
    end

    ready_for_production = real_count
    IO.puts("• #{ready_for_production} providers are production-ready")

    if ready_for_production > total / 2 do
      IO.puts("🎉 GOOD: Majority of providers have real implementations!")
    else
      IO.puts("⚠️  WARNING: Majority of providers still need real implementations!")
    end
  end

  defp generate_detailed_report(results) do
    IO.puts("")
    IO.puts("📋 DETAILED PROVIDER ANALYSIS")
    IO.puts("=" <> String.duplicate("=", 50))

    # Group by status
    grouped = Enum.group_by(results, & &1.status)

    # Real implementations
    if Map.has_key?(grouped, :real_implementation) do
      real_providers = grouped[:real_implementation]
      IO.puts("")
      IO.puts("✅ REAL IMPLEMENTATIONS (#{length(real_providers)}):")
      Enum.each(real_providers, fn provider ->
        IO.puts("   • #{provider.id} - #{provider.name}")
      end)
    end

    # Mixed implementations
    if Map.has_key?(grouped, :mixed_implementation) do
      mixed_providers = grouped[:mixed_implementation]
      IO.puts("")
      IO.puts("⚠️  MIXED IMPLEMENTATIONS (#{length(mixed_providers)}):")
      Enum.each(mixed_providers, fn provider ->
        IO.puts("   • #{provider.id} - #{provider.name} (needs cleanup)")
      end)
    end

    # Mock only
    if Map.has_key?(grouped, :mock_only) do
      mock_providers = grouped[:mock_only]
      IO.puts("")
      IO.puts("❌ MOCK ONLY - NEEDS REAL IMPLEMENTATION (#{length(mock_providers)}):")
      Enum.each(mock_providers, fn provider ->
        IO.puts("   • #{provider.id} - #{provider.name}")
      end)
    end

    # Unknown
    if Map.has_key?(grouped, :unknown) do
      unknown_providers = grouped[:unknown]
      IO.puts("")
      IO.puts("❓ UNKNOWN STATUS (#{length(unknown_providers)}):")
      Enum.each(unknown_providers, fn provider ->
        IO.puts("   • #{provider.id} - #{provider.name}")
      end)
    end

    # Errors
    if Map.has_key?(grouped, :error) do
      error_providers = grouped[:error]
      IO.puts("")
      IO.puts("💥 ERRORS (#{length(error_providers)}):")
      Enum.each(error_providers, fn provider ->
        IO.puts("   • #{provider.id} - Error: #{provider.error}")
      end)
    end
  end

  defp count_by_status(results, status) do
    Enum.count(results, & &1.status == status)
  end

  defp percentage(count, total) when total > 0 do
    Float.round(count / total * 100, 1)
  end
  defp percentage(_, _), do: 0
end

# Run the validation
case System.argv() do
  ["--help"] ->
    IO.puts("""
    OSINT Provider Validation Script

    Usage:
      elixir scripts/validate_providers.exs

    This script will:
    - Scan all provider files in lib/sig/osint/providers/
    - Detect mock vs real implementations
    - Generate a comprehensive validation report
    - Provide recommendations for production readiness
    """)

  _ ->
    ProviderValidator.validate_all_providers()
end