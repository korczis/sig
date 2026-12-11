defmodule Mix.Tasks.AntiProc.Check do
  @moduledoc """
  Anti-Procrastination Task - Detects documentation-heavy commits without implementation

  ## Usage

      mix anti_proc.check [options]

  ## Options

    * `--days` - Number of days to analyze (default: 7)
    * `--threshold` - Doc/code ratio threshold (default: 3.0)
    * `--strict` - Fail on high procrastination risk
  """

  use Mix.Task

  @shortdoc "Check for procrastination patterns in commits"

  @doc false
  def run(args) do
    {opts, _args} =
      OptionParser.parse!(args,
        strict: [days: :integer, threshold: :float, strict: :boolean],
        aliases: [d: :days, t: :threshold, s: :strict]
      )

    days = Keyword.get(opts, :days, 7)
    threshold = Keyword.get(opts, :threshold, 3.0)
    strict = Keyword.get(opts, :strict, false)

    Mix.shell().info("🪓 Anti-Procrastination Check - Analyzing last #{days} days...")

    analysis = analyze_commits(days)
    report = generate_report(analysis, threshold)

    display_report(report)

    if strict and report.procrastination_risk == :high do
      Mix.raise("❌ High procrastination risk detected! Implementation required.")
    end
  end

  defp analyze_commits(days) do
    since_date = Date.add(Date.utc_today(), -days) |> Date.to_string()

    # Get git log with file stats
    {log_output, 0} =
      System.cmd("git", [
        "log",
        "--since=#{since_date}",
        "--numstat",
        "--pretty=format:%H|%an|%s|%ad",
        "--date=short"
      ])

    commits = parse_git_log(log_output)

    %{
      total_commits: length(commits),
      doc_insertions: sum_doc_changes(commits, :insertions),
      doc_deletions: sum_doc_changes(commits, :deletions),
      code_insertions: sum_code_changes(commits, :insertions),
      code_deletions: sum_code_changes(commits, :deletions),
      commits: commits,
      period_days: days
    }
  end

  defp parse_git_log(output) do
    output
    |> String.split(~r/^(?=[0-9a-f]{40}\|)/m)
    |> Enum.filter(&(&1 != ""))
    |> Enum.map(&parse_commit/1)
  end

  defp parse_commit(commit_block) do
    [header | file_lines] = String.split(commit_block, "\n", trim: true)

    [hash, author, subject, date] = String.split(header, "|", parts: 4)

    files = Enum.map(file_lines, &parse_file_stat/1)

    %{
      hash: hash,
      author: author,
      subject: subject,
      date: date,
      files: files,
      doc_insertions: sum_insertions(files, &doc_file?/1),
      doc_deletions: sum_deletions(files, &doc_file?/1),
      code_insertions: sum_insertions(files, &code_file?/1),
      code_deletions: sum_deletions(files, &code_file?/1)
    }
  end

  defp parse_file_stat(line) do
    case String.split(line, "\t") do
      [insertions, deletions, filename] ->
        %{
          file: filename,
          insertions: parse_int(insertions),
          deletions: parse_int(deletions)
        }

      _ ->
        nil
    end
  end
  |> then(fn result -> if result, do: result, else: %{file: "", insertions: 0, deletions: 0} end)

  defp parse_int("-"), do: 0
  defp parse_int(str), do: String.to_integer(str)

  defp sum_doc_changes(commits, type) do
    Enum.sum(Enum.map(commits, &Map.get(&1, :"doc_#{type}", 0)))
  end

  defp sum_code_changes(commits, type) do
    Enum.sum(Enum.map(commits, &Map.get(&1, :"code_#{type}", 0)))
  end

  defp sum_insertions(files, filter_fn) do
    files
    |> Enum.filter(&filter_fn.(&1.file))
    |> Enum.map(& &1.insertions)
    |> Enum.sum()
  end

  defp sum_deletions(files, filter_fn) do
    files
    |> Enum.filter(&filter_fn.(&1.file))
    |> Enum.map(& &1.deletions)
    |> Enum.sum()
  end

  defp doc_file?(filename) do
    String.match?(filename, ~r/\.(md|txt|rst)$|^docs\/|README|CHANGELOG|PLAN/i)
  end

  defp code_file?(filename) do
    String.match?(filename, ~r/\.(ex|exs|heex|eex|js|ts|css|scss)$/)
  end

  defp generate_report(analysis, threshold) do
    total_doc = analysis.doc_insertions + analysis.doc_deletions
    total_code = analysis.code_insertions + analysis.code_deletions

    doc_code_ratio = if total_code > 0, do: total_doc / total_code, else: 999.0

    procrastination_risk =
      cond do
        doc_code_ratio > threshold * 2 -> :critical
        doc_code_ratio > threshold -> :high
        doc_code_ratio > threshold / 2 -> :medium
        true -> :low
      end

    implementation_debt = max(0, total_doc - total_code)

    %{
      total_doc: total_doc,
      total_code: total_code,
      doc_code_ratio: doc_code_ratio,
      procrastination_risk: procrastination_risk,
      implementation_debt: implementation_debt,
      commits_analyzed: analysis.total_commits,
      period: analysis.period_days,
      threshold: threshold
    }
  end

  defp display_report(report) do
    Mix.shell().info("")
    Mix.shell().info("📊 PROCRASTINATION ANALYSIS REPORT")
    Mix.shell().info("═══════════════════════════════════")
    Mix.shell().info("")
    Mix.shell().info("📅 Period: #{report.period} days")
    Mix.shell().info("📝 Commits analyzed: #{report.commits_analyzed}")
    Mix.shell().info("")
    Mix.shell().info("📄 Documentation changes: #{report.total_doc}")
    Mix.shell().info("💻 Code changes: #{report.total_code}")
    Mix.shell().info("📊 Doc/Code ratio: #{Float.round(report.doc_code_ratio, 2)}")
    Mix.shell().info("🏗️  Implementation debt: #{report.implementation_debt} lines")
    Mix.shell().info("")

    {risk_emoji, risk_message} =
      case report.procrastination_risk do
        :critical -> {"🚨", "CRITICAL - Stop writing docs, start implementing!"}
        :high -> {"⚠️ ", "HIGH - Too much documentation vs implementation"}
        :medium -> {"⚡", "MEDIUM - Watch the doc/code balance"}
        :low -> {"✅", "LOW - Good balance of docs and code"}
      end

    Mix.shell().info(
      "#{risk_emoji} Procrastination Risk: #{String.upcase(Atom.to_string(report.procrastination_risk))}"
    )

    Mix.shell().info("   #{risk_message}")
    Mix.shell().info("")

    if report.procrastination_risk in [:high, :critical] do
      Mix.shell().info("🪓 RECOMMENDATIONS:")
      Mix.shell().info("   • Write tests for existing features")
      Mix.shell().info("   • Implement components instead of documenting them")
      Mix.shell().info("   • Focus on deliverable functionality")
      Mix.shell().info("   • Use mix test to validate implementations")
      Mix.shell().info("")
    end
  end
end
