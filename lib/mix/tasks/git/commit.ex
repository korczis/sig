defmodule Mix.Tasks.Git.Commit do
  @moduledoc """
  Create atomic conventional commits with full validation.

  This task analyzes changed files, groups them logically, and creates
  atomic commits with conventional commit messages and detailed bodies.
  Each commit is validated using mix precommit before being created.

  ## Features

  - Automatic file grouping by logical change type
  - Conventional commit message generation
  - Detailed commit bodies with context and impact
  - Full precommit validation for each atomic commit
  - Interactive mode for manual review and editing
  - Support for custom commit message templates

  ## Usage

      mix git.commit                    # Automatic mode
      mix git.commit --interactive      # Interactive review mode
      mix git.commit --dry-run         # Preview commits without creating

  ## Commit Grouping Logic

  Files are grouped by:
  1. **Type of change** - feat, fix, docs, style, refactor, test, chore
  2. **Module/component** - related files that change together
  3. **Dependency** - changes that must be atomic (e.g., type + implementation)
  4. **Impact scope** - breaking vs non-breaking changes

  ## Conventional Commit Format

  ```
  type(scope): brief description

  Detailed explanation of what changed and why.
  Include the business impact and technical details.

  Changes:
  - Specific change 1
  - Specific change 2
  - Specific change 3

  🤖 Generated with [Claude Code](https://claude.ai/code)

  Co-Authored-By: Claude <noreply@anthropic.com>
  ```
  """

  use Mix.Task
  require Logger

  @shortdoc "Create atomic conventional commits with validation"

  @doc """
  Main entry point for the git.commit task.
  """
  def run(args) do
    {opts, _args, _invalid} =
      OptionParser.parse(args,
        switches: [
          interactive: :boolean,
          dry_run: :boolean,
          help: :boolean
        ],
        aliases: [
          i: :interactive,
          d: :dry_run,
          h: :help
        ]
      )

    if opts[:help] do
      print_help()
    else
      execute_commit_workflow(opts)
    end
  end

  defp execute_commit_workflow(opts) do
    Mix.shell().info("🔍 Analyzing changed files...")

    with {:ok, changed_files} <- detect_changed_files(),
         {:ok, commit_groups} <- group_files_by_logical_change(changed_files),
         {:ok, commits} <- generate_conventional_commits(commit_groups),
         commits <- maybe_review_interactively(commits, opts),
         :ok <- validate_and_commit_atomically(commits, opts) do
      count = length(commits)
      Mix.shell().info("✅ Successfully created #{count} atomic commit(s)")
      suggest_next_steps()
    else
      {:error, :no_changes} ->
        Mix.shell().info("ℹ️  No changes detected. Working directory is clean.")

      {:error, :cancelled} ->
        Mix.shell().info("❌ Commit workflow cancelled by user")

      {:error, reason} ->
        Mix.shell().error("❌ Commit failed: #{inspect(reason)}")
        System.halt(1)
    end
  end

  defp detect_changed_files do
    case System.cmd("git", ["status", "--porcelain"]) do
      {output, 0} ->
        files =
          output
          |> String.split("\n", trim: true)
          |> Enum.map(&parse_git_status_line/1)
          |> Enum.reject(&is_nil/1)

        if Enum.empty?(files) do
          {:error, :no_changes}
        else
          {:ok, files}
        end

      {_error, _code} ->
        {:error, :git_command_failed}
    end
  end

  defp parse_git_status_line(line) do
    case String.length(line) do
      len when len >= 3 ->
        status = String.slice(line, 0, 2)
        path = String.slice(line, 3, len - 3)

        %{
          status: parse_git_status(status),
          path: String.trim(path),
          file_type: determine_file_type(path)
        }

      _ ->
        nil
    end
  end

  defp parse_git_status(" M"), do: :modified
  defp parse_git_status("M "), do: :modified
  defp parse_git_status("MM"), do: :modified
  defp parse_git_status(" A"), do: :added
  defp parse_git_status("A "), do: :added
  defp parse_git_status(" D"), do: :deleted
  defp parse_git_status("D "), do: :deleted
  defp parse_git_status("??"), do: :untracked
  defp parse_git_status(_), do: :unknown

  defp determine_file_type(path) do
    cond do
      String.ends_with?(path, ".ex") -> :elixir_source
      String.ends_with?(path, ".exs") -> :elixir_script
      String.ends_with?(path, ".md") -> :documentation
      String.ends_with?(path, ".yml") or String.ends_with?(path, ".yaml") -> :config
      String.ends_with?(path, ".json") -> :config
      String.ends_with?(path, ".toml") -> :config
      String.contains?(path, "test/") -> :test
      String.contains?(path, "mix.") -> :dependency
      String.contains?(path, "README") -> :documentation
      String.contains?(path, "docs/") -> :documentation
      true -> :other
    end
  end

  defp group_files_by_logical_change(files) do
    groups =
      files
      |> Enum.group_by(&determine_commit_group/1)
      |> Enum.map(fn {group_type, group_files} ->
        %{
          type: group_type,
          files: group_files,
          scope: determine_scope(group_files),
          description: generate_group_description(group_type, group_files)
        }
      end)
      |> sort_groups_by_dependency()

    {:ok, groups}
  end

  defp determine_commit_group(file) do
    case {file.file_type, file.status, file.path} do
      {:documentation, _, _} ->
        :docs

      {:test, _, _} ->
        :test

      {:dependency, _, _} ->
        :chore

      {:config, _, _} ->
        :chore

      {:elixir_source, :added, path} ->
        if String.contains?(path, ["controller", "live", "component"]) do
          :feat
        else
          :feat
        end

      {:elixir_source, :modified, path} ->
        if contains_breaking_change?(path) do
          :breaking_feat
        else
          :fix
        end

      {:elixir_script, _, _} ->
        :test

      {_, :added, _} ->
        :feat

      {_, :modified, _} ->
        :fix

      {_, :deleted, _} ->
        :refactor

      _ ->
        :chore
    end
  end

  defp contains_breaking_change?(path) do
    # Simple heuristic - could be enhanced with actual code analysis
    content = File.read!(path)

    String.contains?(content, ["@deprecated", "defmodule", "@behaviour"]) and
      String.contains?(content, ["@spec", "def ", "defp "])
  rescue
    _ -> false
  end

  defp determine_scope(files) do
    paths = Enum.map(files, & &1.path)

    cond do
      Enum.any?(paths, &String.contains?(&1, "blackboard")) -> "blackboard"
      Enum.any?(paths, &String.contains?(&1, "telemetry")) -> "telemetry"
      Enum.any?(paths, &String.contains?(&1, "chat")) -> "chat"
      Enum.any?(paths, &String.contains?(&1, "api")) -> "api"
      Enum.any?(paths, &String.contains?(&1, "web")) -> "web"
      Enum.any?(paths, &String.contains?(&1, "docs")) -> "docs"
      Enum.any?(paths, &String.contains?(&1, "test")) -> "test"
      true -> nil
    end
  end

  defp generate_group_description(type, _files) do
    case type do
      :feat -> "add new functionality"
      :fix -> "resolve issues and bugs"
      :docs -> "update documentation"
      :test -> "enhance test coverage"
      :chore -> "maintain project dependencies"
      :refactor -> "improve code structure"
      :breaking_feat -> "add breaking changes"
      _ -> "update project files"
    end
  end

  defp sort_groups_by_dependency(groups) do
    # Sort by dependency order: chore (deps) -> feat/fix -> docs -> test
    priority_order = [:chore, :feat, :breaking_feat, :fix, :refactor, :docs, :test]

    Enum.sort_by(groups, fn group ->
      Enum.find_index(priority_order, &(&1 == group.type)) || 999
    end)
  end

  defp generate_conventional_commits(groups) do
    commits = Enum.map(groups, &generate_commit_for_group/1)
    {:ok, commits}
  end

  defp generate_commit_for_group(group) do
    file_paths = Enum.map(group.files, & &1.path)

    subject = generate_commit_subject(group)
    body = generate_commit_body(group)

    %{
      type: group.type,
      files: file_paths,
      subject: subject,
      body: body,
      full_message: "#{subject}\n\n#{body}"
    }
  end

  defp generate_commit_subject(group) do
    type_str =
      case group.type do
        :breaking_feat -> "feat!"
        other -> Atom.to_string(other)
      end

    scope_str = if group.scope, do: "(#{group.scope})", else: ""

    "#{type_str}#{scope_str}: #{group.description}"
  end

  defp generate_commit_body(group) do
    file_changes = generate_file_changes_description(group.files)
    impact_description = generate_impact_description(group)

    """
    #{impact_description}

    Changes:
    #{file_changes}

    🤖 Generated with [Claude Code](https://claude.ai/code)

    Co-Authored-By: Claude <noreply@anthropic.com>
    """
    |> String.trim()
  end

  defp generate_file_changes_description(files) do
    files
    |> Enum.map(fn file ->
      action =
        case file.status do
          :added -> "Added"
          :modified -> "Modified"
          :deleted -> "Removed"
          :untracked -> "Created"
          _ -> "Updated"
        end

      "- #{action} #{file.path}"
    end)
    |> Enum.join("\n")
  end

  defp generate_impact_description(group) do
    case group.type do
      :feat ->
        "Introduces new functionality to enhance system capabilities."

      :breaking_feat ->
        "⚠️  BREAKING CHANGE: Introduces new functionality with API changes."

      :fix ->
        "Resolves issues to improve system reliability and user experience."

      :docs ->
        "Updates documentation to improve clarity and maintain accuracy."

      :test ->
        "Enhances test coverage to ensure code quality and prevent regressions."

      :chore ->
        "Updates project dependencies and configuration for maintenance."

      :refactor ->
        "Improves code structure without changing external behavior."

      _ ->
        "Updates project files for ongoing maintenance and improvement."
    end
  end

  defp maybe_review_interactively(commits, opts) do
    if opts[:interactive] do
      Mix.shell().info("\n📋 Reviewing #{length(commits)} proposed commits...")
      review_commits_interactively(commits)
    else
      commits
    end
  end

  defp review_commits_interactively(commits) do
    Enum.reduce(commits, [], fn commit, acc ->
      Mix.shell().info("\n" <> String.duplicate("=", 60))
      Mix.shell().info("Proposed commit:")
      Mix.shell().info(commit.subject)
      Mix.shell().info("")
      Mix.shell().info(commit.body)

      case Mix.shell().yes?("\nAccept this commit?") do
        true ->
          [commit | acc]

        false ->
          Mix.shell().info("Skipping commit...")
          acc
      end
    end)
    |> Enum.reverse()
  end

  defp validate_and_commit_atomically(commits, opts) do
    if opts[:dry_run] do
      Mix.shell().info("\n🔍 DRY RUN - Commits that would be created:")

      Enum.each(commits, fn commit ->
        Mix.shell().info("\n#{commit.subject}")
        Mix.shell().info("Files: #{Enum.join(commit.files, ", ")}")
      end)

      :ok
    else
      create_commits_atomically(commits)
    end
  end

  defp create_commits_atomically([]), do: :ok

  defp create_commits_atomically([commit | remaining]) do
    Mix.shell().info("📝 Creating commit: #{commit.subject}")

    with :ok <- stage_files(commit.files),
         :ok <- run_precommit_validation(),
         :ok <- create_git_commit(commit.full_message) do
      create_commits_atomically(remaining)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  defp stage_files(file_paths) do
    case System.cmd("git", ["add"] ++ file_paths) do
      {_output, 0} -> :ok
      {error, _code} -> {:error, "Failed to stage files: #{error}"}
    end
  end

  defp run_precommit_validation do
    Mix.shell().info("🔍 Running precommit validation...")

    case System.cmd("mix", ["precommit"], stderr_to_stdout: true) do
      {_output, 0} ->
        Mix.shell().info("✅ Validation passed")
        :ok

      {error, _code} ->
        Mix.shell().error("❌ Precommit validation failed:")
        Mix.shell().error(error)
        {:error, :validation_failed}
    end
  end

  defp create_git_commit(message) do
    case System.cmd("git", ["commit", "-m", message]) do
      {_output, 0} -> :ok
      {error, _code} -> {:error, "Git commit failed: #{error}"}
    end
  end

  defp suggest_next_steps do
    Mix.shell().info("""

    🎯 Next steps:

    1. Review your commits: git log --oneline -5
    2. Push with tagging: mix git.push.tag
    3. View in UI: mix phx.server (check /dashboard)

    💡 Use `mix git.push.tag --env=dev` for development releases
    """)
  end

  defp print_help do
    Mix.shell().info("""
    Creates atomic conventional commits with full validation.

    USAGE:
        mix git.commit [OPTIONS]

    OPTIONS:
        -i, --interactive    Review commits interactively before creation
        -d, --dry-run       Preview commits without creating them  
        -h, --help          Show this help message

    EXAMPLES:
        mix git.commit                    # Automatic atomic commits
        mix git.commit --interactive      # Review before committing
        mix git.commit --dry-run         # Preview commit plan

    This task analyzes your changes, groups them logically, and creates
    atomic commits with conventional commit messages. Each commit is
    validated using mix precommit before being created.
    """)
  end
end
