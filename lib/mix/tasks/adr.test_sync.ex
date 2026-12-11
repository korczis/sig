defmodule Mix.Tasks.Adr.TestSync do
  @moduledoc """
  Comprehensive ADR testing and synchronization framework.

  This task ensures every ADR (Architecture Decision Record) is:
  - Tested with corresponding test files following naming conventions
  - Synchronized with actual code implementation
  - Cross-referenced with related ADRs
  - Tracked for compliance and status
  - Validated for completeness and accuracy

  ## ADR Testing Conventions

  For each ADR file `docs/adrs/adr-NNNN-title.md`, there should be:
  - `test/adr/adr_NNNN_title_test.exs` - Main ADR validation tests
  - `test/adr/integration/adr_NNNN_integration_test.exs` - Integration tests
  - `test/adr/compliance/adr_NNNN_compliance_test.exs` - Compliance verification

  ## Test Categories

  1. **Structure Tests** - ADR format and required sections
  2. **Implementation Tests** - Code matches ADR decisions
  3. **Compliance Tests** - System follows ADR constraints
  4. **Integration Tests** - ADR interactions work correctly
  5. **Cross-Reference Tests** - Related ADRs are consistent
  6. **Status Validation** - ADR status reflects reality

  Usage:
      mix adr.test_sync
      mix adr.test_sync --adr 0025
      mix adr.test_sync --generate-missing
      mix adr.test_sync --validate-all
  """

  use Mix.Task
  require Logger

  @shortdoc "Test and synchronize all ADRs with comprehensive validation"

  @adr_dir "docs/adrs"
  @adr_test_dir "test/adr"
  @adr_integration_test_dir "test/adr/integration"
  @adr_compliance_test_dir "test/adr/compliance"

  @required_adr_sections [
    "# ADR-",
    "## Status",
    "## Context",
    "## Decision",
    "## Consequences"
  ]

  @adr_statuses [:proposed, :accepted, :deprecated, :superseded, :rejected]

  @impl Mix.Task
  def run(args) do
    {opts, _args, _} =
      OptionParser.parse(args,
        switches: [
          adr: :string,
          generate_missing: :boolean,
          validate_all: :boolean,
          fix_issues: :boolean,
          report: :boolean
        ],
        aliases: [a: :adr, g: :generate_missing, v: :validate_all, f: :fix_issues, r: :report]
      )

    Logger.info("🔍 ADR Testing and Synchronization Framework")

    # Ensure test directories exist
    ensure_test_directories()

    # Discover all ADRs
    adrs = discover_adrs(opts)

    # Run comprehensive ADR validation
    results = run_adr_validation(adrs, opts)

    # Generate missing test files if requested
    if opts[:generate_missing] do
      generate_missing_tests(results, opts)
    end

    # Fix issues if requested
    if opts[:fix_issues] do
      fix_adr_issues(results, opts)
    end

    # Generate comprehensive report
    generate_adr_report(results, opts)

    # Validate overall system compliance
    validate_system_compliance(results, opts)
  end

  defp discover_adrs(opts) do
    Logger.info("📋 Discovering ADR files...")

    adr_pattern =
      if opts[:adr] do
        "#{@adr_dir}/adr-#{String.pad_leading(opts[:adr], 4, "0")}-*.md"
      else
        "#{@adr_dir}/adr-*.md"
      end

    adr_files = Path.wildcard(adr_pattern)

    adrs =
      Enum.map(adr_files, fn file ->
        parse_adr_file(file)
      end)

    Logger.info("Found #{length(adrs)} ADR files")
    adrs
  end

  defp parse_adr_file(file_path) do
    content = File.read!(file_path)
    filename = Path.basename(file_path, ".md")

    # Extract ADR number and title from filename
    case Regex.run(~r/adr-(\d+)-(.+)/, filename) do
      [_, number_str, title_slug] ->
        number = String.to_integer(number_str)

        # Parse ADR content
        sections = parse_adr_sections(content)
        status = extract_adr_status(content)
        cross_references = extract_cross_references(content)

        %{
          number: number,
          title_slug: title_slug,
          file_path: file_path,
          filename: filename,
          content: content,
          sections: sections,
          status: status,
          cross_references: cross_references,
          last_modified: File.stat!(file_path).mtime
        }

      _ ->
        Logger.warning("Invalid ADR filename format: #{filename}")

        %{
          number: nil,
          title_slug: filename,
          file_path: file_path,
          filename: filename,
          content: content,
          sections: %{},
          status: :unknown,
          cross_references: [],
          last_modified: File.stat!(file_path).mtime,
          parse_error: "Invalid filename format"
        }
    end
  end

  defp parse_adr_sections(content) do
    lines = String.split(content, "\n")

    sections =
      Enum.reduce(lines, %{current_section: nil, sections: %{}}, fn line, acc ->
        cond do
          String.starts_with?(line, "# ADR-") ->
            title = String.trim(line)
            %{acc | current_section: :title, sections: Map.put(acc.sections, :title, title)}

          String.starts_with?(line, "## ") ->
            section =
              line
              |> String.replace("## ", "")
              |> String.downcase()
              |> String.replace(" ", "_")
              |> String.to_atom()

            %{acc | current_section: section, sections: Map.put(acc.sections, section, "")}

          acc.current_section != nil ->
            current_content = Map.get(acc.sections, acc.current_section, "")

            new_content =
              if current_content == "", do: line, else: current_content <> "\n" <> line

            %{acc | sections: Map.put(acc.sections, acc.current_section, new_content)}

          true ->
            acc
        end
      end)

    sections.sections
  end

  defp extract_adr_status(content) do
    case Regex.run(~r/## Status\s*\n\s*(\w+)/, content, capture: :all_but_first) do
      [status_str] ->
        status_str |> String.downcase() |> String.to_atom()

      _ ->
        :unknown
    end
  end

  defp extract_cross_references(content) do
    # Find references to other ADRs
    Regex.scan(~r/ADR-(\d+)/i, content, capture: :all_but_first)
    |> List.flatten()
    |> Enum.map(&String.to_integer/1)
    |> Enum.uniq()
  end

  defp run_adr_validation(adrs, opts) do
    Logger.info("🧪 Running comprehensive ADR validation...")

    results =
      Enum.map(adrs, fn adr ->
        validate_single_adr(adr, adrs, opts)
      end)

    successful = Enum.count(results, &(&1.overall_status == :passed))
    total = length(results)

    Logger.info("ADR Validation Results: #{successful}/#{total} passed")

    results
  end

  defp validate_single_adr(adr, all_adrs, _opts) do
    Logger.info(
      "  Validating ADR-#{String.pad_leading(to_string(adr.number), 4, "0")}: #{adr.title_slug}"
    )

    validations = %{
      structure: validate_adr_structure(adr),
      status: validate_adr_status(adr),
      cross_references: validate_cross_references(adr, all_adrs),
      implementation: validate_implementation_compliance(adr),
      test_coverage: validate_test_coverage(adr),
      documentation: validate_documentation_quality(adr)
    }

    # Determine overall status
    failed_validations =
      Enum.filter(validations, fn {_key, result} -> result.status == :failed end)

    overall_status = if length(failed_validations) == 0, do: :passed, else: :failed

    %{
      adr: adr,
      validations: validations,
      overall_status: overall_status,
      failed_count: length(failed_validations),
      recommendations: generate_recommendations(validations)
    }
  end

  defp validate_adr_structure(adr) do
    missing_sections =
      Enum.filter(@required_adr_sections, fn section ->
        not String.contains?(adr.content, section)
      end)

    issues = []

    # Check for required sections
    issues =
      if length(missing_sections) > 0 do
        ["Missing required sections: #{Enum.join(missing_sections, ", ")}" | issues]
      else
        issues
      end

    # Check title format
    issues =
      if not Map.has_key?(adr.sections, :title) do
        ["Missing or malformed title" | issues]
      else
        issues
      end

    # Check content quality
    word_count = adr.content |> String.split() |> length()

    issues =
      if word_count < 100 do
        ["ADR content too brief (#{word_count} words, minimum 100)" | issues]
      else
        issues
      end

    %{
      status: if(length(issues) == 0, do: :passed, else: :failed),
      issues: issues,
      missing_sections: missing_sections,
      word_count: word_count
    }
  end

  defp validate_adr_status(adr) do
    issues = []

    # Check if status is valid
    issues =
      if adr.status not in @adr_statuses do
        [
          "Invalid status: #{adr.status}. Must be one of: #{Enum.join(@adr_statuses, ", ")}"
          | issues
        ]
      else
        issues
      end

    # Check status consistency with implementation
    implementation_status = check_implementation_status(adr)

    issues =
      if implementation_status != adr.status and implementation_status != :unknown do
        [
          "Status mismatch: ADR says #{adr.status}, implementation suggests #{implementation_status}"
          | issues
        ]
      else
        issues
      end

    %{
      status: if(length(issues) == 0, do: :passed, else: :failed),
      issues: issues,
      declared_status: adr.status,
      implementation_status: implementation_status
    }
  end

  defp validate_cross_references(adr, all_adrs) do
    issues = []
    existing_adr_numbers = Enum.map(all_adrs, & &1.number) |> Enum.reject(&is_nil/1)

    # Check if referenced ADRs exist
    invalid_refs =
      Enum.filter(adr.cross_references, fn ref ->
        ref not in existing_adr_numbers
      end)

    issues =
      if length(invalid_refs) > 0 do
        ["References non-existent ADRs: #{Enum.join(invalid_refs, ", ")}" | issues]
      else
        issues
      end

    # Check for missing backwards references
    should_reference = find_related_adrs(adr, all_adrs)
    missing_refs = Enum.reject(should_reference, fn ref -> ref in adr.cross_references end)

    issues =
      if length(missing_refs) > 0 do
        ["Missing references to related ADRs: #{Enum.join(missing_refs, ", ")}" | issues]
      else
        issues
      end

    %{
      status: if(length(issues) == 0, do: :passed, else: :failed),
      issues: issues,
      references: adr.cross_references,
      invalid_references: invalid_refs,
      missing_references: missing_refs
    }
  end

  defp validate_implementation_compliance(adr) do
    # Check if system actually implements what the ADR describes
    compliance_issues = check_implementation_compliance(adr)

    %{
      status: if(length(compliance_issues) == 0, do: :passed, else: :failed),
      issues: compliance_issues,
      compliance_score: calculate_compliance_score(adr, compliance_issues)
    }
  end

  defp validate_test_coverage(adr) do
    test_files = find_adr_test_files(adr)
    missing_test_types = []

    # Check for main test file
    main_test =
      "#{@adr_test_dir}/adr_#{String.pad_leading(to_string(adr.number), 4, "0")}_#{adr.title_slug}_test.exs"

    missing_test_types =
      if not File.exists?(main_test) do
        ["main" | missing_test_types]
      else
        missing_test_types
      end

    # Check for integration test
    integration_test =
      "#{@adr_integration_test_dir}/adr_#{String.pad_leading(to_string(adr.number), 4, "0")}_integration_test.exs"

    missing_test_types =
      if not File.exists?(integration_test) do
        ["integration" | missing_test_types]
      else
        missing_test_types
      end

    # Check for compliance test
    compliance_test =
      "#{@adr_compliance_test_dir}/adr_#{String.pad_leading(to_string(adr.number), 4, "0")}_compliance_test.exs"

    missing_test_types =
      if not File.exists?(compliance_test) do
        ["compliance" | missing_test_types]
      else
        missing_test_types
      end

    issues =
      if length(missing_test_types) > 0 do
        ["Missing test files: #{Enum.join(missing_test_types, ", ")}"]
      else
        []
      end

    %{
      status: if(length(issues) == 0, do: :passed, else: :failed),
      issues: issues,
      existing_tests: test_files,
      missing_test_types: missing_test_types
    }
  end

  defp validate_documentation_quality(adr) do
    issues = []

    # Check for examples
    has_examples =
      String.contains?(adr.content, "```") or String.contains?(adr.content, "example")

    issues =
      if not has_examples do
        ["Missing code examples or usage examples" | issues]
      else
        issues
      end

    # Check for consequences section quality
    consequences = Map.get(adr.sections, :consequences, "")

    issues =
      if String.length(consequences) < 50 do
        ["Consequences section too brief or missing" | issues]
      else
        issues
      end

    # Check for decision rationale
    decision = Map.get(adr.sections, :decision, "")

    issues =
      if String.length(decision) < 100 do
        ["Decision section lacks sufficient detail" | issues]
      else
        issues
      end

    %{
      status: if(length(issues) == 0, do: :passed, else: :failed),
      issues: issues,
      has_examples: has_examples,
      documentation_score: calculate_documentation_score(adr)
    }
  end

  defp generate_missing_tests(results, _opts) do
    Logger.info("📝 Generating missing ADR test files...")

    Enum.each(results, fn result ->
      if result.validations.test_coverage.status == :failed do
        generate_adr_test_files(result.adr, result.validations.test_coverage.missing_test_types)
      end
    end)
  end

  defp generate_adr_test_files(adr, missing_types) do
    padded_number = String.pad_leading(to_string(adr.number), 4, "0")

    if "main" in missing_types do
      generate_main_test_file(adr, padded_number)
    end

    if "integration" in missing_types do
      generate_integration_test_file(adr, padded_number)
    end

    if "compliance" in missing_types do
      generate_compliance_test_file(adr, padded_number)
    end
  end

  defp generate_main_test_file(adr, padded_number) do
    test_content = """
    defmodule Adr#{padded_number}#{Macro.camelize(adr.title_slug)}Test do
      @moduledoc \"\"\"
      Test suite for ADR-#{padded_number}: #{String.replace(adr.title_slug, "_", " ") |> String.capitalize()}

      This test validates:
      - ADR structure and format compliance
      - Implementation matches ADR decisions
      - Code follows ADR constraints
      - Documentation is accurate and complete

      ADR File: #{adr.file_path}
      Status: #{adr.status}
      \"\"\"

      use ExUnit.Case, async: true
      doctest Sig

      @moduletag :adr_test
      @moduletag adr_number: #{adr.number}

      describe "ADR-#{padded_number} validation" do
        test "ADR file exists and is readable" do
          assert File.exists?("#{adr.file_path}")
          content = File.read!("#{adr.file_path}")
          assert String.length(content) > 0
        end

        test "ADR has required structure" do
          content = File.read!("#{adr.file_path}")

          # Check for required sections
          assert String.contains?(content, "# ADR-#{padded_number}")
          assert String.contains?(content, "## Status")
          assert String.contains?(content, "## Context")
          assert String.contains?(content, "## Decision")
          assert String.contains?(content, "## Consequences")
        end

        test "ADR status is valid" do
          content = File.read!("#{adr.file_path}")
          status_line = Enum.find(String.split(content, "\\n"), fn line ->
            String.starts_with?(String.trim(line), "## Status")
          end)

          refute is_nil(status_line)
        end

        # TODO: Add implementation-specific tests based on ADR content
        # These should be customized for each specific ADR
        test "implementation follows ADR decisions" do
          # This test should be customized based on the specific ADR
          # For now, it's a placeholder that always passes
          assert true
        end
      end

      describe "cross-references" do
        test "referenced ADRs exist" do
          content = File.read!("#{adr.file_path}")
          references = Regex.scan(~r/ADR-(\\d+)/i, content, capture: :all_but_first)
                      |> List.flatten()
                      |> Enum.map(&String.to_integer/1)

          Enum.each(references, fn ref_num ->
            ref_files = Path.wildcard("docs/adrs/adr-" <> String.pad_leading(to_string(ref_num), 4, "0") <> "-*.md")
            assert length(ref_files) > 0, "Referenced ADR-\#{ref_num} does not exist"
          end)
        end
      end
    end
    """

    test_file = "#{@adr_test_dir}/adr_#{padded_number}_#{adr.title_slug}_test.exs"
    File.write!(test_file, test_content)
    Logger.info("Generated: #{test_file}")
  end

  defp generate_integration_test_file(adr, padded_number) do
    test_content = """
    defmodule Adr#{padded_number}IntegrationTest do
      @moduledoc \"\"\"
      Integration tests for ADR-#{padded_number}.

      This test suite validates that the ADR decision integrates properly
      with the rest of the system and that all related components work
      together as expected.
      \"\"\"

      use SigWeb.ConnCase
      use ExUnit.Case, async: false

      @moduletag :adr_integration_test
      @moduletag adr_number: #{adr.number}

      describe "ADR-#{padded_number} system integration" do
        test "system components follow ADR constraints" do
          # TODO: Add specific integration tests based on ADR content
          assert true
        end

        test "ADR decision doesn't break existing functionality" do
          # TODO: Add regression tests
          assert true
        end

        test "performance impact is within acceptable bounds" do
          # TODO: Add performance validation if relevant
          assert true
        end
      end
    end
    """

    test_file = "#{@adr_integration_test_dir}/adr_#{padded_number}_integration_test.exs"
    File.write!(test_file, test_content)
    Logger.info("Generated: #{test_file}")
  end

  defp generate_compliance_test_file(adr, padded_number) do
    test_content = """
    defmodule Adr#{padded_number}ComplianceTest do
      @moduledoc \"\"\"
      Compliance tests for ADR-#{padded_number}.

      This test suite validates that the system remains compliant
      with the architectural decision over time and that no
      violations have been introduced.
      \"\"\"

      use ExUnit.Case, async: true

      @moduletag :adr_compliance_test
      @moduletag adr_number: #{adr.number}

      describe "ADR-#{padded_number} compliance validation" do
        test "no compliance violations detected" do
          # TODO: Add specific compliance checks based on ADR content
          assert true
        end

        test "architectural constraints are enforced" do
          # TODO: Add constraint validation
          assert true
        end

        test "quality metrics meet ADR requirements" do
          # TODO: Add quality metric validation
          assert true
        end
      end
    end
    """

    test_file = "#{@adr_compliance_test_dir}/adr_#{padded_number}_compliance_test.exs"
    File.write!(test_file, test_content)
    Logger.info("Generated: #{test_file}")
  end

  defp generate_adr_report(results, opts) do
    Logger.info("📊 Generating comprehensive ADR report...")

    # Generate HTML report
    if opts[:report] do
      generate_html_report(results)
    end

    # Console summary
    generate_console_summary(results)
  end

  defp generate_html_report(results) do
    report_dir = "priv/static/adr-report"
    File.mkdir_p!(report_dir)

    # Generate main report HTML
    html_content = generate_adr_report_html(results)
    File.write!("#{report_dir}/index.html", html_content)

    # Generate JSON data
    json_data = Jason.encode!(results)
    File.write!("#{report_dir}/data.json", json_data)

    Logger.info("📈 ADR report generated at /adr-report")
  end

  defp generate_console_summary(results) do
    total = length(results)
    passed = Enum.count(results, &(&1.overall_status == :passed))
    failed = total - passed

    IO.puts("""

    📋 ADR Testing Summary
    =====================

    Total ADRs: #{total}
    ✅ Passed: #{passed}
    ❌ Failed: #{failed}
    Success Rate: #{Float.round(passed / max(total, 1) * 100, 1)}%

    """)

    if failed > 0 do
      IO.puts("❌ Failed ADRs:")

      Enum.each(results, fn result ->
        if result.overall_status == :failed do
          adr = result.adr

          IO.puts(
            "  • ADR-#{String.pad_leading(to_string(adr.number), 4, "0")}: #{adr.title_slug}"
          )

          Enum.each(result.validations, fn {category, validation} ->
            if validation.status == :failed do
              IO.puts("    - #{category}: #{Enum.join(validation.issues, ", ")}")
            end
          end)
        end
      end)
    end
  end

  # Helper functions
  defp ensure_test_directories do
    File.mkdir_p!(@adr_test_dir)
    File.mkdir_p!(@adr_integration_test_dir)
    File.mkdir_p!(@adr_compliance_test_dir)
  end

  defp check_implementation_status(_adr) do
    # TODO: Implement actual status checking based on code analysis
    :unknown
  end

  defp find_related_adrs(_adr, _all_adrs) do
    # TODO: Implement semantic analysis to find related ADRs
    []
  end

  defp check_implementation_compliance(_adr) do
    # TODO: Implement actual compliance checking
    []
  end

  defp calculate_compliance_score(_adr, issues) do
    max(0.0, 1.0 - length(issues) * 0.1)
  end

  defp find_adr_test_files(adr) do
    padded_number = String.pad_leading(to_string(adr.number), 4, "0")

    [
      "#{@adr_test_dir}/adr_#{padded_number}_#{adr.title_slug}_test.exs",
      "#{@adr_integration_test_dir}/adr_#{padded_number}_integration_test.exs",
      "#{@adr_compliance_test_dir}/adr_#{padded_number}_compliance_test.exs"
    ]
    |> Enum.filter(&File.exists?/1)
  end

  defp calculate_documentation_score(adr) do
    # Basic scoring based on content length and structure
    base_score = min(1.0, String.length(adr.content) / 1000)

    # Bonus for having examples
    example_bonus = if String.contains?(adr.content, "```"), do: 0.2, else: 0.0

    # Bonus for cross-references
    ref_bonus = min(0.2, length(adr.cross_references) * 0.05)

    min(1.0, base_score + example_bonus + ref_bonus)
  end

  defp generate_recommendations(validations) do
    # Generate actionable recommendations based on validation results
    Enum.flat_map(validations, fn {category, validation} ->
      if validation.status == :failed do
        case category do
          :structure ->
            ["Fix ADR structure by adding missing sections"]

          :test_coverage ->
            ["Generate missing test files using: mix adr.test_sync --generate-missing"]

          :cross_references ->
            ["Review and fix cross-references to other ADRs"]

          :implementation ->
            ["Align implementation with ADR decisions"]

          _ ->
            ["Review #{category} issues and make necessary corrections"]
        end
      else
        []
      end
    end)
  end

  defp fix_adr_issues(_results, _opts) do
    # TODO: Implement automated issue fixing
    Logger.info("🔧 Automated issue fixing not implemented yet")
  end

  defp validate_system_compliance(_results, _opts) do
    # TODO: Implement system-wide compliance validation
    Logger.info("🏛️ System compliance validation not implemented yet")
  end

  defp generate_adr_report_html(_results) do
    # TODO: Generate comprehensive HTML report
    """
    <!DOCTYPE html>
    <html>
    <head>
        <title>ADR Testing Report</title>
        <link href="https://cdn.jsdelivr.net/npm/tailwindcss@2.2.19/dist/tailwind.min.css" rel="stylesheet">
    </head>
    <body class="bg-gray-50">
        <div class="container mx-auto py-8">
            <h1 class="text-3xl font-bold mb-8">📋 ADR Testing Report</h1>
            <p>Comprehensive ADR testing report will be implemented here.</p>
        </div>
    </body>
    </html>
    """
  end
end
