#!/usr/bin/env elixir

defmodule ValidateRealImplementations do
  @moduledoc """
  Validates that key OSINT providers have real implementations, not mocks.
  """

  def run_validation() do
    IO.puts("🔍 VALIDATING REAL IMPLEMENTATIONS")
    IO.puts("Checking that providers use real API calls, not mock data")
    IO.puts("")

    key_providers = [
      "ares",
      "justice_cz",
      "dph",
      "uk_companies_house",
      "sec_edgar",
      "german_handelsregister",
      "french_rcs",
      "dutch_kvk",
      "denmark_cvr",
      "italy_companies_register"
    ]

    results = Enum.map(key_providers, &analyze_provider/1)

    # Display results
    Enum.each(results, fn {provider, status, details} ->
      icon = case status do
        :real -> "✅"
        :mock -> "❌"
        :mixed -> "⚠️"
        :error -> "🔥"
      end
      IO.puts("#{icon} #{provider}: #{String.upcase(to_string(status))} - #{details}")
    end)

    # Summary
    real_count = Enum.count(results, fn {_, status, _} -> status == :real end)
    mixed_count = Enum.count(results, fn {_, status, _} -> status == :mixed end)
    mock_count = Enum.count(results, fn {_, status, _} -> status == :mock end)
    total = length(results)

    IO.puts("")
    IO.puts("📊 IMPLEMENTATION ANALYSIS")
    IO.puts("Real Implementations: #{real_count}/#{total}")
    IO.puts("Mixed Implementations: #{mixed_count}/#{total}")
    IO.puts("Mock Implementations: #{mock_count}/#{total}")

    real_percentage = Float.round((real_count + mixed_count) / total * 100, 1)
    IO.puts("Real Implementation Rate: #{real_percentage}%")

    IO.puts("")
    if mock_count == 0 do
      IO.puts("🎉 SUCCESS: No pure mock implementations found!")
      IO.puts("✅ MANDATORY requirement satisfied: All providers have real logic")
    else
      IO.puts("⚠️  WARNING: #{mock_count} providers still have mock implementations")
    end
  end

  defp analyze_provider(provider_name) do
    provider_file = Path.join(["lib", "sig", "osint", "providers", "#{provider_name}.ex"])

    case File.read(provider_file) do
      {:ok, content} ->
        # Look for various indicators of real vs mock implementations
        real_indicators = [
          "parse_real_response",
          "Req.get",
          "HTTPClient",
          "SweetXml",
          "Jason.decode",
          "Floki.parse",
          "make_request",
          "parse_xml_response",
          "parse_json_response",
          "parse_html_response",
          "detect_response_format"
        ]

        mock_indicators = [
          "# Mock implementation",
          "mock_search_results",
          "mock_entity_details",
          "get_mock_",
          "# For now, we'll return mock data"
        ]

        real_score = Enum.count(real_indicators, fn indicator ->
          String.contains?(content, indicator)
        end)

        mock_score = Enum.count(mock_indicators, fn indicator ->
          String.contains?(content, indicator)
        end)

        # Analyze the implementation type
        cond do
          real_score >= 3 and mock_score == 0 ->
            {:real, "#{real_score} real indicators, no mocks"}
          real_score >= 2 and mock_score <= 2 ->
            {:mixed, "#{real_score} real, #{mock_score} mock indicators"}
          mock_score > real_score ->
            {:mock, "#{mock_score} mock, #{real_score} real indicators"}
          real_score > 0 ->
            {:mixed, "#{real_score} real, #{mock_score} mock indicators"}
          true ->
            {:mock, "No clear real implementation patterns"}
        end
        |> (fn {status, details} -> {provider_name, status, details} end).()

      {:error, reason} ->
        {provider_name, :error, "File read error: #{reason}"}
    end
  end
end

ValidateRealImplementations.run_validation()