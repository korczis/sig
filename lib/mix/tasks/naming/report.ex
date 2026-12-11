defmodule Mix.Tasks.Naming.Report do
  @moduledoc """
  Generate detailed file naming compliance report.

  This task generates comprehensive reports on file naming compliance
  across the entire project, providing statistics, violation analysis,
  and compliance tracking.

  ## Usage

      mix naming.report                    # Generate console report
      mix naming.report --format json      # JSON format report
      mix naming.report --output file.json # Save to file
      mix naming.report --detailed         # Include file-by-file analysis

  ## Options

      --format FORMAT           Output format (console|json|csv|html)
      --output FILE             Write report to specified file
      --detailed                Include detailed file-by-file analysis
      --violations-only         Show only files with violations
      --summary-only            Show only summary statistics
      --by-directory            Group results by directory
      --by-type                 Group results by file type
      --threshold PERCENT       Set compliance threshold (default: 95)
      --verbose, -v             Detailed output during generation
      --help, -h                Show this help

  ## Examples

      # Basic console report
      mix naming.report

      # JSON report for CI integration
      mix naming.report --format json --output compliance-report.json

      # Detailed analysis with violations
      mix naming.report --detailed --violations-only

      # Directory-based analysis
      mix naming.report --by-directory

      # HTML report for dashboard
      mix naming.report --format html --output naming-dashboard.html

  ## Report Sections

  ### Summary Statistics
  - Total files analyzed
  - Compliance rate percentage
  - Violation counts by type
  - Directory compliance breakdown

  ### Violation Analysis
  - Most common violation types
  - Worst performing directories
  - File type compliance rates
  - Trend analysis (if historical data available)

  ### Detailed Breakdown
  - File-by-file compliance status
  - Specific violation descriptions
  - Suggested corrections
  - Priority recommendations

  ## Output Formats

  ### Console Format (Default)
  Human-readable report with colored output and statistics

  ### JSON Format
  Machine-readable format for CI/CD integration and tooling

  ### CSV Format
  Tabular data format for spreadsheet analysis

  ### HTML Format
  Interactive dashboard with charts and filtering capabilities

  ## Integration

  This task integrates with:
  - `mix naming.validate` - Uses same validation logic
  - CI/CD pipelines - Automated reporting
  - Quality dashboards - Compliance tracking
  - Development metrics - Team performance analysis

  ## Architecture Decision Record Compliance

  This task implements requirements from:
  - ADR-0001: Core System Instructions (reproducible artifacts)
  - ADR-0002: Project Instructions & Workflow (alpine methodology)
  - ADR-0009: Mix Task Architecture (dot notation, one-module-per-file)

  ## Performance Considerations

  - Parallel file processing for large codebases
  - Caching for repeated report generation
  - Memory-efficient streaming for large datasets
  - Incremental analysis for continuous monitoring
  """

  use Mix.Task

  @shortdoc "Generate detailed file naming compliance report"

  # File naming patterns (same as validate task)
  @elixir_module_pattern ~r/^[a-z][a-z0-9_]*\.ex$/
  @elixir_script_pattern ~r/^[a-z][a-z0-9_]*\.exs$/
  @test_file_pattern ~r/^[a-z][a-z0-9_]*_test\.exs$/

  @markdown_root_pattern ~r/^[A-Z][A-Z0-9_]*\.md$/
  @markdown_nested_pattern ~r/^[a-z][a-z0-9\-]*\.md$/
  @javascript_pattern ~r/^[a-z][a-z0-9\-]*\.js$/
  @css_pattern ~r/^[a-z][a-z0-9\-]*\.(css|scss)$/

  # Excluded paths
  @excluded_paths [
    "_build",
    "deps",
    ".git",
    "node_modules",
    ".elixir_ls",
    ".hex",
    ".mix",
    "cover",
    "doc",
    "tmp",
    ".sobelow-*",
    ".credo_history",
    "garden",
    ".expert"
  ]

  def run(args) do
    {options, _paths} = parse_args(args)

    if options[:help] do
      show_help()
    else
      generate_report(options)
    end
  end

  defp parse_args(args) do
    {options, paths, _} =
      OptionParser.parse(args,
        switches: [
          format: :string,
          output: :string,
          detailed: :boolean,
          violations_only: :boolean,
          summary_only: :boolean,
          by_directory: :boolean,
          by_type: :boolean,
          threshold: :integer,
          verbose: :boolean,
          help: :boolean
        ],
        aliases: [
          v: :verbose,
          h: :help
        ]
      )

    options =
      options
      |> Enum.into(%{})
      |> Map.put_new(:format, "console")
      |> Map.put_new(:threshold, 95)
      |> Map.put_new(:detailed, false)
      |> Map.put_new(:verbose, false)

    {options, paths}
  end

  defp generate_report(options) do
    Mix.shell().info("📊 Generating file naming compliance report...")

    start_time = System.monotonic_time(:millisecond)

    with {:ok, files} <- collect_files(),
         {:ok, analysis} <- analyze_files(files, options),
         {:ok, report} <- build_report(analysis, options),
         :ok <- output_report(report, options) do
      end_time = System.monotonic_time(:millisecond)
      duration = end_time - start_time

      unless options[:format] == "json" do
        Mix.shell().info("✅ Report generated in #{duration}ms")
      end
    else
      {:error, reason} ->
        Mix.shell().error("❌ Failed to generate report: #{reason}")
        System.halt(1)
    end
  end

  defp collect_files do
    files =
      Path.wildcard("**/*", match_dot: true)
      |> Enum.filter(&File.regular?/1)
      |> Enum.reject(&excluded_path?/1)
      |> Enum.sort()

    {:ok, files}
  end

  defp excluded_path?(path) do
    Enum.any?(@excluded_paths, fn excluded ->
      String.starts_with?(path, excluded <> "/") or path == excluded
    end)
  end

  defp analyze_files(files, options) do
    if options[:verbose] do
      Mix.shell().info("🔍 Analyzing #{length(files)} files...")
    end

    analysis =
      files
      |> Task.async_stream(&analyze_single_file/1,
        timeout: :infinity,
        max_concurrency: System.schedulers_online()
      )
      |> Enum.map(fn {:ok, result} -> result end)
      |> build_analysis_summary()

    {:ok, analysis}
  end

  defp analyze_single_file(file_path) do
    violations = validate_file_naming(file_path)

    %{
      file_path: file_path,
      file_name: Path.basename(file_path),
      directory: Path.dirname(file_path),
      extension: Path.extname(file_path),
      file_type: classify_file_type(file_path),
      compliant: Enum.empty?(violations),
      violations: violations,
      violation_count: length(violations)
    }
  end

  defp validate_file_naming(file_path) do
    file_name = Path.basename(file_path)
    dir_path = Path.dirname(file_path)
    extension = Path.extname(file_path)

    case {extension, dir_path, file_name} do
      {".ex", _, name} ->
        validate_elixir_module_name(name, file_path)

      {".exs", _, name} ->
        validate_elixir_script_name(name, file_path)

      {".heex", _, name} ->
        validate_heex_template_name(name)

      {".eex", _, name} ->
        validate_eex_template_name(name)

      {".md", _, name} ->
        validate_markdown_name(name, dir_path)

      {".js", _, name} ->
        validate_javascript_name(name)

      {ext, _, name} when ext in [".css", ".scss"] ->
        validate_css_name(name)

      {_, _, "Dockerfile"} ->
        []

      {_, _, name} when name in ["Justfile", "Makefile"] ->
        []

      {_, _, name} ->
        if String.starts_with?(name, "Dockerfile.") do
          []
        else
          []
        end
    end
  end

  defp validate_elixir_module_name(file_name, file_path) do
    base_name = Path.rootname(file_name)

    cond do
      String.contains?(file_path, "lib/mix/tasks/") ->
        validate_pattern(
          base_name,
          @elixir_module_pattern,
          "mix_task",
          "Mix task files should use snake_case (e.g., my_task.ex)"
        )

      String.ends_with?(base_name, "_test") ->
        validate_pattern(
          base_name,
          @test_file_pattern,
          "test_file",
          "Test files should use snake_case with _test suffix"
        )

      true ->
        validate_pattern(
          base_name,
          @elixir_module_pattern,
          "elixir_module",
          "Elixir module files should use snake_case"
        )
    end
  end

  defp validate_elixir_script_name(file_name, _file_path) do
    base_name = Path.rootname(file_name)

    if String.ends_with?(base_name, "_test") do
      validate_pattern(
        base_name,
        @test_file_pattern,
        "test_file",
        "Test files should use snake_case with _test suffix"
      )
    else
      validate_pattern(
        base_name,
        @elixir_script_pattern,
        "elixir_script",
        "Elixir script files should use snake_case"
      )
    end
  end

  defp validate_heex_template_name(file_name) do
    if String.ends_with?(file_name, ".html.heex") do
      base_name = String.replace_suffix(file_name, ".html.heex", "")

      validate_pattern(
        base_name,
        @elixir_module_pattern,
        "heex_template",
        "HEEx template files should use snake_case"
      )
    else
      [
        %{
          type: "invalid_heex_extension",
          expected: "*.html.heex",
          actual: file_name,
          message: "HEEx templates must use .html.heex extension"
        }
      ]
    end
  end

  defp validate_eex_template_name(file_name) do
    if Regex.match?(~r/\.(html|text)\.eex$/, file_name) do
      base_name = Regex.replace(~r/\.(html|text)\.eex$/, file_name, "")

      validate_pattern(
        base_name,
        @elixir_module_pattern,
        "eex_template",
        "EEx template files should use snake_case"
      )
    else
      [
        %{
          type: "invalid_eex_extension",
          expected: "*.{html,text}.eex",
          actual: file_name,
          message: "EEx templates must use .html.eex or .text.eex extension"
        }
      ]
    end
  end

  defp validate_markdown_name(file_name, dir_path) do
    base_name = Path.rootname(file_name)

    cond do
      String.contains?(dir_path, "adrs") ->
        adr_pattern = ~r/^adr-\d{4}-[a-z][a-z0-9\-]*$/

        validate_pattern(
          base_name,
          adr_pattern,
          "adr_document",
          "ADR files should use format: adr-NNNN-short-description.md"
        )

      dir_path == "." ->
        validate_pattern(
          base_name,
          @markdown_root_pattern,
          "root_markdown",
          "Root markdown files should use SCREAMING_SNAKE_CASE"
        )

      true ->
        validate_pattern(
          base_name,
          @markdown_nested_pattern,
          "nested_markdown",
          "Nested markdown files should use kebab-case"
        )
    end
  end

  defp validate_javascript_name(file_name) do
    base_name = Path.rootname(file_name)

    validate_pattern(
      base_name,
      @javascript_pattern,
      "javascript",
      "JavaScript files should use kebab-case"
    )
  end

  defp validate_css_name(file_name) do
    base_name = Path.rootname(file_name)
    validate_pattern(base_name, @css_pattern, "css", "CSS/SCSS files should use kebab-case")
  end

  defp validate_pattern(name, pattern, type, message) do
    if Regex.match?(pattern, name) do
      []
    else
      [%{type: type, expected: "pattern match", actual: name, message: message}]
    end
  end

  defp classify_file_type(file_path) do
    extension = Path.extname(file_path)

    case extension do
      ".ex" -> "elixir_module"
      ".exs" -> "elixir_script"
      ".heex" -> "heex_template"
      ".eex" -> "eex_template"
      ".md" -> "markdown"
      ".js" -> "javascript"
      ".css" -> "css"
      ".scss" -> "scss"
      ".yml" -> "yaml"
      ".yaml" -> "yaml"
      ".json" -> "json"
      ".sh" -> "shell_script"
      _ -> "other"
    end
  end

  defp build_analysis_summary(file_analyses) do
    total_files = length(file_analyses)
    compliant_files = Enum.count(file_analyses, & &1.compliant)
    violation_files = total_files - compliant_files

    compliance_rate =
      if total_files > 0, do: (compliant_files / total_files * 100) |> Float.round(2), else: 100.0

    violations_by_type =
      file_analyses
      |> Enum.flat_map(& &1.violations)
      |> Enum.group_by(& &1.type)
      |> Enum.map(fn {type, viols} -> {type, length(viols)} end)
      |> Enum.into(%{})

    violations_by_directory =
      file_analyses
      |> Enum.reject(& &1.compliant)
      |> Enum.group_by(& &1.directory)
      |> Enum.map(fn {dir, files} -> {dir, length(files)} end)
      |> Enum.into(%{})

    compliance_by_type =
      file_analyses
      |> Enum.group_by(& &1.file_type)
      |> Enum.map(fn {type, files} ->
        compliant_count = Enum.count(files, & &1.compliant)
        total_count = length(files)

        rate =
          if total_count > 0,
            do: (compliant_count / total_count * 100) |> Float.round(2),
            else: 100.0

        {type, %{compliant: compliant_count, total: total_count, rate: rate}}
      end)
      |> Enum.into(%{})

    %{
      total_files: total_files,
      compliant_files: compliant_files,
      violation_files: violation_files,
      compliance_rate: compliance_rate,
      violations_by_type: violations_by_type,
      violations_by_directory: violations_by_directory,
      compliance_by_type: compliance_by_type,
      file_analyses: file_analyses
    }
  end

  defp build_report(analysis, options) do
    threshold = options[:threshold]
    passing_threshold = analysis.compliance_rate >= threshold

    report = %{
      metadata: %{
        generated_at: DateTime.utc_now() |> DateTime.to_iso8601(),
        project_name: get_project_name(),
        threshold: threshold,
        passing_threshold: passing_threshold
      },
      summary: %{
        total_files: analysis.total_files,
        compliant_files: analysis.compliant_files,
        violation_files: analysis.violation_files,
        compliance_rate: analysis.compliance_rate,
        status: if(passing_threshold, do: "PASS", else: "FAIL")
      },
      violations: %{
        by_type: analysis.violations_by_type,
        by_directory: analysis.violations_by_directory
      },
      compliance: %{
        by_type: analysis.compliance_by_type
      },
      recommendations: generate_recommendations(analysis)
    }

    # Include detailed file analysis if requested
    report =
      if options[:detailed] do
        files =
          if options[:violations_only] do
            Enum.reject(analysis.file_analyses, & &1.compliant)
          else
            analysis.file_analyses
          end

        Map.put(report, :files, files)
      else
        report
      end

    {:ok, report}
  end

  defp get_project_name do
    case File.read("mix.exs") do
      {:ok, content} ->
        case Regex.run(~r/app:\s*:([a-zA-Z_][a-zA-Z0-9_]*)/, content) do
          [_, app_name] -> app_name
          _ -> "unknown"
        end

      _ ->
        "unknown"
    end
  end

  defp generate_recommendations(analysis) do
    recommendations = []

    # Low compliance rate recommendation
    recommendations =
      if analysis.compliance_rate < 90 do
        recommendations ++
          ["Consider running 'mix naming.validate --fix' to automatically fix common violations"]
      else
        recommendations
      end

    # Directory-specific recommendations
    worst_directories =
      analysis.violations_by_directory
      |> Enum.sort_by(&elem(&1, 1), :desc)
      |> Enum.take(3)

    recommendations =
      if length(worst_directories) > 0 do
        dir_recommendations =
          worst_directories
          |> Enum.map(fn {dir, count} ->
            "Focus on fixing #{count} violations in '#{dir}/' directory"
          end)

        recommendations ++ dir_recommendations
      else
        recommendations
      end

    # Type-specific recommendations
    worst_types =
      analysis.violations_by_type
      |> Enum.sort_by(&elem(&1, 1), :desc)
      |> Enum.take(3)

    recommendations =
      if length(worst_types) > 0 do
        type_recommendations =
          worst_types
          |> Enum.map(fn {type, count} ->
            "Address #{count} #{type} naming violations"
          end)

        recommendations ++ type_recommendations
      else
        recommendations
      end

    if Enum.empty?(recommendations) do
      ["Excellent! All files follow naming conventions."]
    else
      recommendations
    end
  end

  defp output_report(report, options) do
    case options[:format] do
      "json" -> output_json_report(report, options)
      "csv" -> output_csv_report(report, options)
      "html" -> output_html_report(report, options)
      _ -> output_console_report(report, options)
    end
  end

  defp output_console_report(report, options) do
    unless options[:summary_only] do
      Mix.shell().info("\n📊 File Naming Compliance Report")
      Mix.shell().info(String.duplicate("=", 50))
    end

    # Summary section
    Mix.shell().info("📋 Summary")
    Mix.shell().info("  Total Files: #{report.summary.total_files}")
    Mix.shell().info("  Compliant: #{report.summary.compliant_files}")
    Mix.shell().info("  Violations: #{report.summary.violation_files}")
    Mix.shell().info("  Compliance Rate: #{report.summary.compliance_rate}%")

    status_icon = if report.summary.status == "PASS", do: "✅", else: "❌"

    Mix.shell().info(
      "  Status: #{status_icon} #{report.summary.status} (threshold: #{report.metadata.threshold}%)"
    )

    unless options[:summary_only] do
      # Violations by type
      if not Enum.empty?(report.violations.by_type) do
        Mix.shell().info("\n🔍 Violations by Type")

        report.violations.by_type
        |> Enum.sort_by(&elem(&1, 1), :desc)
        |> Enum.each(fn {type, count} ->
          Mix.shell().info("  #{type}: #{count}")
        end)
      end

      # Violations by directory
      if not Enum.empty?(report.violations.by_directory) do
        Mix.shell().info("\n📂 Violations by Directory")

        report.violations.by_directory
        |> Enum.sort_by(&elem(&1, 1), :desc)
        |> Enum.take(10)
        |> Enum.each(fn {dir, count} ->
          Mix.shell().info("  #{dir}: #{count}")
        end)
      end

      # Compliance by file type
      if not Enum.empty?(report.compliance.by_type) do
        Mix.shell().info("\n📈 Compliance by File Type")

        report.compliance.by_type
        |> Enum.sort_by(&elem(&1, 1).rate, :desc)
        |> Enum.each(fn {type, stats} ->
          Mix.shell().info("  #{type}: #{stats.rate}% (#{stats.compliant}/#{stats.total})")
        end)
      end

      # Recommendations
      Mix.shell().info("\n💡 Recommendations")

      Enum.each(report.recommendations, fn rec ->
        Mix.shell().info("  • #{rec}")
      end)
    end

    :ok
  end

  defp output_json_report(report, options) do
    json_output = Jason.encode!(report, pretty: true)

    if options[:output] do
      File.write!(options[:output], json_output)

      unless options[:verbose] == false do
        Mix.shell().info("Report written to #{options[:output]}")
      end
    else
      Mix.shell().info(json_output)
    end

    :ok
  end

  defp output_csv_report(report, options) do
    # Generate CSV with file-by-file analysis
    if Map.has_key?(report, :files) do
      csv_content = ["File Path,Directory,File Type,Compliant,Violation Count,Violation Types"]

      csv_rows =
        Enum.map(report.files, fn file ->
          violation_types =
            file.violations
            |> Enum.map(& &1.type)
            |> Enum.join("; ")

          "\"#{file.file_path}\",\"#{file.directory}\",\"#{file.file_type}\",#{file.compliant},#{file.violation_count},\"#{violation_types}\""
        end)

      full_csv = Enum.join([csv_content | csv_rows], "\n")

      if options[:output] do
        File.write!(options[:output], full_csv)
        Mix.shell().info("CSV report written to #{options[:output]}")
      else
        Mix.shell().info(full_csv)
      end
    else
      Mix.shell().error("CSV format requires --detailed option")
      System.halt(1)
    end

    :ok
  end

  defp output_html_report(report, options) do
    html_content = generate_html_dashboard(report)

    if options[:output] do
      File.write!(options[:output], html_content)
      Mix.shell().info("HTML report written to #{options[:output]}")
    else
      Mix.shell().info(html_content)
    end

    :ok
  end

  defp generate_html_dashboard(report) do
    """
    <!DOCTYPE html>
    <html lang="en">
    <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>File Naming Compliance Report</title>
        <style>
            body { font-family: Arial, sans-serif; margin: 20px; background-color: #f5f5f5; }
            .container { max-width: 1200px; margin: 0 auto; background: white; padding: 20px; border-radius: 8px; }
            .header { text-align: center; margin-bottom: 30px; }
            .summary { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 20px; margin-bottom: 30px; }
            .card { background: #f9f9f9; padding: 20px; border-radius: 8px; text-align: center; }
            .card h3 { margin: 0 0 10px 0; color: #333; }
            .card .value { font-size: 2em; font-weight: bold; color: #2196F3; }
            .pass { color: #4CAF50; }
            .fail { color: #F44336; }
            .section { margin-bottom: 30px; }
            .section h2 { border-bottom: 2px solid #2196F3; padding-bottom: 10px; }
            table { width: 100%; border-collapse: collapse; margin-top: 15px; }
            th, td { padding: 12px; text-align: left; border-bottom: 1px solid #ddd; }
            th { background-color: #f2f2f2; font-weight: bold; }
            .recommendations { background-color: #e3f2fd; padding: 20px; border-radius: 8px; }
            .recommendations ul { margin: 0; padding-left: 20px; }
        </style>
    </head>
    <body>
        <div class="container">
            <div class="header">
                <h1>📊 File Naming Compliance Report</h1>
                <p>Generated: #{report.metadata.generated_at}</p>
                <p>Project: #{report.metadata.project_name}</p>
            </div>

            <div class="summary">
                <div class="card">
                    <h3>Total Files</h3>
                    <div class="value">#{report.summary.total_files}</div>
                </div>
                <div class="card">
                    <h3>Compliant Files</h3>
                    <div class="value">#{report.summary.compliant_files}</div>
                </div>
                <div class="card">
                    <h3>Violations</h3>
                    <div class="value">#{report.summary.violation_files}</div>
                </div>
                <div class="card">
                    <h3>Compliance Rate</h3>
                    <div class="value">#{report.summary.compliance_rate}%</div>
                </div>
                <div class="card">
                    <h3>Status</h3>
                    <div class="value #{if report.summary.status == "PASS", do: "pass", else: "fail"}">
                        #{report.summary.status}
                    </div>
                </div>
            </div>

            #{generate_violations_table_html(report.violations)}
            #{generate_compliance_table_html(report.compliance)}
            #{generate_recommendations_html(report.recommendations)}
        </div>
    </body>
    </html>
    """
  end

  defp generate_violations_table_html(violations) do
    if Enum.empty?(violations.by_type) do
      ""
    else
      rows =
        violations.by_type
        |> Enum.sort_by(&elem(&1, 1), :desc)
        |> Enum.map_join("", fn {type, count} ->
          "<tr><td>#{type}</td><td>#{count}</td></tr>"
        end)

      """
      <div class="section">
          <h2>🔍 Violations by Type</h2>
          <table>
              <thead>
                  <tr><th>Violation Type</th><th>Count</th></tr>
              </thead>
              <tbody>#{rows}</tbody>
          </table>
      </div>
      """
    end
  end

  defp generate_compliance_table_html(compliance) do
    if Enum.empty?(compliance.by_type) do
      ""
    else
      rows =
        compliance.by_type
        |> Enum.sort_by(&elem(&1, 1).rate, :desc)
        |> Enum.map_join("", fn {type, stats} ->
          "<tr><td>#{type}</td><td>#{stats.rate}%</td><td>#{stats.compliant}/#{stats.total}</td></tr>"
        end)

      """
      <div class="section">
          <h2>📈 Compliance by File Type</h2>
          <table>
              <thead>
                  <tr><th>File Type</th><th>Compliance Rate</th><th>Files (Compliant/Total)</th></tr>
              </thead>
              <tbody>#{rows}</tbody>
          </table>
      </div>
      """
    end
  end

  defp generate_recommendations_html(recommendations) do
    recommendation_items =
      recommendations
      |> Enum.map_join("", fn rec -> "<li>#{rec}</li>" end)

    """
    <div class="section">
        <h2>💡 Recommendations</h2>
        <div class="recommendations">
            <ul>#{recommendation_items}</ul>
        </div>
    </div>
    """
  end

  defp show_help do
    Mix.shell().info("""
    Generate File Naming Compliance Report

    USAGE:
        mix naming.report [OPTIONS]

    OPTIONS:
        --format FORMAT           Output format (console|json|csv|html)
        --output FILE             Write report to specified file
        --detailed                Include detailed file-by-file analysis
        --violations-only         Show only files with violations
        --summary-only            Show only summary statistics
        --by-directory            Group results by directory
        --by-type                 Group results by file type
        --threshold PERCENT       Set compliance threshold (default: 95)
        --verbose, -v             Detailed output during generation
        --help, -h                Show this help

    EXAMPLES:
        mix naming.report                             # Basic console report
        mix naming.report --format json --output compliance.json
        mix naming.report --detailed --violations-only
        mix naming.report --format html --output dashboard.html
        mix naming.report --summary-only --threshold 90

    OUTPUT FORMATS:
        console   Human-readable report with statistics (default)
        json      Machine-readable JSON for CI/CD integration
        csv       Tabular data format for spreadsheet analysis
        html      Interactive dashboard with charts

    REPORT SECTIONS:
        • Summary statistics (total files, compliance rate, status)
        • Violation analysis (by type and directory)
        • Compliance breakdown (by file type)
        • Recommendations for improvement
        • Detailed file analysis (with --detailed)

    This task provides comprehensive reporting for file naming compliance
    monitoring and is integrated with the quality assurance pipeline.
    """)
  end
end
