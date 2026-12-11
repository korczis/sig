defmodule Mix.Tasks.Models.Smoke do
  @moduledoc """
  Run smoke tests on models to validate basic functionality.

  ## Usage

      mix models.smoke [model_name] [options]

  ## Examples

      mix models.smoke prismatic-sig
      mix models.smoke --all
      mix models.smoke prismatic-sig --quick
      mix models.smoke --all --verbose

  ## Options

    * `--all` - Test all available models
    * `--quick` - Run quick tests only (skip comprehensive tests)
    * `--verbose` - Enable verbose output
    * `--timeout SECONDS` - Set timeout for individual tests (default: 30)

  This task wraps the shell script `models/scripts/smoke.sh` and provides
  Elixir-native smoke testing functionality following ADR-0009 dot notation
  requirements.
  """

  use Mix.Task

  @shortdoc "Run smoke tests on models"

  @switches [
    all: :boolean,
    quick: :boolean,
    verbose: :boolean,
    timeout: :integer,
    help: :boolean
  ]

  @aliases [
    a: :all,
    q: :quick,
    v: :verbose,
    t: :timeout,
    h: :help
  ]

  def run(args) do
    {opts, parsed_args} = OptionParser.parse!(args, switches: @switches, aliases: @aliases)

    cond do
      opts[:help] ->
        show_help()

      opts[:all] ->
        smoke_test_all_models(opts)

      length(parsed_args) == 1 ->
        [model_name] = parsed_args
        smoke_test_model(model_name, opts)

      true ->
        Mix.shell().error("Model name is required unless --all is specified")
        show_usage()
    end
  end

  defp smoke_test_model(model_name, opts) do
    Mix.shell().info("🧪 Running smoke tests for: #{model_name}")

    cond do
      !model_exists?(model_name) ->
        Mix.shell().error("Model not found in Ollama: #{model_name}")
        Mix.shell().info("Build the model first: mix models.build #{model_name}")

      !check_dependencies() ->
        Mix.shell().error("Missing required dependencies")

      true ->
        execute_smoke_tests(model_name, opts)
    end
  end

  defp execute_smoke_tests(model_name, opts) do
    models_dir = Path.join(File.cwd!(), "models")
    smoke_script = Path.join([models_dir, "scripts", "smoke.sh"])
    cmd_args = build_smoke_args(model_name, opts)

    case System.cmd(smoke_script, cmd_args, stderr_to_stdout: true, into: IO.stream()) do
      {_, 0} ->
        Mix.shell().info("✅ All smoke tests passed for: #{model_name}")
        suggest_next_steps(model_name)

      {_output, exit_code} ->
        Mix.shell().error(
          "❌ Some smoke tests failed for: #{model_name} (exit code: #{exit_code})"
        )

        Mix.shell().info("Review the output above for specific failure details")
    end
  end

  defp smoke_test_all_models(opts) do
    Mix.shell().info("🧪 Running smoke tests for all available models")

    available_models = list_available_models()

    if Enum.empty?(available_models) do
      Mix.shell().error("No models found")
    else
      results = test_all_models(available_models, opts)
      print_summary_report(results)
    end
  end

  defp test_all_models(models, opts) do
    models
    |> Enum.map(fn model_name ->
      Mix.shell().info("")
      Mix.shell().info("Testing model: #{model_name}")

      cond do
        !model_exists?(model_name) ->
          Mix.shell().info("⚠️  Model not built: #{model_name}")
          {model_name, :not_built}

        run_smoke_test_silent(model_name, opts) == 0 ->
          {model_name, :passed}

        true ->
          {model_name, :failed}
      end
    end)
  end

  defp run_smoke_test_silent(model_name, opts) do
    models_dir = Path.join(File.cwd!(), "models")
    smoke_script = Path.join([models_dir, "scripts", "smoke.sh"])
    cmd_args = build_smoke_args(model_name, opts)

    case System.cmd(smoke_script, cmd_args, stderr_to_stdout: true) do
      {_output, exit_code} -> exit_code
    end
  end

  defp build_smoke_args(model_name, opts) do
    base_args = [model_name]

    base_args
    |> maybe_add_flag(opts[:quick], "--quick")
    |> maybe_add_flag(opts[:verbose], "--verbose")
    |> maybe_add_option(opts[:timeout], "--timeout")
  end

  defp maybe_add_flag(args, true, flag), do: [flag | args]
  defp maybe_add_flag(args, _false_or_nil, _flag), do: args

  defp maybe_add_option(args, nil, _option), do: args
  defp maybe_add_option(args, value, option), do: [option, to_string(value) | args]

  defp model_exists?(model_name) do
    case System.cmd("ollama", ["list"], stderr_to_stdout: true) do
      {output, 0} ->
        output
        |> String.split("\n")
        |> Enum.any?(&String.starts_with?(&1, model_name))

      _ ->
        false
    end
  end

  defp check_dependencies do
    case System.find_executable("ollama") do
      nil ->
        Mix.shell().error("Ollama is not installed or not in PATH")
        false

      _path ->
        true
    end
  end

  defp list_available_models do
    models_dir = Path.join(File.cwd!(), "models")

    if File.dir?(models_dir) do
      models_dir
      |> File.ls!()
      |> Enum.filter(fn name ->
        model_dir = Path.join(models_dir, name)

        File.dir?(model_dir) && name != "scripts" &&
          File.exists?(Path.join(model_dir, "Modelfile"))
      end)
    else
      []
    end
  end

  defp print_summary_report(results) do
    Mix.shell().info("")
    Mix.shell().info("📊 Smoke Test Summary")
    Mix.shell().info("=" <> String.duplicate("=", 30))

    {passed, failed, not_built} = categorize_results(results)

    Enum.each(results, fn {model_name, status} ->
      case status do
        :passed -> Mix.shell().info("✅ #{model_name} - All tests passed")
        :failed -> Mix.shell().error("❌ #{model_name} - Some tests failed")
        :not_built -> Mix.shell().info("⚠️  #{model_name} - Not built")
      end
    end)

    Mix.shell().info("")

    Mix.shell().info(
      "📈 Results: #{length(passed)} passed, #{length(failed)} failed, #{length(not_built)} not built"
    )

    if length(failed) > 0 do
      Mix.shell().info("🔍 Failed models: #{Enum.join(failed, ", ")}")
    end

    if length(not_built) > 0 do
      Mix.shell().info("🚧 Not built: #{Enum.join(not_built, ", ")}")
    end
  end

  defp categorize_results(results) do
    results
    |> Enum.reduce({[], [], []}, fn {model, status}, {passed, failed, not_built} ->
      case status do
        :passed -> {[model | passed], failed, not_built}
        :failed -> {passed, [model | failed], not_built}
        :not_built -> {passed, failed, [model | not_built]}
      end
    end)
  end

  defp suggest_next_steps(model_name) do
    Mix.shell().info("")
    Mix.shell().info("📋 Next steps:")
    Mix.shell().info("  1. Run comprehensive evaluation: just models-eval #{model_name}")
    Mix.shell().info("  2. Start interactive session: ollama run #{model_name}")
    Mix.shell().info("  3. Deploy to environment: just models-deploy #{model_name} dev")
  end

  defp show_help do
    Mix.shell().info("""
    mix models.smoke - Run smoke tests on models

    Usage:
        mix models.smoke [model_name] [options]

    Arguments:
        model_name    Name of the model to test (optional if --all is used)

    Options:
        --all             Test all available models
        --quick           Run quick tests only (skip comprehensive tests)
        --verbose         Enable verbose output
        --timeout SECONDS Set timeout for individual tests (default: 30)
        --help            Show this help message

    Examples:
        mix models.smoke prismatic-sig
        mix models.smoke --all
        mix models.smoke prismatic-sig --quick
        mix models.smoke --all --verbose --timeout 45

    Available models:
    """)

    list_available_models()
    |> Enum.each(fn model -> Mix.shell().info("  - #{model}") end)
  end

  defp show_usage do
    Mix.shell().info("Usage: mix models.smoke [model_name] [options]")
    Mix.shell().info("Run 'mix models.smoke --help' for detailed information")
  end
end
