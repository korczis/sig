defmodule Mix.Tasks.Llm.Models do
  @moduledoc """
  Comprehensive model management for LLM backends.

  This task provides extensive model management capabilities including
  listing models, getting detailed information, and managing model
  configurations across all supported backends.

  ## Usage

      mix llm.models                           # List all models from all backends
      mix llm.models --backend openai          # List models from specific backend
      mix llm.models --info gpt-4             # Get detailed model information
      mix llm.models --compare                 # Compare models across backends
      mix llm.models --capabilities           # Show model capabilities
      mix llm.models --costs                  # Show cost information

  ## Commands

  - **list**: List available models (default)
  - **info**: Get detailed information about a specific model
  - **compare**: Compare models across backends
  - **capabilities**: Show model capabilities matrix
  - **costs**: Show cost estimates for different models

  ## Examples

      # List all available models
      mix llm.models

      # List OpenAI models with details
      mix llm.models --backend openai --verbose

      # Get information about a specific model
      mix llm.models --info claude-sonnet-5-5

      # Compare models with cost analysis
      mix llm.models --compare --costs

      # Export model information to JSON
      mix llm.models --json --output models.json
  """

  use Mix.Task
  alias Sig.LLM.Client
  require Logger

  @switches [
    backend: :string,
    info: :string,
    compare: :boolean,
    capabilities: :boolean,
    costs: :boolean,
    verbose: :boolean,
    json: :boolean,
    output: :string,
    help: :boolean
  ]

  @aliases [
    b: :backend,
    i: :info,
    c: :compare,
    v: :verbose,
    j: :json,
    o: :output,
    h: :help
  ]

  @impl Mix.Task
  def run(args) do
    {options, [], []} = OptionParser.parse(args, switches: @switches, aliases: @aliases)

    if options[:help] do
      show_help()
    else
      # Start application if needed
      Mix.Task.run("app.start")

      cond do
        options[:info] -> show_model_info(options[:info], options)
        options[:compare] -> compare_models(options)
        options[:capabilities] -> show_capabilities_matrix(options)
        options[:costs] -> show_cost_analysis(options)
        true -> list_models(options)
      end
    end
  end

  defp show_help do
    IO.puts(@moduledoc)
  end

  defp list_models(options) do
    Mix.shell().info("🔍 Discovering available models...")

    backends = get_backends(options)
    model_data = collect_model_data(backends, options[:verbose] || false)

    output_model_list(model_data, options)
  end

  defp get_backends(options) do
    if backend = options[:backend] do
      [String.to_atom(backend)]
    else
      [:test, :openai, :anthropic, :ollama, :lm_studio]
    end
  end

  defp collect_model_data(backends, verbose) do
    results = %{
      timestamp: DateTime.utc_now(),
      backends: [],
      total_models: 0
    }

    backend_results =
      backends
      |> Enum.map(fn backend ->
        if verbose do
          Mix.shell().info("  Checking #{backend}...")
        end

        get_backend_models(backend, verbose)
      end)
      |> Enum.filter(&(&1 != nil))

    total_models = backend_results |> Enum.map(&length(&1.models)) |> Enum.sum()

    %{
      results
      | backends: backend_results,
        total_models: total_models
    }
  end

  defp get_backend_models(backend, verbose) do
    case Client.list_models(backend) do
      {:ok, models} ->
        %{
          backend: backend,
          status: :available,
          models: models,
          count: length(models)
        }

      {:error, reason} ->
        if verbose do
          Mix.shell().info("    #{backend}: Error - #{inspect(reason)}")
        end

        %{
          backend: backend,
          status: :error,
          error: reason,
          models: [],
          count: 0
        }
    end
  end

  defp output_model_list(model_data, options) do
    if options[:json] do
      output_json_models(model_data, options)
    else
      output_console_models(model_data, options)
    end
  end

  defp output_json_models(model_data, options) do
    json = Jason.encode!(model_data, pretty: true)

    if output_file = options[:output] do
      File.write!(output_file, json)
      Mix.shell().info("Model data written to #{output_file}")
    else
      IO.puts(json)
    end
  end

  defp output_console_models(model_data, options) do
    Mix.shell().info("\n📚 LLM Model Directory")
    Mix.shell().info("=" <> String.duplicate("=", 50))
    Mix.shell().info("Generated: #{model_data.timestamp}")
    Mix.shell().info("Total Models: #{model_data.total_models}")
    Mix.shell().info("")

    Enum.each(model_data.backends, fn backend_data ->
      output_backend_models(backend_data, options)
    end)
  end

  defp output_backend_models(backend_data, options) do
    backend_icon = backend_icon(backend_data.backend)

    status_icon =
      case backend_data.status do
        :available -> "✅"
        :error -> "❌"
      end

    Mix.shell().info(
      "#{backend_icon} #{status_icon} #{String.upcase(to_string(backend_data.backend))}"
    )

    case backend_data.status do
      :available ->
        Mix.shell().info("   Available Models: #{backend_data.count}")

        if backend_data.count > 0 do
          output_model_details(backend_data.models, options)
        end

      _ ->
        Mix.shell().info("   Error: #{inspect(backend_data.error)}")
    end

    Mix.shell().info("")
  end

  defp output_model_details(models, options) do
    verbose = options[:verbose] || false

    models
    |> Enum.take(if verbose, do: length(models), else: 5)
    |> Enum.each(fn model ->
      Mix.shell().info("     📋 #{model.name}")

      if verbose do
        Enum.each(model_info_lines(model), &Mix.shell().info("        " <> &1))
      end
    end)

    if not verbose and length(models) > 5 do
      remaining = length(models) - 5
      Mix.shell().info("     ... and #{remaining} more (use --verbose to see all)")
    end
  end

  defp show_model_info(model_name, options) do
    Mix.shell().info("🔍 Searching for model: #{model_name}")

    backends = get_backends(options)
    found_models = find_model_across_backends(model_name, backends)

    if Enum.empty?(found_models) do
      Mix.raise("Model '#{model_name}' not found in any backend")
    else
      output_model_info(found_models, options)
    end
  end

  defp find_model_across_backends(model_name, backends) do
    backends
    |> Enum.flat_map(fn backend ->
      case Client.list_models(backend) do
        {:ok, models} ->
          models
          |> Enum.filter(fn model ->
            String.contains?(String.downcase(model.name), String.downcase(model_name)) or
              String.contains?(
                String.downcase(Map.get(model, :id) || ""),
                String.downcase(model_name)
              )
          end)
          |> Enum.map(&Map.put(&1, :backend, backend))

        {:error, _} ->
          []
      end
    end)
  end

  defp output_model_info(models, options) do
    Mix.shell().info("\n📋 Model Information")
    Mix.shell().info("=" <> String.duplicate("=", 50))

    Enum.each(models, fn model ->
      Mix.shell().info("\n#{backend_icon(model.backend)} #{model.name} (#{model.backend})")
      Mix.shell().info(String.duplicate("-", 40))

      Enum.each(model_info_lines(model), &Mix.shell().info/1)

      # Performance test if requested
      if options[:verbose] do
        Mix.shell().info("\n🏁 Quick Performance Test:")
        test_model_performance(model)
      end
    end)
  end

  @model_info_fields [
    id: "ID",
    description: "Description",
    provider: "Provider",
    max_tokens: "Max Tokens",
    context_window: "Context Window",
    capabilities: "Capabilities",
    cost_per_input_token: "Input Cost per Token",
    cost_per_output_token: "Output Cost per Token",
    size_bytes: "Size",
    parameter_count: "Parameters"
  ]

  @doc false
  # Every field is optional: each backend reports its own subset (the test backend no id)
  def model_info_lines(model) do
    for {key, label} <- @model_info_fields,
        value = Map.get(model, key),
        value not in [[], model.name] do
      "#{label}: #{format_model_field(key, value)}"
    end
  end

  defp format_model_field(:capabilities, capabilities), do: Enum.join(capabilities, ", ")

  defp format_model_field(key, cost) when key in [:cost_per_input_token, :cost_per_output_token],
    do: "$#{cost}"

  defp format_model_field(:size_bytes, bytes),
    do: "#{format_number(round(bytes / (1024 * 1024)))} MB"

  defp format_model_field(key, number)
       when key in [:max_tokens, :context_window, :parameter_count],
       do: format_number(number)

  defp format_model_field(_key, value), do: to_string(value)

  defp test_model_performance(model) do
    start_time = System.monotonic_time(:millisecond)

    result =
      Client.generate("Hello!", %{
        backend: model.backend,
        model: model.name,
        max_tokens: 10,
        timeout: 30_000
      })

    end_time = System.monotonic_time(:millisecond)
    duration = end_time - start_time

    case result do
      {:ok, response} ->
        Mix.shell().info("  ✅ Response time: #{duration}ms")
        Mix.shell().info("  📊 Tokens used: #{response.metadata.tokens_used}")

        # Backends leave the cost out (nil) for a model they have no price for
        if cost = Map.get(response.metadata, :estimated_cost_usd) do
          Mix.shell().info("  💰 Estimated cost: $#{Float.round(cost / 1, 6)}")
        end

      {:error, reason} ->
        Mix.shell().info("  ❌ Test failed: #{inspect(reason)}")
    end
  end

  defp compare_models(options) do
    Mix.shell().info("⚖️  Comparing models across backends...")

    backends = get_backends(options)
    comparison_data = build_comparison_matrix(backends)

    output_model_comparison(comparison_data, options)
  end

  defp build_comparison_matrix(backends) do
    all_models =
      backends
      |> Enum.flat_map(fn backend ->
        case Client.list_models(backend) do
          {:ok, models} -> Enum.map(models, &Map.put(&1, :backend, backend))
          {:error, _} -> []
        end
      end)

    # Group by similar models (basic name matching)
    grouped =
      all_models
      |> Enum.group_by(fn model ->
        cond do
          String.contains?(String.downcase(model.name), "gpt") -> "GPT Family"
          String.contains?(String.downcase(model.name), "claude") -> "Claude Family"
          String.contains?(String.downcase(model.name), "llama") -> "Llama Family"
          String.contains?(String.downcase(model.name), "mistral") -> "Mistral Family"
          true -> "Other"
        end
      end)

    %{
      timestamp: DateTime.utc_now(),
      total_models: length(all_models),
      backends_compared: backends,
      families: grouped
    }
  end

  defp output_model_comparison(comparison_data, _options) do
    Mix.shell().info("\n⚖️  Model Comparison Matrix")
    Mix.shell().info("=" <> String.duplicate("=", 60))
    Mix.shell().info("Generated: #{comparison_data.timestamp}")
    Mix.shell().info("Total Models: #{comparison_data.total_models}")
    Mix.shell().info("Backends: #{Enum.join(comparison_data.backends_compared, ", ")}")
    Mix.shell().info("")

    Enum.each(comparison_data.families, fn {family, models} ->
      if length(models) > 0 do
        Mix.shell().info("🏷️  #{family} (#{length(models)} models)")

        models
        |> Enum.sort_by(& &1.name)
        |> Enum.each(fn model ->
          Mix.shell().info("  #{backend_icon(model.backend)} #{model.name}#{context_info(model)}")
        end)

        Mix.shell().info("")
      end
    end)
  end

  defp show_capabilities_matrix(options) do
    Mix.shell().info("🛠️  Model Capabilities Matrix")

    backends = get_backends(options)
    capabilities_data = build_capabilities_matrix(backends)

    output_capabilities_matrix(capabilities_data, options)
  end

  defp build_capabilities_matrix(backends) do
    all_models =
      backends
      |> Enum.flat_map(fn backend ->
        case Client.list_models(backend) do
          {:ok, models} -> Enum.map(models, &Map.put(&1, :backend, backend))
          {:error, _} -> []
        end
      end)

    # Collect all unique capabilities
    all_capabilities =
      all_models
      |> Enum.flat_map(&(&1.capabilities || []))
      |> Enum.uniq()
      |> Enum.sort()

    %{
      timestamp: DateTime.utc_now(),
      models: all_models,
      capabilities: all_capabilities
    }
  end

  defp output_capabilities_matrix(capabilities_data, _options) do
    Mix.shell().info("\n🛠️  Model Capabilities Matrix")
    Mix.shell().info("=" <> String.duplicate("=", 60))

    capabilities = capabilities_data.capabilities
    models = capabilities_data.models

    if Enum.empty?(capabilities) do
      Mix.shell().info("No capability information available")
    else
      # Header
      Mix.shell().info(String.pad_trailing("Model", 25) <> " " <> Enum.join(capabilities, " "))
      Mix.shell().info(String.duplicate("-", 80))

      # Model rows
      Enum.each(models, fn model ->
        model_name = String.pad_trailing("#{model.name} (#{model.backend})", 25)

        Mix.shell().info(model_name <> " " <> capability_indicators(model, capabilities))
      end)
    end
  end

  defp show_cost_analysis(options) do
    Mix.shell().info("💰 Model Cost Analysis")

    backends = get_backends(options)
    cost_data = build_cost_analysis(backends)

    output_cost_analysis(cost_data, options)
  end

  defp build_cost_analysis(backends) do
    models_with_costs =
      backends
      |> Enum.flat_map(fn backend ->
        case Client.list_models(backend) do
          {:ok, models} ->
            models
            |> Enum.map(&Map.put(&1, :backend, backend))
            # A backend leaves the price out (nil) for a model it cannot price
            |> Enum.filter(&is_number(Map.get(&1, :cost_per_input_token)))

          {:error, _} ->
            []
        end
      end)

    %{
      timestamp: DateTime.utc_now(),
      models: models_with_costs,
      sample_calculations: calculate_sample_costs(models_with_costs)
    }
  end

  defp calculate_sample_costs(models) do
    sample_scenarios = [
      %{name: "Short Query", tokens: 100},
      %{name: "Medium Document", tokens: 1000},
      %{name: "Long Analysis", tokens: 10_000}
    ]

    Enum.map(models, fn model ->
      costs =
        Enum.map(sample_scenarios, fn scenario ->
          %{
            scenario: scenario.name,
            tokens: scenario.tokens,
            input_cost: model.cost_per_input_token * scenario.tokens,
            output_cost: (Map.get(model, :cost_per_output_token) || 0.0) * scenario.tokens
          }
        end)

      %{model: model.name, backend: model.backend, scenarios: costs}
    end)
  end

  defp output_cost_analysis(cost_data, _options) do
    Mix.shell().info("\n💰 Model Cost Analysis")
    Mix.shell().info("=" <> String.duplicate("=", 60))
    Mix.shell().info("Generated: #{cost_data.timestamp}")
    Mix.shell().info("")

    if Enum.empty?(cost_data.models) do
      Mix.shell().info("No cost information available for any models")
    else
      Enum.each(cost_data.sample_calculations, fn model_calc ->
        Mix.shell().info(
          "#{backend_icon(model_calc.backend)} #{model_calc.model} (#{model_calc.backend})"
        )

        Enum.each(model_calc.scenarios, fn scenario ->
          Mix.shell().info(
            "  #{scenario.scenario} (#{scenario.tokens} tokens): #{scenario_cost(scenario)}"
          )
        end)

        Mix.shell().info("")
      end)
    end
  end

  defp backend_icon(:test), do: "🧪"
  defp backend_icon(:openai), do: "🤖"
  defp backend_icon(:anthropic), do: "🧠"
  defp backend_icon(:ollama), do: "🦙"
  defp backend_icon(:lm_studio), do: "🏠"
  defp backend_icon(_backend), do: "⚙️"

  # Every backend reports a model's context window
  defp context_info(model), do: " (#{format_number(model.context_window)} ctx)"

  # One column per capability, as wide as its header: a check mark where the model has it
  defp capability_indicators(model, capabilities) do
    model_capabilities = Map.get(model, :capabilities) || []

    Enum.map_join(capabilities, " ", fn cap ->
      mark = if cap in model_capabilities, do: "✓", else: ""
      String.pad_trailing(mark, String.length(to_string(cap)))
    end)
  end

  # What the scenario's tokens cost as prompt and as completion tokens
  defp scenario_cost(%{input_cost: input, output_cost: output}) when input == 0 and output == 0,
    do: "free"

  defp scenario_cost(%{input_cost: input, output_cost: output}),
    do: "$#{Float.round(input / 1, 6)} as input, $#{Float.round(output / 1, 6)} as output"

  defp format_number(number) when is_integer(number) and number >= 1000 do
    number
    |> Integer.to_string()
    |> String.graphemes()
    |> Enum.reverse()
    |> Enum.chunk_every(3)
    |> Enum.map(&Enum.join/1)
    |> Enum.join(",")
    |> String.reverse()
  end

  defp format_number(number), do: to_string(number)
end
