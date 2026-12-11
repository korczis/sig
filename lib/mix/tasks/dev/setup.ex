defmodule Mix.Tasks.Dev.Setup do
  import Bitwise

  @moduledoc """
  Complete development environment setup for the Sig project.

  This task performs comprehensive development environment setup including:
  - Git hooks installation and configuration
  - Editor configuration for format-on-save
  - Development dependencies verification
  - Pre-commit validation setup
  - Environment variable configuration
  - Database setup and migration

  ## Usage

      mix dev.setup                       # Complete setup with all components
      mix dev.setup --skip-hooks          # Skip Git hooks installation
      mix dev.setup --skip-editor         # Skip editor configuration
      mix dev.setup --skip-db             # Skip database setup
      mix dev.setup --verbose             # Detailed output with progress

  ## Options

      --skip-hooks       Skip Git hooks installation
      --skip-editor      Skip editor configuration setup
      --skip-db          Skip database setup and migration
      --skip-deps        Skip dependency installation
      --verbose, -v      Enable verbose output with detailed progress
      --force            Force reinstallation of existing configurations
      --check            Check setup status without making changes

  ## Examples

      mix dev.setup
      mix dev.setup --verbose --force
      mix dev.setup --skip-db --skip-hooks
      mix dev.setup --check

  ## Setup Components

  ### Git Hooks
  - Pre-commit hook with comprehensive validation
  - Pre-push hook with test execution
  - Commit message validation for conventional commits
  - Automatic code formatting on commit

  ### Editor Configuration
  - VSCode settings for Elixir development
  - Format-on-save configuration
  - Extension recommendations
  - Debug configurations

  ### Database Setup
  - PostgreSQL connection validation
  - Database creation and migration
  - Test database setup
  - Sample data loading (optional)

  ### Development Dependencies
  - Mix dependency installation
  - Node.js dependencies for assets
  - Development tool verification
  - Path and environment validation

  ## Integration

  This task integrates with:
  - Git hooks system for automated quality checks
  - CI/CD pipeline for consistent environments
  - Editor tooling for enhanced productivity
  - Database migration system
  """

  use Mix.Task

  @shortdoc "Complete development environment setup"

  @switches [
    skip_hooks: :boolean,
    skip_editor: :boolean,
    skip_db: :boolean,
    skip_deps: :boolean,
    verbose: :boolean,
    force: :boolean,
    check: :boolean
  ]

  @aliases [
    v: :verbose,
    f: :force,
    c: :check
  ]

  def run(args) do
    {opts, _args, _} = OptionParser.parse(args, switches: @switches, aliases: @aliases)

    config = build_setup_config(opts)

    if config.check do
      check_setup_status(config)
    else
      perform_development_setup(config)
    end
  end

  defp build_setup_config(opts) do
    %{
      skip_hooks: opts[:skip_hooks] || false,
      skip_editor: opts[:skip_editor] || false,
      skip_db: opts[:skip_db] || false,
      skip_deps: opts[:skip_deps] || false,
      verbose: opts[:verbose] || false,
      force: opts[:force] || false,
      check: opts[:check] || false
    }
  end

  defp check_setup_status(config) do
    Mix.shell().info("🔍 Checking development environment setup status...")

    checks = [
      {"Git Hooks", &check_git_hooks_status/0},
      {"Editor Configuration", &check_editor_config_status/0},
      {"Database", &check_database_status/0},
      {"Dependencies", &check_dependencies_status/0},
      {"Environment Variables", &check_environment_status/0}
    ]

    results =
      Enum.map(checks, fn {name, check_fn} ->
        result = check_fn.()
        {name, result}
      end)

    Mix.shell().info("")
    Mix.shell().info("📊 Development Environment Status")
    Mix.shell().info(String.duplicate("=", 50))

    Enum.each(results, fn {name, result} ->
      status_icon = if result.configured, do: "✅", else: "❌"
      Mix.shell().info("#{status_icon} #{name}: #{result.message}")

      if config.verbose and Map.has_key?(result, :details) do
        Enum.each(result.details, fn detail ->
          Mix.shell().info("    - #{detail}")
        end)
      end
    end)

    all_configured = Enum.all?(results, fn {_name, result} -> result.configured end)

    if all_configured do
      Mix.shell().info("\n✅ Development environment is fully configured")
    else
      Mix.shell().info("\n⚠️  Run 'mix dev.setup' to complete the setup")
    end
  end

  defp perform_development_setup(config) do
    Mix.shell().info("🚀 Setting up development environment for Sig project...")

    if config.verbose do
      Mix.shell().info("Setup configuration:")
      Mix.shell().info("  Skip hooks: #{config.skip_hooks}")
      Mix.shell().info("  Skip editor: #{config.skip_editor}")
      Mix.shell().info("  Skip database: #{config.skip_db}")
      Mix.shell().info("  Skip dependencies: #{config.skip_deps}")
      Mix.shell().info("  Force reinstall: #{config.force}")
    end

    setup_steps = build_setup_steps(config)

    Enum.each(setup_steps, fn {step_name, step_fn} ->
      Mix.shell().info("📋 #{step_name}...")

      try do
        step_fn.(config)
        Mix.shell().info("   ✅ #{step_name} completed")
      rescue
        e ->
          Mix.shell().error("   ❌ #{step_name} failed: #{Exception.message(e)}")

          if config.verbose do
            Mix.shell().error("     #{inspect(e)}")
          end
      end
    end)

    Mix.shell().info("")
    Mix.shell().info("🎉 Development environment setup completed!")
    Mix.shell().info("")
    Mix.shell().info("Next steps:")
    Mix.shell().info("  1. Run 'mix test' to verify everything works")
    Mix.shell().info("  2. Run 'mix precommit' to test quality checks")
    Mix.shell().info("  3. Start developing with 'mix phx.server'")
  end

  defp build_setup_steps(config) do
    steps = [
      {"Validating Environment", &validate_environment/1},
      {"Creating Development Configuration", &create_dev_config/1}
    ]

    steps =
      if not config.skip_deps do
        [{"Installing Dependencies", &setup_dependencies/1} | steps]
      else
        steps
      end

    steps =
      if not config.skip_db do
        [{"Setting up Database", &setup_database/1} | steps]
      else
        steps
      end

    steps =
      if not config.skip_hooks do
        [{"Installing Git Hooks", &setup_git_hooks/1} | steps]
      else
        steps
      end

    steps =
      if not config.skip_editor do
        [{"Configuring Editor", &setup_editor_config/1} | steps]
      else
        steps
      end

    Enum.reverse(steps)
  end

  # Setup step implementations

  defp setup_dependencies(config) do
    if config.verbose do
      Mix.shell().info("   Installing Elixir dependencies...")
    end

    System.cmd("mix", ["deps.get"],
      into: if(config.verbose, do: IO.stream(:stdio, :line), else: "")
    )

    if config.verbose do
      Mix.shell().info("   Compiling dependencies...")
    end

    System.cmd("mix", ["deps.compile"],
      into: if(config.verbose, do: IO.stream(:stdio, :line), else: "")
    )

    # Install Node.js dependencies for assets if package.json exists
    if File.exists?("assets/package.json") do
      if config.verbose do
        Mix.shell().info("   Installing Node.js dependencies...")
      end

      System.cmd("npm", ["install"],
        cd: "assets",
        into: if(config.verbose, do: IO.stream(:stdio, :line), else: "")
      )
    end
  end

  defp setup_database(config) do
    # Check if PostgreSQL is available
    case System.cmd("pg_isready", [], stderr_to_stdout: true) do
      {_, 0} ->
        if config.verbose do
          Mix.shell().info("   PostgreSQL is running")
        end

      {output, _} ->
        Mix.shell().error("   PostgreSQL not available: #{String.trim(output)}")
        Mix.shell().info("   Please start PostgreSQL and run setup again")
        {:error, "PostgreSQL not available"}
    end

    # Setup database
    if config.verbose do
      Mix.shell().info("   Creating development database...")
    end

    System.cmd("mix", ["ecto.create"],
      into: if(config.verbose, do: IO.stream(:stdio, :line), else: "")
    )

    if config.verbose do
      Mix.shell().info("   Running database migrations...")
    end

    System.cmd("mix", ["ecto.migrate"],
      into: if(config.verbose, do: IO.stream(:stdio, :line), else: "")
    )

    # Setup test database
    if config.verbose do
      Mix.shell().info("   Setting up test database...")
    end

    System.cmd("mix", ["ecto.create"],
      env: [{"MIX_ENV", "test"}],
      into: if(config.verbose, do: IO.stream(:stdio, :line), else: "")
    )

    System.cmd("mix", ["ecto.migrate"],
      env: [{"MIX_ENV", "test"}],
      into: if(config.verbose, do: IO.stream(:stdio, :line), else: "")
    )
  end

  defp setup_git_hooks(config) do
    hooks_script = "./scripts/install-precommit-hooks.sh"

    if File.exists?(hooks_script) do
      if config.verbose do
        Mix.shell().info("   Installing pre-commit hooks...")
      end

      System.cmd("bash", [hooks_script],
        into: if(config.verbose, do: IO.stream(:stdio, :line), else: "")
      )
    else
      # Fallback: create basic pre-commit hook
      create_basic_git_hooks(config)
    end
  end

  defp create_basic_git_hooks(config) do
    git_hooks_dir = ".git/hooks"

    unless File.exists?(git_hooks_dir) do
      Mix.shell().info("   Git hooks directory not found - initializing git repository")
      System.cmd("git", ["init"])
    end

    pre_commit_content = """
    #!/bin/sh
    # Pre-commit hook for Sig project

    echo "🔍 Running pre-commit validation..."

    # Run precommit task
    if ! mix precommit; then
        echo "❌ Pre-commit validation failed"
        echo "Fix the issues above before committing"
        exit 1
    fi

    echo "✅ Pre-commit validation passed"
    exit 0
    """

    pre_commit_path = Path.join(git_hooks_dir, "pre-commit")
    File.write!(pre_commit_path, pre_commit_content)
    System.cmd("chmod", ["+x", pre_commit_path])

    if config.verbose do
      Mix.shell().info("   Created basic pre-commit hook")
    end
  end

  defp setup_editor_config(config) do
    # Create .vscode directory and settings if it doesn't exist
    vscode_dir = ".vscode"
    File.mkdir_p!(vscode_dir)

    # VSCode settings
    vscode_settings = %{
      "elixirLS.formatOnSave" => true,
      "elixirLS.enableTestLenses" => true,
      "elixirLS.fetchDeps" => true,
      "elixirLS.dialyzerEnabled" => true,
      "editor.formatOnSave" => true,
      "editor.codeActionsOnSave" => %{
        "source.fixAll" => true
      },
      "files.associations" => %{
        "*.heex" => "phoenix-heex"
      }
    }

    settings_path = Path.join(vscode_dir, "settings.json")

    if config.force or not File.exists?(settings_path) do
      File.write!(settings_path, Jason.encode!(vscode_settings, pretty: true))

      if config.verbose do
        Mix.shell().info("   Created VSCode settings")
      end
    else
      if config.verbose do
        Mix.shell().info("   VSCode settings already exist (use --force to overwrite)")
      end
    end

    # VSCode extensions recommendations
    extensions = %{
      "recommendations" => [
        "jakebecker.elixir-ls",
        "phoenixframework.phoenix",
        "bradlc.vscode-tailwindcss",
        "ms-vscode.vscode-json",
        "yzhang.markdown-all-in-one",
        "davidanson.vscode-markdownlint"
      ]
    }

    extensions_path = Path.join(vscode_dir, "extensions.json")

    if config.force or not File.exists?(extensions_path) do
      File.write!(extensions_path, Jason.encode!(extensions, pretty: true))

      if config.verbose do
        Mix.shell().info("   Created VSCode extension recommendations")
      end
    end

    # Create .editorconfig if it doesn't exist
    editorconfig_content = """
    root = true

    [*]
    charset = utf-8
    end_of_line = lf
    indent_style = space
    indent_size = 2
    insert_final_newline = true
    trim_trailing_whitespace = true

    [*.md]
    trim_trailing_whitespace = false

    [*.{ex,exs}]
    indent_size = 2

    [*.{js,ts,jsx,tsx}]
    indent_size = 2

    [*.{html,heex,eex}]
    indent_size = 2
    """

    editorconfig_path = ".editorconfig"

    if config.force or not File.exists?(editorconfig_path) do
      File.write!(editorconfig_path, editorconfig_content)

      if config.verbose do
        Mix.shell().info("   Created .editorconfig")
      end
    end
  end

  defp validate_environment(_config) do
    # Check required tools
    required_tools = [
      {"elixir", "Elixir"},
      {"mix", "Mix build tool"},
      {"node", "Node.js"},
      {"npm", "Node Package Manager"},
      {"git", "Git version control"},
      {"psql", "PostgreSQL client"}
    ]

    missing_tools =
      Enum.filter(required_tools, fn {tool, _name} ->
        case System.find_executable(tool) do
          nil -> true
          _ -> false
        end
      end)

    unless Enum.empty?(missing_tools) do
      Mix.shell().error("   Missing required tools:")

      Enum.each(missing_tools, fn {_tool, name} ->
        Mix.shell().error("     - #{name}")
      end)

      Mix.shell().error("   Please install missing tools and run setup again")
    end
  end

  defp create_dev_config(config) do
    # Create .envrc.local if it doesn't exist
    envrc_local = ".envrc.local"

    unless File.exists?(envrc_local) do
      if File.exists?(".envrc.example") do
        File.cp!(".envrc.example", envrc_local)

        if config.verbose do
          Mix.shell().info("   Created .envrc.local from example")
        end
      else
        # Create basic .envrc.local
        envrc_content = """
        # Local environment variables for development
        # This file is gitignored and safe for secrets

        export MIX_ENV=dev
        export DATABASE_URL="ecto://postgres:postgres@localhost/sig_dev"

        # Add your local environment variables here
        # export ANTHROPIC_API_KEY="..."  (better: read it from the macOS Keychain)
        """

        File.write!(envrc_local, envrc_content)

        if config.verbose do
          Mix.shell().info("   Created basic .envrc.local")
        end
      end
    else
      if config.verbose do
        Mix.shell().info("   .envrc.local already exists")
      end
    end
  end

  # Status check implementations

  defp check_git_hooks_status do
    pre_commit_hook = ".git/hooks/pre-commit"

    configured =
      File.exists?(pre_commit_hook) and File.stat!(pre_commit_hook).mode |> band(0o111) != 0

    message =
      if configured do
        "Git hooks are installed and executable"
      else
        "Git hooks are not installed"
      end

    %{configured: configured, message: message}
  end

  defp check_editor_config_status do
    vscode_settings = File.exists?(".vscode/settings.json")
    editorconfig = File.exists?(".editorconfig")

    configured = vscode_settings or editorconfig

    details = []
    details = if vscode_settings, do: ["VSCode settings configured" | details], else: details
    details = if editorconfig, do: [".editorconfig present" | details], else: details

    message =
      if configured do
        "Editor configuration is present"
      else
        "No editor configuration found"
      end

    %{configured: configured, message: message, details: details}
  end

  defp check_database_status do
    case System.cmd(
           "psql",
           ["-h", "localhost", "-U", "postgres", "-d", "sig_dev", "-c", "SELECT 1;"],
           stderr_to_stdout: true
         ) do
      {_, 0} ->
        %{configured: true, message: "Database is accessible"}

      {output, _} ->
        %{
          configured: false,
          message: "Database connection failed",
          details: [String.trim(output)]
        }
    end
  rescue
    _e ->
      %{configured: false, message: "PostgreSQL client not available"}
  end

  defp check_dependencies_status do
    deps_installed = File.exists?("deps") and not Enum.empty?(File.ls!("deps"))

    node_deps =
      if File.exists?("assets/package.json") do
        File.exists?("assets/node_modules")
      else
        # Not needed if no package.json
        true
      end

    configured = deps_installed and node_deps

    details = []

    details =
      if deps_installed,
        do: ["Elixir dependencies installed" | details],
        else: ["Elixir dependencies missing" | details]

    details =
      if node_deps,
        do: ["Node.js dependencies installed" | details],
        else: ["Node.js dependencies missing" | details]

    message =
      if configured do
        "All dependencies are installed"
      else
        "Some dependencies are missing"
      end

    %{configured: configured, message: message, details: details}
  end

  defp check_environment_status do
    envrc_local = File.exists?(".envrc.local")

    message =
      if envrc_local do
        "Local environment configuration present"
      else
        "No local environment configuration"
      end

    %{configured: envrc_local, message: message}
  end
end
