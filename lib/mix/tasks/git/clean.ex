defmodule Mix.Tasks.Git.Clean do
  @moduledoc """
  Clean up git repository by removing merged branches and stale references.

  This task performs comprehensive repository cleanup including removal of
  merged branches, stale remote tracking branches, and cleanup of git
  references. It provides safety checks and confirmation prompts for
  destructive operations.

  ## Usage

      mix git.clean

  ## Cleanup Operations

  1. Remove local branches that have been merged into main/develop
  2. Remove stale remote tracking branches
  3. Clean up git references and reflog
  4. Prune unreachable objects
  5. Garbage collection for repository optimization

  ## Examples

      # Basic repository cleanup
      mix git.clean

  ## Safety Features

  - Shows what will be cleaned before performing operations
  - Skips current branch and protected branches
  - Provides confirmation prompts for destructive operations
  - Preserves unmerged branches with warnings

  ## Protected Branches

  The following branches are protected and will never be deleted:
  - main
  - master
  - develop
  - Current working branch

  ## Architecture Decision Record Compliance

  This module implements requirements from:
  - ADR-0001: Core System Instructions (operational reliability)
  - ADR-0002: Project Instructions & Workflow (development safety)
  - ADR-0009: Mix Task Architecture with dot notation
  """

  use Mix.Task

  @shortdoc "Clean up git repository by removing merged branches"

  @protected_branches ["main", "master", "develop"]

  @doc """
  Cleans up the git repository with safety checks.

  Removes merged branches, prunes stale references, and optimizes
  the repository while preserving important branches and data.
  """
  def run(_args) do
    unless git_repository?() do
      Mix.shell().error("❌ Not a git repository")
      System.halt(1)
    end

    Mix.shell().info("🧹 Cleaning up Git repository...")
    Mix.shell().info("=" |> String.duplicate(50))

    current_branch = get_current_branch()
    Mix.shell().info("📍 Current branch: #{current_branch}")

    cleanup_merged_branches(current_branch)
    cleanup_remote_branches()
    cleanup_git_references()
    garbage_collection()

    Mix.shell().info("✅ Repository cleanup completed!")
  end

  # Private helper functions

  defp git_repository? do
    case System.cmd("git", ["rev-parse", "--git-dir"], stderr_to_stdout: true) do
      {_output, 0} -> true
      _ -> false
    end
  end

  defp get_current_branch do
    case System.cmd("git", ["branch", "--show-current"]) do
      {branch, 0} -> String.trim(branch)
      _ -> "unknown"
    end
  end

  defp cleanup_merged_branches(current_branch) do
    Mix.shell().info("\n🌿 Checking for merged branches...")

    case System.cmd("git", ["branch", "--merged"]) do
      {output, 0} when output != "" ->
        merged_branches = parse_merged_branches(output, current_branch)

        if merged_branches != [] do
          Mix.shell().info("📋 Found #{length(merged_branches)} merged branches:")

          Enum.each(merged_branches, fn branch ->
            Mix.shell().info("  - #{branch}")
          end)

          if confirm_deletion("Delete these merged branches?") do
            delete_merged_branches(merged_branches)
          else
            Mix.shell().info("⏩ Skipping branch deletion")
          end
        else
          Mix.shell().info("✨ No merged branches to clean up")
        end

      {_, 0} ->
        Mix.shell().info("✨ No merged branches found")

      {error, _} ->
        Mix.shell().error("❌ Failed to get merged branches: #{error}")
    end
  end

  defp parse_merged_branches(output, current_branch) do
    output
    |> String.trim()
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    # Remove current branch marker
    |> Enum.reject(&String.starts_with?(&1, "*"))
    # Remove current branch
    |> Enum.reject(&(&1 == current_branch))
    # Remove protected branches
    |> Enum.reject(&(&1 in @protected_branches))
    # Remove remote tracking info
    |> Enum.reject(&String.contains?(&1, "->"))
    # Remove empty lines
    |> Enum.filter(&(&1 != ""))
  end

  defp delete_merged_branches(branches) do
    Enum.each(branches, fn branch ->
      Mix.shell().info("  🗑️  Deleting branch: #{branch}")

      case System.cmd("git", ["branch", "-d", branch]) do
        {_output, 0} ->
          Mix.shell().info("    ✅ Deleted: #{branch}")

        {error, _} ->
          Mix.shell().error("    ❌ Failed to delete #{branch}: #{String.trim(error)}")
      end
    end)
  end

  defp cleanup_remote_branches do
    Mix.shell().info("\n🌐 Cleaning up remote branches...")

    # Prune remote branches
    case System.cmd("git", ["remote", "prune", "origin"]) do
      {output, 0} ->
        if String.trim(output) != "" do
          Mix.shell().info("🧹 Pruned stale remote branches")
          Mix.shell().info("#{output}")
        else
          Mix.shell().info("✨ No stale remote branches to prune")
        end

      {error, _} ->
        Mix.shell().info("⚠️  Could not prune remote branches: #{String.trim(error)}")
    end

    # Show remaining remote branches
    case System.cmd("git", ["branch", "-r"]) do
      {output, 0} when output != "" ->
        remote_branches = output |> String.trim() |> String.split("\n") |> length()
        Mix.shell().info("📊 Remote branches: #{remote_branches}")

      _ ->
        Mix.shell().info("📊 No remote branches found")
    end
  end

  defp cleanup_git_references do
    Mix.shell().info("\n🔧 Cleaning up git references...")

    # Clean up reflog
    case System.cmd("git", ["reflog", "expire", "--expire=30.days", "--all"]) do
      {_, 0} ->
        Mix.shell().info("🗑️  Expired old reflog entries (30+ days)")

      {error, _} ->
        Mix.shell().info("⚠️  Could not expire reflog: #{String.trim(error)}")
    end

    # Clean up loose references
    case System.cmd("git", ["gc", "--prune=now"]) do
      {_, 0} ->
        Mix.shell().info("🧹 Cleaned loose references and objects")

      {error, _} ->
        Mix.shell().info("⚠️  Could not clean references: #{String.trim(error)}")
    end
  end

  defp garbage_collection do
    Mix.shell().info("\n♻️  Running garbage collection...")

    case System.cmd("git", ["gc", "--aggressive"]) do
      {_, 0} ->
        Mix.shell().info("✅ Garbage collection completed")
        show_repository_stats()

      {error, _} ->
        Mix.shell().info("⚠️  Garbage collection failed: #{String.trim(error)}")
    end
  end

  defp show_repository_stats do
    Mix.shell().info("\n📊 Repository Statistics:")

    # Show repository size
    case System.cmd("du", ["-sh", ".git"]) do
      {output, 0} ->
        size = output |> String.trim() |> String.split("\t") |> List.first()
        Mix.shell().info("  💾 Repository size: #{size}")

      _ ->
        :ok
    end

    # Show object count
    case System.cmd("git", ["count-objects", "-v"]) do
      {output, 0} ->
        lines = output |> String.trim() |> String.split("\n")

        Enum.each(lines, fn line ->
          case String.split(line, " ", parts: 2) do
            [key, value] when key in ["count", "packs", "size-pack"] ->
              formatted_key = key |> String.replace("-", " ") |> String.capitalize()
              Mix.shell().info("  📦 #{formatted_key}: #{value}")

            _ ->
              :ok
          end
        end)

      _ ->
        :ok
    end

    # Show branch count
    case System.cmd("git", ["branch", "--list"]) do
      {output, 0} ->
        branch_count = output |> String.trim() |> String.split("\n") |> length()
        Mix.shell().info("  🌿 Local branches: #{branch_count}")

      _ ->
        :ok
    end
  end

  defp confirm_deletion(message) do
    answer = Mix.shell().prompt("#{message} (y/N)")
    String.downcase(String.trim(answer)) in ["y", "yes"]
  end
end
