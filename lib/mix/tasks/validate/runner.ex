defmodule Mix.Tasks.Validate.Runner do
  @moduledoc """
  Runs validation tasks (modules implementing `Mix.Tasks.Validate.Behavior`) for `mix validate`
  and for the tasks themselves, with one way of parsing options, reporting and failing.

  ## Architecture

  The runner acts as a central coordinator that:
  1. Standardizes task execution patterns
  2. Handles common options parsing
  3. Provides consistent output formatting
  4. Manages error handling and exit codes
  5. Coordinates parallel validation execution

  ## Usage

      # Execute a single validation task
      Mix.Tasks.Validate.Runner.execute(Mix.Tasks.Adr.Validate, args)

      # Execute multiple validations
      Mix.Tasks.Validate.Runner.execute_multiple([
        {Mix.Tasks.Adr.Validate, []},
        {Mix.Tasks.Naming.Validate, ["--strict"]}
      ])

  ## Architecture Decision Record Compliance

  This module implements requirements from:
  - ADR-0001: Core System Instructions (reproducible artifacts, no fabrication)
  - ADR-0002: Project Instructions & Workflow (alpine methodology)
  - ADR-0009: Mix Task Architecture (dot notation, execution patterns)

  ## Integration with Quality Pipeline

  The runner integrates seamlessly with:
  - `mix precommit` - Pre-commit validation pipeline
  - `mix validate` - runs every discovered validation task
  - CI/CD pipelines - Automated validation with proper exit codes
  - Development workflow - Interactive validation with progress reporting
  """

  require Logger
  alias Mix.Tasks.Validate.Discovery

  @doc """
  Execute a validation task with standardized coordination.

  ## Parameters

  - `module` - The validation task module to execute
  - `args` - Command line arguments to pass to the task
  - `options` - Keyword list of execution options

  ## Options

  - `:format` - Output format override
  - `:timeout` - Task execution timeout (default: :infinity)
  - `:parallel` - Enable parallel execution for batch operations
  - `:context` - Additional context information

  ## Returns

  - `{:ok, result}` - Execution succeeded with result details
  - `{:error, reason}` - Execution failed with error information

  ## Examples

      # Basic execution
      execute(Mix.Tasks.Adr.Validate, ["--strict"])

      # With timeout
      execute(Mix.Tasks.Naming.Validate, ["--fix"], timeout: 30_000)
  """
  def execute(module, args, options \\ []) do
    start_time = System.monotonic_time(:millisecond)

    with {:ok, parsed_options} <- parse_execution_options(args, options),
         {:ok, _} <- validate_module_compliance(module),
         {:ok, result} <- execute_task_with_context(module, args, parsed_options) do
      end_time = System.monotonic_time(:millisecond)
      duration = end_time - start_time

      result_with_timing = Map.put(result, :execution_time, duration)

      handle_execution_result(result_with_timing, parsed_options)
    else
      {:error, reason} ->
        handle_execution_error(reason, module, args, options)
    end
  end

  @doc """
  Execute multiple validation tasks in coordination.

  ## Parameters

  - `tasks` - List of {module, args} tuples to execute
  - `options` - Execution coordination options

  ## Options

  - `:parallel` - Execute tasks in parallel (default: true)
  - `:fail_fast` - Stop on first failure (default: false)
  - `:aggregate_results` - Combine results into single report (default: true)
  - `:timeout` - Overall execution timeout

  ## Returns

  - `{:ok, results}` - All tasks succeeded with aggregated results
  - `{:error, failures}` - One or more tasks failed with failure details

  ## Examples

      # Execute multiple validations
      execute_multiple([
        {Mix.Tasks.Adr.Validate, []},
        {Mix.Tasks.Naming.Validate, ["--strict"]},
        {Mix.Tasks.Docs.Validate, ["--quick"]}
      ])

      # Sequential execution with fail-fast
      execute_multiple(tasks, parallel: false, fail_fast: true)
  """
  def execute_multiple(tasks, options \\ []) when is_list(tasks) do
    start_time = System.monotonic_time(:millisecond)
    parallel = Keyword.get(options, :parallel, true)
    fail_fast = Keyword.get(options, :fail_fast, false)
    timeout = Keyword.get(options, :timeout, :infinity)

    unless Keyword.get(options, :quiet, false) do
      Mix.shell().info("🔍 Executing #{length(tasks)} validation tasks...")
    end

    results =
      if parallel do
        execute_parallel(tasks, timeout, fail_fast)
      else
        execute_sequential(tasks, fail_fast)
      end

    end_time = System.monotonic_time(:millisecond)
    total_duration = end_time - start_time

    if Keyword.get(options, :aggregate_results, true) do
      aggregate_execution_results(results, total_duration, options)
    else
      {:ok, results}
    end
  end

  @doc """
  Execute all discovered validation tasks.

  Automatically discovers all validation tasks implementing the behavior
  and executes them in a coordinated manner.

  ## Options

  - `:categories` - Filter by validation categories
  - `:priorities` - Filter by priority levels
  - `:exclude` - List of validation types to exclude
  - `:include_only` - List of validation types to include only

  ## Examples

      # Execute all validations
      execute_all()

      # Execute only high priority validations
      execute_all(priorities: [:critical, :high])

      # Execute specific categories
      execute_all(categories: [:documentation, :structure])
  """
  def execute_all(options \\ []) do
    discovered_tasks = Discovery.discover_validation_tasks()

    filtered_tasks = apply_execution_filters(discovered_tasks, options)

    task_list =
      Enum.map(filtered_tasks, fn task_info ->
        args = build_task_args(options)
        {task_info.original_module, args}
      end)

    execute_multiple(task_list, options)
  end

  # Private implementation functions

  defp build_task_args(options) do
    args = []

    args =
      if options[:staged_only] do
        ["--staged-only" | args]
      else
        args
      end

    args =
      if options[:strict] do
        ["--strict" | args]
      else
        args
      end

    args =
      if options[:quiet] do
        ["--quiet" | args]
      else
        args
      end

    Enum.reverse(args)
  end

  defp parse_execution_options(args, options) do
    {parsed_args, remaining_args, _} =
      OptionParser.parse(args,
        switches: [
          format: :string,
          output: :string,
          verbose: :boolean,
          quiet: :boolean,
          strict: :boolean,
          timeout: :integer
        ],
        aliases: [
          f: :format,
          o: :output,
          v: :verbose,
          q: :quiet,
          s: :strict
        ]
      )

    execution_options =
      parsed_args
      |> Enum.into(%{})
      |> Map.merge(Enum.into(options, %{}))
      |> Map.put(:remaining_args, remaining_args)

    {:ok, execution_options}
  rescue
    e -> {:error, "Failed to parse execution options: #{Exception.message(e)}"}
  end

  defp validate_module_compliance(module) do
    # Verify module exists and is loaded
    case Code.ensure_loaded(module) do
      {:module, ^module} ->
        validate_behavior_implementation(module)

      {:error, reason} ->
        {:error, "Module #{module} could not be loaded: #{reason}"}
    end
  end

  defp validate_behavior_implementation(module) do
    # Check if module implements required behavior (for validation tasks)
    if String.contains?(Atom.to_string(module), ".Validate") do
      behaviors = get_module_behaviors(module)

      if Mix.Tasks.Validate.Behavior in behaviors do
        {:ok, :compliant}
      else
        {:error, "Module #{module} does not implement Mix.Tasks.Validate.Behavior"}
      end
    else
      # Non-validation modules are allowed
      {:ok, :non_validation_task}
    end
  end

  defp get_module_behaviors(module) do
    if function_exported?(module, :__info__, 1) do
      attributes = module.__info__(:attributes)
      # one entry per @behaviour
      Enum.flat_map(
        Keyword.get_values(attributes, :behaviour) ++ Keyword.get_values(attributes, :behavior),
        &List.wrap/1
      )
    else
      []
    end
  end

  defp execute_task_with_context(module, args, options) do
    timeout = Map.get(options, :timeout, :infinity)

    task =
      Task.async(fn ->
        try do
          # Check if module implements the validation behavior
          if function_exported?(module, :validate, 1) do
            # Use behavior-compliant execution
            module.validate(Map.to_list(options))
          else
            # Use standard Mix task execution
            Mix.Task.run(Atom.to_string(module), args)
            {:ok, %{status: :completed, module: module, args: args}}
          end
        rescue
          e ->
            {:error, "Task execution failed: #{Exception.message(e)}"}
        catch
          :exit, reason ->
            {:error, "Task exited: #{inspect(reason)}"}
        end
      end)

    case Task.await(task, timeout) do
      {:ok, result} -> {:ok, result}
      {:error, reason} -> {:error, reason}
    end
  rescue
    e -> {:error, "Coordination failed: #{Exception.message(e)}"}
  end

  defp execute_parallel(tasks, timeout, fail_fast) do
    tasks
    |> Task.async_stream(
      fn {module, args} ->
        execute(module, args, timeout: timeout)
      end,
      timeout: timeout,
      max_concurrency: System.schedulers_online()
    )
    |> Enum.map(fn {:ok, result} -> result end)
    |> handle_parallel_results(fail_fast)
  end

  defp execute_sequential(tasks, fail_fast) do
    Enum.reduce_while(tasks, [], fn {module, args}, acc ->
      case execute(module, args) do
        {:ok, result} ->
          {:cont, [{:ok, result} | acc]}

        {:error, reason} when fail_fast ->
          {:halt, {:error, reason}}

        {:error, reason} ->
          {:cont, [{:error, reason} | acc]}
      end
    end)
    |> case do
      {:error, reason} -> {:error, reason}
      results -> {:ok, Enum.reverse(results)}
    end
  end

  defp handle_parallel_results(results, fail_fast) do
    errors = Enum.filter(results, &match?({:error, _}, &1))

    if fail_fast and errors != [], do: {:error, List.first(errors)}, else: {:ok, results}
  end

  # A failed task fails the run, in parallel and sequential mode alike
  defp aggregate_execution_results(results, total_duration, options) do
    case results do
      {:ok, result_list} ->
        aggregate_mixed_results(result_list, total_duration, options)

      {:error, reason} ->
        {:error,
         %{
           status: :failed,
           reason: reason,
           duration: total_duration,
           timestamp: DateTime.utc_now()
         }}
    end
  end

  defp aggregate_mixed_results(results, duration, options) do
    successful = Enum.count(results, &match?({:ok, _}, &1))
    failed = Enum.count(results, &match?({:error, _}, &1))

    aggregate = %{
      status: if(failed == 0, do: :pass, else: :fail),
      total_tasks: length(results),
      successful: successful,
      failed: failed,
      duration: duration,
      timestamp: DateTime.utc_now(),
      results: if(options[:detailed], do: results, else: [])
    }

    if failed > 0 do
      {:error, aggregate}
    else
      {:ok, aggregate}
    end
  end

  defp handle_execution_result(result, options) do
    case Map.get(result, :status) do
      :pass ->
        unless options[:quiet] do
          Mix.shell().info("✅ Validation passed (#{result[:execution_time]}ms)")
        end

        {:ok, result}

      :fail ->
        unless options[:quiet] do
          Mix.shell().error("❌ Validation failed (#{result[:execution_time]}ms)")
          Enum.each(Map.get(result, :violations, []), &Mix.shell().error("   " <> describe(&1)))
        end

        {:error, result}

      _ ->
        {:ok, result}
    end
  end

  # A violation as `file: message`, or the message alone when it names no file
  defp describe(violation) do
    message = violation[:message] || inspect(violation)

    case violation[:file_path] || violation[:file] do
      nil -> message
      file -> "#{file}: #{message}"
    end
  end

  defp handle_execution_error(reason, module, args, options) do
    unless options[:quiet] do
      Mix.shell().error("❌ Execution failed for #{module}")
      Mix.shell().error("   Reason: #{inspect(reason)}")
      Mix.shell().error("   Args: #{inspect(args)}")
    end

    {:error,
     %{
       module: module,
       args: args,
       reason: reason,
       timestamp: DateTime.utc_now()
     }}
  end

  defp apply_execution_filters(tasks, options) do
    tasks
    |> filter_by_categories(options[:categories])
    |> filter_by_priorities(options[:priorities])
    |> filter_by_exclusions(options[:exclude])
    |> filter_by_inclusions(options[:include_only])
  end

  defp filter_by_categories(tasks, nil), do: tasks

  defp filter_by_categories(tasks, categories) when is_list(categories) do
    Enum.filter(tasks, fn task ->
      task.metadata.category in categories
    end)
  end

  defp filter_by_priorities(tasks, nil), do: tasks

  defp filter_by_priorities(tasks, priorities) when is_list(priorities) do
    Enum.filter(tasks, fn task ->
      task.metadata.priority in priorities
    end)
  end

  defp filter_by_exclusions(tasks, nil), do: tasks

  defp filter_by_exclusions(tasks, exclude) when is_list(exclude) do
    Enum.reject(tasks, fn task ->
      task.validation_type in exclude
    end)
  end

  defp filter_by_inclusions(tasks, nil), do: tasks

  defp filter_by_inclusions(tasks, include) when is_list(include) do
    Enum.filter(tasks, fn task ->
      task.validation_type in include
    end)
  end
end
