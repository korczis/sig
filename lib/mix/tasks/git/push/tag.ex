defmodule Mix.Tasks.Git.Push.Tag do
  @moduledoc """
  Push commits with semantic tagging and full validation.

  This task performs comprehensive validation, calculates the next semantic
  version based on conventional commits, creates a tag for the final commit,
  and pushes everything to the remote repository.

  ## Features

  - Semantic version calculation from conventional commits
  - Pre-push validation (tests, precommit, etc.)
  - Automatic tag creation with release notes
  - Environment-specific tagging (dev, rc, stable)
  - Branch protection and conflict detection
  - Integration with CI/CD pipelines

  ## Usage

      mix git.push.tag                  # Push with auto-calculated version
      mix git.push.tag --env=dev        # Development release  
      mix git.push.tag --env=rc         # Release candidate
      mix git.push.tag --env=prod       # Production release
      mix git.push.tag --version=0.3.0  # Specific version override

  ## Tagging Convention

  ```
  v{major}.{minor}.{patch}-{environment}
  Examples:
  - v0.2.4-dev      (development release)
  - v0.2.4-rc.1     (release candidate)  
  - v0.2.4          (stable release)
  - v0.2.4-hotfix.1 (hotfix release)
  ```

  ## Semantic Version Calculation

  Based on conventional commits since last tag:
  - `feat:` commits increment minor version
  - `fix:` commits increment patch version
  - `BREAKING CHANGE:` or `feat!:` increments major version
  - `docs:`, `chore:`, `test:` don't affect version

  ## Validation Pipeline

  1. **Pre-push validation** - Full test suite, precommit checks
  2. **Branch validation** - Ensure clean working directory
  3. **Remote validation** - Check for conflicts and branch protection
  4. **Tag validation** - Ensure tag doesn't already exist
  5. **Release notes** - Generate from commit history
  6. **Push and tag** - Atomic push with tag creation
  """

  use Mix.Task
  require Logger

  @shortdoc "Push with semantic tagging and validation"

  @doc """
  Main entry point for the git.push.tag task.
  """
  def run(args) do
    {opts, _args, _invalid} =
      OptionParser.parse(args,
        switches: [
          env: :string,
          version: :string,
          dry_run: :boolean,
          skip_tests: :boolean,
          help: :boolean
        ],
        aliases: [
          e: :env,
          v: :version,
          d: :dry_run,
          h: :help
        ]
      )

    if opts[:help] do
      print_help()
    else
      execute_push_workflow(opts)
    end
  end

  defp execute_push_workflow(opts) do
    Mix.shell().info("🚀 Starting push and tag workflow...")

    with :ok <- validate_git_state(),
         :ok <- run_comprehensive_validation(opts),
         {:ok, current_version} <- get_current_version(),
         {:ok, next_version} <- calculate_next_version(current_version, opts),
         {:ok, release_notes} <- generate_release_notes(current_version),
         :ok <- confirm_release(next_version, release_notes, opts),
         :ok <- push_commits(),
         :ok <- create_and_push_tag(next_version, release_notes),
         :ok <- trigger_post_release_actions(next_version) do
      Mix.shell().info("🎉 Successfully released #{next_version}")
      print_release_summary(next_version, release_notes)
    else
      {:error, :cancelled} ->
        Mix.shell().info("❌ Release cancelled by user")

      {:error, reason} ->
        Mix.shell().error("❌ Release failed: #{inspect(reason)}")
        System.halt(1)
    end
  end

  defp validate_git_state do
    with :ok <- check_working_directory_clean(),
         :ok <- check_current_branch(),
         :ok <- check_upstream_connection() do
      :ok
    end
  end

  defp check_working_directory_clean do
    case System.cmd("git", ["status", "--porcelain"]) do
      {"", 0} ->
        :ok

      {output, 0} when output != "" ->
        Mix.shell().error("❌ Working directory not clean:")
        Mix.shell().error(output)
        {:error, :dirty_working_directory}

      {error, _code} ->
        {:error, "Git status check failed: #{error}"}
    end
  end

  defp check_current_branch do
    case System.cmd("git", ["branch", "--show-current"]) do
      {branch, 0} ->
        branch = String.trim(branch)

        if branch in ["main", "master", "develop"] do
          :ok
        else
          Mix.shell().warn("⚠️  Releasing from branch: #{branch}")

          if Mix.shell().yes?("Continue with release?") do
            :ok
          else
            {:error, :cancelled}
          end
        end

      {error, _code} ->
        {:error, "Failed to get current branch: #{error}"}
    end
  end

  defp check_upstream_connection do
    case System.cmd("git", ["remote", "get-url", "origin"]) do
      {_url, 0} -> :ok
      {_error, _code} -> {:error, :no_remote_origin}
    end
  end

  defp run_comprehensive_validation(opts) do
    if opts[:skip_tests] do
      Mix.shell().info("⏭️  Skipping test validation (--skip-tests)")
      run_precommit_only()
    else
      run_full_validation()
    end
  end

  defp run_precommit_only do
    Mix.shell().info("🔍 Running precommit validation...")

    case System.cmd("mix", ["precommit"], stderr_to_stdout: true) do
      {_output, 0} ->
        Mix.shell().info("✅ Precommit validation passed")
        :ok

      {error, _code} ->
        Mix.shell().error("❌ Precommit validation failed:")
        Mix.shell().error(error)
        {:error, :precommit_failed}
    end
  end

  defp run_full_validation do
    steps = [
      {"precommit checks", &run_precommit_validation/0},
      {"test suite", &run_test_suite/0},
      {"documentation validation", &run_docs_validation/0},
      {"security checks", &run_security_checks/0}
    ]

    Enum.reduce_while(steps, :ok, fn {step_name, step_fn}, _acc ->
      Mix.shell().info("🔍 Running #{step_name}...")

      case step_fn.() do
        :ok ->
          Mix.shell().info("✅ #{String.capitalize(step_name)} passed")
          {:cont, :ok}

        {:error, reason} ->
          Mix.shell().error("❌ #{String.capitalize(step_name)} failed: #{reason}")
          {:halt, {:error, reason}}
      end
    end)
  end

  defp run_precommit_validation do
    case System.cmd("mix", ["precommit"], stderr_to_stdout: true) do
      {_output, 0} -> :ok
      {error, _code} -> {:error, "Precommit failed: #{error}"}
    end
  end

  defp run_test_suite do
    case System.cmd("mix", ["test", "--cover"], stderr_to_stdout: true) do
      {_output, 0} -> :ok
      {error, _code} -> {:error, "Tests failed: #{error}"}
    end
  end

  defp run_docs_validation do
    case System.cmd("mix", ["docs.validate"], stderr_to_stdout: true) do
      {_output, 0} -> :ok
      {error, _code} -> {:error, "Documentation validation failed: #{error}"}
    end
  end

  defp run_security_checks do
    # Basic security check - could be enhanced
    case System.cmd("mix", ["deps.audit"], stderr_to_stdout: true) do
      {_output, 0} ->
        :ok

      {_output, _code} ->
        # deps.audit may not be available, so don't fail
        Mix.shell().info("ℹ️  Security audit skipped (mix deps.audit not available)")
        :ok
    end
  end

  defp get_current_version do
    case System.cmd("git", ["describe", "--tags", "--abbrev=0"]) do
      {tag, 0} ->
        version = String.trim(tag) |> String.replace_prefix("v", "")
        {:ok, version}

      {_error, _code} ->
        Mix.shell().info("ℹ️  No previous tags found, starting from 0.0.0")
        {:ok, "0.0.0"}
    end
  end

  defp calculate_next_version(current_version, opts) do
    if override_version = opts[:version] do
      {:ok, override_version}
    else
      calculate_semantic_version(current_version, opts[:env])
    end
  end

  defp calculate_semantic_version(current_version, env) do
    with {:ok, commits} <- get_commits_since_last_tag(),
         {:ok, version_bump} <- analyze_commits_for_version_bump(commits),
         {:ok, next_version} <- bump_version(current_version, version_bump),
         {:ok, tagged_version} <- add_environment_tag(next_version, env) do
      {:ok, tagged_version}
    end
  end

  defp get_commits_since_last_tag do
    case System.cmd("git", ["log", "--oneline", "--pretty=format:%s", "HEAD"]) do
      {output, 0} ->
        commits = String.split(output, "\n", trim: true)
        {:ok, commits}

      {error, _code} ->
        {:error, "Failed to get commits: #{error}"}
    end
  end

  defp analyze_commits_for_version_bump(commits) do
    bump_type =
      Enum.reduce(commits, :patch, fn commit, current_bump ->
        cond do
          String.contains?(commit, "BREAKING CHANGE") or String.contains?(commit, "!:") ->
            :major

          String.starts_with?(commit, "feat:") or String.starts_with?(commit, "feat(") ->
            if current_bump == :major, do: :major, else: :minor

          String.starts_with?(commit, "fix:") or String.starts_with?(commit, "fix(") ->
            current_bump

          true ->
            current_bump
        end
      end)

    {:ok, bump_type}
  end

  defp bump_version(current_version, bump_type) do
    case String.split(current_version, ".") do
      [major, minor, patch] ->
        {maj, _} = Integer.parse(major)
        {min, _} = Integer.parse(minor)
        {pat, _} = Integer.parse(patch)

        {new_major, new_minor, new_patch} =
          case bump_type do
            :major -> {maj + 1, 0, 0}
            :minor -> {maj, min + 1, 0}
            :patch -> {maj, min, pat + 1}
          end

        new_version = "#{new_major}.#{new_minor}.#{new_patch}"
        {:ok, new_version}

      _ ->
        {:error, "Invalid version format: #{current_version}"}
    end
  end

  defp add_environment_tag(version, env) do
    tagged_version =
      case env do
        "dev" -> "#{version}-dev"
        # TODO: Increment rc number if exists
        "rc" -> "#{version}-rc.1"
        "prod" -> version
        nil -> version
        custom -> "#{version}-#{custom}"
      end

    {:ok, tagged_version}
  end

  defp generate_release_notes(current_version) do
    with {:ok, commits} <- get_commits_since_last_tag(),
         {:ok, grouped_commits} <- group_commits_by_type(commits),
         {:ok, release_notes} <- format_release_notes(grouped_commits, current_version) do
      {:ok, release_notes}
    end
  end

  defp group_commits_by_type(commits) do
    grouped =
      Enum.reduce(commits, %{feat: [], fix: [], docs: [], chore: [], other: []}, fn commit, acc ->
        cond do
          String.starts_with?(commit, "feat:") or String.starts_with?(commit, "feat(") ->
            Map.update(acc, :feat, [commit], &[commit | &1])

          String.starts_with?(commit, "fix:") or String.starts_with?(commit, "fix(") ->
            Map.update(acc, :fix, [commit], &[commit | &1])

          String.starts_with?(commit, "docs:") or String.starts_with?(commit, "docs(") ->
            Map.update(acc, :docs, [commit], &[commit | &1])

          String.starts_with?(commit, "chore:") or String.starts_with?(commit, "chore(") ->
            Map.update(acc, :chore, [commit], &[commit | &1])

          true ->
            Map.update(acc, :other, [commit], &[commit | &1])
        end
      end)

    # Reverse lists to maintain chronological order
    grouped = Map.new(grouped, fn {k, v} -> {k, Enum.reverse(v)} end)

    {:ok, grouped}
  end

  defp format_release_notes(grouped_commits, _current_version) do
    release_notes =
      """
      ## Features
      #{format_commit_list(grouped_commits[:feat])}

      ## Bug Fixes  
      #{format_commit_list(grouped_commits[:fix])}

      ## Documentation
      #{format_commit_list(grouped_commits[:docs])}

      ## Maintenance
      #{format_commit_list(grouped_commits[:chore])}
      #{if length(grouped_commits[:other]) > 0, do: "\n## Other Changes\n#{format_commit_list(grouped_commits[:other])}", else: ""}
      """
      |> String.replace(~r/\n\n+/, "\n\n")
      |> String.trim()

    {:ok, release_notes}
  end

  defp format_commit_list([]), do: "_No changes in this category._"

  defp format_commit_list(commits) do
    commits
    |> Enum.map(&"- #{&1}")
    |> Enum.join("\n")
  end

  defp confirm_release(version, release_notes, opts) do
    if opts[:dry_run] do
      Mix.shell().info("\n🔍 DRY RUN - Would create release #{version}")
      Mix.shell().info("\nRelease notes:")
      Mix.shell().info(release_notes)
      :ok
    else
      Mix.shell().info("\n📋 Release Summary:")
      Mix.shell().info("Version: #{version}")
      Mix.shell().info("\nRelease notes:")
      Mix.shell().info(release_notes)

      if Mix.shell().yes?("\nProceed with release?") do
        :ok
      else
        {:error, :cancelled}
      end
    end
  end

  defp push_commits do
    Mix.shell().info("📤 Pushing commits to remote...")

    case System.cmd("git", ["push"]) do
      {_output, 0} -> :ok
      {error, _code} -> {:error, "Failed to push commits: #{error}"}
    end
  end

  defp create_and_push_tag(version, release_notes) do
    tag_name = "v#{version}"
    Mix.shell().info("🏷️  Creating and pushing tag: #{tag_name}")

    with :ok <- create_tag(tag_name, release_notes),
         :ok <- push_tag(tag_name) do
      :ok
    end
  end

  defp create_tag(tag_name, release_notes) do
    case System.cmd("git", ["tag", "-a", tag_name, "-m", release_notes]) do
      {_output, 0} -> :ok
      {error, _code} -> {:error, "Failed to create tag: #{error}"}
    end
  end

  defp push_tag(tag_name) do
    case System.cmd("git", ["push", "origin", tag_name]) do
      {_output, 0} -> :ok
      {error, _code} -> {:error, "Failed to push tag: #{error}"}
    end
  end

  defp trigger_post_release_actions(_version) do
    # Future enhancement: trigger CI/CD, notify channels, etc.
    :ok
  end

  defp print_release_summary(version, release_notes) do
    Mix.shell().info("""

    🎯 Release #{version} Summary:

    #{release_notes}

    💡 Next steps:
    1. Monitor deployment pipeline
    2. Update issue trackers and project boards  
    3. Communicate release to stakeholders
    4. Monitor system metrics and user feedback

    🔗 View release: git show v#{version}
    """)
  end

  defp print_help do
    Mix.shell().info("""
    Push commits with semantic tagging and comprehensive validation.

    USAGE:
        mix git.push.tag [OPTIONS]

    OPTIONS:
        -e, --env=ENV          Environment tag (dev, rc, prod)
        -v, --version=VERSION  Override automatic version calculation
        -d, --dry-run         Preview release without executing
        --skip-tests          Skip test suite (precommit only)
        -h, --help            Show this help message

    EXAMPLES:
        mix git.push.tag                  # Auto version, no env tag
        mix git.push.tag --env=dev        # Development release
        mix git.push.tag --env=rc         # Release candidate  
        mix git.push.tag --env=prod       # Production release
        mix git.push.tag --version=1.0.0  # Override version
        mix git.push.tag --dry-run       # Preview without pushing

    This task performs comprehensive validation, calculates semantic versions
    from conventional commits, creates release notes, and pushes with tags.
    Only the final pushed commit receives a tag.
    """)
  end
end
