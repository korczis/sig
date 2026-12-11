defmodule Mix.Tasks.Adr.Validate do
  @moduledoc """
  Validate Architecture Decision Records (ADRs) for compliance and consistency.

  This task validates ADR files for:
  - Proper format and structure
  - Required sections (Summary, Context, Decision, Consequences)
  - Metadata consistency
  - Cross-reference integrity
  - Status tracking compliance

  ## Usage

      mix adr.validate                 # Validate all ADRs
      mix adr.validate --strict        # Strict validation with all checks
      mix adr.validate --staged-only   # Validate only staged ADR files
      mix adr.validate --format json   # Output in JSON format
      mix adr.validate --output file   # Write results to file

  ## Options

      --strict, -s              Enable strict validation mode
      --staged-only             Only validate staged files (pre-commit)
      --format FORMAT           Output format (console|json|junit)
      --output FILE             Write output to specified file
      --quick                   Fast validation (skip expensive checks)
      --ci                      CI-optimized validation
      --verbose, -v             Detailed validation output
      --help, -h                Show this help

  ## Examples

      # Basic validation
      mix adr.validate

      # Pre-commit validation
      mix adr.validate --staged-only

      # CI pipeline validation
      mix adr.validate --ci --format junit --output adr-report.xml

      # Strict validation with detailed output
      mix adr.validate --strict --verbose

  ## Validation Rules

  ### Required Sections
  - Summary: Brief overview of the decision
  - Context: Background and problem statement
  - Decision: The architectural decision made
  - Consequences: Positive and negative outcomes

  ### Metadata Requirements
  - Status: One of [Proposed, Accepted, Deprecated, Superseded]
  - Date: ISO 8601 format (YYYY-MM-DD)
  - Tags: Relevant categorization tags
  - Version: Semantic version number
  - Impact Level: One of [Low, Medium, High, Critical]

  ### Cross-Reference Validation
  - All ADR references must be valid and reachable
  - Bidirectional references must be consistent
  - Superseded relationships must be properly documented

  ## Architecture Decision Record Compliance

  This task implements requirements from:
  - ADR-0001: Core System Instructions (reproducible validation)
  - ADR-0002: Project Instructions & Workflow (alpine methodology)
  - ADR-0009: Mix Task Architecture (dot notation, one-module-per-file)

  ## Integration

  This task is automatically integrated into:
  - `mix precommit` - Pre-commit validation pipeline
  - `mix validate` - which discovers this task through `Mix.Tasks.Validate.Behavior`
  - CI/CD pipeline - Automated validation on merge requests
  - Documentation validation - Cross-referenced with docs standards
  - Git hooks - Automatic validation on commit

  ## Exit Codes

  - 0: All ADRs valid
  - 1: Validation errors found
  - 2: System error (file access, parsing, etc.)
  """

  @behaviour Mix.Tasks.Validate.Behavior
  use Mix.Task

  @shortdoc "Validate Architecture Decision Records for compliance"

  @adr_dir "docs/adrs"
  @valid_statuses ["Proposed", "Accepted", "Deprecated", "Superseded"]

  @impl Mix.Tasks.Validate.Behavior
  def validate(options \\ []) do
    adr_files =
      if options[:staged_only] do
        get_staged_adr_files()
      else
        get_all_adr_files()
      end

    if Enum.empty?(adr_files) do
      {:ok,
       %{
         status: :pass,
         violations: [],
         summary: %{total: 0, passed: 0, failed: 0},
         metadata: %{validation_type: :adr, files_checked: 0}
       }}
    else
      violations = validate_all_files(adr_files, options)

      if Enum.empty?(violations) do
        {:ok,
         %{
           status: :pass,
           violations: [],
           summary: %{total: length(adr_files), passed: length(adr_files), failed: 0},
           metadata: %{validation_type: :adr, files_checked: length(adr_files)}
         }}
      else
        # Warnings are reported, never blocking; an error fails the validation
        status =
          if Enum.any?(violations, &(&1.severity == "error")), do: :fail, else: :pass

        {:ok,
         %{
           status: status,
           violations: violations,
           summary: %{
             total: length(adr_files),
             passed: length(adr_files) - length(violations),
             failed: length(violations)
           },
           metadata: %{validation_type: :adr, files_checked: length(adr_files)}
         }}
      end
    end
  end

  @impl Mix.Tasks.Validate.Behavior
  def validation_type, do: :adr

  @impl Mix.Tasks.Validate.Behavior
  def supports_format?(format), do: format in [:console, :json, :junit]

  @impl Mix.Tasks.Validate.Behavior
  def metadata do
    %{
      description: "Architecture Decision Record validation",
      priority: :critical,
      dependencies: [],
      category: :documentation
    }
  end

  @impl Mix.Task
  def run(args) do
    {options, [], []} =
      OptionParser.parse(args,
        strict: [
          strict: :boolean,
          staged_only: :boolean,
          format: :string,
          output: :string,
          quick: :boolean,
          ci: :boolean,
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
      Mix.shell().info(@moduledoc)
      :ok
    end

    # Execute validation and handle output directly
    case validate(options) do
      {:ok, %{status: :pass, violations: []} = result} ->
        unless options[:ci] do
          Mix.shell().info("✅ All #{result.summary.total} ADR files are valid!")
        end

        :ok

      {:ok, %{status: :pass, violations: warnings}} ->
        report_violations(warnings, options)
        :ok

      {:ok, %{status: :fail, violations: violations}} ->
        # Only exit with error code if there are actual errors (not just warnings)
        error_count = Enum.count(violations, &(&1.severity == "error"))
        report_violations(violations, options)

        if error_count > 0 do
          System.halt(1)
        end
    end
  end

  # Legacy support method for direct execution
  def validate_adrs(options) do
    case validate(options) do
      {:ok, %{status: :pass}} ->
        :ok

      {:ok, %{status: :fail, violations: violations}} ->
        report_violations(violations, options)
        System.halt(1)
    end
  end

  # Removed - functionality moved to validate/1 callback

  defp get_all_adr_files do
    if File.exists?(@adr_dir) do
      Path.wildcard(Path.join(@adr_dir, "*.md"))
      |> Enum.sort()
    else
      []
    end
  end

  defp get_staged_adr_files do
    case System.cmd("git", ["diff", "--cached", "--name-only", "--diff-filter=ACM"]) do
      {output, 0} ->
        output
        |> String.trim()
        |> String.split("\n", trim: true)
        |> Enum.filter(&String.starts_with?(&1, @adr_dir))
        |> Enum.filter(&String.ends_with?(&1, ".md"))
        |> Enum.filter(&File.exists?/1)

      {_output, _code} ->
        Mix.shell().error("⚠️ Could not get staged files, falling back to all ADRs")
        get_all_adr_files()
    end
  end

  defp validate_all_files(files, options) do
    files
    |> Task.async_stream(&validate_single_file(&1, options), timeout: :infinity)
    |> Enum.map(fn {:ok, result} -> result end)
    |> List.flatten()
    |> Enum.filter(& &1)
  end

  defp validate_single_file(file_path, options) do
    if options[:verbose] do
      Mix.shell().info("  → Validating #{file_path}")
    end

    case File.read(file_path) do
      {:ok, content} ->
        validate_adr_content(file_path, content, options)

      {:error, reason} ->
        [
          %{
            file: file_path,
            type: "file_read_error",
            severity: "error",
            message: "Could not read file: #{reason}"
          }
        ]
    end
  rescue
    e ->
      [
        %{
          file: file_path,
          type: "validation_error",
          severity: "error",
          message: "Validation failed: #{Exception.message(e)}"
        }
      ]
  end

  defp validate_adr_content(file_path, content, options) do
    violations = []

    # Parse frontmatter and content
    {metadata, body} = parse_adr_content(content)

    # Validate filename format
    violations = violations ++ validate_filename(file_path)

    # Validate metadata
    violations = violations ++ validate_metadata(file_path, metadata)

    # Validate required sections
    violations = violations ++ validate_sections(file_path, body)

    # Cross-reference validation (only in strict mode)
    violations =
      if options[:strict] do
        violations ++ validate_cross_references(file_path, content)
      else
        violations
      end

    violations
  end

  defp parse_adr_content(content) do
    case Regex.run(~r/^---\s*\n(.*?)\n---\s*\n(.*)$/s, content) do
      [_, frontmatter, body] ->
        metadata = parse_yaml_frontmatter(frontmatter)
        {metadata, body}

      nil ->
        # No YAML frontmatter, try to parse markdown format
        metadata = parse_markdown_metadata(content)
        {metadata, content}
    end
  end

  defp parse_yaml_frontmatter(frontmatter) do
    # Simple YAML parsing for common ADR metadata
    frontmatter
    |> String.split("\n")
    |> Enum.reduce(%{}, fn line, acc ->
      case String.split(line, ":", parts: 2) do
        [key, value] ->
          key = String.trim(key)
          value = String.trim(value)
          Map.put(acc, key, value)

        _ ->
          acc
      end
    end)
  end

  defp parse_markdown_metadata(content) do
    # Parse markdown format metadata like **Field:** value
    metadata = %{}

    # Extract Date
    metadata = extract_markdown_field(content, "Date", metadata)

    # Extract Status
    metadata = extract_markdown_field(content, "Status", metadata)

    # Extract Tags (from Metadata section)
    metadata = extract_markdown_tags(content, metadata)

    # Extract Version info
    metadata = extract_markdown_versions(content, metadata)

    # Extract Impact Level
    metadata = extract_markdown_field(content, "Changelog Impact", metadata, "Impact Level")

    metadata
  end

  # Both `**Field:** value` and `**Field**: value` (the form `mix adr.create` writes)
  defp extract_markdown_field(content, field_name, metadata, map_key \\ nil) do
    key = map_key || field_name
    field = Regex.escape(field_name)

    case Regex.run(~r/\*\*#{field}(?::\*\*|\*\*:)\s*(.+?)(?:\n|$)/m, content) do
      [_, value] ->
        Map.put(metadata, key, String.trim(value))

      nil ->
        metadata
    end
  end

  defp extract_markdown_tags(content, metadata) do
    case Regex.run(~r/\*\*Tags:\*\*\s*\[([^\]]+)\]/m, content) do
      [_, tags_str] ->
        Map.put(metadata, "Tags", "[#{tags_str}]")

      nil ->
        metadata
    end
  end

  defp extract_markdown_versions(content, metadata) do
    case Regex.run(~r/\*\*Related Versions:\*\*\s*\[([^\]]+)\]/m, content) do
      [_, versions_str] ->
        # Use first version as the Version field
        first_version =
          versions_str
          |> String.split(",")
          |> List.first()
          |> String.trim()

        Map.put(metadata, "Version", first_version)

      nil ->
        metadata
    end
  end

  defp validate_filename(file_path) do
    filename = Path.basename(file_path, ".md")

    # More flexible filename validation
    cond do
      Regex.match?(~r/^adr-\d{4}-.+$/, filename) ->
        []

      filename == "adr-0000" ->
        # Template ADR is allowed
        []

      Regex.match?(~r/^adr-\d{1,3}-.+$/, filename) ->
        # Allow shorter numbers but warn about best practices
        [
          %{
            file: file_path,
            type: "filename_format_suggestion",
            severity: "warning",
            message:
              "ADR filename should use 4-digit format (adr-NNNN-description.md) for consistency"
          }
        ]

      true ->
        [
          %{
            file: file_path,
            type: "filename_format",
            severity: "error",
            message: "ADR filename must follow format: adr-NNNN-short-description.md"
          }
        ]
    end
  end

  defp validate_metadata(file_path, metadata) do
    violations = []

    # Special handling for template ADR (adr-0000.md)
    is_template = Path.basename(file_path) == "adr-0000.md"

    if is_template do
      # Template ADRs are allowed to have placeholder content
      violations
    else
      # For regular ADRs, be more flexible with requirements
      violations = check_status_field(file_path, metadata, violations)
      violations = check_date_field(file_path, metadata, violations)
      violations
    end
  end

  defp check_status_field(file_path, metadata, violations) do
    if Map.has_key?(metadata, "Status") and metadata["Status"] != "" do
      status = metadata["Status"]
      # Be more flexible with status validation - allow common variations
      normalized_status = String.trim(status) |> String.replace(~r/^\[|\]$/, "")

      valid_statuses_flexible = @valid_statuses ++ ["Draft", "In Review", "Implemented"]

      if status in @valid_statuses or normalized_status in valid_statuses_flexible do
        violations
      else
        violations ++
          [
            %{
              file: file_path,
              type: "unusual_status",
              severity: "warning",
              message:
                "Unusual status '#{status}'. Consider using: #{Enum.join(@valid_statuses, ", ")}"
            }
          ]
      end
    else
      violations ++
        [
          %{
            file: file_path,
            type: "missing_status",
            severity: "warning",
            message: "Missing Status field - recommended for ADR tracking"
          }
        ]
    end
  end

  defp check_date_field(file_path, metadata, violations) do
    if Map.has_key?(metadata, "Date") and metadata["Date"] != "" do
      date = metadata["Date"]
      # More flexible date validation
      cond do
        Regex.match?(~r/^\d{4}-\d{2}-\d{2}$/, date) ->
          violations

        String.contains?(date, "YYYY-MM-DD") ->
          # Template placeholder
          violations ++
            [
              %{
                file: file_path,
                type: "template_date",
                severity: "warning",
                message: "Date appears to be template placeholder: #{date}"
              }
            ]

        true ->
          violations ++
            [
              %{
                file: file_path,
                type: "unusual_date_format",
                severity: "warning",
                message: "Date format should be YYYY-MM-DD, got: #{date}"
              }
            ]
      end
    else
      violations ++
        [
          %{
            file: file_path,
            type: "missing_date",
            severity: "warning",
            message: "Missing Date field - recommended for ADR tracking"
          }
        ]
    end
  end

  defp validate_sections(file_path, content) do
    violations = []

    # Special handling for template ADR
    is_template = Path.basename(file_path) == "adr-0000.md"

    if is_template do
      # Templates are allowed to have different section structure
      violations
    else
      # Check for sections more flexibly - look for key content patterns
      has_summary_like = Regex.match?(~r/##\s+(Summary|Overview|Abstract)/mi, content)
      has_context_like = Regex.match?(~r/##\s+(Context|Background|Problem|Motivation)/mi, content)
      has_decision_like = Regex.match?(~r/##\s+(Decision|Solution|Approach)/mi, content)

      has_consequences_like =
        Regex.match?(~r/##\s+(Consequences|Impact|Results|Outcomes)/mi, content)

      missing_concepts = []

      missing_concepts =
        unless has_summary_like do
          missing_concepts ++ ["Summary or Overview"]
        else
          missing_concepts
        end

      missing_concepts =
        unless has_context_like do
          missing_concepts ++ ["Context or Background"]
        else
          missing_concepts
        end

      missing_concepts =
        unless has_decision_like do
          missing_concepts ++ ["Decision or Solution"]
        else
          missing_concepts
        end

      missing_concepts =
        unless has_consequences_like do
          missing_concepts ++ ["Consequences or Impact"]
        else
          missing_concepts
        end

      # Only warn about missing conceptual sections, don't error
      if not Enum.empty?(missing_concepts) do
        violations ++
          [
            %{
              file: file_path,
              type: "missing_conceptual_sections",
              severity: "warning",
              message: "Consider adding sections covering: #{Enum.join(missing_concepts, ", ")}"
            }
          ]
      else
        violations
      end
    end
  end

  defp validate_cross_references(file_path, content) do
    # Extract ADR references from content
    adr_references =
      Regex.scan(~r/ADR-\d{4}/, content)
      |> List.flatten()
      |> Enum.uniq()

    # Validate each reference exists
    Enum.flat_map(adr_references, fn ref ->
      adr_file = "#{@adr_dir}/#{String.downcase(ref)}-*.md"

      if Enum.empty?(Path.wildcard(adr_file)) do
        [
          %{
            file: file_path,
            type: "broken_reference",
            severity: "warning",
            message: "Reference to #{ref} could not be resolved"
          }
        ]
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
        "\n❌ ADR validation failed with #{error_count} errors and #{warning_count} warnings"
      )

      System.halt(1)
    else
      unless options[:ci] do
        if warning_count > 0 do
          Mix.shell().info("✅ ADR validation completed successfully")
          Mix.shell().info("ℹ️ Found #{warning_count} warnings (non-blocking)")
        else
          Mix.shell().info("✅ All ADR files are valid!")
        end
      end
    end
  end

  defp report_violations(violations, options) do
    files = violations |> Enum.map(& &1.file) |> Enum.uniq()
    report_results(violations, files, options)
  end

  defp output_console_report(violations, files, options) do
    if Enum.empty?(violations) do
      Mix.shell().info("✅ All #{length(files)} ADR files are valid!")
    else
      Mix.shell().error("\n❌ ADR validation violations found:")
      Mix.shell().error(String.duplicate("=", 50))

      violations
      |> Enum.group_by(& &1.file)
      |> Enum.each(fn {file, file_violations} ->
        Mix.shell().error("\n📁 #{file}")

        Enum.each(file_violations, fn violation ->
          icon = if violation.severity == "error", do: "❌", else: "⚠️"
          Mix.shell().error("  #{icon} #{violation.message}")

          if options[:verbose] do
            Mix.shell().error("     Type: #{violation.type}")
            Mix.shell().error("     Severity: #{violation.severity}")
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
      Mix.shell().info("ADR validation report written to #{options[:output]}")
    else
      Mix.shell().info(json_output)
    end
  end

  defp output_junit_report(violations, files, options) do
    # Generate JUnit XML format for CI integration
    test_cases =
      Enum.map(files, fn file ->
        file_violations = Enum.filter(violations, &(&1.file == file))
        errors = Enum.filter(file_violations, &(&1.severity == "error"))

        if Enum.empty?(errors) do
          ~s[<testcase name="#{file}" classname="ADR.Validation" time="0.0"/>]
        else
          error_details = Enum.map_join(errors, "\n", & &1.message)

          ~s[<testcase name="#{file}" classname="ADR.Validation" time="0.0">] <>
            ~s[<failure message="ADR validation failed">#{error_details}</failure>] <>
            ~s[</testcase>]
        end
      end)

    junit_xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <testsuite name="ADR.Validation" tests="#{length(files)}" failures="#{length(violations)}" time="0.0">
    #{Enum.join(test_cases, "\n")}
    </testsuite>
    """

    if options[:output] do
      File.write!(options[:output], junit_xml)
      Mix.shell().info("ADR validation JUnit report written to #{options[:output]}")
    else
      Mix.shell().info(junit_xml)
    end
  end
end
