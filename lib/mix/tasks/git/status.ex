defmodule Mix.Tasks.Git.Status do
  @moduledoc """
  Show enhanced git status with branch information and repository details.

  This task provides comprehensive git repository status including current
  branch information, working directory status, stash information, remote
  status, and recent commit history.

  ## Usage

      mix git.status

  ## Status Information

  1. Current branch and tracking information
  2. Working directory changes (staged, modified, untracked)
  3. Stash entries with descriptions
  4. Remote synchronization status
  5. Recent commit history
  6. Repository health indicators

  ## Examples

      # Display enhanced git status
      mix git.status

  ## Output Format

  The status is displayed with color-coded sections showing:
  - Branch information with upstream tracking
  - Changes to be committed (staged)
  - Changes not staged for commit (modified)
  - Untracked files
  - Stash entries
  - Remote status (ahead/behind)
  - Recent commits

  ## Architecture Decision Record Compliance

  This module implements requirements from:
  - ADR-0001: Core System Instructions (operational reliability)
  - ADR-0002: Project Instructions & Workflow (development safety)
  - ADR-0009: Mix Task Architecture with dot notation
  """

  use Mix.Task

  @shortdoc "Show enhanced git status with branch information"

  @doc """
  Displays comprehensive git repository status.

  Shows current branch, working directory changes, stash information,
  remote status, and recent commit history in a formatted output.
  """
  def run(_args) do
    unless git_repository?() do
      Mix.shell().error("❌ Not a git repository")
      System.halt(1)
    end

    Mix.shell().info("📊 Git Repository Status")
    Mix.shell().info("=" |> String.duplicate(50))

    show_branch_info()
    show_working_directory_status()
    show_stash_info()
    show_remote_status()
    show_recent_commits()
    show_repository_health()
  end

  # Private helper functions

  defp git_repository? do
    case System.cmd("git", ["rev-parse", "--git-dir"], stderr_to_stdout: true) do
      {_output, 0} -> true
      _ -> false
    end
  end

  defp show_branch_info do
    Mix.shell().info("\n🌿 Branch Information:")

    current_branch = get_current_branch()
    upstream_info = get_upstream_info(current_branch)

    Mix.shell().info("  Current Branch: #{current_branch}")

    case upstream_info do
      {:ok, upstream, ahead, behind} ->
        Mix.shell().info("  Upstream: #{upstream}")
        if ahead > 0, do: Mix.shell().info("  ↑ Ahead: #{ahead} commits")
        if behind > 0, do: Mix.shell().info("  ↓ Behind: #{behind} commits")
        if ahead == 0 and behind == 0, do: Mix.shell().info("  ✅ Up to date with upstream")

      {:error, reason} ->
        Mix.shell().info("  Upstream: #{reason}")
    end

    # Show all local branches
    case System.cmd("git", ["branch", "--format=%(refname:short)"]) do
      {output, 0} when output != "" ->
        branches =
          output
          |> String.trim()
          |> String.split("\n")
          |> Enum.reject(&(&1 == "" or &1 == current_branch))

        if branches != [] do
          Mix.shell().info("  Other Branches: #{Enum.join(branches, ", ")}")
        end

      _ ->
        :ok
    end
  end

  defp show_working_directory_status do
    Mix.shell().info("\n📝 Working Directory:")

    case System.cmd("git", ["status", "--porcelain=v1"]) do
      {output, 0} when output != "" ->
        lines =
          output
          |> String.trim()
          |> String.split("\n")
          |> Enum.reject(&(&1 == ""))

        staged_files = lines |> Enum.filter(&String.match?(&1, ~r/^[MADRC] /)) |> length()
        modified_files = lines |> Enum.filter(&String.match?(&1, ~r/^ [MD]/)) |> length()
        untracked_files = lines |> Enum.filter(&String.match?(&1, ~r/^\?\?/)) |> length()

        if staged_files > 0, do: Mix.shell().info("  ✅ Staged: #{staged_files} files")
        if modified_files > 0, do: Mix.shell().info("  📝 Modified: #{modified_files} files")
        if untracked_files > 0, do: Mix.shell().info("  ❓ Untracked: #{untracked_files} files")

        # Show first few files for each category
        show_file_details(lines)

      {_, 0} ->
        Mix.shell().info("  ✨ Working directory clean")

      {_, _exit_code} ->
        Mix.shell().info("  ❌ Unable to get working directory status")
    end
  end

  defp show_file_details(status_lines) do
    staged = status_lines |> Enum.filter(&String.match?(&1, ~r/^[MADRC] /)) |> Enum.take(5)
    modified = status_lines |> Enum.filter(&String.match?(&1, ~r/^ [MD]/)) |> Enum.take(5)
    untracked = status_lines |> Enum.filter(&String.match?(&1, ~r/^\?\?/)) |> Enum.take(5)

    if staged != [] do
      Mix.shell().info("    Staged files:")

      Enum.each(staged, fn line ->
        file = String.slice(line, 3..-1//1)
        status = String.slice(line, 0, 2)
        Mix.shell().info("      #{format_status(status)} #{file}")
      end)
    end

    if modified != [] do
      Mix.shell().info("    Modified files:")

      Enum.each(modified, fn line ->
        file = String.slice(line, 3..-1//1)
        Mix.shell().info("      📝 #{file}")
      end)
    end

    if untracked != [] do
      Mix.shell().info("    Untracked files:")

      Enum.each(untracked, fn line ->
        file = String.slice(line, 3..-1//1)
        Mix.shell().info("      ❓ #{file}")
      end)
    end
  end

  # Git status codes to emoji mapping
  defp format_status("A "), do: "✅"
  defp format_status("M "), do: "📝"
  defp format_status("D "), do: "🗑️"
  defp format_status("R "), do: "🔄"
  defp format_status("C "), do: "📋"
  defp format_status("U "), do: "🚨"
  defp format_status("??"), do: "❓"
  defp format_status(_), do: "❓"

  defp show_stash_info do
    Mix.shell().info("\n📚 Stash Information:")

    case System.cmd("git", ["stash", "list", "--oneline"]) do
      {output, 0} when output != "" ->
        stashes =
          output
          |> String.trim()
          |> String.split("\n")
          |> Enum.reject(&(&1 == ""))

        Mix.shell().info("  📦 Stashed changes: #{length(stashes)}")

        stashes
        |> Enum.take(3)
        |> Enum.each(fn stash ->
          Mix.shell().info("    #{stash}")
        end)

        if length(stashes) > 3 do
          Mix.shell().info("    ... and #{length(stashes) - 3} more")
        end

      {_, 0} ->
        Mix.shell().info("  📦 No stashed changes")

      {_, _exit_code} ->
        Mix.shell().info("  ❌ Unable to get stash information")
    end
  end

  defp show_remote_status do
    Mix.shell().info("\n🌐 Remote Status:")

    case System.cmd("git", ["remote", "-v"]) do
      {output, 0} when output != "" ->
        remotes =
          output
          |> String.trim()
          |> String.split("\n")
          |> Enum.reject(&(&1 == ""))

        unique_remotes =
          remotes
          |> Enum.map(&String.split(&1, "\t"))
          |> Enum.map(&List.first/1)
          |> Enum.uniq()

        Mix.shell().info("  🔗 Remotes: #{Enum.join(unique_remotes, ", ")}")

        # Check if we can fetch (don't actually fetch)
        case System.cmd("git", ["ls-remote", "--heads", "origin"], stderr_to_stdout: true) do
          {_, 0} ->
            Mix.shell().info("  ✅ Remote connection available")

          {error, _} ->
            if String.contains?(error, "Could not resolve") or
                 String.contains?(error, "Permission denied") do
              Mix.shell().info("  ⚠️  Remote connection issues")
            else
              Mix.shell().info("  ❓ Unable to verify remote status")
            end
        end

      {_, 0} ->
        Mix.shell().info("  🏠 No remotes configured (local repository only)")

      {_, _exit_code} ->
        Mix.shell().info("  ❌ Unable to get remote information")
    end
  end

  defp show_recent_commits do
    Mix.shell().info("\n📜 Recent Commits:")

    case System.cmd("git", ["log", "--oneline", "-5", "--decorate", "--color=never"]) do
      {output, 0} when output != "" ->
        commits =
          output
          |> String.trim()
          |> String.split("\n")
          |> Enum.reject(&(&1 == ""))

        commits
        |> Enum.each(fn commit ->
          Mix.shell().info("  📝 #{commit}")
        end)

      {_, 0} ->
        Mix.shell().info("  📝 No commits found")

      {_, _exit_code} ->
        Mix.shell().info("  ❌ Unable to get commit history")
    end
  end

  defp show_repository_health do
    Mix.shell().info("\n🏥 Repository Health:")

    # Check for potentially problematic tracked files
    problematic_patterns = ["*.log", "*.tmp", "node_modules/*", "_build/*", "deps/*"]

    tracked_problem_files =
      Enum.reduce(problematic_patterns, [], fn pattern, acc ->
        case System.cmd("git", ["ls-files", pattern]) do
          {output, 0} when output != "" ->
            files =
              output
              |> String.trim()
              |> String.split("\n")
              |> Enum.reject(&(&1 == ""))

            acc ++ files

          _ ->
            acc
        end
      end)

    if tracked_problem_files != [] do
      Mix.shell().info(
        "  ⚠️  Potentially problematic tracked files: #{length(tracked_problem_files)}"
      )

      tracked_problem_files
      |> Enum.take(3)
      |> Enum.each(fn file ->
        Mix.shell().info("    - #{file}")
      end)

      if length(tracked_problem_files) > 3 do
        Mix.shell().info("    ... and #{length(tracked_problem_files) - 3} more")
      end
    end

    # Check for merge conflicts
    case System.cmd("git", ["diff", "--name-only", "--diff-filter=U"]) do
      {output, 0} when output != "" ->
        conflicts =
          output
          |> String.trim()
          |> String.split("\n")
          |> Enum.reject(&(&1 == ""))
          |> length()

        Mix.shell().info("  🚨 Merge conflicts: #{conflicts} files")

      {_, 0} ->
        Mix.shell().info("  ✅ No merge conflicts")

      {_, _exit_code} ->
        # Ignore errors here as this might fail in certain git states
        :ok
    end

    # Check repository size (approximate)
    case File.stat(".git") do
      {:ok, %{size: size}} ->
        size_mb = Float.round(size / (1024 * 1024), 1)
        Mix.shell().info("  💾 Repository .git size: ~#{size_mb} MB")

      {:error, _} ->
        Mix.shell().info("  💾 Unable to determine repository size")
    end

    # Overall health summary
    if tracked_problem_files == [] do
      Mix.shell().info("  ✅ Repository appears healthy")
    end
  end

  defp get_current_branch do
    case System.cmd("git", ["branch", "--show-current"]) do
      {branch, 0} when branch != "" ->
        String.trim(branch)

      _ ->
        # Fallback for detached HEAD or older git versions
        case System.cmd("git", ["rev-parse", "--abbrev-ref", "HEAD"]) do
          {branch, 0} -> String.trim(branch)
          _ -> "unknown"
        end
    end
  end

  defp get_upstream_info(branch) do
    case System.cmd("git", ["status", "-b", "--porcelain=v1"]) do
      {output, 0} ->
        first_line =
          output
          |> String.split("\n")
          |> List.first("")

        cond do
          String.contains?(first_line, "...") ->
            # Parse upstream tracking info
            case Regex.run(
                   ~r/## #{Regex.escape(branch)}\.\.\.([^\s\[]+)(?:\s+\[(.+)\])?/,
                   first_line
                 ) do
              [_, upstream] ->
                {:ok, upstream, 0, 0}

              [_, upstream, tracking] ->
                ahead = parse_tracking_number(tracking, "ahead")
                behind = parse_tracking_number(tracking, "behind")
                {:ok, upstream, ahead, behind}

              _ ->
                {:error, "unable to parse upstream"}
            end

          String.contains?(first_line, "No commits yet") ->
            {:error, "no commits yet"}

          true ->
            {:error, "no upstream configured"}
        end

      {_, _exit_code} ->
        {:error, "unable to get branch status"}
    end
  end

  defp parse_tracking_number(tracking, direction) do
    case Regex.run(~r/#{direction}\s+(\d+)/, tracking) do
      [_, number] -> String.to_integer(number)
      _ -> 0
    end
  end
end
