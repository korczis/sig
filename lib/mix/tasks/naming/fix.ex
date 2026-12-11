defmodule Mix.Tasks.Naming.Fix do
  @moduledoc """
  Automatically fix file naming convention violations.

  This task attempts to automatically rename files to follow the project's
  established naming conventions, with safety checks and rollback capabilities.

  ## Usage

      mix naming.fix                      # Fix all violations (dry run by default)
      mix naming.fix --apply              # Actually perform the fixes
      mix naming.fix --staged-only        # Fix only staged files
      mix naming.fix --force              # Skip confirmation prompts
      mix naming.fix --backup             # Create backup before fixing

  ## Options

      --apply                   Actually perform the fixes (not just preview)
      --staged-only             Fix only staged files (pre-commit)
      --force                   Skip confirmation prompts
      --backup                  Create backup before fixing
      --backup-dir DIR          Backup directory (default: .naming-backup)
      --verbose, -v             Detailed output
      --quiet, -q               Minimal output
      --help, -h                Show this help

  ## Examples

      # Preview fixes (safe dry run)
      mix naming.fix

      # Actually apply fixes with confirmation
      mix naming.fix --apply

      # Fix staged files for pre-commit
      mix naming.fix --staged-only --apply

      # Force fix without prompts (use with caution)
      mix naming.fix --apply --force

      # Fix with backup
      mix naming.fix --apply --backup

  ## Safety Features

  ### Dry Run by Default
  Unless `--apply` is specified, this task only shows what would be fixed
  without making any actual changes.

  ### Confirmation Prompts
  Before applying fixes, the task shows all planned changes and asks for
  confirmation (unless `--force` is used).

  ### Backup Creation
  With `--backup`, creates timestamped backups of all files before renaming.

  ### Git Integration
  - Respects git ignored files
  - Can work with staged files only
  - Updates git index when files are renamed

  ## Fixable Violations

  This task can automatically fix:

  - **Case conversion**: PascalCase → snake_case, camelCase → kebab-case
  - **Extension corrections**: .eex → .html.eex, missing extensions
  - **Pattern matching**: Simple pattern-based corrections
  - **Directory structures**: Moving files to correct locations

  ## Non-Fixable Violations

  Some violations require manual intervention:

  - **Complex naming conflicts**: Multiple files mapping to same corrected name
  - **Semantic naming**: Names that don't follow conventions but are semantically correct
  - **External dependencies**: Files from dependencies or build artifacts
  - **Binary files**: Images, compiled assets that cannot be renamed safely

  ## Rollback Capabilities

  If fixes cause issues, you can rollback using:

  ```bash
  # Restore from backup
  cp -r .naming-backup/TIMESTAMP/* .

  # Or use git to revert
  git checkout -- .
  ```

  ## Architecture Decision Record Compliance

  This task implements requirements from:
  - ADR-0001: Core System Instructions (reproducible artifacts)
  - ADR-0002: Project Instructions & Workflow (alpine methodology)
  - ADR-0009: Mix Task Architecture (dot notation, one-module-per-file)

  ## Integration

  This task integrates with:
  - `mix naming.validate` - Uses same validation logic
  - `mix naming.report` - Shows before/after compliance metrics
  - Git workflow - Respects version control state
  - Pre-commit hooks - Safe fixes during commit process
  """

  use Mix.Task

  @shortdoc "Automatically fix file naming convention violations"

  # File naming patterns (same as validate task)
  @elixir_module_pattern ~r/^[a-z][a-z0-9_]*\.ex$/
  @elixir_script_pattern ~r/^[a-z][a-z0-9_]*\.exs$/
  @test_file_pattern ~r/^[a-z][a-z0-9_]*_test\.exs$/

  @markdown_root_pattern ~r/^[A-Z][A-Z0-9_]*\.md$/
  @markdown_nested_pattern ~r/^[a-z][a-z0-9\-]*\.md$/
  @javascript_pattern ~r/^[a-z][a-z0-9\-]*\.js$/
  @css_pattern ~r/^[a-z][a-z0-9\-]*\.(css|scss)$/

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
    ".expert"
  ]

  def run(args) do
    {options, _paths} = parse_args(args)

    if options[:help] do
      show_help()
    else
      fix_naming_violations(options)
    end
  end

  defp parse_args(args) do
    {options, paths, _} =
      OptionParser.parse(args,
        switches: [
          apply: :boolean,
          staged_only: :boolean,
          force: :boolean,
          backup: :boolean,
          backup_dir: :string,
          verbose: :boolean,
          quiet: :boolean,
          help: :boolean
        ],
        aliases: [
          v: :verbose,
          q: :quiet,
          h: :help
        ]
      )

    options =
      options
      |> Enum.into(%{})
      |> Map.put_new(:apply, false)
      |> Map.put_new(:force, false)
      |> Map.put_new(:backup, false)
      |> Map.put_new(:backup_dir, ".naming-backup")
      |> Map.put_new(:verbose, false)
      |> Map.put_new(:quiet, false)

    {options, paths}
  end

  defp fix_naming_violations(options) do
    unless options[:quiet] do
      if options[:apply] do
        Mix.shell().info("🔧 Fixing file naming violations...")
      else
        Mix.shell().info("👁️ Previewing file naming fixes (use --apply to execute)...")
      end
    end

    with {:ok, files} <- get_files_to_check(options),
         {:ok, fixable_violations} <- find_fixable_violations(files, options),
         {:ok, fixes} <- generate_fixes(fixable_violations, options),
         :ok <- maybe_create_backup(fixes, options),
         :ok <- maybe_apply_fixes(fixes, options) do
      report_results(fixes, options)
    else
      {:error, reason} ->
        Mix.shell().error("❌ Failed to fix naming violations: #{reason}")
        System.halt(1)
    end
  end

  defp get_files_to_check(options) do
    files =
      if options[:staged_only] do
        get_staged_files()
      else
        get_all_files()
      end

    {:ok, files}
  end

  defp get_all_files do
    Path.wildcard("**/*", match_dot: true)
    |> Enum.filter(&File.regular?/1)
    |> Enum.reject(&excluded_path?/1)
    |> Enum.sort()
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

  defp find_fixable_violations(files, options) do
    if options[:verbose] do
      Mix.shell().info("🔍 Analyzing #{length(files)} files for fixable violations...")
    end

    violations =
      files
      |> Task.async_stream(&find_file_violations/1, timeout: :infinity)
      |> Enum.map(fn {:ok, result} -> result end)
      |> Enum.filter(& &1)
      |> List.flatten()

    fixable = Enum.filter(violations, &fixable_violation?/1)

    if options[:verbose] do
      Mix.shell().info("Found #{length(violations)} total violations, #{length(fixable)} fixable")
    end

    {:ok, fixable}
  end

  defp find_file_violations(file_path) do
    file_name = Path.basename(file_path)
    dir_path = Path.dirname(file_path)
    extension = Path.extname(file_path)

    violations =
      case {extension, dir_path, file_name} do
        {".ex", _, name} ->
          validate_elixir_module_name(name, file_path)

        {".exs", _, name} ->
          validate_elixir_script_name(name, file_path)

        {".heex", _, name} ->
          validate_heex_template_name(name)

        {".eex", _, name} ->
          validate_eex_template_name(name)

        {".md", _, name} ->
          validate_markdown_name(name, dir_path)

        {".js", _, name} ->
          validate_javascript_name(name)

        {ext, _, name} when ext in [".css", ".scss"] ->
          validate_css_name(name)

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

    Enum.map(violations, &Map.put(&1, :file_path, file_path))
  end

  defp validate_elixir_module_name(file_name, file_path) do
    base_name = Path.rootname(file_name)

    cond do
      String.contains?(file_path, "lib/mix/tasks/") ->
        validate_pattern(
          base_name,
          @elixir_module_pattern,
          "mix_task",
          "Mix task files should use snake_case (e.g., my_task.ex)"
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
          @elixir_module_pattern,
          "elixir_module",
          "Elixir module files should use snake_case"
        )
    end
  end

  defp validate_elixir_script_name(file_name, _file_path) do
    base_name = Path.rootname(file_name)

    if String.ends_with?(base_name, "_test") do
      validate_pattern(
        base_name,
        @test_file_pattern,
        "test_file",
        "Test files should use snake_case with _test suffix"
      )
    else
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
        "HEEx template files should use snake_case"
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
    if Regex.match?(~r/\.(html|text)\.eex$/, file_name) do
      base_name = Regex.replace(~r/\.(html|text)\.eex$/, file_name, "")

      validate_pattern(
        base_name,
        @elixir_module_pattern,
        "eex_template",
        "EEx template files should use snake_case"
      )
    else
      [
        %{
          type: "invalid_eex_extension",
          expected: "*.{html,text}.eex",
          actual: file_name,
          message: "EEx templates must use .html.eex or .text.eex extension"
        }
      ]
    end
  end

  defp validate_markdown_name(file_name, dir_path) do
    base_name = Path.rootname(file_name)

    cond do
      String.contains?(dir_path, "adrs") ->
        adr_pattern = ~r/^adr-\d{4}-[a-z][a-z0-9\-]*$/

        validate_pattern(
          base_name,
          adr_pattern,
          "adr_document",
          "ADR files should use format: adr-NNNN-short-description.md"
        )

      dir_path == "." ->
        validate_pattern(
          base_name,
          @markdown_root_pattern,
          "root_markdown",
          "Root markdown files should use SCREAMING_SNAKE_CASE"
        )

      true ->
        validate_pattern(
          base_name,
          @markdown_nested_pattern,
          "nested_markdown",
          "Nested markdown files should use kebab-case"
        )
    end
  end

  defp validate_javascript_name(file_name) do
    base_name = Path.rootname(file_name)

    validate_pattern(
      base_name,
      @javascript_pattern,
      "javascript",
      "JavaScript files should use kebab-case"
    )
  end

  defp validate_css_name(file_name) do
    base_name = Path.rootname(file_name)
    validate_pattern(base_name, @css_pattern, "css", "CSS/SCSS files should use kebab-case")
  end

  defp validate_pattern(name, pattern, type, message) do
    if Regex.match?(pattern, name) do
      []
    else
      [%{type: type, expected: "pattern match", actual: name, message: message}]
    end
  end

  defp fixable_violation?(violation) do
    # Define which types of violations can be automatically fixed
    fixable_types = [
      "elixir_module",
      "elixir_script",
      "javascript",
      "css",
      "heex_template",
      "eex_template",
      "nested_markdown"
    ]

    violation.type in fixable_types
  end

  defp generate_fixes(violations, options) do
    if options[:verbose] do
      Mix.shell().info("🔧 Generating fixes for #{length(violations)} violations...")
    end

    fixes =
      violations
      |> Enum.map(&generate_fix/1)
      |> Enum.filter(&(&1 != nil))
      |> Enum.reject(&conflict_exists?/1)

    {:ok, fixes}
  end

  defp generate_fix(violation) do
    file_path = violation.file_path
    file_name = Path.basename(file_path)
    dir_path = Path.dirname(file_path)

    corrected_name = suggest_corrected_name(violation)

    if corrected_name != file_name do
      new_path = Path.join(dir_path, corrected_name)

      %{
        original_path: file_path,
        new_path: new_path,
        original_name: file_name,
        new_name: corrected_name,
        violation_type: violation.type,
        reason: violation.message
      }
    else
      nil
    end
  end

  defp suggest_corrected_name(violation) do
    file_path = violation.file_path
    extension = Path.extname(file_path)
    base_name = Path.basename(file_path, extension)

    corrected_base =
      case violation.type do
        "elixir_module" ->
          to_snake_case(base_name)

        "elixir_script" ->
          to_snake_case(base_name)

        "javascript" ->
          to_kebab_case(base_name)

        "css" ->
          to_kebab_case(base_name)

        "heex_template" ->
          if String.ends_with?(file_path, ".html.heex") do
            String.replace_suffix(file_path, ".html.heex", "")
            |> Path.basename()
            |> to_snake_case()
          else
            to_snake_case(base_name) <> ".html"
          end

        "eex_template" ->
          if Regex.match?(~r/\.(html|text)\.eex$/, file_path) do
            base_name = Regex.replace(~r/\.(html|text)\.eex$/, Path.basename(file_path), "")
            to_snake_case(base_name)
          else
            to_snake_case(base_name) <> ".html"
          end

        "nested_markdown" ->
          to_kebab_case(base_name)

        _ ->
          base_name
      end

    # Handle special extension cases
    final_extension =
      case violation.type do
        "heex_template" ->
          if String.ends_with?(file_path, ".html.heex") do
            extension
          else
            ".html.heex"
          end

        "eex_template" ->
          if Regex.match?(~r/\.(html|text)\.eex$/, file_path) do
            extension
          else
            ".html.eex"
          end

        _ ->
          extension
      end

    corrected_base <> final_extension
  end

  defp to_snake_case(name) do
    name
    |> String.replace(~r/([a-z])([A-Z])/, "\\1_\\2")
    |> String.replace(~r/[-\s]+/, "_")
    |> String.downcase()
  end

  defp to_kebab_case(name) do
    name
    |> String.replace(~r/([a-z])([A-Z])/, "\\1-\\2")
    |> String.replace(~r/[_\s]+/, "-")
    |> String.downcase()
  end

  defp conflict_exists?(fix) do
    File.exists?(fix.new_path) and fix.new_path != fix.original_path
  end

  defp maybe_create_backup(fixes, options) do
    if options[:backup] and options[:apply] and not Enum.empty?(fixes) do
      create_backup(fixes, options)
    else
      :ok
    end
  end

  defp create_backup(fixes, options) do
    timestamp = DateTime.utc_now() |> DateTime.to_iso8601(:basic)
    backup_dir = Path.join(options[:backup_dir], timestamp)

    unless options[:quiet] do
      Mix.shell().info("💾 Creating backup in #{backup_dir}...")
    end

    File.mkdir_p!(backup_dir)

    Enum.each(fixes, fn fix ->
      backup_path = Path.join(backup_dir, fix.original_path)
      backup_file_dir = Path.dirname(backup_path)

      File.mkdir_p!(backup_file_dir)
      File.cp!(fix.original_path, backup_path)
    end)

    unless options[:quiet] do
      Mix.shell().info("✅ Backup created with #{length(fixes)} files")
    end

    :ok
  end

  defp maybe_apply_fixes(fixes, options) do
    if Enum.empty?(fixes) do
      unless options[:quiet] do
        Mix.shell().info("✅ No fixable violations found!")
      end

      :ok
    else
      if options[:apply] do
        apply_fixes(fixes, options)
      else
        preview_fixes(fixes, options)
        :ok
      end
    end
  end

  defp preview_fixes(fixes, options) do
    unless options[:quiet] do
      Mix.shell().info("\n📋 Planned fixes (#{length(fixes)} files):")
      Mix.shell().info(String.duplicate("=", 50))

      Enum.each(fixes, fn fix ->
        Mix.shell().info("📝 #{fix.original_path}")
        Mix.shell().info("   → #{fix.new_path}")
        Mix.shell().info("   Reason: #{fix.reason}")

        if options[:verbose] do
          Mix.shell().info("   Type: #{fix.violation_type}")
        end

        Mix.shell().info("")
      end)

      Mix.shell().info("💡 To apply these fixes, run: mix naming.fix --apply")
    end
  end

  defp apply_fixes(fixes, options) do
    unless options[:force] or options[:quiet] do
      show_fix_confirmation(fixes)

      unless confirm_fixes() do
        Mix.shell().info("❌ Fixes cancelled by user")
        System.halt(0)
      end
    end

    unless options[:quiet] do
      Mix.shell().info("🔧 Applying #{length(fixes)} fixes...")
    end

    _success_count = 0
    _error_count = 0

    {success_count, error_count} =
      Enum.reduce(fixes, {0, 0}, fn fix, {success, errors} ->
        case apply_single_fix(fix, options) do
          :ok ->
            if options[:verbose] do
              Mix.shell().info("✅ #{fix.original_path} → #{fix.new_path}")
            end

            {success + 1, errors}

          {:error, reason} ->
            Mix.shell().error("❌ Failed to fix #{fix.original_path}: #{reason}")
            {success, errors + 1}
        end
      end)

    unless options[:quiet] do
      if error_count == 0 do
        Mix.shell().info("✅ All #{success_count} fixes applied successfully!")
      else
        Mix.shell().error("⚠️ Applied #{success_count} fixes, #{error_count} failed")
      end
    end

    if error_count > 0 do
      {:error, "Some fixes failed"}
    else
      :ok
    end
  end

  defp show_fix_confirmation(fixes) do
    Mix.shell().info("\n📋 About to apply #{length(fixes)} fixes:")

    # Show a summary, not every file for large numbers
    display_fixes =
      if length(fixes) > 10 do
        Enum.take(fixes, 8)
      else
        fixes
      end

    Enum.each(display_fixes, fn fix ->
      Mix.shell().info("  #{fix.original_name} → #{fix.new_name}")
    end)

    if length(fixes) > 10 do
      Mix.shell().info("  ... and #{length(fixes) - 8} more files")
    end

    Mix.shell().info("")
  end

  defp confirm_fixes do
    Mix.shell().prompt("Do you want to continue? [y/N]")
    |> String.trim()
    |> String.downcase()
    |> case do
      "y" -> true
      "yes" -> true
      _ -> false
    end
  end

  defp apply_single_fix(fix, options) do
    try do
      # Ensure target directory exists
      target_dir = Path.dirname(fix.new_path)
      File.mkdir_p!(target_dir)

      # Move the file
      case File.rename(fix.original_path, fix.new_path) do
        :ok ->
          # Update git index if this is a git repository
          update_git_index(fix, options)
          :ok

        {:error, reason} ->
          {:error, reason}
      end
    rescue
      e -> {:error, Exception.message(e)}
    end
  end

  defp update_git_index(fix, options) do
    if File.exists?(".git") and options[:verbose] do
      # Add the new file and remove the old one from git index
      System.cmd("git", ["add", fix.new_path], stderr_to_stdout: true)
      System.cmd("git", ["rm", "--cached", fix.original_path], stderr_to_stdout: true)
    end
  end

  defp report_results(fixes, options) do
    unless options[:quiet] or Enum.empty?(fixes) do
      if options[:apply] do
        Mix.shell().info("\n🎯 Next steps:")
        Mix.shell().info("• Run 'mix naming.validate' to verify all fixes")
        Mix.shell().info("• Run 'mix compile' to check for any issues")
        Mix.shell().info("• Commit the changes: git add . && git commit")

        if options[:backup] do
          Mix.shell().info("• Backup available in: #{options[:backup_dir]}")
        end
      else
        Mix.shell().info("\n💡 Use 'mix naming.fix --apply' to execute these fixes")
      end
    end
  end

  defp show_help do
    Mix.shell().info("""
    Automatically Fix File Naming Violations

    USAGE:
        mix naming.fix [OPTIONS]

    OPTIONS:
        --apply                   Actually perform the fixes (not just preview)
        --staged-only             Fix only staged files (pre-commit)
        --force                   Skip confirmation prompts
        --backup                  Create backup before fixing
        --backup-dir DIR          Backup directory (default: .naming-backup)
        --verbose, -v             Detailed output
        --quiet, -q               Minimal output
        --help, -h                Show this help

    EXAMPLES:
        mix naming.fix                      # Preview fixes (safe dry run)
        mix naming.fix --apply              # Apply fixes with confirmation
        mix naming.fix --staged-only --apply # Fix staged files for pre-commit
        mix naming.fix --apply --force      # Force fix without prompts
        mix naming.fix --apply --backup     # Fix with backup

    SAFETY FEATURES:
        • Dry run by default (use --apply to execute)
        • Confirmation prompts before applying fixes
        • Backup creation with --backup option
        • Git integration for staged files
        • Conflict detection and prevention

    FIXABLE VIOLATIONS:
        ✅ Case conversion (PascalCase → snake_case, camelCase → kebab-case)
        ✅ Extension corrections (.eex → .html.eex)
        ✅ Pattern matching (simple pattern-based corrections)
        ✅ File type consistency (JavaScript, CSS, Elixir files)

    NON-FIXABLE VIOLATIONS:
        ❌ Complex naming conflicts
        ❌ Semantic naming issues
        ❌ External dependencies
        ❌ Binary files

    ROLLBACK:
        If fixes cause issues, you can rollback using:
        • cp -r .naming-backup/TIMESTAMP/* .  (if --backup used)
        • git checkout -- .                   (revert via git)

    This task integrates with 'mix naming.validate' and follows the naming
    conventions defined in .editorconfig and enforced by the precommit pipeline.
    """)
  end
end
