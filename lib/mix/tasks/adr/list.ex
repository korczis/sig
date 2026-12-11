defmodule Mix.Tasks.Adr.List do
  @moduledoc """
  List all Architecture Decision Records (ADRs) in the project.

  This task provides comprehensive listing and filtering capabilities for ADRs,
  including status filtering, metadata display, and various output formats.

  ## Usage

      mix adr.list                     # List all ADRs
      mix adr.list --status accepted   # Filter by status
      mix adr.list --tag architecture  # Filter by tag
      mix adr.list --format table      # Table output format
      mix adr.list --verbose           # Detailed information
      mix adr.list --json              # JSON output

  ## Options

      --status STATUS           Filter by status (proposed|accepted|deprecated|superseded)
      --tag TAG                 Filter by tag
      --impact LEVEL            Filter by impact level (low|medium|high|critical)
      --author AUTHOR           Filter by author
      --since DATE              Show ADRs since date (YYYY-MM-DD)
      --until DATE              Show ADRs until date (YYYY-MM-DD)
      --format FORMAT           Output format (list|table|json|summary)
      --sort FIELD              Sort by field (number|date|status|title)
      --reverse                 Reverse sort order
      --verbose, -v             Show detailed information
      --help, -h                Show this help

  ## Examples

      # List all ADRs
      mix adr.list

      # Show only accepted ADRs
      mix adr.list --status accepted

      # Filter by tag
      mix adr.list --tag architecture

      # Table format with details
      mix adr.list --format table --verbose

      # JSON output for tooling integration
      mix adr.list --format json

      # ADRs from last month
      mix adr.list --since 2024-11-01

      # High impact ADRs only
      mix adr.list --impact high

      # Sort by date (newest first)
      mix adr.list --sort date --reverse

  ## Output Formats

  ### List Format (Default)
  Simple list with ADR number, status, and title

  ### Table Format
  Structured table with columns for number, status, date, impact, and title

  ### JSON Format
  Machine-readable JSON for tooling integration and automation

  ### Summary Format
  Statistical summary with counts by status, impact level, and tags

  ## Filtering Options

  - **Status**: Filter by current status (proposed, accepted, deprecated, superseded)
  - **Tag**: Show ADRs containing specific tags
  - **Impact Level**: Filter by impact level
  - **Author**: Show ADRs by specific author
  - **Date Range**: Filter by creation or modification date

  ## Sorting Options

  - **Number**: Sort by ADR number (default)
  - **Date**: Sort by creation date
  - **Status**: Sort by status
  - **Title**: Sort alphabetically by title
  - **Impact**: Sort by impact level

  ## Architecture Decision Record Compliance

  This task implements requirements from:
  - ADR-0001: Core System Instructions (reproducible artifacts)
  - ADR-0002: Project Instructions & Workflow (alpine methodology)
  - ADR-0009: Mix Task Architecture (dot notation, one-module-per-file)

  ## Integration

  This task integrates with:
  - `mix adr.validate` - Cross-references with validation results
  - `mix adr.create` - Shows newly created ADRs
  - CI/CD reporting - JSON output for pipeline integration
  - Documentation generation - Provides ADR inventory
  """

  use Mix.Task

  @shortdoc "List Architecture Decision Records with filtering and formatting options"

  @adr_dir "docs/adrs"

  def run(args) do
    {options, _paths} = parse_args(args)

    if options[:help] do
      show_help()
    else
      list_adrs(options)
    end
  end

  defp parse_args(args) do
    {options, paths, _} =
      OptionParser.parse(args,
        switches: [
          status: :string,
          tag: :string,
          impact: :string,
          author: :string,
          since: :string,
          until: :string,
          format: :string,
          sort: :string,
          reverse: :boolean,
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
      |> Map.put_new(:format, "list")
      |> Map.put_new(:sort, "number")
      |> Map.put_new(:reverse, false)
      |> Map.put_new(:verbose, false)

    {options, paths}
  end

  defp list_adrs(options) do
    Mix.shell().info("📋 Listing Architecture Decision Records...")

    with {:ok, adr_files} <- get_adr_files(),
         {:ok, adrs} <- parse_all_adrs(adr_files),
         {:ok, filtered_adrs} <- apply_filters(adrs, options),
         {:ok, sorted_adrs} <- apply_sorting(filtered_adrs, options) do
      output_adrs(sorted_adrs, options)
    else
      {:error, reason} ->
        Mix.shell().error("❌ Failed to list ADRs: #{reason}")
        System.halt(1)
    end
  end

  defp get_adr_files do
    if File.exists?(@adr_dir) do
      files =
        Path.wildcard(Path.join(@adr_dir, "adr-*.md"))
        |> Enum.sort()

      {:ok, files}
    else
      {:error, "ADR directory not found: #{@adr_dir}"}
    end
  end

  defp parse_all_adrs(files) do
    adrs =
      files
      |> Task.async_stream(&parse_single_adr/1, timeout: :infinity)
      |> Enum.map(fn {:ok, result} -> result end)
      |> Enum.filter(& &1)

    {:ok, adrs}
  end

  defp parse_single_adr(file_path) do
    case File.read(file_path) do
      {:ok, content} ->
        parse_adr_content(file_path, content)

      {:error, _reason} ->
        nil
    end
  end

  defp parse_adr_content(file_path, content) do
    filename = Path.basename(file_path, ".md")

    # Extract ADR number from filename
    adr_number =
      case Regex.run(~r/^adr-(\d{4})/, filename) do
        [_, number] -> String.to_integer(number)
        _ -> 0
      end

    # Parse frontmatter and content
    {metadata, body} = parse_frontmatter(content)

    # Extract title from first heading
    title = extract_title(content, filename)

    # Get file stats
    file_stat = File.stat!(file_path)

    %{
      number: adr_number,
      file_path: file_path,
      filename: filename,
      title: title,
      status: Map.get(metadata, "Status", "unknown"),
      date: Map.get(metadata, "Date", ""),
      tags: parse_tags(Map.get(metadata, "Tags", "")),
      version: Map.get(metadata, "Version", ""),
      impact: Map.get(metadata, "Impact Level", "unknown"),
      author: Map.get(metadata, "Author", ""),
      supersedes: Map.get(metadata, "Supersedes", ""),
      related: parse_related_adrs(Map.get(metadata, "Related ADRs", "")),
      created: file_stat.ctime,
      modified: file_stat.mtime,
      content: body,
      metadata: metadata
    }
  end

  defp parse_frontmatter(content) do
    case Regex.run(~r/^---\s*\n(.*?)\n---\s*\n(.*)$/s, content) do
      [_, frontmatter, body] ->
        metadata = parse_yaml_frontmatter(frontmatter)
        {metadata, body}

      nil ->
        {%{}, content}
    end
  end

  defp parse_yaml_frontmatter(frontmatter) do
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

  defp extract_title(content, filename) do
    case Regex.run(~r/^#\s+(.+)$/m, content) do
      [_, title] ->
        String.trim(title)

      _ ->
        # Fallback to filename-based title
        filename
        |> String.replace_prefix("adr-", "")
        |> String.replace(~r/^\d{4}-/, "")
        |> String.replace("-", " ")
        |> String.split()
        |> Enum.map(&String.capitalize/1)
        |> Enum.join(" ")
    end
  end

  defp parse_tags(""), do: []

  defp parse_tags(tags) when is_binary(tags) do
    tags
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp parse_related_adrs(""), do: []

  defp parse_related_adrs(related) when is_binary(related) do
    related
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp apply_filters(adrs, options) do
    filtered =
      adrs
      |> filter_by_status(options[:status])
      |> filter_by_tag(options[:tag])
      |> filter_by_impact(options[:impact])
      |> filter_by_author(options[:author])
      |> filter_by_date_range(options[:since], options[:until])

    {:ok, filtered}
  end

  defp filter_by_status(adrs, nil), do: adrs

  defp filter_by_status(adrs, status) do
    Enum.filter(adrs, fn adr ->
      String.downcase(adr.status) == String.downcase(status)
    end)
  end

  defp filter_by_tag(adrs, nil), do: adrs

  defp filter_by_tag(adrs, tag) do
    Enum.filter(adrs, fn adr ->
      Enum.any?(adr.tags, &String.contains?(String.downcase(&1), String.downcase(tag)))
    end)
  end

  defp filter_by_impact(adrs, nil), do: adrs

  defp filter_by_impact(adrs, impact) do
    Enum.filter(adrs, fn adr ->
      String.downcase(adr.impact) == String.downcase(impact)
    end)
  end

  defp filter_by_author(adrs, nil), do: adrs

  defp filter_by_author(adrs, author) do
    Enum.filter(adrs, fn adr ->
      String.contains?(String.downcase(adr.author), String.downcase(author))
    end)
  end

  defp filter_by_date_range(adrs, since_date, until_date) do
    adrs
    |> filter_since_date(since_date)
    |> filter_until_date(until_date)
  end

  defp filter_since_date(adrs, nil), do: adrs

  defp filter_since_date(adrs, since_date) do
    case Date.from_iso8601(since_date) do
      {:ok, date} ->
        Enum.filter(adrs, fn adr ->
          case Date.from_iso8601(adr.date) do
            {:ok, adr_date} -> Date.compare(adr_date, date) != :lt
            _ -> true
          end
        end)

      {:error, _} ->
        Mix.shell().error("⚠️ Invalid since date format: #{since_date}")
        adrs
    end
  end

  defp filter_until_date(adrs, nil), do: adrs

  defp filter_until_date(adrs, until_date) do
    case Date.from_iso8601(until_date) do
      {:ok, date} ->
        Enum.filter(adrs, fn adr ->
          case Date.from_iso8601(adr.date) do
            {:ok, adr_date} -> Date.compare(adr_date, date) != :gt
            _ -> true
          end
        end)

      {:error, _} ->
        Mix.shell().error("⚠️ Invalid until date format: #{until_date}")
        adrs
    end
  end

  defp apply_sorting(adrs, options) do
    sort_field = options[:sort]
    reverse = options[:reverse]

    sorted =
      case sort_field do
        "number" -> Enum.sort_by(adrs, & &1.number)
        "date" -> Enum.sort_by(adrs, & &1.date)
        "status" -> Enum.sort_by(adrs, & &1.status)
        "title" -> Enum.sort_by(adrs, & &1.title)
        "impact" -> Enum.sort_by(adrs, &impact_sort_value/1)
        _ -> adrs
      end

    final_sorted = if reverse, do: Enum.reverse(sorted), else: sorted
    {:ok, final_sorted}
  end

  defp impact_sort_value(adr) do
    case String.downcase(adr.impact) do
      "low" -> 1
      "medium" -> 2
      "high" -> 3
      "critical" -> 4
      _ -> 0
    end
  end

  defp output_adrs(adrs, options) do
    case options[:format] do
      "table" -> output_table_format(adrs, options)
      "json" -> output_json_format(adrs, options)
      "summary" -> output_summary_format(adrs, options)
      _ -> output_list_format(adrs, options)
    end
  end

  defp output_list_format(adrs, options) do
    if Enum.empty?(adrs) do
      Mix.shell().info("📝 No ADRs found matching criteria")
      :ok
    end

    Mix.shell().info("📋 Architecture Decision Records (#{length(adrs)} found):")
    Mix.shell().info("")

    Enum.each(adrs, fn adr ->
      status_icon = status_icon(adr.status)
      impact_badge = if options[:verbose], do: " [#{String.upcase(adr.impact)}]", else: ""

      Mix.shell().info(
        "#{status_icon} ADR-#{String.pad_leading(Integer.to_string(adr.number), 4, "0")}: #{adr.title}#{impact_badge}"
      )

      if options[:verbose] do
        Mix.shell().info("   Status: #{adr.status} | Date: #{adr.date}")

        unless Enum.empty?(adr.tags) do
          Mix.shell().info("   Tags: #{Enum.join(adr.tags, ", ")}")
        end

        Mix.shell().info("")
      end
    end)

    unless options[:verbose] do
      Mix.shell().info("\nUse --verbose for detailed information")
    end
  end

  defp output_table_format(adrs, options) do
    if Enum.empty?(adrs) do
      Mix.shell().info("📝 No ADRs found matching criteria")
      :ok
    end

    headers = ["Number", "Status", "Impact", "Date", "Title"]

    rows =
      Enum.map(adrs, fn adr ->
        [
          "ADR-#{String.pad_leading(Integer.to_string(adr.number), 4, "0")}",
          adr.status,
          String.capitalize(adr.impact),
          adr.date,
          truncate_title(adr.title, 40)
        ]
      end)

    Mix.shell().info("📋 Architecture Decision Records (#{length(adrs)} found):")
    Mix.shell().info("")

    print_table(headers, rows)

    if options[:verbose] do
      Mix.shell().info("\n📊 Summary:")
      print_status_summary(adrs)
    end
  end

  defp output_json_format(adrs, _options) do
    json_data = %{
      total_count: length(adrs),
      adrs:
        Enum.map(adrs, fn adr ->
          %{
            number: adr.number,
            title: adr.title,
            status: adr.status,
            date: adr.date,
            impact: adr.impact,
            tags: adr.tags,
            author: adr.author,
            file_path: adr.file_path,
            supersedes: adr.supersedes,
            related: adr.related
          }
        end)
    }

    json_output = Jason.encode!(json_data, pretty: true)
    Mix.shell().info(json_output)
  end

  defp output_summary_format(adrs, _options) do
    total = length(adrs)

    if total == 0 do
      Mix.shell().info("📝 No ADRs found")
      :ok
    end

    Mix.shell().info("📊 ADR Summary Report")
    Mix.shell().info(String.duplicate("=", 30))
    Mix.shell().info("Total ADRs: #{total}")
    Mix.shell().info("")

    # Status breakdown
    status_counts = count_by_field(adrs, :status)
    Mix.shell().info("📋 By Status:")

    Enum.each(status_counts, fn {status, count} ->
      percentage = Float.round(count / total * 100, 1)

      Mix.shell().info(
        "  #{status_icon(status)} #{String.capitalize(status)}: #{count} (#{percentage}%)"
      )
    end)

    # Impact level breakdown
    impact_counts = count_by_field(adrs, :impact)
    Mix.shell().info("\n🎯 By Impact Level:")

    Enum.each(impact_counts, fn {impact, count} ->
      percentage = Float.round(count / total * 100, 1)
      Mix.shell().info("  • #{String.capitalize(impact)}: #{count} (#{percentage}%)")
    end)

    # Tag analysis
    all_tags =
      adrs
      |> Enum.flat_map(& &1.tags)
      |> Enum.reduce(%{}, fn tag, acc ->
        Map.update(acc, tag, 1, &(&1 + 1))
      end)
      |> Enum.sort_by(&elem(&1, 1), :desc)
      |> Enum.take(5)

    unless Enum.empty?(all_tags) do
      Mix.shell().info("\n🏷️ Top Tags:")

      Enum.each(all_tags, fn {tag, count} ->
        Mix.shell().info("  • #{tag}: #{count}")
      end)
    end
  end

  defp count_by_field(adrs, field) do
    adrs
    |> Enum.group_by(&Map.get(&1, field))
    |> Enum.map(fn {key, values} -> {key, length(values)} end)
    |> Enum.sort_by(&elem(&1, 1), :desc)
  end

  defp status_icon(status) do
    case String.downcase(status) do
      "proposed" -> "📝"
      "accepted" -> "✅"
      "deprecated" -> "⚠️"
      "superseded" -> "🔄"
      _ -> "❓"
    end
  end

  defp truncate_title(title, max_length) do
    if String.length(title) <= max_length do
      title
    else
      String.slice(title, 0, max_length - 3) <> "..."
    end
  end

  defp print_table(headers, rows) do
    # Calculate column widths
    all_rows = [headers | rows]

    col_widths =
      Enum.reduce(all_rows, [], fn row, acc ->
        row
        |> Enum.with_index()
        |> Enum.map(fn {cell, idx} ->
          current_width = Enum.at(acc, idx, 0)
          max(current_width, String.length(cell))
        end)
      end)

    # Print header
    header_row =
      headers
      |> Enum.with_index()
      |> Enum.map_join(" | ", fn {header, idx} ->
        width = Enum.at(col_widths, idx)
        String.pad_trailing(header, width)
      end)

    Mix.shell().info(header_row)
    Mix.shell().info(String.duplicate("-", String.length(header_row)))

    # Print data rows
    Enum.each(rows, fn row ->
      data_row =
        row
        |> Enum.with_index()
        |> Enum.map_join(" | ", fn {cell, idx} ->
          width = Enum.at(col_widths, idx)
          String.pad_trailing(cell, width)
        end)

      Mix.shell().info(data_row)
    end)
  end

  defp print_status_summary(adrs) do
    status_counts = count_by_field(adrs, :status)

    Enum.each(status_counts, fn {status, count} ->
      Mix.shell().info("  #{status_icon(status)} #{String.capitalize(status)}: #{count}")
    end)
  end

  defp show_help do
    Mix.shell().info("""
    List Architecture Decision Records

    USAGE:
        mix adr.list [OPTIONS]

    OPTIONS:
        --status STATUS           Filter by status (proposed|accepted|deprecated|superseded)
        --tag TAG                 Filter by tag
        --impact LEVEL            Filter by impact level (low|medium|high|critical)
        --author AUTHOR           Filter by author
        --since DATE              Show ADRs since date (YYYY-MM-DD)
        --until DATE              Show ADRs until date (YYYY-MM-DD)
        --format FORMAT           Output format (list|table|json|summary)
        --sort FIELD              Sort by field (number|date|status|title|impact)
        --reverse                 Reverse sort order
        --verbose, -v             Show detailed information
        --help, -h                Show this help

    EXAMPLES:
        mix adr.list                           # List all ADRs
        mix adr.list --status accepted         # Show accepted ADRs only
        mix adr.list --tag architecture        # Filter by tag
        mix adr.list --format table --verbose  # Detailed table view
        mix adr.list --format json             # JSON output
        mix adr.list --since 2024-11-01       # Recent ADRs
        mix adr.list --impact high             # High impact ADRs
        mix adr.list --sort date --reverse     # Newest first

    OUTPUT FORMATS:
        list      Simple list with number, status, and title (default)
        table     Structured table with multiple columns
        json      Machine-readable JSON for tooling integration
        summary   Statistical summary with counts and analysis

    SORT FIELDS:
        number    Sort by ADR number (default)
        date      Sort by creation date
        status    Sort by status
        title     Sort alphabetically by title
        impact    Sort by impact level

    STATUS ICONS:
        📝 Proposed    ✅ Accepted    ⚠️ Deprecated    🔄 Superseded

    This task is part of the ADR management system following ADR-0009.
    """)
  end
end
