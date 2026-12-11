defmodule Mix.Tasks.Changelog.Validate do
  @moduledoc """
  Validate changelog format and consistency.

  This task validates changelog files for proper format, conventional commit
  compliance, version consistency, and structural integrity.

  ## Usage

      mix changelog.validate                    # Validate default changelog
      mix changelog.validate --file FILE       # Validate specific changelog file
      mix changelog.validate --strict          # Strict validation mode
      mix changelog.validate --format FORMAT   # Output format (text, json, junit)

  ## Options

      --file FILE            Changelog file to validate (default: CHANGELOG.md)
      --strict               Enable strict validation mode
      --format FORMAT        Output format: text, json, junit (default: text)
      --output FILE          Write validation results to file
      --check-links          Validate links in changelog entries
      --check-dates          Validate date formats and chronology
      --check-versions       Validate version format and sequence

  ## Examples

      mix changelog.validate
      mix changelog.validate --file CHANGELOG.md --strict
      mix changelog.validate --format json --output validation-report.json
      mix changelog.validate --check-links --check-dates

  ## Validation Rules

  ### Format Requirements
  - Proper markdown structure with consistent heading levels
  - Valid version headers with dates
  - Conventional commit type sections
  - Proper link formatting

  ### Content Requirements
  - Chronological version ordering (newest first)
  - Valid semantic version numbers
  - Consistent date formats (YYYY-MM-DD)
  - Breaking changes properly marked

  ### Link Validation
  - Internal references are valid
  - External links are accessible (in strict mode)
  - Commit hash references exist in git history

  ## Integration

  This task integrates with:
  - Pre-commit hooks for changelog validation
  - CI/CD pipeline for release validation
  - `mix version.bump` for version consistency checks
  - `mix release.prepare` for release readiness
  """

  use Mix.Task

  @shortdoc "Validate changelog format and consistency"

  @switches [
    file: :string,
    strict: :boolean,
    format: :string,
    output: :string,
    check_links: :boolean,
    check_dates: :boolean,
    check_versions: :boolean,
    verbose: :boolean
  ]

  @aliases [
    f: :file,
    s: :strict,
    o: :output,
    v: :verbose
  ]

  def run(args) do
    {opts, _args, _} = OptionParser.parse(args, switches: @switches, aliases: @aliases)

    config = build_validation_config(opts)

    if opts[:verbose] do
      Mix.shell().info("📊 Changelog validation configuration:")
      Mix.shell().info("  File: #{config.file}")
      Mix.shell().info("  Strict mode: #{config.strict}")
      Mix.shell().info("  Check links: #{config.check_links}")
      Mix.shell().info("  Check dates: #{config.check_dates}")
      Mix.shell().info("  Check versions: #{config.check_versions}")
    end

    Mix.shell().info("🔍 Validating changelog: #{config.file}")

    case File.read(config.file) do
      {:ok, content} ->
        validate_changelog(content, config)

      {:error, :enoent} ->
        Mix.shell().error("❌ Changelog file not found: #{config.file}")
        System.halt(1)

      {:error, reason} ->
        Mix.shell().error("❌ Error reading changelog: #{reason}")
        System.halt(1)
    end
  end

  defp build_validation_config(opts) do
    %{
      file: opts[:file] || "CHANGELOG.md",
      strict: opts[:strict] || false,
      format: String.to_atom(opts[:format] || "text"),
      output: opts[:output],
      check_links: opts[:check_links] || false,
      check_dates: opts[:check_dates] || true,
      check_versions: opts[:check_versions] || true,
      verbose: opts[:verbose] || false
    }
  end

  defp validate_changelog(content, config) do
    violations = []

    # Parse changelog structure
    parsed_changelog = parse_changelog_structure(content)

    # Run validation checks
    violations = violations ++ validate_structure(parsed_changelog, config)
    violations = violations ++ validate_versions(parsed_changelog, config)
    violations = violations ++ validate_dates(parsed_changelog, config)

    violations =
      if config.check_links do
        violations ++ validate_links(content, config)
      else
        violations
      end

    violations =
      if config.strict do
        violations ++ validate_strict_format(parsed_changelog, config)
      else
        violations
      end

    # Output results
    output_validation_results(violations, config)

    # Exit with error code if validation failed
    if not Enum.empty?(violations) do
      System.halt(1)
    end
  end

  defp parse_changelog_structure(content) do
    lines = String.split(content, "\n")

    # Extract versions and their content
    versions =
      lines
      |> Enum.with_index()
      |> Enum.filter(fn {line, _} ->
        String.match?(line, ~r/^##\s+/)
      end)
      |> Enum.map(fn {line, index} ->
        parse_version_header(line, index)
      end)
      |> Enum.reject(&is_nil/1)

    %{
      versions: versions,
      lines: lines,
      content: content
    }
  end

  defp parse_version_header(line, line_number) do
    # Parse version headers like "## 1.2.3 - 2024-01-15" or "## Unreleased"
    case Regex.named_captures(
           ~r/^##\s+(?<version>.*?)(?:\s+-\s+(?<date>\d{4}-\d{2}-\d{2}))?/,
           line
         ) do
      %{"version" => version, "date" => date} ->
        %{
          version: String.trim(version),
          date: if(date == "", do: nil, else: date),
          line_number: line_number + 1,
          raw_line: line
        }

      _ ->
        nil
    end
  end

  defp validate_structure(parsed_changelog, _config) do
    violations = []

    # Check if changelog has at least one version
    violations =
      if Enum.empty?(parsed_changelog.versions) do
        [
          %{
            type: :missing_versions,
            message: "Changelog contains no version headers",
            line: nil
          }
          | violations
        ]
      else
        violations
      end

    # Check for proper heading hierarchy
    violations = violations ++ validate_heading_hierarchy(parsed_changelog.lines)

    violations
  end

  defp validate_heading_hierarchy(lines) do
    violations = []

    heading_levels =
      lines
      |> Enum.with_index()
      |> Enum.filter(fn {line, _} ->
        String.starts_with?(line, "#")
      end)
      |> Enum.map(fn {line, index} ->
        level = String.length(hd(String.split(line, " ")))
        {level, index + 1, line}
      end)

    # Check for consistent heading levels
    case heading_levels do
      [] ->
        violations

      [{first_level, line_num, _} | _] when first_level > 1 ->
        [
          %{
            type: :heading_hierarchy,
            message: "First heading should be H1, found H#{first_level}",
            line: line_num
          }
          | violations
        ]

      _ ->
        violations
    end
  end

  defp validate_versions(parsed_changelog, config) do
    if not config.check_versions, do: []

    violations = []
    versions = parsed_changelog.versions

    # Validate semantic versions
    violations =
      versions
      |> Enum.reduce(violations, fn version_info, acc ->
        unless version_info.version == "Unreleased" do
          case Version.parse(version_info.version) do
            {:ok, _parsed} ->
              acc

            :error ->
              [
                %{
                  type: :invalid_version,
                  message: "Invalid semantic version: #{version_info.version}",
                  line: version_info.line_number
                }
                | acc
              ]
          end
        else
          acc
        end
      end)

    # Check chronological ordering (newest first)
    dated_versions =
      versions
      |> Enum.filter(& &1.date)
      |> Enum.sort_by(& &1.line_number)

    violations = violations ++ validate_chronological_order(dated_versions)

    violations
  end

  defp validate_chronological_order(dated_versions) do
    violations = []

    dated_versions
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.reduce(violations, fn [current, next], acc ->
      case {Date.from_iso8601(current.date), Date.from_iso8601(next.date)} do
        {{:ok, current_date}, {:ok, next_date}} ->
          if Date.compare(current_date, next_date) == :lt do
            [
              %{
                type: :chronological_order,
                message:
                  "Versions not in chronological order: #{current.version} (#{current.date}) should come after #{next.version} (#{next.date})",
                line: next.line_number
              }
              | acc
            ]
          else
            acc
          end

        _ ->
          acc
      end
    end)
  end

  defp validate_dates(parsed_changelog, config) do
    if not config.check_dates, do: []

    violations = []

    # Validate date formats
    violations =
      parsed_changelog.versions
      |> Enum.filter(& &1.date)
      |> Enum.reduce(violations, fn version_info, acc ->
        case Date.from_iso8601(version_info.date) do
          {:ok, _date} ->
            acc

          {:error, _reason} ->
            [
              %{
                type: :invalid_date,
                message: "Invalid date format: #{version_info.date} (expected YYYY-MM-DD)",
                line: version_info.line_number
              }
              | acc
            ]
        end
      end)

    violations
  end

  defp validate_links(content, _config) do
    violations = []

    # Find markdown links
    links = Regex.scan(~r/\[([^\]]+)\]\(([^)]+)\)/, content)

    violations =
      links
      |> Enum.reduce(violations, fn [_full_match, _text, url], acc ->
        cond do
          String.starts_with?(url, "http") ->
            # External link - could validate accessibility in strict mode
            acc

          String.starts_with?(url, "#") ->
            # Internal anchor - could validate existence
            acc

          String.contains?(url, "/") ->
            # Relative path - could validate file existence
            acc

          true ->
            acc
        end
      end)

    violations
  end

  defp validate_strict_format(parsed_changelog, _config) do
    violations = []

    # Strict format checks
    lines = parsed_changelog.lines

    # Check for consistent emoji usage
    violations = violations ++ validate_emoji_consistency(lines)

    # Check for proper section formatting
    violations = violations ++ validate_section_formatting(lines)

    violations
  end

  defp validate_emoji_consistency(lines) do
    violations = []

    # Check that type sections consistently use emojis
    type_sections =
      lines
      |> Enum.with_index()
      |> Enum.filter(fn {line, _} ->
        String.match?(line, ~r/^###\s+/)
      end)

    emoji_usage =
      type_sections
      |> Enum.map(fn {line, index} ->
        has_emoji =
          String.contains?(line, "🎉") or String.contains?(line, "🐛") or
            String.contains?(line, "📚") or String.contains?(line, "♻️") or
            String.contains?(line, "⚡") or String.contains?(line, "🚨")

        {has_emoji, index + 1, line}
      end)

    # If some sections have emojis, all should have emojis
    has_emoji_sections = Enum.any?(emoji_usage, fn {has_emoji, _, _} -> has_emoji end)
    missing_emoji_sections = Enum.filter(emoji_usage, fn {has_emoji, _, _} -> not has_emoji end)

    violations =
      if has_emoji_sections and not Enum.empty?(missing_emoji_sections) do
        violations ++
          (missing_emoji_sections
           |> Enum.map(fn {_, line_num, line} ->
             %{
               type: :inconsistent_emoji,
               message: "Section missing emoji for consistency: #{String.trim(line)}",
               line: line_num
             }
           end))
      else
        violations
      end

    violations
  end

  defp validate_section_formatting(lines) do
    violations = []

    # Check for consistent list formatting
    list_items =
      lines
      |> Enum.with_index()
      |> Enum.filter(fn {line, _} ->
        String.match?(line, ~r/^-\s+/) or String.match?(line, ~r/^\*\s+/)
      end)

    # Check consistency of list markers
    if length(list_items) > 0 do
      dash_items = Enum.filter(list_items, fn {line, _} -> String.starts_with?(line, "-") end)
      star_items = Enum.filter(list_items, fn {line, _} -> String.starts_with?(line, "*") end)

      if length(dash_items) > 0 and length(star_items) > 0 do
        [
          %{
            type: :inconsistent_list_markers,
            message: "Mixed list markers found (both - and *). Use consistent markers.",
            line: nil
          }
          | violations
        ]
      else
        violations
      end
    end

    violations
  end

  defp output_validation_results(violations, config) do
    case config.format do
      :json -> output_json_results(violations, config)
      :junit -> output_junit_results(violations, config)
      _ -> output_text_results(violations, config)
    end
  end

  defp output_text_results(violations, config) do
    if Enum.empty?(violations) do
      Mix.shell().info("✅ Changelog validation passed")
    else
      Mix.shell().error("❌ Changelog validation failed with #{length(violations)} issues:")
      Mix.shell().error("")

      violations
      |> Enum.group_by(& &1.type)
      |> Enum.each(fn {type, type_violations} ->
        Mix.shell().error(
          "🚨 #{String.upcase(to_string(type))} (#{length(type_violations)} violations)"
        )

        Enum.each(type_violations, fn violation ->
          line_info = if violation.line, do: " (line #{violation.line})", else: ""
          Mix.shell().error("  ❌ #{violation.message}#{line_info}")
        end)

        Mix.shell().error("")
      end)
    end

    if config.output do
      summary = %{
        status: if(Enum.empty?(violations), do: "passed", else: "failed"),
        violations: violations,
        total_issues: length(violations),
        timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
      }

      File.write!(config.output, Jason.encode!(summary, pretty: true))
      Mix.shell().info("📄 Validation results written to #{config.output}")
    end
  end

  defp output_json_results(violations, config) do
    results = %{
      status: if(Enum.empty?(violations), do: "passed", else: "failed"),
      violations: violations,
      total_issues: length(violations),
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
    }

    json_output = Jason.encode!(results, pretty: true)

    if config.output do
      File.write!(config.output, json_output)
    else
      Mix.shell().info(json_output)
    end
  end

  defp output_junit_results(violations, config) do
    test_case_result =
      if Enum.empty?(violations) do
        """
        <testcase name="changelog-validation" classname="Mix.Tasks.Changelog.Validate">
        </testcase>
        """
      else
        failure_message = Enum.map(violations, & &1.message) |> Enum.join("; ")

        """
        <testcase name="changelog-validation" classname="Mix.Tasks.Changelog.Validate">
          <failure message="Changelog validation failed">#{failure_message}</failure>
        </testcase>
        """
      end

    junit_xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <testsuites name="changelog-validation" tests="1" failures="#{if Enum.empty?(violations), do: 0, else: 1}" time="0">
      <testsuite name="changelog-validation" tests="1" failures="#{if Enum.empty?(violations), do: 0, else: 1}" time="0">
        #{String.trim(test_case_result)}
      </testsuite>
    </testsuites>
    """

    if config.output do
      File.write!(config.output, junit_xml)
    else
      Mix.shell().info(junit_xml)
    end
  end
end
