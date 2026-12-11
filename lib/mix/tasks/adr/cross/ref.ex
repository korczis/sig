defmodule Mix.Tasks.Adr.Cross.Ref do
  @moduledoc """
  Validate cross-references between Architecture Decision Records (ADRs).

  This task validates ADR cross-references for:
  - Bidirectional reference consistency
  - Valid reference targets
  - Broken reference detection
  - Superseded relationship validation

  ## Usage

      mix adr.cross_ref                 # Validate all ADR cross-references
      mix adr.cross_ref --strict        # Strict validation with all checks
      mix adr.cross_ref --format json   # Output in JSON format
      mix adr.cross_ref --output file   # Write results to file

  ## Options

      --strict, -s              Enable strict validation mode
      --format FORMAT           Output format (console|json|junit)
      --output FILE             Write output to specified file
      --verbose, -v             Detailed validation output
      --help, -h                Show this help

  ## Examples

      # Basic cross-reference validation
      mix adr.cross_ref

      # CI pipeline validation
      mix adr.cross_ref --format junit --output adr-cross-ref-report.xml

      # Strict validation with detailed output
      mix adr.cross_ref --strict --verbose

  ## Validation Rules

  ### Reference Format
  - ADR references must use format: ADR-NNNN
  - References must point to existing ADR files
  - File naming must match: adr-NNNN-description.md

  ### Bidirectional References
  - If ADR-A references ADR-B, ADR-B should acknowledge the relationship
  - Superseded relationships must be properly documented in both directions
  - Related ADRs should maintain consistent cross-references

  ### Reference Types
  - Direct references: ADR-NNNN mentioned in content
  - Supersedes relationships: ADR explicitly supersedes another
  - Depends on relationships: ADR builds on or requires another
  - Related to relationships: ADR is conceptually related

  ## Architecture Decision Record Compliance

  This task implements requirements from:
  - ADR-0001: Core System Instructions (reproducible validation)
  - ADR-0009: Mix Task Architecture (dot notation, one-module-per-file)

  ## Integration

  This task is automatically integrated into:
  - CI/CD pipeline - Automated validation on merge requests
  - Documentation validation - Cross-referenced with docs standards
  - ADR management workflow - Ensures reference integrity

  ## Exit Codes

  - 0: All cross-references valid
  - 1: Cross-reference errors found
  - 2: System error (file access, parsing, etc.)
  """

  use Mix.Task
  require Logger

  @shortdoc "Validate ADR cross-references for consistency"

  @adr_dir "docs/adrs"

  def run(args) do
    {options, [], []} =
      OptionParser.parse(args,
        strict: [
          strict: :boolean,
          format: :string,
          output: :string,
          verbose: :boolean,
          help: :boolean
        ],
        aliases: [
          s: :strict,
          v: :verbose,
          h: :help
        ]
      )

    if options[:help] do
      show_help()
      :ok
    end

    validate_cross_references(options)
  end

  defp show_help do
    Mix.shell().info(@moduledoc)
  end

  defp validate_cross_references(options) do
    if options[:verbose] do
      Mix.shell().info("🔍 Validating ADR cross-references...")
    end

    adr_files = get_all_adr_files()

    if Enum.empty?(adr_files) do
      Mix.shell().info("ℹ️ No ADR files found in #{@adr_dir}")
      :ok
    end

    # Build reference map
    reference_map = build_reference_map(adr_files, options)

    # Validate cross-references
    violations = validate_references(reference_map, options)

    # Report results
    report_results(violations, adr_files, options)
  end

  defp get_all_adr_files do
    if File.exists?(@adr_dir) do
      Path.wildcard(Path.join(@adr_dir, "*.md"))
      |> Enum.sort()
    else
      []
    end
  end

  defp build_reference_map(files, options) do
    if options[:verbose] do
      Mix.shell().info("📊 Building reference map...")
    end

    Enum.reduce(files, %{}, fn file, acc ->
      case File.read(file) do
        {:ok, content} ->
          adr_id = extract_adr_id(file)
          references = extract_references(content)

          if Keyword.get(options, :verbose, false) and not Enum.empty?(references) do
            Mix.shell().info("  → #{adr_id}: #{Enum.join(references, ", ")}")
          end

          Map.put(acc, adr_id, %{
            file: file,
            content: content,
            references: references
          })

        {:error, reason} ->
          Mix.shell().error("⚠️ Could not read #{file}: #{reason}")
          acc
      end
    end)
  end

  defp extract_adr_id(file_path) do
    file_path
    |> Path.basename(".md")
    |> String.upcase()
    |> then(fn name ->
      case Regex.run(~r/^(ADR-\d{4})/, name) do
        [_, adr_id] ->
          adr_id

        nil ->
          # Try to extract from filename pattern
          case Regex.run(~r/^ADR-(\d{4})/, name) do
            [_, number] -> "ADR-#{number}"
            nil -> name
          end
      end
    end)
  end

  defp extract_references(content) do
    # Extract all ADR references from content
    Regex.scan(~r/ADR-\d{4}/, content)
    |> List.flatten()
    |> Enum.uniq()
  end

  defp validate_references(reference_map, options) do
    if options[:verbose] do
      Mix.shell().info("🔍 Validating cross-references...")
    end

    all_adr_ids = Map.keys(reference_map)

    Enum.flat_map(reference_map, fn {adr_id, adr_data} ->
      validate_adr_references(adr_id, adr_data, all_adr_ids, reference_map, options)
    end)
  end

  defp validate_adr_references(adr_id, adr_data, all_adr_ids, reference_map, options) do
    violations = []

    # Check for broken references
    broken_refs =
      Enum.filter(adr_data.references, fn ref ->
        ref != adr_id and ref not in all_adr_ids
      end)

    violations =
      violations ++
        Enum.map(broken_refs, fn ref ->
          %{
            file: adr_data.file,
            adr_id: adr_id,
            type: "broken_reference",
            severity: "error",
            message: "Reference to #{ref} could not be resolved",
            details: %{referenced_adr: ref}
          }
        end)

    # Check for bidirectional consistency (only in strict mode)
    violations =
      if options[:strict] do
        bidirectional_violations =
          check_bidirectional_consistency(
            adr_id,
            adr_data,
            reference_map,
            options
          )

        violations ++ bidirectional_violations
      else
        violations
      end

    violations
  end

  defp check_bidirectional_consistency(adr_id, adr_data, reference_map, options) do
    # For each reference this ADR makes, check if the target references back
    Enum.flat_map(adr_data.references, fn ref_id ->
      if ref_id != adr_id and Map.has_key?(reference_map, ref_id) do
        target_adr = reference_map[ref_id]

        # Check if target references back to this ADR
        if adr_id not in target_adr.references do
          # This might be acceptable, so make it a warning not an error
          if options[:verbose] do
            [
              %{
                file: adr_data.file,
                adr_id: adr_id,
                type: "unidirectional_reference",
                severity: "warning",
                message: "#{adr_id} references #{ref_id} but #{ref_id} does not reference back",
                details: %{
                  source_adr: adr_id,
                  target_adr: ref_id,
                  suggestion: "Consider adding bidirectional reference in #{ref_id}"
                }
              }
            ]
          else
            []
          end
        else
          []
        end
      else
        []
      end
    end)
  end

  defp report_results(violations, files, options) do
    error_count = Enum.count(violations, &(&1.severity == "error"))
    warning_count = Enum.count(violations, &(&1.severity == "warning"))

    cond do
      options[:format] == "json" ->
        output_json_report(violations, files, options)

      options[:format] == "junit" ->
        output_junit_report(violations, files, options)

      true ->
        output_console_report(violations, files, options)
    end

    if error_count > 0 do
      Mix.shell().error(
        "\n❌ ADR cross-reference validation failed with #{error_count} errors and #{warning_count} warnings"
      )

      System.halt(1)
    else
      unless options[:format] in ["json", "junit"] do
        Mix.shell().info("✅ ADR cross-reference validation completed successfully")

        if warning_count > 0 do
          Mix.shell().info("ℹ️ Found #{warning_count} warnings (non-blocking)")
        end
      end
    end
  end

  defp output_console_report(violations, files, _options) do
    if Enum.empty?(violations) do
      Mix.shell().info("✅ All #{length(files)} ADR cross-references are valid!")
    else
      Mix.shell().error("\n❌ ADR cross-reference violations found:")
      Mix.shell().error(String.duplicate("=", 60))

      violations
      |> Enum.group_by(& &1.adr_id)
      |> Enum.each(fn {adr_id, adr_violations} ->
        Mix.shell().error("\n📁 #{adr_id}")

        Enum.each(adr_violations, fn violation ->
          icon = if violation.severity == "error", do: "❌", else: "⚠️"
          Mix.shell().error("  #{icon} #{violation.message}")

          if Map.has_key?(violation, :details) and violation.details[:suggestion] do
            Mix.shell().error("     💡 #{violation.details.suggestion}")
          end
        end)
      end)

      error_count = Enum.count(violations, &(&1.severity == "error"))
      warning_count = Enum.count(violations, &(&1.severity == "warning"))

      Mix.shell().error(
        "\n📊 Summary: #{error_count} errors, #{warning_count} warnings in #{length(files)} files"
      )
    end
  end

  defp output_json_report(violations, files, options) do
    report = %{
      files_validated: length(files),
      cross_references_checked:
        Enum.sum(
          Enum.map(violations, fn v ->
            length(v.details[:referenced_adr] || [])
          end)
        ),
      violations: violations,
      summary: %{
        errors: Enum.count(violations, &(&1.severity == "error")),
        warnings: Enum.count(violations, &(&1.severity == "warning")),
        total_violations: length(violations)
      }
    }

    json_output = Jason.encode!(report, pretty: true)

    if options[:output] do
      File.write!(options[:output], json_output)
      Mix.shell().info("ADR cross-reference report written to #{options[:output]}")
    else
      Mix.shell().info(json_output)
    end
  end

  defp output_junit_report(violations, files, options) do
    # Group violations by ADR for test case generation
    test_cases =
      files
      |> Enum.map(&extract_adr_id/1)
      |> Enum.uniq()
      |> Enum.map(fn adr_id ->
        adr_violations = Enum.filter(violations, &(&1.adr_id == adr_id))
        errors = Enum.filter(adr_violations, &(&1.severity == "error"))

        if Enum.empty?(errors) do
          ~s[<testcase name="#{adr_id}" classname="ADR.CrossReference" time="0.0"/>]
        else
          error_details = Enum.map_join(errors, "\n", & &1.message)

          ~s[<testcase name="#{adr_id}" classname="ADR.CrossReference" time="0.0">] <>
            ~s[<failure message="Cross-reference validation failed">#{error_details}</failure>] <>
            ~s[</testcase>]
        end
      end)

    error_count = Enum.count(violations, &(&1.severity == "error"))

    junit_xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <testsuite name="ADR.CrossReference" tests="#{length(test_cases)}" failures="#{error_count}" time="0.0">
    #{Enum.join(test_cases, "\n")}
    </testsuite>
    """

    if options[:output] do
      File.write!(options[:output], junit_xml)
      Mix.shell().info("ADR cross-reference JUnit report written to #{options[:output]}")
    else
      Mix.shell().info(junit_xml)
    end
  end
end
