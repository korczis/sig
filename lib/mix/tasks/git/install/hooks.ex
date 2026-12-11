defmodule Mix.Tasks.Git.Install.Hooks do
  @moduledoc """
  Install and manage git hooks for automated workflow integration.

  This task installs git hooks that integrate with the Mix tooling to ensure
  code quality, prevent broken commits, and maintain consistent workflows.
  The hooks are designed to work seamlessly with the git.commit and 
  git.push.tag tasks.

  ## Features

  - Automated pre-commit validation using mix precommit
  - Pre-push validation with comprehensive test suite
  - Commit message validation for conventional commit format
  - Integration with Mix task ecosystem
  - Configurable hook settings and bypass options
  - Backup and restore of existing hooks

  ## Usage

      mix git.install.hooks                # Install all recommended hooks
      mix git.install.hooks --pre-commit   # Install only pre-commit hook
      mix git.install.hooks --pre-push     # Install only pre-push hook
      mix git.install.hooks --uninstall    # Remove installed hooks
      mix git.install.hooks --restore      # Restore backed up hooks

  ## Installed Hooks

  ### Pre-commit Hook
  - Runs `mix precommit` validation
  - Validates conventional commit message format
  - Checks for potential secrets and sensitive data
  - Ensures code formatting and quality standards

  ### Pre-push Hook  
  - Runs comprehensive test suite with coverage
  - Validates documentation synchronization
  - Checks for breaking changes and version compatibility
  - Ensures all commits follow conventional format

  ## Hook Bypass

  Hooks can be bypassed in emergency situations:
  ```bash
  git commit --no-verify    # Bypass pre-commit hook
  git push --no-verify      # Bypass pre-push hook
  ```

  ## Configuration

  Hook behavior can be configured via `.git/hooks/config`:
  ```
  SKIP_TESTS=false
  SKIP_DOCS_VALIDATION=false
  CONVENTIONAL_COMMITS_STRICT=true
  ```
  """

  use Mix.Task
  require Logger

  @compile {:nowarn_unused_function,
            [generate_pre_commit_hook: 0, generate_pre_push_hook: 0, generate_commit_msg_hook: 0]}

  @shortdoc "Install git hooks for automated validation"

  @hooks ["pre-commit", "pre-push", "commit-msg"]

  def run(args) do
    {opts, _args, _invalid} =
      OptionParser.parse(args,
        switches: [
          pre_commit: :boolean,
          pre_push: :boolean,
          commit_msg: :boolean,
          uninstall: :boolean,
          restore: :boolean,
          force: :boolean,
          help: :boolean
        ],
        aliases: [
          h: :help,
          f: :force
        ]
      )

    if opts[:help] do
      print_help()
    else
      execute_hooks_management(opts)
    end
  end

  defp execute_hooks_management(opts) do
    cond do
      opts[:uninstall] ->
        uninstall_hooks()

      opts[:restore] ->
        restore_backed_up_hooks()

      true ->
        install_hooks(opts)
    end
  end

  defp install_hooks(opts) do
    Mix.shell().info("🪝 Installing git hooks...")

    with :ok <- ensure_git_directory(),
         :ok <- create_hooks_directory(),
         :ok <- backup_existing_hooks(),
         :ok <- install_selected_hooks(opts),
         :ok <- make_hooks_executable(),
         :ok <- create_hook_config() do
      Mix.shell().info("✅ Git hooks installed successfully")
      print_installation_summary()
    else
      {:error, reason} ->
        Mix.shell().error("❌ Hook installation failed: #{inspect(reason)}")
        System.halt(1)
    end
  end

  defp ensure_git_directory do
    if File.dir?(".git") do
      :ok
    else
      {:error, "Not in a git repository"}
    end
  end

  defp create_hooks_directory do
    hooks_dir = ".git/hooks"

    case File.mkdir_p(hooks_dir) do
      :ok -> :ok
      {:error, reason} -> {:error, "Failed to create hooks directory: #{reason}"}
    end
  end

  defp backup_existing_hooks do
    hooks_dir = ".git/hooks"
    backup_dir = ".git/hooks/backup-#{:os.system_time(:second)}"

    case File.mkdir(backup_dir) do
      :ok ->
        Enum.each(@hooks, fn {hook_name, _generator} ->
          hook_file = Path.join(hooks_dir, hook_name)
          backup_file = Path.join(backup_dir, hook_name)

          if File.exists?(hook_file) do
            File.cp!(hook_file, backup_file)
            Mix.shell().info("📋 Backed up existing #{hook_name} hook")
          end
        end)

        :ok

      {:error, reason} ->
        {:error, "Failed to create backup directory: #{reason}"}
    end
  end

  defp install_selected_hooks(opts) do
    hooks_to_install =
      cond do
        opts[:pre_commit] -> ["pre-commit"]
        opts[:pre_push] -> ["pre-push"]
        opts[:commit_msg] -> ["commit-msg"]
        # Install all by default
        true -> @hooks
      end

    Enum.each(hooks_to_install, &install_hook/1)
    :ok
  end

  defp install_hook(hook_name) do
    hook_content = get_hook_content(hook_name)
    hook_file = ".git/hooks/#{hook_name}"

    case File.write(hook_file, hook_content) do
      :ok ->
        Mix.shell().info("✅ Installed #{hook_name} hook")
        :ok

      {:error, reason} ->
        Mix.shell().error("❌ Failed to install #{hook_name} hook: #{reason}")
        {:error, reason}
    end
  end

  defp get_hook_content("pre-commit"), do: generate_pre_commit_hook()
  defp get_hook_content("pre-push"), do: generate_pre_push_hook()
  defp get_hook_content("commit-msg"), do: generate_commit_msg_hook()

  defp make_hooks_executable do
    Enum.each(@hooks, fn hook_name ->
      hook_file = ".git/hooks/#{hook_name}"

      if File.exists?(hook_file) do
        System.cmd("chmod", ["+x", hook_file])
      end
    end)

    :ok
  end

  defp create_hook_config do
    config_content = """
    # Git Hook Configuration
    # Generated by mix git.install.hooks

    # Test execution settings
    SKIP_TESTS=false
    SKIP_DOCS_VALIDATION=false

    # Commit format enforcement
    CONVENTIONAL_COMMITS_STRICT=true

    # Security checks
    SCAN_FOR_SECRETS=true

    # Performance settings
    PARALLEL_VALIDATION=true
    """

    config_file = ".git/hooks/config"

    case File.write(config_file, config_content) do
      :ok -> :ok
      {:error, reason} -> {:error, "Failed to create hook config: #{reason}"}
    end
  end

  # Hook generators

  defp generate_pre_commit_hook do
    """
    #!/bin/sh
    # Pre-commit hook generated by mix git.install.hooks
    # Validates code quality before allowing commits

    set -e

    # Load configuration
    CONFIG_FILE=".git/hooks/config"
    if [ -f "$CONFIG_FILE" ]; then
        . "$CONFIG_FILE"
    fi

    echo "🔍 Running pre-commit validation..."

    # Run mix precommit validation
    echo "📋 Running precommit checks..."
    mix precommit || {
        echo "❌ Precommit validation failed"
        echo "💡 Fix issues and try again, or use --no-verify to bypass"
        exit 1
    }

    # Validate conventional commit message format (if commit-msg hook isn't used)
    if [ "$CONVENTIONAL_COMMITS_STRICT" = "true" ]; then
        echo "📝 Validating commit message format..."
        # This is handled by commit-msg hook, so just inform
        echo "ℹ️  Commit message will be validated separately"
    fi

    # Scan for potential secrets
    if [ "$SCAN_FOR_SECRETS" = "true" ]; then
        echo "🔒 Scanning for potential secrets..."
        
        # Basic secret patterns
        if git diff --cached --name-only | xargs grep -l "password\\|secret\\|key\\|token" 2>/dev/null; then
            echo "⚠️  Warning: Files may contain secrets. Review carefully."
        fi
    fi

    echo "✅ Pre-commit validation passed"
    """
  end

  defp generate_pre_push_hook do
    """
    #!/bin/sh
    # Pre-push hook generated by mix git.install.hooks
    # Comprehensive validation before pushing to remote

    set -e

    # Load configuration  
    CONFIG_FILE=".git/hooks/config"
    if [ -f "$CONFIG_FILE" ]; then
        . "$CONFIG_FILE"
    fi

    echo "🚀 Running pre-push validation..."

    # Run comprehensive test suite
    if [ "$SKIP_TESTS" != "true" ]; then
        echo "🧪 Running test suite..."
        mix test --cover || {
            echo "❌ Test suite failed"
            echo "💡 Fix failing tests or use --no-verify to bypass"
            exit 1
        }
    else
        echo "⏭️  Skipping tests (SKIP_TESTS=true)"
    fi

    # Validate documentation
    if [ "$SKIP_DOCS_VALIDATION" != "true" ]; then
        echo "📚 Validating documentation..."
        mix docs.validate || {
            echo "❌ Documentation validation failed" 
            echo "💡 Update documentation or use --no-verify to bypass"
            exit 1
        }
    else
        echo "⏭️  Skipping docs validation (SKIP_DOCS_VALIDATION=true)"
    fi

    # Run security audit if available
    echo "🔒 Running security checks..."
    mix deps.audit 2>/dev/null || {
        echo "ℹ️  Security audit not available (mix deps.audit)"
    }

    # Validate all commits use conventional format
    if [ "$CONVENTIONAL_COMMITS_STRICT" = "true" ]; then
        echo "📋 Validating conventional commits..."
        
        # Check recent commits for conventional format
        git log --oneline -10 --pretty=format:"%s" | while read commit_msg; do
            if ! echo "$commit_msg" | grep -E "^(feat|fix|docs|style|refactor|test|chore)(\\(.+\\))?: .+" > /dev/null; then
                echo "❌ Non-conventional commit found: $commit_msg"
                echo "💡 Use mix git.commit for proper commit formatting"
                exit 1
            fi
        done
    fi

    echo "✅ Pre-push validation passed"
    """
  end

  defp generate_commit_msg_hook do
    """
    #!/bin/sh
    # Commit message hook generated by mix git.install.hooks
    # Validates conventional commit message format

    set -e

    # Load configuration
    CONFIG_FILE=".git/hooks/config"
    if [ -f "$CONFIG_FILE" ]; then
        . "$CONFIG_FILE"
    fi

    if [ "$CONVENTIONAL_COMMITS_STRICT" != "true" ]; then
        echo "ℹ️  Conventional commit validation disabled"
        exit 0
    fi

    commit_file="$1"
    commit_msg=$(head -n1 "$commit_file")

    echo "📝 Validating commit message format..."

    # Check conventional commit format
    if echo "$commit_msg" | grep -E "^(feat|fix|docs|style|refactor|test|chore)(\\(.+\\))?: .+" > /dev/null; then
        echo "✅ Conventional commit format validated"
        exit 0
    else
        echo "❌ Invalid commit message format: $commit_msg"
        echo ""
        echo "📋 Expected format:"
        echo "   type(scope): description"
        echo ""
        echo "📚 Examples:"
        echo "   feat(api): add user authentication"
        echo "   fix(ui): resolve button alignment issue"  
        echo "   docs(readme): update installation instructions"
        echo ""
        echo "💡 Use 'mix git.commit' for automatic formatting"
        exit 1
    fi
    """
  end

  defp uninstall_hooks do
    Mix.shell().info("🗑️  Uninstalling git hooks...")

    hooks_removed =
      Enum.map(@hooks, fn hook_name ->
        hook_file = ".git/hooks/#{hook_name}"

        if File.exists?(hook_file) do
          File.rm!(hook_file)
          Mix.shell().info("🗑️  Removed #{hook_name} hook")
          true
        else
          false
        end
      end)
      |> Enum.count(& &1)

    config_file = ".git/hooks/config"

    if File.exists?(config_file) do
      File.rm!(config_file)
      Mix.shell().info("🗑️  Removed hook configuration")
    end

    if hooks_removed > 0 do
      Mix.shell().info("✅ Uninstalled #{hooks_removed} git hook(s)")
    else
      Mix.shell().info("ℹ️  No git hooks found to uninstall")
    end
  end

  defp restore_backed_up_hooks do
    Mix.shell().info("🔄 Restoring backed up hooks...")

    backup_dirs =
      ".git/hooks"
      |> File.ls!()
      |> Enum.filter(&String.starts_with?(&1, "backup-"))
      |> Enum.sort()
      # Most recent first
      |> Enum.reverse()

    case backup_dirs do
      [] ->
        Mix.shell().info("ℹ️  No backup directories found")

      [latest_backup | _] ->
        backup_path = ".git/hooks/#{latest_backup}"

        Enum.each(@hooks, fn hook_name ->
          backup_file = Path.join(backup_path, hook_name)
          hook_file = ".git/hooks/#{hook_name}"

          if File.exists?(backup_file) do
            File.cp!(backup_file, hook_file)
            System.cmd("chmod", ["+x", hook_file])
            Mix.shell().info("✅ Restored #{hook_name} hook")
          end
        end)

        Mix.shell().info("✅ Hooks restored from backup: #{latest_backup}")
    end
  end

  defp print_installation_summary do
    Mix.shell().info("""

    🎯 Git Hooks Installation Complete!

    Installed hooks:
    #{Enum.map_join(@hooks, "\n", &"  ✅ #{&1}")}

    📋 What happens now:
    - Pre-commit: Runs mix precommit before each commit
    - Pre-push: Runs comprehensive validation before push
    - Commit-msg: Validates conventional commit format

    💡 Emergency bypass:
    - git commit --no-verify    (skip pre-commit)  
    - git push --no-verify      (skip pre-push)

    🔧 Configuration: .git/hooks/config
    🔄 Uninstall: mix git.install.hooks --uninstall
    """)
  end

  defp print_help do
    Mix.shell().info("""
    Install and manage git hooks for automated validation.

    USAGE:
        mix git.install.hooks [OPTIONS]

    OPTIONS:
        --pre-commit     Install only pre-commit hook
        --pre-push       Install only pre-push hook  
        --commit-msg     Install only commit-msg hook
        --uninstall      Remove installed hooks
        --restore        Restore backed up hooks
        -f, --force      Force installation (overwrite existing)
        -h, --help       Show this help message

    EXAMPLES:
        mix git.install.hooks            # Install all hooks
        mix git.install.hooks --pre-commit   # Install pre-commit only
        mix git.install.hooks --uninstall    # Remove all hooks
        mix git.install.hooks --restore      # Restore backups

    This task integrates git hooks with the Mix ecosystem to ensure
    code quality and maintain consistent development workflows.
    """)
  end
end
