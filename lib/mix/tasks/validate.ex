defmodule Mix.Tasks.Validate do
  @moduledoc """
  Runs every validation task.

  A validation task is a module named `Mix.Tasks.<Namespace>.Validate` (or
  `Mix.Tasks.Validate<Name>`) that implements `Mix.Tasks.Validate.Behavior`;
  `Mix.Tasks.Validate.Discovery` finds them among the loaded modules. Today they are
  `mix adr.validate`, `mix naming.validate` and `mix node.validate`. `Mix.Tasks.Validate.Runner`
  runs them, in
  parallel by default, and the task fails when any of them fails. `mix precommit` runs
  `mix validate --staged-only`.

  ## Usage

      mix validate [options]

  ## Options

      --categories CATS         Run only the tasks whose metadata category is listed
      --priorities PRIS         Run only the tasks whose metadata priority is listed
      --exclude TYPES           Skip these validation types (comma-separated)
      --include-only TYPES      Run only these validation types (comma-separated)
      --staged-only, -s         Ask each task to check only staged files
      --format FORMAT           Output format: console, json or junit
      --output FILE             Write the json or junit report to FILE
      --parallel BOOL           Run the tasks in parallel (default: true)
      --fail-fast BOOL          Stop at the first failure (default: false)
      --timeout SECONDS         Overall timeout in seconds
      --verbose, -v             Detailed output
      --quiet, -q               Minimal output
      --help, -h                Show this help

  ## Examples

      mix validate
      mix validate --include-only adr
      mix validate --format json --output validation-report.json

  ## Writing a validation task

      defmodule Mix.Tasks.SomeNamespace.Validate do
        @behaviour Mix.Tasks.Validate.Behavior
        use Mix.Task

        @impl Mix.Tasks.Validate.Behavior
        def validate(options \\ []) do
          {:ok, %{status: :pass, violations: [], summary: %{}}}
        end

        @impl Mix.Tasks.Validate.Behavior
        def validation_type, do: :some_namespace

        @impl Mix.Tasks.Validate.Behavior
        def supports_format?(format), do: format in [:console, :json]

        def run(args), do: Mix.Tasks.Validate.Runner.execute(__MODULE__, args)
      end
  """

  use Mix.Task

  alias Mix.Tasks.Validate.Discovery
  alias Mix.Tasks.Validate.Runner

  @shortdoc "Run every validation task (adr.validate, naming.validate, node.validate)"

  def run(args) do
    {options, _remaining_args} = parse_args(args)

    if options[:help] do
      show_help()
    else
      # Pass staged_only flag to individual validation tasks
      execute_validation(options)
    end
  end

  @doc """
  Runs every validation task the options select and reports the results.
  """
  def execute_validation(options) do
    unless options[:quiet] do
      Mix.shell().info("🔍 Running the validation tasks...")
    end

    # Pass options including staged_only to the runner
    case Runner.execute_all(options) do
      {:ok, results} ->
        handle_successful_validation(results, options)

      {:error, failures} ->
        handle_failed_validation(failures, options)
    end
  end

  @doc """
  The validation tasks `Mix.Tasks.Validate.Discovery` finds.
  """
  def discovered_tasks do
    Discovery.discover_validation_tasks()
  end

  # Private implementation functions

  defp parse_args(args) do
    {options, remaining_args, _} =
      OptionParser.parse(args,
        switches: [
          categories: :string,
          priorities: :string,
          exclude: :string,
          include_only: :string,
          format: :string,
          output: :string,
          parallel: :boolean,
          fail_fast: :boolean,
          timeout: :integer,
          verbose: :boolean,
          quiet: :boolean,
          help: :boolean,
          staged_only: :boolean
        ],
        aliases: [
          v: :verbose,
          q: :quiet,
          h: :help,
          s: :staged_only
        ]
      )

    parsed_options =
      options
      |> Keyword.put_new(:parallel, true)
      |> Keyword.put_new(:fail_fast, false)
      |> Keyword.put_new(:format, "console")
      |> Keyword.put_new(:staged_only, false)
      |> parse_list_options()

    {parsed_options, remaining_args}
  end

  defp parse_list_options(options) do
    list_fields = [:categories, :priorities, :exclude, :include_only]

    Enum.reduce(list_fields, options, fn field, acc ->
      case Keyword.get(acc, field) do
        nil ->
          acc

        value when is_binary(value) ->
          parsed =
            value |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.map(&String.to_atom/1)

          Keyword.put(acc, field, parsed)

        _ ->
          acc
      end
    end)
  end

  defp handle_successful_validation(results, options) do
    unless options[:quiet] do
      Mix.shell().info("✅ All validations completed successfully")

      if options[:verbose] do
        Mix.shell().info("📊 Results summary:")
        Mix.shell().info("  Total tasks: #{results.total_tasks}")
        Mix.shell().info("  Successful: #{results.successful}")
        Mix.shell().info("  Duration: #{results.duration}ms")
      end
    end

    output_results(results, options)
  end

  defp handle_failed_validation(failures, options) do
    unless options[:quiet] do
      case failures do
        %{total_tasks: total, successful: successful, failed: failed} ->
          Mix.shell().error("❌ Validation failed: #{successful}/#{total} tasks succeeded")
          Mix.shell().error("   Failed tasks: #{failed}")

        reason ->
          Mix.shell().error("❌ Validation execution failed: #{inspect(reason)}")
      end
    end

    output_results(failures, options)
    Mix.raise("mix validate: validation failed")
  end

  defp output_results(results, options) do
    case options[:format] do
      "json" -> output_json_results(results, options)
      "junit" -> output_junit_results(results, options)
      # Console output already handled above
      _ -> :ok
    end
  end

  defp output_json_results(results, options) do
    json_output = Jason.encode!(results, pretty: true)

    if options[:output] do
      File.write!(options[:output], json_output)

      unless options[:quiet] do
        Mix.shell().info("Results written to #{options[:output]}")
      end
    else
      Mix.shell().info(json_output)
    end
  end

  defp output_junit_results(results, options) do
    # Generate JUnit XML format for CI integration
    junit_xml = generate_junit_xml(results)

    if options[:output] do
      File.write!(options[:output], junit_xml)

      unless options[:quiet] do
        Mix.shell().info("JUnit report written to #{options[:output]}")
      end
    else
      Mix.shell().info(junit_xml)
    end
  end

  defp generate_junit_xml(results) do
    case results do
      %{total_tasks: total, successful: _successful, failed: failed, duration: duration} ->
        test_cases = generate_junit_test_cases(results)

        """
        <?xml version="1.0" encoding="UTF-8"?>
        <testsuite name="Umbrella.Validation" tests="#{total}" failures="#{failed}" time="#{duration / 1000}">
        #{test_cases}
        </testsuite>
        """

      _ ->
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <testsuite name="Umbrella.Validation" tests="0" failures="1" time="0">
        <testcase name="validation_execution" classname="Umbrella.Validation">
        <failure message="Validation execution failed">#{inspect(results)}</failure>
        </testcase>
        </testsuite>
        """
    end
  end

  defp generate_junit_test_cases(results) do
    case results[:results] do
      result_list when is_list(result_list) ->
        Enum.map_join(result_list, "\n", fn
          {:ok, %{module: module}} ->
            ~s[<testcase name="#{module}" classname="Validation" time="0.0"/>]

          {:error, %{module: module, reason: reason}} ->
            ~s[<testcase name="#{module}" classname="Validation" time="0.0">] <>
              ~s[<failure message="Validation failed">#{reason}</failure>] <>
              ~s[</testcase>]

          _ ->
            ~s[<testcase name="unknown" classname="Validation" time="0.0"/>]
        end)

      _ ->
        ""
    end
  end

  defp show_help do
    Mix.shell().info("""
    mix validate: run every validation task (adr.validate, naming.validate, node.validate)

    USAGE:
        mix validate [OPTIONS]

    OPTIONS:
        --categories CATS              Run only the tasks of these metadata categories
        --priorities PRIS              Run only the tasks of these metadata priorities
        --exclude TYPES                Skip these validation types
        --include-only TYPES           Run only these validation types
        --staged-only, -s              Check only staged files
        --format FORMAT                Output format (console|json|junit)
        --output FILE                  Write the json or junit report to FILE
        --parallel BOOL                Run the tasks in parallel (default: true)
        --fail-fast BOOL               Stop at the first failure (default: false)
        --timeout SECONDS              Overall timeout in seconds
        --verbose, -v                  Detailed output
        --quiet, -q                    Minimal output
        --help, -h                     Show this help

    A validation task is a Mix.Tasks.<Namespace>.Validate module implementing
    Mix.Tasks.Validate.Behavior, whose moduledoc lists the callbacks.
    """)
  end
end
