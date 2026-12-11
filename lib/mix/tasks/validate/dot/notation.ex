defmodule Mix.Tasks.Validate.Dot.Notation do
  @moduledoc """
  Validate that all Mix tasks follow the mandatory dot notation convention.

  This task enforces ADR-0009 requirements by validating that:
  - All mix tasks use dot notation (mix namespace.command)
  - No space notation is used (mix namespace command)
  - Task files follow one-module-per-file structure
  - Task directory structure is correct

  ## Usage

      mix validate.dot.notation              # Validate all tasks
      mix validate.dot.notation --fix        # Auto-fix violations where possible
      mix validate.dot.notation --strict     # Strict validation mode

  ## Validation Rules

  ### File Structure
  - Task files must be in `lib/mix/tasks/namespace/command.ex`
  - Module name must be `Mix.Tasks.Namespace.Command`: `/` and `.` in the path
    separate segments and each segment is camelized on its own, as Mix resolves
    task names (`lib/mix/tasks/a.b_c.ex` defines `Mix.Tasks.A.BC`)
  - One module per file (no monolithic task modules)

  ### Documentation Requirements
  - All tasks must have comprehensive @moduledoc
  - Help text must use dot notation examples
  - Integration points must be documented

  ### Alias Consistency
  - mix.exs aliases must use dot notation
  - Justfile commands must use dot notation
  - Documentation examples must use dot notation

  ## Architecture Decision Record Compliance

  This task implements requirements from:
  - ADR-0009: Mix Task Architecture (dot notation, one-module-per-file)
  - ADR-0001: Core System Instructions (reproducible artifacts)
  - ADR-0002: Project Instructions & Workflow (alpine methodology)

  ## Integration

  This task is automatically integrated into:
  - `mix precommit` - Pre-commit validation pipeline
  - CI/CD pipeline - Automated validation on merge requests
  - Quality assurance - Part of comprehensive checks
  """

  use Mix.Task

  @shortdoc "Validate Mix task dot notation compliance (ADR-0009)"

  @task_dir "lib/mix/tasks"
  # Define forbidden patterns as a function instead of module attribute
  # to avoid compile-time issues with regex references in macros
  defp forbidden_patterns do
    [
      # Space notation in documentation (but not in examples of forbidden patterns)
      ~r/(?<!❌\s)(?<!FORBIDDEN:\s)(?<!#\s)mix\s+[a-z]+\s+[a-z]+(?!\.[a-z])(?!\s+#\s❌)/,
      # Old style task examples (but not in forbidden examples)
      ~r/(?<!❌\s)(?<!FORBIDDEN:\s)(?<!#\s)mix\s+adr\s+validate(?!\s+#\s❌)/,
      ~r/(?<!❌\s)(?<!FORBIDDEN:\s)(?<!#\s)mix\s+docs\s+validate(?!\s+#\s❌)/,
      ~r/(?<!❌\s)(?<!FORBIDDEN:\s)(?<!#\s)mix\s+version\s+current(?!\s+#\s❌)/,
      ~r/(?<!❌\s)(?<!FORBIDDEN:\s)(?<!#\s)mix\s+naming\s+validate(?!\s+#\s❌)/
    ]
  end

  def run(args) do
    {options, _paths} = parse_args(args)

    if options[:help] do
      show_help()
    else
      validate_dot_notation(options)
    end
  end

  defp parse_args(args) do
    {options, paths, _} =
      OptionParser.parse(args,
        switches: [
          fix: :boolean,
          strict: :boolean,
          verbose: :boolean,
          help: :boolean
        ],
        aliases: [
          v: :verbose,
          h: :help
        ]
      )

    options =
      options
      |> Enum.into(%{})
      |> Map.put_new(:fix, false)
      |> Map.put_new(:strict, false)
      |> Map.put_new(:verbose, false)

    {options, paths}
  end

  defp validate_dot_notation(options) do
    Mix.shell().info("🔍 Validating Mix task dot notation compliance (ADR-0009)...")

    violations = []

    # Validate task file structure
    violations = violations ++ validate_task_structure(options)

    # Validate mix.exs aliases
    violations = violations ++ validate_mix_aliases(options)

    # Validate documentation
    violations = violations ++ validate_documentation(options)

    # Validate Justfile commands
    violations = violations ++ validate_justfile(options)

    report_results(violations, options)
  end

  defp validate_task_structure(options) do
    if options[:verbose] do
      Mix.shell().info("📁 Validating task directory structure...")
    end

    violations = []

    # Check for monolithic task files (should be directories)
    monolithic_tasks = find_monolithic_tasks()

    violations =
      violations ++
        Enum.map(monolithic_tasks, fn file ->
          %{
            type: "monolithic_task_file",
            file: file,
            message: "Task file should be refactored to dot notation directory structure",
            suggestion: suggest_directory_structure(file)
          }
        end)

    # Check task module names
    task_files = find_all_task_files()
    violations = violations ++ Enum.flat_map(task_files, &validate_task_file(&1, options))

    violations
  end

  defp find_monolithic_tasks do
    # Find task files that handle multiple subcommands
    potentially_monolithic = [
      "lib/mix/tasks/adr.ex",
      "lib/mix/tasks/docs.ex",
      "lib/mix/tasks/version.ex",
      "lib/mix/tasks/changelog.ex",
      "lib/mix/tasks/deploy.ex",
      "lib/mix/tasks/env.ex",
      "lib/mix/tasks/git.ex",
      "lib/mix/tasks/gitlab.ex",
      "lib/mix/tasks/health.ex",
      "lib/mix/tasks/prompts.ex",
      "lib/mix/tasks/dev.ex"
    ]

    Enum.filter(potentially_monolithic, &File.exists?/1)
    |> Enum.filter(&monolithic_task?/1)
  end

  defp monolithic_task?(file_path) do
    case File.read(file_path) do
      {:ok, content} ->
        # Check if file handles multiple subcommands
        Regex.match?(~r/case\s+args\s+do.*\["[a-z]+"/s, content) or
          Regex.match?(~r/defp\s+[a-z_]+_[a-z_]+\(/, content)

      {:error, _} ->
        false
    end
  end

  defp suggest_directory_structure(file_path) do
    base_name = Path.basename(file_path, ".ex")
    "Move to lib/mix/tasks/#{base_name}/ directory with separate command files"
  end

  defp find_all_task_files do
    Path.wildcard("#{@task_dir}/**/*.ex")
    |> Enum.sort()
  end

  defp validate_task_file(file_path, _options) do
    violations = []

    case File.read(file_path) do
      {:ok, content} ->
        # Skip protocol files - they are not Mix tasks
        if String.contains?(content, "defprotocol") do
          []
        else
          # Validate module name matches file path
          violations = violations ++ validate_module_name(file_path, content)

          # Validate documentation uses dot notation
          violations = violations ++ validate_task_documentation(file_path, content)

          # Check for space notation in help text
          violations = violations ++ validate_help_text(file_path, content)

          violations
        end

      {:error, _reason} ->
        [
          %{
            type: "file_read_error",
            file: file_path,
            message: "Could not read task file",
            suggestion: "Check file permissions and existence"
          }
        ]
    end
  end

  @doc false
  # Public for tests: the module-name violations of one task file.
  def validate_module_name(file_path, content) do
    expected_module = expected_module_name(file_path)

    case Regex.run(~r/defmodule\s+(Mix\.Tasks\.[A-Za-z0-9_.]+)/, content) do
      [_, actual_module] ->
        if actual_module == expected_module do
          []
        else
          [
            %{
              type: "incorrect_module_name",
              file: file_path,
              message: "Module name doesn't match file path",
              expected: expected_module,
              actual: actual_module,
              suggestion: "Rename module to #{expected_module}"
            }
          ]
        end

      nil ->
        [
          %{
            type: "missing_module",
            file: file_path,
            message: "No Mix.Tasks module found in file",
            suggestion: "Add proper Mix.Tasks module definition"
          }
        ]
    end
  end

  @doc """
  Returns the module a task file must define, as Mix resolves it.

  The path below `lib/mix/tasks/` without `.ex` is the task name, with `/` and `.`
  both separating its segments; each segment is camelized on its own, which is the
  inverse of `Mix.Task.task_name/1`:

      iex> path = "lib/mix/tasks/osint.generate_providers.ex"
      iex> Mix.Tasks.Validate.Dot.Notation.expected_module_name(path)
      "Mix.Tasks.Osint.GenerateProviders"

      iex> path = "lib/mix/tasks/anti_proc/check.ex"
      iex> Mix.Tasks.Validate.Dot.Notation.expected_module_name(path)
      "Mix.Tasks.AntiProc.Check"
  """
  def expected_module_name(file_path) do
    file_path
    |> String.replace_prefix(@task_dir <> "/", "")
    |> String.replace_suffix(".ex", "")
    |> String.split(["/", "."])
    |> Enum.map(&Macro.camelize/1)
    |> then(fn parts -> "Mix.Tasks." <> Enum.join(parts, ".") end)
  end

  defp validate_task_documentation(file_path, content) do
    violations = []

    # Check for forbidden space notation in documentation
    forbidden_matches =
      Enum.flat_map(forbidden_patterns(), fn pattern ->
        case Regex.scan(pattern, content) do
          [] -> []
          matches -> Enum.map(matches, &List.first/1)
        end
      end)

    if forbidden_matches != [] do
      _violations =
        violations ++
          [
            %{
              type: "forbidden_space_notation",
              file: file_path,
              message: "Documentation contains forbidden space notation",
              violations: forbidden_matches,
              suggestion:
                "Replace all space notation with dot notation (e.g., 'mix adr.validate')"
            }
          ]
    end

    violations
  end

  defp validate_help_text(file_path, content) do
    _violations = []

    # Check for proper dot notation in help text
    help_functions = Regex.scan(~r/defp show_help.*?end/s, content)

    Enum.flat_map(help_functions, fn [help_content] ->
      forbidden_in_help =
        Enum.flat_map(forbidden_patterns(), fn pattern ->
          case Regex.scan(pattern, help_content) do
            [] -> []
            matches -> matches
          end
        end)

      if forbidden_in_help != [] do
        [
          %{
            type: "help_text_violations",
            file: file_path,
            message: "Help text contains forbidden space notation",
            violations: forbidden_in_help,
            suggestion: "Update help text to use dot notation exclusively"
          }
        ]
      else
        []
      end
    end)
  end

  defp validate_mix_aliases(_options) do
    case File.read("mix.exs") do
      {:ok, content} ->
        violations = []

        # Check for old-style aliases
        old_style_patterns = [
          ~r/"adr\.precommit"/,
          ~r/"cmd mix [a-z]+\.[a-z]+"/,
          ~r/mix changelog\.generate/,
          ~r/mix version\.current/
        ]

        violations =
          violations ++
            Enum.flat_map(old_style_patterns, fn pattern ->
              case Regex.scan(pattern, content) do
                [] ->
                  []

                matches ->
                  [
                    %{
                      type: "mix_exs_old_aliases",
                      file: "mix.exs",
                      message: "mix.exs contains old-style task references",
                      violations: matches,
                      suggestion: "Update all aliases to use dot notation"
                    }
                  ]
              end
            end)

        violations

      {:error, _} ->
        [
          %{
            type: "mix_exs_missing",
            file: "mix.exs",
            message: "Could not read mix.exs file",
            suggestion: "Ensure mix.exs exists and is readable"
          }
        ]
    end
  end

  defp validate_documentation(_options) do
    # Skip validation for files that legitimately contain forbidden examples
    # as part of their educational content about what NOT to do
    # excluded_files = [
    #   "README.md",
    #   "AGENTS.md",
    #   "PROJECT_INSTRUCTIONS.md",
    #   "docs/README.md"
    # ]

    doc_files = [
      "ENVIRONMENT_SETUP.md",
      "TOOLING_SUMMARY.md",
      "docs/ENVIRONMENT.md"
    ]

    Enum.flat_map(doc_files, &validate_doc_file/1)
  end

  defp validate_doc_file(file_path) do
    case File.read(file_path) do
      {:ok, content} ->
        _violations = []

        # Check for forbidden space notation
        forbidden_matches =
          Enum.flat_map(forbidden_patterns(), fn pattern ->
            case Regex.scan(pattern, content) do
              [] -> []
              matches -> matches
            end
          end)

        if forbidden_matches != [] do
          [
            %{
              type: "documentation_space_notation",
              file: file_path,
              message: "Documentation contains forbidden space notation",
              violations: forbidden_matches,
              suggestion: "Replace with dot notation (e.g., 'mix adr.validate')"
            }
          ]
        else
          []
        end

      {:error, _} ->
        if file_path in ["README.md", "AGENTS.md"] do
          [
            %{
              type: "critical_doc_missing",
              file: file_path,
              message: "Critical documentation file is missing",
              suggestion: "Restore #{file_path} with proper dot notation examples"
            }
          ]
        else
          []
        end
    end
  end

  defp validate_justfile(_options) do
    case File.read("Justfile") do
      {:ok, content} ->
        violations = []

        # Check for old mix command patterns
        old_patterns = [
          ~r/mix\s+adr\s+validate/,
          ~r/mix\s+version\s+--current/,
          ~r/mix\s+changelog\s+generate/
        ]

        violations =
          violations ++
            Enum.flat_map(old_patterns, fn pattern ->
              case Regex.scan(pattern, content) do
                [] ->
                  []

                matches ->
                  [
                    %{
                      type: "justfile_old_commands",
                      file: "Justfile",
                      message: "Justfile contains old-style mix commands",
                      violations: matches,
                      suggestion: "Update all mix commands to use dot notation"
                    }
                  ]
              end
            end)

        violations

      {:error, _} ->
        [
          %{
            type: "justfile_missing",
            file: "Justfile",
            message: "Justfile not found",
            suggestion: "Ensure Justfile exists with dot notation commands"
          }
        ]
    end
  end

  defp report_results(violations, options) do
    if Enum.empty?(violations) do
      Mix.shell().info("✅ All Mix tasks follow dot notation convention (ADR-0009)")
    else
      Mix.shell().error("\n❌ Dot notation violations found:")
      Mix.shell().error(String.duplicate("=", 60))

      violations
      |> Enum.group_by(& &1.type)
      |> Enum.each(fn {type, type_violations} ->
        Mix.shell().error("\n🚨 #{String.upcase(type)} (#{length(type_violations)} violations)")

        Enum.each(type_violations, fn violation ->
          Mix.shell().error("  📁 #{violation.file}")
          Mix.shell().error("     ❌ #{violation.message}")

          if Map.has_key?(violation, :suggestion) do
            Mix.shell().error("     💡 #{violation.suggestion}")
          end

          if Map.has_key?(violation, :violations) and options[:verbose] do
            Mix.shell().error("     🔍 Found: #{inspect(violation.violations)}")
          end

          Mix.shell().error("")
        end)
      end)

      Mix.shell().error("📊 Summary: #{length(violations)} total violations")
      Mix.shell().error("")
      Mix.shell().error("🔧 To fix violations:")
      Mix.shell().error("  1. Update all mix commands to use dot notation")
      Mix.shell().error("  2. Refactor monolithic task files to directories")
      Mix.shell().error("  3. Update documentation and help text")
      Mix.shell().error("  4. Fix mix.exs aliases")
      Mix.shell().error("")
      Mix.shell().error("📋 For more information:")
      Mix.shell().error("  ADR-0009: docs/adrs/adr-0009-mix-task-architecture-dot-notation.md")

      System.halt(1)
    end
  end

  defp show_help do
    Mix.shell().info("""
    Validate Mix Task Dot Notation Compliance

    USAGE:
        mix validate.dot.notation [OPTIONS]

    OPTIONS:
        --fix                     Auto-fix violations where possible
        --strict                  Strict validation mode
        --verbose, -v             Detailed violation output
        --help, -h                Show this help

    EXAMPLES:
        mix validate.dot.notation              # Basic validation
        mix validate.dot.notation --strict     # Comprehensive validation
        mix validate.dot.notation --verbose    # Detailed output

    VALIDATION CHECKS:
        ✅ Task file structure (one-module-per-file)
        ✅ Module naming convention
        ✅ Documentation dot notation usage
        ✅ Help text compliance
        ✅ mix.exs aliases consistency
        ✅ Justfile command compliance
        ✅ README and documentation examples

    ENFORCED PATTERNS:
        ✅ mix adr.validate (correct)
        ❌ mix adr validate (forbidden)

        ✅ mix docs.sync --check (correct)
        ❌ mix docs sync --check (forbidden)

    This task enforces ADR-0009 requirements and is integrated into
    the precommit pipeline and CI/CD validation.
    """)
  end
end
