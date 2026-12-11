defmodule Mix.Tasks.Osint.GenerateProviders do
  @moduledoc """
  Regenerates, checks and creates the OSINT provider stubs (`Sig.OSINT.ProviderGenerator`).

  A stub is a provider without a live data source: `provider_info/0` says `live: false`,
  searches return no results and entity lookups `{:error, :not_found}`. Each stub is
  regenerated from its own `@moduledoc` and `provider_info/0`. A hand-written provider (a
  file without the generator's marker line) is never touched.

  ## Usage

      mix osint.generate_providers [selection] [--check | --dry-run] [--verbose]
      mix osint.generate_providers --new=ID --name=NAME --country=CODE [definition]

  ## Selection (default: every stub)

      --all                    Every stub under lib/sig/osint/providers
      --id=ID                  The stub whose provider_info/0 id (or file name) is ID
      --country=CODE           Stubs of a country
      --feature=NAME           Stubs with a feature
      --primary                Primary stubs
      --min-reliability=VALUE  Stubs with reliability >= VALUE
      --remaining              Nothing: every registered provider has a module

  ## Modes

      --check                  Write nothing; fail when a stub differs from its regeneration
      --dry-run                Write nothing; list the stubs a regeneration would change
      --verbose                List every selected stub

  ## A new stub

      --new=ID --name=NAME --country=CODE [--features=a,b] [--priority=N]
      [--reliability=VALUE] [--primary] [--description=TEXT]

  writes `lib/sig/osint/providers/ID.ex` unless that file exists. Generate its tests with
  `scripts/generate_simple_provider_tests.exs` and `scripts/generate_provider_test_queries.exs`.

  ## Examples

      mix osint.generate_providers
      mix osint.generate_providers --check
      mix osint.generate_providers --id=katastr --dry-run
      mix osint.generate_providers --new=katastr --name="Katastr nemovitostí" --country=CZ
  """

  use Mix.Task

  alias Sig.OSINT.ProviderGenerator

  @shortdoc "Regenerate, check or create the OSINT provider stubs"

  @requirements ["compile"]

  @providers_dir "lib/sig/osint/providers"

  @switches [
    all: :boolean,
    remaining: :boolean,
    id: :string,
    country: :string,
    feature: :string,
    primary: :boolean,
    min_reliability: :float,
    check: :boolean,
    dry_run: :boolean,
    verbose: :boolean,
    new: :string,
    name: :string,
    features: :string,
    priority: :integer,
    reliability: :float,
    description: :string
  ]

  @impl Mix.Task
  def run(args) do
    {opts, _argv, invalid} = OptionParser.parse(args, strict: @switches)

    if invalid != [] do
      Mix.raise("Unknown or invalid options: #{inspect(invalid)}")
    end

    cond do
      opts[:new] -> create(opts)
      opts[:remaining] -> remaining()
      true -> regenerate(opts)
    end
  end

  defp remaining do
    Mix.shell().info(
      "Every registered provider has a module; none remain. " <>
        "Use --new=ID to create a stub, or no selection to regenerate the stubs."
    )
  end

  defp create(opts) do
    info =
      %{
        id: String.to_atom(opts[:new]),
        name: opts[:name],
        country: opts[:country],
        primary: Keyword.get(opts, :primary, false),
        priority: Keyword.get(opts, :priority, 5),
        reliability: Keyword.get(opts, :reliability, 0.5),
        features: features(opts[:features]),
        description: opts[:description]
      }
      |> Map.reject(fn {_key, value} -> is_nil(value) end)

    case ProviderGenerator.generate_provider(info, @providers_dir) do
      {:ok, path} ->
        Mix.shell().info("Created #{path}")

      {:error, {:exists, path}} ->
        Mix.raise("#{path} exists; a provider is never overwritten")

      {:error, {:missing_fields, fields}} ->
        Mix.raise("A new stub needs #{Enum.map_join(fields, ", ", &"--#{&1}")}")
    end
  end

  defp features(nil), do: [:entity_search]

  defp features(list) do
    list |> String.split(",", trim: true) |> Enum.map(&(&1 |> String.trim() |> String.to_atom()))
  end

  defp regenerate(opts) do
    stubs =
      @providers_dir
      |> ProviderGenerator.stub_files()
      |> Enum.map(&load/1)
      |> Enum.filter(&selected?(&1, opts))

    if opts[:id] && stubs == [] do
      Mix.raise("No stub with ID #{opts[:id]} (hand-written providers are never regenerated)")
    end

    if opts[:verbose] do
      Enum.each(stubs, fn stub -> Mix.shell().info("  - #{stub.info.id}: #{stub.path}") end)
    end

    changed = Enum.filter(stubs, &(&1.regenerated != &1.source))

    cond do
      opts[:check] -> check(stubs, changed)
      opts[:dry_run] -> report(stubs, changed, "would change")
      true -> write(stubs, changed)
    end
  end

  defp load(path) do
    source = File.read!(path)

    with {:ok, regenerated} <- ProviderGenerator.regenerate(source),
         {:ok, info} <- ProviderGenerator.definition(source) do
      %{path: path, source: source, regenerated: regenerated, info: info}
    else
      {:error, reason} -> Mix.raise("#{path} carries the stub marker but #{inspect(reason)}")
    end
  end

  defp selected?(%{path: path, info: info}, opts) do
    id = opts[:id]
    feature = opts[:feature]

    (is_nil(id) or to_string(info.id) == id or Path.basename(path, ".ex") == id) and
      (is_nil(opts[:country]) or info.country == opts[:country]) and
      (is_nil(feature) or feature in Enum.map(info.features, &to_string/1)) and
      (!opts[:primary] or info.primary == true) and
      (is_nil(opts[:min_reliability]) or info.reliability >= opts[:min_reliability])
  end

  defp check(stubs, []), do: Mix.shell().info("#{length(stubs)} stubs match their regeneration")

  defp check(stubs, changed) do
    Enum.each(changed, &Mix.shell().error("  stale: #{&1.path}"))

    Mix.raise(
      "#{length(changed)} of #{length(stubs)} stubs differ from their regeneration; " <>
        "run mix osint.generate_providers"
    )
  end

  defp report(stubs, changed, verb) do
    Enum.each(changed, &Mix.shell().info("  #{verb}: #{&1.path}"))
    Mix.shell().info("#{length(changed)} of #{length(stubs)} stubs #{verb}")
  end

  defp write(stubs, changed) do
    Enum.each(changed, &File.write!(&1.path, &1.regenerated))
    report(stubs, changed, "updated")
  end
end
