defmodule Mix.Tasks.Naming.Validate do
  @moduledoc """
  File naming convention validation and enforcement.

  This module provides comprehensive file naming validation following the
  project's established conventions as defined in .editorconfig and AGENTS.md.

  ## Available Tasks

  - `mix naming.validate` - Validate all file names in the project
  - `mix naming.validate --fix` - Attempt to fix naming violations automatically

  ## Enforced Naming Conventions

  ### Elixir Files (.ex)
  - Module files: Must match module name in snake_case
  - Phoenix controllers: `controller_name_controller.ex`
  - Phoenix views: `view_name_view.ex`
  - Phoenix live views: `live_view_name_live.ex`
  - Mix tasks: `task_name.ex` in `lib/mix/tasks/`
  - Genservers: `server_name.ex`
  - Schemas: `schema_name.ex`

  ### Elixir Scripts (.exs)
  - Test files: `module_name_test.exs`
  - Config files: `config.exs`, `dev.exs`, `prod.exs`, etc.
  - Scripts: `snake_case.exs` (seeds.exs, aliases.exs)

  ### Templates (.heex, .eex)
  - HEEx templates: `template_name.html.heex`
  - LiveView templates: `live_view_name.html.heex`
  - Email templates: `email_name.html.eex`, `email_name.text.eex`
  - Layouts: `layout_name.html.heex`

  ### Documentation (.md)
  - Root level: SCREAMING_SNAKE_CASE (README.md, CHANGELOG.md, AGENTS.md)
  - Nested docs: kebab-case (user-guide.md, api-reference.md)
  - ADRs: `adr-NNNN-short-description.md`
  - Garden docs: `project-name.md`, `capability-overview.md`

  ### Assets
  - JavaScript: kebab-case (app.js, user-dashboard.js)
  - CSS/SCSS: kebab-case (app.css, main-layout.scss)
  - Images: kebab-case (logo-dark.png, user-avatar.svg)

  ### Configuration Files
  - Dot files: kebab-case (.node-version, .env.example)
  - Tool configs: Follow tool convention (.credo.exs, .formatter.exs)
  - Docker: Dockerfile, Dockerfile.dev, Dockerfile.prod

  ### Directories
  - Elixir contexts: snake_case (user_management/, email_service/)
  - Phoenix web: snake_case (controllers/, views/, live/)
  - Assets: kebab-case (css/, js/, images/)
  - Documentation: kebab-case (docs/guides/, docs/adrs/)

  ## Examples

      # Validate all files
      mix naming.validate

      # Validate with auto-fix attempt
      mix naming.validate --fix

      # Generate compliance report
      mix naming.report

      # Check specific file
      mix naming.check lib/my_app/user_controller.ex

      # Validate only staged files (pre-commit)
      mix naming.validate --staged-only

  ## Architecture Decision Record Compliance

  This module implements requirements from:
  - ADR-0001: Core System Instructions (reproducible artifacts, idempotent)
  - ADR-0002: Project Instructions & Workflow (alpine methodology)
  - ADR-0008: Garden Read-Only Legacy Integration (documentation standards)

  ## Integration with Quality Pipeline

  This task is automatically integrated into:
  - `mix precommit` - Pre-commit validation pipeline
  - CI/CD pipeline - Automated validation on merge requests
  - Documentation validation - Cross-referenced with docs standards
  - Git hooks - Automatic validation on commit

  ## Error Handling and Reporting

  The validation provides detailed error reporting including:
  - Exact file path and violation type
  - Expected naming convention
  - Suggested corrections
  - Automatic fix capabilities where possible
  - Compliance percentage and summary statistics

  ## Performance Optimization

  - File system traversal with configurable exclusions
  - Git integration for staged-only validation
  - Parallel processing for large projects
  - Caching for repeated validations
  - Incremental validation support
  """

  @behaviour Mix.Tasks.Validate.Behavior
  use Mix.Task
  alias Mix.Tasks.Validate.Runner

  @shortdoc "Validate and enforce file naming conventions"

  # File naming patterns
  @elixir_module_pattern ~r/^[a-z][a-z0-9_]*$/
  @elixir_script_pattern ~r/^[a-z][a-z0-9_]*$/
  # Mix's own convention names a task file after the task: adr.validate.ex, osint.generate_providers.ex
  @mix_task_pattern ~r/^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)*$/
  # Ecto names a migration with its UTC timestamp: 20250913000001_create_osint_tables.exs
  @migration_pattern ~r/^\d{14}_[a-z][a-z0-9_]*$/
  # A model tag keeps its version: qwen2.5
  @versioned_dir_pattern ~r/^[a-z][a-z0-9\-]*\d(\.\d+)+$/
  @test_file_pattern ~r/^[a-z][a-z0-9_]*_test$/

  @markdown_root_pattern ~r/^[A-Z][A-Z0-9_]*$/
  @markdown_nested_pattern ~r/^[a-z][a-z0-9\-]*$/
  @adr_pattern ~r/^adr-\d{4}-[a-z][a-z0-9\-]*$/
  @javascript_pattern ~r/^[a-z][a-z0-9\-]*$/
  @css_pattern ~r/^[a-z][a-z0-9\-]*$/
  # docker-compose.meilisearch.yml, prismatic-sig.profile.json: dot-separated qualifiers
  @config_pattern ~r/^[a-z][a-z0-9_\-]*(\.[a-z][a-z0-9_\-]*)*$/
  @shell_script_pattern ~r/^[a-z][a-z0-9\-]*$/

  # Directory patterns
  @elixir_dir_pattern ~r/^[a-z][a-z0-9_]*$/
  @asset_dir_pattern ~r/^[a-z][a-z0-9\-]*$/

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
    ".expert",
    # Majordomus owns the .ai/ layer and its names (rule.v1.md, NNNN-slug.md)
    ".ai",
    # Yarn's install of the asset packages (assets/package.json)
    "assets/node_modules"
  ]

  @impl Mix.Tasks.Validate.Behavior
  def validate(options \\ []) do
    files =
      if options[:staged_only] do
        get_staged_files()
      else
        get_all_files()
      end

    violations = validate_files(files, options)

    if Enum.empty?(violations) do
      {:ok,
       %{
         status: :pass,
         violations: [],
         summary: %{total: length(files), passed: length(files), failed: 0},
         metadata: %{validation_type: :naming, files_checked: length(files)}
       }}
    else
      {:ok,
       %{
         status: :fail,
         violations: violations,
         summary: %{
           total: length(files),
           passed: length(files) - length(violations),
           failed: length(violations)
         },
         metadata: %{validation_type: :naming, files_checked: length(files)}
       }}
    end
  end

  @impl Mix.Tasks.Validate.Behavior
  def validation_type, do: :naming

  @impl Mix.Tasks.Validate.Behavior
  def supports_format?(format), do: format in [:console, :json, :junit]

  @impl Mix.Tasks.Validate.Behavior
  def metadata do
    %{
      description: "File naming convention validation",
      priority: :high,
      dependencies: [],
      category: :structure
    }
  end

  @impl Mix.Task
  def run(args) do
    case Runner.execute(__MODULE__, args) do
      {:ok, result} -> {:ok, result}
      {:error, _} -> Mix.raise("naming.validate: file names break the naming conventions")
    end
  end

  # Legacy support method for direct execution
  def validate_naming(options, _paths) do
    case validate(options) do
      {:ok, %{status: :pass}} ->
        :ok

      {:ok, %{status: :fail, violations: violations}} ->
        report_violations(violations, options)
        System.halt(1)
    end
  end

  # In a git checkout the files judged are the ones that can be committed: tracked, or
  # untracked and not ignored. Generated output (ExDoc's priv/static/docs/api, digests,
  # coverage) is git-ignored and names itself by its tool's conventions. Outside a checkout
  # every file under the current directory is judged.
  defp get_all_files do
    candidate_files()
    |> Enum.filter(&File.regular?/1)
    |> Enum.reject(&excluded_path?/1)
    |> Enum.sort()
  end

  defp candidate_files do
    git_args = ["ls-files", "--cached", "--others", "--exclude-standard", "-z"]

    case System.cmd("git", git_args, stderr_to_stdout: true) do
      {output, 0} -> String.split(output, <<0>>, trim: true)
      {_output, _code} -> Path.wildcard("**/*", match_dot: true)
    end
  end

  defp get_staged_files do
    case System.cmd("git", ["diff", "--cached", "--name-only", "--diff-filter=ACM"]) do
      {output, 0} ->
        output
        |> String.trim()
        |> String.split("\n", trim: true)
        |> Enum.filter(&File.exists?/1)
        |> Enum.reject(&excluded_path?/1)

      {_output, _code} ->
        Mix.shell().error("⚠️ Could not get staged files, falling back to all files")
        get_all_files()
    end
  end

  defp excluded_path?(path) do
    Enum.any?(@excluded_paths, fn excluded ->
      String.starts_with?(path, excluded <> "/") or path == excluded
    end)
  end

  defp validate_files(files, options) do
    files
    |> Task.async_stream(&validate_single_file/1, timeout: :infinity)
    |> Enum.map(fn {:ok, result} -> result end)
    |> Enum.filter(& &1)
    |> List.flatten()
    |> tap(fn violations ->
      if options[:verbose] == true and not Enum.empty?(violations) do
        Mix.shell().info("Found #{length(violations)} violations during validation")
      end
    end)
  end

  defp validate_single_file(file_path) do
    violations = []

    # Validate file name
    violations = violations ++ validate_file_name(file_path)

    # Validate directory structure
    violations = violations ++ validate_directory_structure(file_path)

    # Return violations with file path context
    Enum.map(violations, fn violation ->
      Map.put(violation, :file_path, file_path)
    end)
  end

  defp validate_file_name(file_path) do
    file_name = Path.basename(file_path)
    dir_path = Path.dirname(file_path)
    extension = Path.extname(file_path)

    case {extension, dir_path, file_name} do
      # Dotfiles are config files regardless of extension
      {_, _, name} when binary_part(name, 0, 1) == "." ->
        validate_config_name(name)

      # Elixir module files
      {".ex", _, name} ->
        validate_elixir_module_name(name, file_path)

      # Elixir script files (but not dotfiles)
      {".exs", _, name} ->
        validate_elixir_script_name(name, file_path)

      # HEEx templates
      {".heex", _, name} ->
        validate_heex_template_name(name)

      # EEx templates
      {".eex", _, name} ->
        validate_eex_template_name(name)

      # Markdown files
      {".md", dir_path, name} ->
        if String.contains?(dir_path, "templates") do
          validate_template_name(name)
        else
          validate_markdown_name(name, dir_path)
        end

      # JavaScript files
      {".js", _, name} ->
        validate_javascript_name(name)

      # CSS/SCSS files
      {ext, _, name} when ext in [".css", ".scss"] ->
        validate_css_name(name)

      # Configuration files
      {ext, dir_path, name} when ext in [".yml", ".yaml", ".json", ".toml", ".env"] ->
        if String.contains?(dir_path, "templates") do
          validate_template_name(name)
        else
          validate_config_name(name)
        end

      # Shell scripts
      {".sh", _, name} ->
        validate_shell_script_name(name)

      # Special cases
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
      # Mix tasks have special naming rules
      String.contains?(file_path, "lib/mix/tasks/") ->
        validate_pattern(
          base_name,
          @mix_task_pattern,
          "mix_task",
          "Mix task files should use snake_case, dot-separated by task (e.g., my_task.ex, adr.validate.ex)"
        )

      # Test files
      String.ends_with?(base_name, "_test") ->
        validate_pattern(
          base_name,
          @test_file_pattern,
          "test_file",
          "Test files should use snake_case with _test suffix (e.g., my_module_test.exs)"
        )

      # Regular module files
      true ->
        validate_pattern(
          base_name,
          @elixir_module_pattern,
          "elixir_module",
          "Elixir module files should use snake_case (e.g., my_module.ex)"
        )
    end
  end

  defp validate_elixir_script_name(file_name, file_path) do
    base_name = Path.rootname(file_name)

    cond do
      String.contains?(file_path, "priv/repo/migrations/") ->
        validate_pattern(
          base_name,
          @migration_pattern,
          "migration",
          "Migrations should be named TIMESTAMP_snake_case (mix ecto.gen.migration)"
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
        "HEEx template files should use snake_case (e.g., user_form.html.heex)"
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
    # Allow standard EEx extensions and markdown templates
    if Regex.match?(~r/\.(html|text|md)\.eex$/, file_name) do
      base_name = Regex.replace(~r/\.(html|text|md)\.eex$/, file_name, "")

      validate_pattern(
        base_name,
        @elixir_script_pattern,
        "eex_template",
        "EEx template files should use snake_case"
      )
    else
      [
        %{
          type: "invalid_eex_extension",
          expected: "*.{html,text,md}.eex",
          actual: file_name,
          message: "EEx templates must use .html.eex, .text.eex, or .md.eex extension"
        }
      ]
    end
  end

  defp validate_markdown_name(file_name, dir_path) do
    base_name = Path.rootname(file_name)

    cond do
      # ADR files - allow adr-0000 as template
      String.contains?(dir_path, "adrs") ->
        if base_name == "adr-0000" do
          []
        else
          validate_pattern(
            base_name,
            @adr_pattern,
            "adr_document",
            "ADR files should use format: adr-NNNN-short-description.md"
          )
        end

      # Root level markdown files
      dir_path == "." ->
        validate_pattern(
          base_name,
          @markdown_root_pattern,
          "root_markdown",
          "Root markdown files should use SCREAMING_SNAKE_CASE (e.g., README.md)"
        )

      # Nested markdown: kebab-case for collection items, SCREAMING_SNAKE_CASE for a standalone
      # document (README, AGENTS, API_DOCUMENTATION), and the names tools require
      true ->
        cond do
          Regex.match?(@markdown_root_pattern, base_name) ->
            []

          # GitHub reads pull_request_template.md; a section index is _index.md
          base_name in ["pull_request_template", "_index"] ->
            []

          # Version files like "0.2.0" are valid
          Regex.match?(~r/^\d+\.\d+\.\d+$/, base_name) ->
            []

          # ADR-0000 is a special template file
          base_name == "adr-0000" ->
            []

          # Prompt files can use snake_case (common pattern in AI/ML)
          String.contains?(dir_path, "prompts/") ->
            if Regex.match?(~r/^[a-z][a-z0-9_]*$/, base_name) do
              []
            else
              validate_pattern(
                base_name,
                @markdown_nested_pattern,
                "nested_markdown",
                "Prompt files should use snake_case or kebab-case"
              )
            end

          # Regular nested markdown files should use kebab-case
          true ->
            validate_pattern(
              base_name,
              @markdown_nested_pattern,
              "nested_markdown",
              "Nested markdown files should use kebab-case (e.g., user-guide.md)"
            )
        end
    end
  end

  defp validate_javascript_name(file_name) do
    base_name = Path.rootname(file_name)

    validate_pattern(
      base_name,
      @javascript_pattern,
      "javascript",
      "JavaScript files should use kebab-case (e.g., user-dashboard.js)"
    )
  end

  defp validate_css_name(file_name) do
    base_name = Path.rootname(file_name)

    validate_pattern(
      base_name,
      @css_pattern,
      "css",
      "CSS/SCSS files should use kebab-case (e.g., main-layout.scss)"
    )
  end

  defp validate_config_name(file_name) do
    base_name = Path.rootname(file_name)

    # Special cases for common config files and dotfiles
    common_configs = [
      # Cargo requires the name Cargo.toml
      "Cargo",
      "mix",
      "config",
      "dev",
      "prod",
      "test",
      "runtime",
      "docker-compose",
      "package",
      "tsconfig",
      "webpack",
      "babel",
      "base",
      "build",
      "deploy",
      "notify",
      "security",
      "validate",
      "keymap",
      "settings",
      "tasks"
    ]

    cond do
      # Allow all dotfiles
      String.starts_with?(file_name, ".") ->
        []

      # Allow common config files
      base_name in common_configs ->
        []

      # Allow schema files to use kebab-case with dots
      String.contains?(base_name, ".schema") ->
        []

      # Regular config files should use snake_case or kebab-case
      true ->
        validate_pattern(
          base_name,
          @config_pattern,
          "config",
          "Configuration files should use snake_case or kebab-case"
        )
    end
  end

  defp validate_template_name(file_name) do
    base_name = Path.rootname(file_name)

    # Template files can use SCREAMING_SNAKE_CASE
    if String.match?(base_name, ~r/^[A-Z][A-Z0-9_]*$/) do
      []
    else
      validate_pattern(
        base_name,
        @config_pattern,
        "template",
        "Template files should use SCREAMING_SNAKE_CASE or kebab-case"
      )
    end
  end

  defp validate_shell_script_name(file_name) do
    base_name = Path.rootname(file_name)

    # Allow both kebab-case and snake_case for shell scripts
    if Regex.match?(~r/^[a-z][a-z0-9\-_]*$/, base_name) do
      []
    else
      validate_pattern(
        base_name,
        @shell_script_pattern,
        "shell_script",
        "Shell script files should use kebab-case or snake_case (e.g., setup-env.sh or check_db.sh)"
      )
    end
  end

  defp validate_directory_structure(file_path) do
    # Extract directory components
    dir_path = Path.dirname(file_path)

    if dir_path == "." do
      []
    else
      dir_components = Path.split(dir_path)
      validate_directory_components(dir_components, file_path)
    end
  end

  defp validate_directory_components(components, file_path) do
    components
    |> Enum.with_index()
    |> Enum.flat_map(fn {component, index} ->
      validate_directory_component(component, index, file_path)
    end)
  end

  defp validate_directory_component(component, _index, _file_path) do
    cond do
      # Skip common allowed directories
      component in [
        "lib",
        "test",
        "priv",
        "config",
        "assets",
        "docs",
        "scripts",
        "deps",
        "_build",
        ".git",
        "web",
        "controllers",
        "views",
        "live",
        "templates",
        "layouts",
        "components",
        "css",
        "js",
        "images",
        "fonts",
        "mix",
        "tasks",
        "repo",
        "migrations",
        "seeds",
        "channels",
        "presence",
        "plugs",
        "gettext",
        "mailer",
        "inspectionProfiles",
        "LC_MESSAGES",
        "node_modules"
      ] ->
        []

      # Skip dotfiles and special directories
      String.starts_with?(component, ".") ->
        []

      # Skip numeric directories (common in migrations, etc.)
      Regex.match?(~r/^\d+$/, component) ->
        []

      # Validate Elixir-related directories (contexts, etc.)
      String.contains?(component, "_") ->
        if Regex.match?(@elixir_dir_pattern, component) do
          []
        else
          [
            %{
              type: "invalid_elixir_directory",
              expected: "snake_case",
              actual: component,
              message: "Elixir directories should use snake_case"
            }
          ]
        end

      # Validate asset-related directories
      String.contains?(component, "-") ->
        if Regex.match?(@asset_dir_pattern, component) do
          []
        else
          [
            %{
              type: "invalid_asset_directory",
              expected: "kebab-case",
              actual: component,
              message: "Asset directories should use kebab-case"
            }
          ]
        end

      # Default validation
      true ->
        if Regex.match?(@elixir_dir_pattern, component) or
             Regex.match?(@asset_dir_pattern, component) or
             Regex.match?(@versioned_dir_pattern, component) do
          []
        else
          [
            %{
              type: "invalid_directory_name",
              expected: "snake_case or kebab-case",
              actual: component,
              message: "Directory names should use snake_case or kebab-case"
            }
          ]
        end
    end
  end

  defp validate_pattern(name, pattern, type, message) do
    if Regex.match?(pattern, name) do
      []
    else
      [%{type: type, expected: "pattern match", actual: name, message: message}]
    end
  end

  defp report_violations(violations, options) do
    if options[:format] == "json" do
      output_json_violations(violations, options)
    else
      output_console_violations(violations, options)
    end
  end

  defp output_console_violations(violations, options) do
    Mix.shell().error("\n❌ File naming violations found:")
    Mix.shell().error(String.duplicate("=", 50))

    violations
    |> Enum.group_by(& &1.file_path)
    |> Enum.each(fn {file_path, file_violations} ->
      Mix.shell().error("\n📁 #{file_path}")

      Enum.each(file_violations, fn violation ->
        Mix.shell().error("  ❌ #{violation.message}")

        if options[:verbose] do
          Mix.shell().error("     Type: #{violation.type}")
          Mix.shell().error("     Expected: #{violation.expected}")
          Mix.shell().error("     Actual: #{violation.actual}")
        end
      end)
    end)

    Mix.shell().error(
      "\n📊 Summary: #{length(violations)} violations in #{length(Enum.uniq_by(violations, & &1.file_path))} files"
    )
  end

  defp output_json_violations(violations, options) do
    json_output = Jason.encode!(violations, pretty: true)

    if options[:output] do
      File.write!(options[:output], json_output)
      Mix.shell().info("Violations report written to #{options[:output]}")
    else
      Mix.shell().info(json_output)
    end
  end
end
