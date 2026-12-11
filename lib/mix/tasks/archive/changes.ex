defmodule Mix.Tasks.Archive.Changes do
  @moduledoc """
  Generate zipped archives of Git changes for different time periods.

  This task creates comprehensive archives of changed files, commit logs,
  and metadata for specified time periods, useful for code reviews,
  audits, and project documentation.

  ## Usage

      # Generate archive for today's changes
      mix archive.changes today

      # Generate archive for this week's changes  
      mix archive.changes week

      # Generate archive for this month's changes
      mix archive.changes month

      # Generate archive for custom date range
      mix archive.changes --since="2024-12-01" --until="2024-12-19"

      # Generate archive with specific output name
      mix archive.changes today --output="dashboard-improvements"

  ## Output Structure

  Archives are saved to `./tmp/archives/` and contain:
  - `changes/` - All modified files
  - `commits.md` - Detailed commit log with diffs
  - `summary.md` - Summary statistics and metadata
  - `metadata.json` - Machine-readable metadata

  ## Options

    * `--output` - Custom archive name (default: auto-generated)
    * `--since` - Start date (YYYY-MM-DD format)
    * `--until` - End date (YYYY-MM-DD format)
    * `--include-diffs` - Include full diffs in archive (default: true)
    * `--format` - Archive format: zip, tar, tar.gz (default: zip)

  ## Examples

      # Today's dashboard work
      mix archive.changes today --output="dashboard-ui-improvements"

      # Week's multi-agent system work
      mix archive.changes week --output="multi-agent-chat-system"

      # Custom date range for specific feature
      mix archive.changes --since="2024-12-15" --until="2024-12-19" --output="ui-ux-standards"
  """

  use Mix.Task

  @shortdoc "Generate zipped archives of Git changes for different time periods"

  @switches [
    output: :string,
    since: :string,
    until: :string,
    include_diffs: :boolean,
    format: :string
  ]

  @aliases [
    o: :output,
    s: :since,
    u: :until,
    f: :format
  ]

  def run(args) do
    {opts, args, _} = OptionParser.parse(args, switches: @switches, aliases: @aliases)

    period =
      case args do
        ["today"] ->
          :today

        ["week"] ->
          :week

        ["month"] ->
          :month

        [] ->
          :today

        [unknown] ->
          Mix.shell().error("Unknown period: #{unknown}. Use: today, week, or month")
          System.halt(1)

        _ ->
          Mix.shell().error("Too many arguments. Use: today, week, or month")
          System.halt(1)
      end

    # Ensure tmp/archives directory exists
    ensure_tmp_directory()
    ensure_gitignore_updated()

    # Generate the archive
    case generate_archive(period, opts) do
      {:ok, archive_path} ->
        Mix.shell().info("📦 Archive generated successfully:")
        Mix.shell().info("   #{archive_path}")
        Mix.shell().info("🔍 Archive contents:")
        list_archive_contents(archive_path)

      {:error, reason} ->
        Mix.shell().error("Failed to generate archive: #{reason}")
        System.halt(1)
    end
  end

  defp ensure_tmp_directory do
    File.mkdir_p!("tmp/archives")
  end

  defp ensure_gitignore_updated do
    gitignore_path = ".gitignore"
    gitignore_content = if File.exists?(gitignore_path), do: File.read!(gitignore_path), else: ""

    unless String.contains?(gitignore_content, "/tmp/") do
      updated_content = gitignore_content <> "\n# Temporary files and archives\n/tmp/\n"
      File.write!(gitignore_path, updated_content)
      Mix.shell().info("📝 Updated .gitignore to include /tmp/ directory")
    end
  end

  defp generate_archive(period, opts) do
    {since_date, until_date} = get_date_range(period, opts)

    # Get changed files and commits for the period
    commits = get_commits_in_range(since_date, until_date)
    changed_files = get_changed_files_in_range(since_date, until_date)

    if Enum.empty?(commits) do
      {:error, "No commits found for the specified period"}
    else
      # Generate archive
      archive_name = generate_archive_name(period, opts)
      temp_dir = "tmp/archives/#{archive_name}_temp"
      archive_path = "tmp/archives/#{archive_name}.zip"

      try do
        # Create temporary directory structure
        File.mkdir_p!(temp_dir)
        File.mkdir_p!("#{temp_dir}/changes")

        # Copy changed files
        copy_changed_files(changed_files, temp_dir)

        # Generate documentation
        generate_commits_log(commits, "#{temp_dir}/commits.md", since_date, until_date)
        generate_summary(commits, changed_files, "#{temp_dir}/summary.md", period)
        generate_metadata(commits, changed_files, "#{temp_dir}/metadata.json", period)

        # Create zip archive
        create_zip_archive(temp_dir, archive_path)

        # Cleanup
        File.rm_rf!(temp_dir)

        {:ok, archive_path}
      rescue
        e ->
          File.rm_rf!(temp_dir)
          {:error, Exception.message(e)}
      end
    end
  end

  defp get_date_range(:today, opts) do
    case {opts[:since], opts[:until]} do
      {nil, nil} ->
        today = Date.utc_today()
        {Date.to_string(today), Date.to_string(today)}

      {since_str, until_str} ->
        {since_str, until_str}
    end
  end

  defp get_date_range(:week, opts) do
    case {opts[:since], opts[:until]} do
      {nil, nil} ->
        today = Date.utc_today()
        week_ago = Date.add(today, -7)
        {Date.to_string(week_ago), Date.to_string(today)}

      {since_str, until_str} ->
        {since_str, until_str}
    end
  end

  defp get_date_range(:month, opts) do
    case {opts[:since], opts[:until]} do
      {nil, nil} ->
        today = Date.utc_today()
        month_ago = Date.add(today, -30)
        {Date.to_string(month_ago), Date.to_string(today)}

      {since_str, until_str} ->
        {since_str, until_str}
    end
  end

  defp get_commits_in_range(since_date, until_date) do
    cmd = [
      "git",
      "log",
      "--since=#{since_date}",
      "--until=#{until_date} 23:59:59",
      "--pretty=format:%H|%an|%ad|%s",
      "--date=iso"
    ]

    case System.cmd("git", Enum.drop(cmd, 1), cd: File.cwd!()) do
      {output, 0} when output != "" ->
        output
        |> String.split("\n")
        |> Enum.map(&parse_commit_line/1)
        |> Enum.reject(&is_nil/1)

      _ ->
        []
    end
  end

  defp parse_commit_line(line) when is_binary(line) and line != "" do
    case String.split(line, "|", parts: 4) do
      [hash, author, date, subject] ->
        %{
          hash: hash,
          author: author,
          date: date,
          subject: subject
        }

      _ ->
        nil
    end
  end

  defp parse_commit_line(_), do: nil

  defp get_changed_files_in_range(since_date, until_date) do
    cmd = [
      "git",
      "log",
      "--since=#{since_date}",
      "--until=#{until_date} 23:59:59",
      "--name-only",
      "--pretty=format:"
    ]

    case System.cmd("git", Enum.drop(cmd, 1), cd: File.cwd!()) do
      {output, 0} when output != "" ->
        output
        |> String.split("\n")
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))
        |> Enum.uniq()
        |> Enum.filter(&File.exists?/1)

      _ ->
        []
    end
  end

  defp copy_changed_files(files, temp_dir) do
    Enum.each(files, fn file ->
      dest_path = Path.join([temp_dir, "changes", file])
      dest_dir = Path.dirname(dest_path)
      File.mkdir_p!(dest_dir)

      if File.exists?(file) do
        File.cp!(file, dest_path)
      end
    end)
  end

  defp generate_commits_log(commits, output_path, since_date, until_date) do
    content =
      """
      # Commits Log

      **Period:** #{since_date} to #{until_date}  
      **Total Commits:** #{length(commits)}  
      **Generated:** #{DateTime.utc_now() |> DateTime.to_string()}

      ---

      """ <>
        (commits
         |> Enum.map(fn commit ->
           """
           ## #{commit.subject}

           **Hash:** `#{commit.hash}`  
           **Author:** #{commit.author}  
           **Date:** #{commit.date}

           ```bash
           git show #{commit.hash}
           ```

           ---
           """
         end)
         |> Enum.join("\n"))

    File.write!(output_path, content)
  end

  defp generate_summary(commits, changed_files, output_path, period) do
    # Analyze file types
    file_types =
      changed_files
      |> Enum.map(&Path.extname/1)
      |> Enum.frequencies()

    # Analyze commit patterns
    authors =
      commits
      |> Enum.map(& &1.author)
      |> Enum.frequencies()

    content = """
    # Changes Summary

    ## Period Analysis
    - **Time Period:** #{period}
    - **Total Commits:** #{length(commits)}
    - **Files Modified:** #{length(changed_files)}
    - **Unique Authors:** #{map_size(authors)}

    ## File Type Breakdown
    #{file_types |> Enum.map(fn {ext, count} -> "- **#{ext}**: #{count} files" end) |> Enum.join("\n")}

    ## Author Contributions
    #{authors |> Enum.map(fn {author, count} -> "- **#{author}**: #{count} commits" end) |> Enum.join("\n")}

    ## Recent Commits
    #{commits |> Enum.take(10) |> Enum.map(fn c -> "- #{c.subject} (#{c.author})" end) |> Enum.join("\n")}

    ## Modified Files
    #{changed_files |> Enum.take(20) |> Enum.map(fn f -> "- `#{f}`" end) |> Enum.join("\n")}
    #{if length(changed_files) > 20, do: "\n... and #{length(changed_files) - 20} more files", else: ""}

    ---

    **Generated:** #{DateTime.utc_now() |> DateTime.to_string()}
    """

    File.write!(output_path, content)
  end

  defp generate_metadata(commits, changed_files, output_path, period) do
    metadata = %{
      period: period,
      generated_at: DateTime.utc_now() |> DateTime.to_iso8601(),
      total_commits: length(commits),
      total_files: length(changed_files),
      commits: commits,
      changed_files: changed_files,
      file_types: changed_files |> Enum.map(&Path.extname/1) |> Enum.frequencies(),
      authors: commits |> Enum.map(& &1.author) |> Enum.frequencies(),
      generator: "mix archive.changes",
      version: Mix.Project.config()[:version] || "unknown"
    }

    File.write!(output_path, Jason.encode!(metadata, pretty: true))
  end

  defp generate_archive_name(period, opts) do
    base_name = opts[:output] || "changes-#{period}"

    timestamp =
      DateTime.utc_now()
      |> DateTime.to_iso8601()
      |> String.replace(~r/[:\-]/, "")
      |> String.slice(0, 15)

    "#{base_name}-#{timestamp}"
  end

  defp create_zip_archive(temp_dir, archive_path) do
    # Get all files in the temp directory
    files =
      Path.wildcard("#{temp_dir}/**/*")
      |> Enum.filter(&File.regular?/1)
      |> Enum.map(fn file ->
        relative_path = Path.relative_to(file, temp_dir)
        {String.to_charlist(relative_path), File.read!(file)}
      end)

    case :zip.create(String.to_charlist(archive_path), files) do
      {:ok, _} -> :ok
      {:error, reason} -> throw("Failed to create zip: #{reason}")
    end
  end

  defp list_archive_contents(archive_path) do
    case :zip.list_dir(String.to_charlist(archive_path)) do
      {:ok, files} ->
        files
        |> Enum.take(10)
        |> Enum.each(fn {filename, _info} ->
          Mix.shell().info("   - #{filename}")
        end)

        if length(files) > 10 do
          Mix.shell().info("   ... and #{length(files) - 10} more files")
        end

      {:error, _} ->
        Mix.shell().info("   (Unable to list archive contents)")
    end
  end
end
