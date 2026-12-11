defmodule Mix.Tasks.Osint.ValidateProviders do
  @moduledoc """
  Checks every OSINT provider under `lib/sig/osint/providers` against the provider
  contract. A provider is a file that declares `@behaviour Sig.OSINT.Provider` or
  `@behaviour Sig.OSINT.Behaviour`.

  Errors (always fail the task):

    * the file names no module, the module does not load, or it implements neither
      interface (`Sig.OSINT.ProviderAdapter.adapt_provider/1`);
    * the module has no `provider_info/0`: `Sig.OSINT.Providers.provider_exists?/1`
      requires it, so the provider would be invisible to the registry and the UI;
    * its metadata (`Sig.OSINT.ProviderAdapter.get_provider_info/1`, what
      `Sig.OSINT.ProviderRegistry` stores) lacks a required key or has the wrong type:
      `:id` (atom), `:name` and `:country` (non-empty strings), `:primary` (boolean),
      `:priority` (integer), `:reliability` (0..1), `:features` (list), and `:live`
      (boolean) on a `Sig.OSINT.Provider` module;
    * two providers share an id (the registry keeps one of them);
    * the source fabricates results (`defp mock_search_results`, `for i <- 1..max_results`);
    * a generated stub (`Sig.OSINT.ProviderGenerator.marker/0`) does not say `live: false`,
      or breaks the stub contract: `search/2`, `get_documents/2` and
      `get_relationships/2` return `{:ok, []}`, `get_entity/2` returns
      `{:error, :not_found}`.

  Warnings (fail with `--strict`):

    * a stub that differs from its regeneration (run `mix osint.generate_providers`).

  Exemptions (`provider_info_pending/0`): a provider that may lack `provider_info/0` for a
  written reason. Every run lists them, and an exemption that no longer applies is an
  error, so the list only shrinks.

  ## Usage

      mix osint.validate_providers [--strict] [--provider=ID] [--verbose]

  `--provider` limits the report to the provider whose id (or file name) is ID.
  """

  use Mix.Task

  alias Sig.OSINT.{ProviderAdapter, ProviderGenerator}

  @shortdoc "Check every OSINT provider against the provider contract"

  @requirements ["compile"]

  @providers_dir "lib/sig/osint/providers"

  @behaviour_line ~r/^\s*@behaviour Sig\.OSINT\.(Provider|Behaviour)$/m
  @fabrication ~r/defp mock_search_results|for i <- 1\.\.max_results/

  # Providers allowed to lack provider_info/0, with the reason; the list only shrinks
  @provider_info_pending %{}

  @checks [
    id: &is_atom/1,
    name: &__MODULE__.non_empty_string?/1,
    country: &__MODULE__.non_empty_string?/1,
    primary: &is_boolean/1,
    priority: &is_integer/1,
    reliability: &__MODULE__.share?/1,
    features: &is_list/1
  ]

  @impl Mix.Task
  def run(args), do: run(args, @provider_info_pending)

  @doc """
  `run/1` with the exemptions `pending` in place of `provider_info_pending/0`.
  """
  @spec run([String.t()], %{module() => String.t()}) :: :ok
  def run(args, pending) do
    {opts, _argv, invalid} =
      OptionParser.parse(args, strict: [strict: :boolean, provider: :string, verbose: :boolean])

    if invalid != [] do
      Mix.raise("Unknown or invalid options: #{inspect(invalid)}")
    end

    report = validate(@providers_dir, only: opts[:provider], pending: pending)

    if report.providers == 0 do
      Mix.raise("No provider matches #{inspect(opts[:provider] || @providers_dir)}")
    end

    if opts[:verbose] do
      Enum.each(report.modules, &Mix.shell().info("  checked #{inspect(&1)}"))
    end

    Enum.each(report.exempt, fn {module, reason} ->
      Mix.shell().info("  exempt: #{inspect(module)} lacks provider_info/0: #{reason}")
    end)

    Enum.each(report.errors, &Mix.shell().error("  error: #{format(&1)}"))
    Enum.each(report.warnings, &Mix.shell().info("  warning: #{format(&1)}"))

    summary =
      "#{report.providers} providers (#{report.stubs} stubs): " <>
        "#{length(report.errors)} errors, #{length(report.warnings)} warnings"

    failed? = report.errors != [] or (opts[:strict] == true and report.warnings != [])

    if failed?, do: Mix.raise(summary), else: Mix.shell().info(summary)
  end

  @doc """
  The providers allowed to lack `provider_info/0`, each with its reason.
  """
  @spec provider_info_pending() :: %{module() => String.t()}
  def provider_info_pending, do: @provider_info_pending

  @doc """
  The contract report of the providers under `dir`: counts, the modules checked,
  `{module_or_path, problem}` errors and warnings, and the `{module, reason}` exemptions
  that applied.

  Options: `:only`, the id or file name of the one provider to report; `:pending`, the
  exemptions (default `provider_info_pending/0`).
  """
  @spec validate(Path.t(), keyword()) :: %{
          providers: non_neg_integer(),
          stubs: non_neg_integer(),
          modules: [module()],
          errors: [{module() | Path.t(), term()}],
          warnings: [{module() | Path.t(), term()}],
          exempt: [{module(), String.t()}]
        }
  def validate(dir, opts \\ []) do
    only = opts[:only]
    pending = Keyword.get(opts, :pending, @provider_info_pending)

    providers =
      dir
      |> Path.join("**/*.ex")
      |> Path.wildcard()
      |> Enum.sort()
      |> Enum.map(&{&1, File.read!(&1)})
      |> Enum.filter(fn {_path, source} -> source =~ @behaviour_line end)
      |> Enum.map(&load/1)

    selected = Enum.filter(providers, &selected?(&1, only))

    findings = Enum.map(selected, &check(&1, pending))
    errors = Enum.flat_map(findings, &elem(&1, 0)) ++ duplicate_ids(providers, selected)

    exempt =
      for %{module: module} <- selected,
          reason = pending[module],
          is_binary(reason),
          not function_exported?(module, :provider_info, 0),
          do: {module, reason}

    %{
      providers: length(selected),
      stubs: Enum.count(selected, &ProviderGenerator.stub?(&1.source)),
      modules: Enum.map(selected, & &1.module),
      errors: errors,
      warnings: Enum.flat_map(findings, &elem(&1, 1)),
      exempt: exempt
    }
  end

  @doc false
  def non_empty_string?(value), do: is_binary(value) and value != ""

  @doc false
  def share?(value), do: is_number(value) and value >= 0 and value <= 1

  defp load({path, source}) do
    module =
      case Regex.run(~r/^defmodule\s+([A-Za-z0-9_.]+)\s+do/m, source) do
        [_, name] -> Module.concat([name])
        nil -> nil
      end

    adapted =
      with true <- is_atom(module) and Code.ensure_loaded?(module),
           {:ok, adapted} <- ProviderAdapter.adapt_provider(module) do
        adapted
      else
        _ -> nil
      end

    info = if adapted, do: ProviderAdapter.get_provider_info(adapted)
    %{path: path, source: source, module: module, adapted: adapted, info: info}
  end

  defp selected?(_provider, nil), do: true

  defp selected?(provider, only) do
    Path.basename(provider.path, ".ex") == only or
      (is_map(provider.info) and to_string(provider.info[:id]) == only)
  end

  defp check(%{adapted: nil, module: nil, path: path}, _pending), do: {[{path, :no_module}], []}

  defp check(%{adapted: nil, module: module}, _pending) do
    problem = if Code.ensure_loaded?(module), do: :unsupported_interface, else: :not_loaded
    {[{module, problem}], []}
  end

  defp check(provider, pending) do
    subject = provider.module

    errors =
      provider_info_problems(provider, pending) ++
        metadata_problems(provider) ++
        fabrication(provider) ++
        if(ProviderGenerator.stub?(provider.source), do: stub_problems(provider), else: [])

    warnings =
      with true <- ProviderGenerator.stub?(provider.source),
           {:ok, regenerated} when regenerated != provider.source <-
             ProviderGenerator.regenerate(provider.source) do
        [:stale_stub]
      else
        _ -> []
      end

    {Enum.map(errors, &{subject, &1}), Enum.map(warnings, &{subject, &1})}
  end

  defp provider_info_problems(%{module: module}, pending) do
    case {function_exported?(module, :provider_info, 0), Map.has_key?(pending, module)} do
      {true, true} -> [:exemption_no_longer_applies]
      {true, false} -> []
      {false, true} -> []
      {false, false} -> [:no_provider_info]
    end
  end

  defp metadata_problems(%{adapted: adapted, info: info}) do
    checks =
      case adapted do
        {:provider, _module} -> @checks ++ [live: &is_boolean/1]
        {:behaviour, _module} -> @checks
      end

    for {key, valid?} <- checks,
        problem = key_problem(info, key, valid?),
        do: problem
  end

  defp key_problem(info, key, valid?) do
    case Map.fetch(info, key) do
      :error -> {:missing, key}
      {:ok, value} -> if valid?.(value), do: nil, else: {:invalid, key, value}
    end
  end

  defp fabrication(%{source: source}) do
    if source =~ @fabrication, do: [:fabricates_results], else: []
  end

  defp stub_problems(%{module: module, info: info, source: source}) do
    live = if info[:live] == false, do: [], else: [{:stub_not_marked_live_false, info[:live]}]

    regenerable =
      case ProviderGenerator.regenerate(source) do
        {:ok, _source} -> []
        {:error, reason} -> [{:stub_not_regenerable, reason}]
      end

    calls = [
      {:search, ["Skoda Auto", [max_results: 5]], {:ok, []}},
      {:search, [%{id: "00027006"}, []], {:ok, []}},
      {:get_entity, ["00027006", []], {:error, :not_found}},
      {:get_documents, ["00027006", [max_results: 5]], {:ok, []}},
      {:get_relationships, ["00027006", [max_results: 5]], {:ok, []}}
    ]

    contract =
      for {fun, args, expected} <- calls,
          (result = apply(module, fun, args)) != expected,
          do: {:stub_contract, fun, result}

    live ++ regenerable ++ contract
  end

  defp duplicate_ids(providers, selected) do
    selected_modules = MapSet.new(selected, & &1.module)

    providers
    |> Enum.filter(&is_map(&1.info))
    |> Enum.group_by(& &1.info[:id])
    |> Enum.filter(fn {_id, group} -> length(group) > 1 end)
    |> Enum.flat_map(fn {id, group} ->
      for provider <- group,
          provider.module in selected_modules,
          do: {provider.module, {:duplicate_id, id}}
    end)
  end

  defp format({subject, problem}), do: "#{inspect(subject)}: #{inspect(problem)}"
end
