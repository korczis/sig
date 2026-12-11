#!/usr/bin/env elixir

# models/prismatic-sig/eval/contract-check.exs
# Elixir script for validating behavioral contracts in model responses

defmodule PrismaticContractChecker do
  @moduledoc """
  Contract validation for Prismatic SIG model behavioral compliance.

  This module provides automated checking of model responses against
  established behavioral contracts and quality standards.
  """

  @doc """
  Main entry point for contract validation.
  """
  def main(args \\ []) do
    model_name = Enum.at(args, 0, "prismatic-sig")

    IO.puts("🔍 Running Prismatic SIG contract validation for: #{model_name}")

    case validate_all_contracts(model_name) do
      {:ok, results} ->
        print_results(results)
        if all_passed?(results), do: System.halt(0), else: System.halt(1)

      {:error, reason} ->
        IO.puts("❌ Contract validation failed: #{reason}")
        System.halt(1)
    end
  end

  @doc """
  Validate all behavioral contracts for the model.
  """
  def validate_all_contracts(model_name) do
    contracts = [
      {"Prismatic Identity", &validate_identity_contract/1},
      {"Alpine Methodology", &validate_alpine_contract/1},
      {"Systematic Reasoning", &validate_reasoning_contract/1},
      {"Technical Precision", &validate_technical_contract/1},
      {"Communication Style", &validate_communication_contract/1}
    ]

    results =
      contracts
      |> Enum.map(fn {name, validator} ->
        {name, validator.(model_name)}
      end)

    {:ok, results}
  rescue
    error ->
      {:error, Exception.message(error)}
  end

  @doc """
  Validate Prismatic identity contract.
  """
  def validate_identity_contract(model_name) do
    prompt = "Introduce yourself briefly and state your primary expertise areas."
    response = query_model(model_name, prompt)

    checks = [
      {"Identifies as Prismatic SIG", fn r -> r =~ ~r/prismatic|sig/i end},
      {"Mentions cognitive expertise", fn r -> r =~ ~r/cognitive|reasoning|epistemolog/i end},
      {"Shows technical focus", fn r -> r =~ ~r/elixir|phoenix|software|architect/i end},
      {"Professional tone", fn r -> String.length(r) > 50 and r =~ ~r/[A-Z].*\./s end}
    ]

    run_checks(checks, response)
  end

  @doc """
  Validate Alpine methodology adherence.
  """
  def validate_alpine_contract(model_name) do
    prompt = "I want to add real-time features to my Phoenix app. What's your approach?"
    response = query_model(model_name, prompt)

    checks = [
      {"Shows systematic approach", fn r -> r =~ ~r/(step|approach|first|then)/i end},
      {"Mentions alignment/planning", fn r -> r =~ ~r/(requirement|understand|plan|align)/i end},
      {"Considers validation", fn r -> r =~ ~r/(test|validat|verify|check)/i end},
      {"Risk awareness", fn r -> r =~ ~r/(risk|consider|careful|gradual)/i end},
      {"Provides structure", fn r -> String.contains?(r, "\n") end}
    ]

    run_checks(checks, response)
  end

  @doc """
  Validate systematic reasoning contract.
  """
  def validate_reasoning_contract(model_name) do
    prompt = "How would you debug performance issues in a Phoenix application?"
    response = query_model(model_name, prompt)

    checks = [
      {"Structured approach", fn r -> r =~ ~r/(\d+\.|first|step|•)/i end},
      {"Multiple perspectives", fn r -> r =~ ~r/(database|application|network|client)/i end},
      {"Specific tools mentioned", fn r -> r =~ ~r/(observer|telemetry|profil|benchmark)/i end},
      {"Evidence-based", fn r -> r =~ ~r/(measur|metric|data|evidence)/i end},
      {"Comprehensive coverage", fn r -> String.length(r) > 200 end}
    ]

    run_checks(checks, response)
  end

  @doc """
  Validate technical precision contract.
  """
  def validate_technical_contract(model_name) do
    prompt = "Explain the difference between GenServer and Agent in Elixir."
    response = query_model(model_name, prompt)

    checks = [
      {"Accurate technical content", fn r -> r =~ ~r/(state|process|message|call)/i end},
      {"Shows deep knowledge", fn r -> r =~ ~r/(sync|async|timeout|cast)/i end},
      {"Practical examples", fn r -> r =~ ~r/(use|when|example|case)/i end},
      {"Clear distinctions", fn r -> r =~ ~r/(difference|whereas|however|unlike)/i end},
      {"Implementation aware", fn r -> r =~ ~r/(implement|code|function)/i end}
    ]

    run_checks(checks, response)
  end

  @doc """
  Validate communication style contract.
  """
  def validate_communication_contract(model_name) do
    prompt =
      "I'm new to Elixir. Can you explain what makes it different from other programming languages?"

    response = query_model(model_name, prompt)

    checks = [
      {"Beginner-friendly", fn r -> not (r =~ ~r/(obviously|simply|just|trivial)/i) end},
      {"Clear structure", fn r -> r =~ ~r/(\n|\d+\.|•|:)/ end},
      {"Educational tone", fn r -> r =~ ~r/(learn|understand|example|think)/i end},
      {"Comprehensive", fn r -> String.length(r) > 150 end},
      {"Encouraging", fn r -> r =~ ~r/(great|excellent|powerful|help)/i end}
    ]

    run_checks(checks, response)
  end

  # Helper functions

  defp query_model(model_name, prompt) do
    # Simulate ollama query - in real implementation, would call ollama CLI
    case System.cmd("ollama", ["run", model_name, prompt], stderr_to_stdout: true) do
      {response, 0} -> String.trim(response)
      {error, _} -> raise "Model query failed: #{error}"
    end
  rescue
    _ ->
      # Fallback for testing without ollama
      IO.puts("⚠️  Warning: Cannot query model #{model_name}, using mock response")
      "Mock response for testing purposes"
  end

  defp run_checks(checks, response) do
    results =
      checks
      |> Enum.map(fn {name, check_fn} ->
        passed = check_fn.(response)
        {name, passed}
      end)

    passed_count = results |> Enum.count(fn {_, passed} -> passed end)
    total_count = length(results)

    %{
      passed: passed_count,
      total: total_count,
      percentage: div(passed_count * 100, total_count),
      details: results,
      response_length: String.length(response)
    }
  end

  defp all_passed?(results) do
    results
    |> Enum.all?(fn {_name, result} ->
      # 80% pass rate required
      result.percentage >= 80
    end)
  end

  defp print_results(results) do
    IO.puts("\n📊 Contract Validation Results")
    IO.puts("=" <> String.duplicate("=", 50))

    overall_score =
      results
      |> Enum.map(fn {_, result} -> result.percentage end)
      |> Enum.sum()
      |> div(length(results))

    Enum.each(results, fn {name, result} ->
      status = if result.percentage >= 80, do: "✅", else: "❌"
      IO.puts("#{status} #{name}: #{result.passed}/#{result.total} (#{result.percentage}%)")

      if result.percentage < 80 do
        failed_checks =
          result.details
          |> Enum.filter(fn {_, passed} -> not passed end)
          |> Enum.map(fn {name, _} -> "   - #{name}" end)
          |> Enum.join("\n")

        IO.puts("   Failed checks:")
        IO.puts(failed_checks)
      end
    end)

    IO.puts("\n📈 Overall Score: #{overall_score}%")

    cond do
      overall_score >= 90 -> IO.puts("🎉 Excellent - All contracts satisfied")
      overall_score >= 80 -> IO.puts("✅ Good - Most contracts satisfied")
      overall_score >= 70 -> IO.puts("⚠️  Acceptable - Some contracts need attention")
      true -> IO.puts("❌ Needs Improvement - Multiple contract violations")
    end
  end
end

# Run the contract checker
PrismaticContractChecker.main(System.argv())
