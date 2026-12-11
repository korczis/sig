defmodule Mix.Tasks.Models.Build do
  @moduledoc """
  Build a model from its Modelfile configuration.

  ## Usage

      mix models.build <model_name> [options]

  ## Examples

      mix models.build prismatic-sig
      mix models.build prismatic-sig --force
      mix models.build qwen2.5 --dry-run

  ## Options

    * `--force` - Force rebuild even if model exists
    * `--dry-run` - Show what would be built without executing
    * `--validate-only` - Only validate configuration without building
    * `--verbose` - Enable verbose output

  This task wraps the shell script `models/scripts/build.sh` and provides
  Elixir-native model building functionality following ADR-0009 dot notation
  requirements.
  """

  use Mix.Task

  @shortdoc "Build a model from its Modelfile configuration"

  @switches [
    force: :boolean,
    dry_run: :boolean,
    validate_only: :boolean,
    verbose: :boolean,
    help: :boolean
  ]

  @aliases [
    f: :force,
    n: :dry_run,
    v: :verbose,
    h: :help
  ]

  def run(args) do
    {opts, parsed_args} = OptionParser.parse!(args, switches: @switches, aliases: @aliases)

    cond do
      opts[:help] ->
        show_help()

      length(parsed_args) == 1 ->
        [model_name] = parsed_args
        build_model(model_name, opts)

      Enum.empty?(parsed_args) ->
        Mix.shell().error("Model name is required")
        show_usage()

      true ->
        Mix.shell().error("Multiple model names provided. Use one at a time.")
        show_usage()
    end
  end

  defp build_model(model_name, opts) do
    Mix.shell().info("🚀 Building model: #{model_name}")

    # Validate model directory exists
    models_dir = Path.join(File.cwd!(), "models")
    model_dir = Path.join(models_dir, model_name)

    cond do
      !File.dir?(model_dir) ->
        Mix.shell().error("Model directory does not exist: #{model_dir}")
        Mix.shell().info("Available models:")
        list_available_models()

      !File.exists?(Path.join(model_dir, "Modelfile")) ->
        Mix.shell().error("Modelfile not found: #{Path.join(model_dir, "Modelfile")}")

      !check_dependencies() ->
        Mix.shell().error("Missing required dependencies")

      opts[:dry_run] ->
        show_dry_run(model_name, opts)

      true ->
        execute_build(model_name, opts)
    end
  end

  defp show_dry_run(model_name, opts) do
    models_dir = Path.join(File.cwd!(), "models")
    build_script = Path.join([models_dir, "scripts", "build.sh"])
    cmd_args = build_command_args(model_name, opts)

    Mix.shell().info("🔍 Dry run - would execute:")
    Mix.shell().info("#{build_script} #{Enum.join(cmd_args, " ")}")
  end

  defp execute_build(model_name, opts) do
    models_dir = Path.join(File.cwd!(), "models")
    build_script = Path.join([models_dir, "scripts", "build.sh"])
    cmd_args = build_command_args(model_name, opts)

    case System.cmd(build_script, cmd_args, stderr_to_stdout: true, into: IO.stream()) do
      {_, 0} ->
        Mix.shell().info("✅ Model built successfully: #{model_name}")
        suggest_next_steps(model_name)

      {output, exit_code} ->
        Mix.shell().error("❌ Model build failed (exit code: #{exit_code})")
        Mix.shell().error(output)
    end
  end

  defp build_command_args(model_name, opts) do
    base_args = [model_name]

    base_args
    |> maybe_add_flag(opts[:force], "--force")
    |> maybe_add_flag(opts[:verbose], "--verbose")
    |> maybe_add_flag(opts[:validate_only], "--validate-only")
  end

  defp maybe_add_flag(args, true, flag), do: [flag | args]
  defp maybe_add_flag(args, _false_or_nil, _flag), do: args

  defp check_dependencies do
    case System.find_executable("ollama") do
      nil ->
        Mix.shell().error("Ollama is not installed or not in PATH")
        Mix.shell().info("Install from: https://ollama.com/")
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
      |> Enum.each(fn model -> Mix.shell().info("  - #{model}") end)
    else
      Mix.shell().info("  No models directory found")
    end
  end

  defp suggest_next_steps(model_name) do
    Mix.shell().info("")
    Mix.shell().info("📋 Next steps:")
    Mix.shell().info("  1. Test the model: mix models.smoke #{model_name}")
    Mix.shell().info("  2. Run evaluation: just models-eval #{model_name}")
    Mix.shell().info("  3. Start interactive session: ollama run #{model_name}")
  end

  defp show_help do
    Mix.shell().info("""
    mix models.build - Build a model from its Modelfile configuration

    Usage:
        mix models.build <model_name> [options]

    Arguments:
        model_name    Name of the model to build (e.g., prismatic-sig)

    Options:
        --force           Force rebuild even if model exists
        --dry-run         Show what would be built without executing
        --validate-only   Only validate configuration without building
        --verbose         Enable verbose output
        --help            Show this help message

    Examples:
        mix models.build prismatic-sig
        mix models.build prismatic-sig --force
        mix models.build --dry-run qwen2.5
        mix models.build --validate-only prismatic-sig

    Available models:
    """)

    list_available_models()
  end

  defp show_usage do
    Mix.shell().info("Usage: mix models.build <model_name> [options]")
    Mix.shell().info("Run 'mix models.build --help' for detailed information")
  end
end
