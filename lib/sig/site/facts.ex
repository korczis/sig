defmodule Sig.Site.Facts do
  @moduledoc """
  The numbers and catalogues the static site shows, derived at build time from the code and
  the repository, never typed: the OSINT providers from `Sig.OSINT.ProviderRegistry`, the API
  from `SigWeb.ApiSpec`, the LiveView routes from `SigWeb.Router`, the LLM backends from the
  application's modules, the declared tests from the test sources, and the revision from git.
  """

  alias OpenApiSpex.OpenApi
  alias Sig.OSINT.ProviderRegistry

  @http_methods ~w(get put post delete patch options head trace)

  @type provider :: %{
          id: String.t(),
          name: String.t(),
          module: String.t(),
          country: String.t() | nil,
          region: String.t() | nil,
          category: String.t() | nil,
          features: [String.t()],
          live: boolean(),
          source: String.t() | nil
        }

  @doc "Every derived fact, for the repository at `root`."
  @spec derive(Path.t()) :: map()
  def derive(root) do
    providers = providers(root)
    openapi = openapi()

    %{
      revision: revision(root),
      repo_url: Mix.Project.config()[:source_url],
      providers: providers,
      provider_counts: provider_counts(providers),
      openapi: openapi,
      api_operations: count_operations(openapi),
      exunit_tests: count_matches(root, "test/**/*_test.exs", ~r/^\s*(test|property)\s+"/m),
      rust_tests: count_matches(root, "crates/**/*.rs", ~r/#\[test\]/),
      liveview_routes: liveview_routes(),
      llm_backends: llm_backends()
    }
  end

  @doc """
  The provider catalogue: what a fresh `Sig.OSINT.ProviderRegistry` discovers from the
  application's modules, one entry per provider, sorted by id. A provider is live unless its
  metadata says `live: false` (the rule of `Sig.OSINT.Providers.live_providers/0`).
  """
  @spec providers(Path.t()) :: [provider()]
  def providers(root) do
    {:ok, pid} = GenServer.start_link(ProviderRegistry, [])
    entries = GenServer.call(pid, :list_providers, 60_000)
    :ok = GenServer.stop(pid)

    entries
    |> Enum.map(&catalogue_entry(&1, root))
    |> Enum.sort_by(& &1.id)
  end

  defp catalogue_entry(%{id: id, module: module, metadata: meta}, root) do
    %{
      id: Atom.to_string(id),
      name: to_string(meta[:name] || inspect(module)),
      module: inspect(module),
      country: text(meta[:country]),
      region: text(meta[:region]),
      category: text(meta[:category]),
      features: Enum.map(meta[:features] || [], &to_string/1),
      live: Map.get(meta, :live) != false,
      source: source_path(module, root)
    }
  end

  defp text(nil), do: nil
  defp text(value), do: to_string(value)

  defp source_path(module, root) do
    source = module.module_info(:compile)[:source] |> to_string() |> Path.relative_to(root)
    if Path.type(source) == :relative, do: source
  end

  @doc "Totals of the catalogue: all, live and stub providers."
  @spec provider_counts([provider()]) :: %{total: integer(), live: integer(), stub: integer()}
  def provider_counts(providers) do
    live = Enum.count(providers, & &1.live)
    %{total: length(providers), live: live, stub: length(providers) - live}
  end

  @doc "The OpenAPI document of `SigWeb.ApiSpec`, as the JSON the Phoenix app serves."
  @spec openapi() :: map()
  def openapi do
    SigWeb.ApiSpec.spec()
    |> OpenApi.json_encoder().encode!()
    |> Jason.decode!()
  end

  @doc "The number of operations (path and HTTP method pairs) in an OpenAPI document."
  @spec count_operations(map()) :: non_neg_integer()
  def count_operations(openapi) do
    openapi["paths"]
    |> Map.values()
    |> Enum.map(fn item -> Enum.count(item, fn {method, _} -> method in @http_methods end) end)
    |> Enum.sum()
  end

  @doc "How many times `regex` matches across the files of `glob` under `root`."
  @spec count_matches(Path.t(), String.t(), Regex.t()) :: non_neg_integer()
  def count_matches(root, glob, regex) do
    root
    |> Path.join(glob)
    |> Path.wildcard()
    |> Enum.map(&(regex |> Regex.scan(File.read!(&1)) |> length()))
    |> Enum.sum()
  end

  @doc "The distinct LiveView paths of `SigWeb.Router` in this build."
  @spec liveview_routes() :: non_neg_integer()
  def liveview_routes do
    SigWeb.Router
    |> Phoenix.Router.routes()
    |> Enum.filter(&(&1.plug == Phoenix.LiveView.Plug))
    |> Enum.uniq_by(& &1.path)
    |> length()
  end

  @doc "The production LLM backends: the `Sig.LLM.Impl.*Backend` modules, test backend aside."
  @spec llm_backends() :: [String.t()]
  def llm_backends do
    :sig
    |> Application.spec(:modules)
    |> Enum.map(&inspect/1)
    |> Enum.filter(&String.match?(&1, ~r/^Sig\.LLM\.Impl\.\w+Backend$/))
    |> Enum.map(
      &(&1
        |> String.replace_prefix("Sig.LLM.Impl.", "")
        |> String.replace_suffix("Backend", ""))
    )
    |> Enum.reject(&(&1 == "Test"))
    |> Enum.sort()
  end

  @doc """
  The 40-hex commit the site is built from: `GITHUB_SHA` in GitHub Actions, else `git
  rev-parse HEAD` at `root`.
  """
  @spec revision(Path.t()) :: String.t()
  def revision(root) do
    sha = System.get_env("GITHUB_SHA") || git_head(root)
    if sha =~ ~r/\A[0-9a-f]{40}\z/, do: sha, else: raise(ArgumentError, "not a commit: #{sha}")
  end

  defp git_head(root) do
    {out, 0} = System.cmd("git", ["rev-parse", "HEAD"], cd: root)
    String.trim(out)
  end
end
