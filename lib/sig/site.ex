defmodule Sig.Site do
  @moduledoc """
  The static GitHub Pages site of SIG (`.ai/repo/adrs/0003`): production while the Phoenix
  app has no host. `mix site.build` calls `build/1`.

  It writes a complete site: the landing page with numbers derived from the code
  (`Sig.Site.Facts`), the provider catalogue as a page and as `api/providers.json`, the
  OpenAPI document of `SigWeb.ApiSpec` with Swagger UI, the ADRs of both collections
  (`Sig.Site.Adrs`), the ExDoc output under `docs/api/`, an interactive demo of `sig_core.wasm`,
  `revision.txt` (the commit) and `.nojekyll`. Every internal link is checked against the
  output under the base path (`Sig.Site.LinkCheck`), the ExDoc pages included: a broken one
  fails the build.
  """

  alias Sig.Site.{Adrs, Assets, Facts, LinkCheck, Pages}

  @default_base "/sig/"

  @doc """
  Builds the site. Options: `:out` (required), `:base` (default `#{@default_base}`), `:docs`
  (the ExDoc output, default `priv/static/docs/api`), `:root` (the repository, default the
  current directory). Returns a summary: the output, base, pages and derived facts.
  """
  @spec build(keyword()) :: map()
  def build(opts) do
    root = Keyword.get(opts, :root, File.cwd!())
    out = Path.expand(Keyword.fetch!(opts, :out), root)
    base = normalize_base(Keyword.get(opts, :base, @default_base))
    docs = Path.expand(Keyword.get(opts, :docs, "priv/static/docs/api"), root)

    File.rm_rf!(out)
    File.mkdir_p!(out)

    facts = Facts.derive(root)
    federation = Assets.federation(root)
    Assets.copy_docs!(docs, Path.join(out, "docs/api"), base <> "docs/api/")
    Assets.stylesheet!(root, out)
    Assets.scripts!(root, out)
    wasm = Assets.wasm!(root, out)

    ctx = %{
      base: base,
      out: out,
      facts: facts,
      adrs: Adrs.discover(root),
      federation: federation,
      wasm: wasm
    }

    pages = Pages.write_all!(ctx)
    write_data!(ctx)

    # every page, ExDoc's included: an extras link to a file ExDoc does not publish points at
    # its GitHub URL in the Markdown source, so a relative one that names nothing is a defect
    out |> LinkCheck.run(base) |> LinkCheck.ensure!()

    %{
      out: out,
      base: base,
      pages: pages,
      facts: facts,
      adrs: length(ctx.adrs),
      wasm: wasm
    }
  end

  defp write_data!(%{out: out, facts: facts} = ctx) do
    json!(Path.join(out, "api/openapi.json"), facts.openapi)

    json!(Path.join(out, "api/providers.json"), %{
      generated_from: "Sig.OSINT.ProviderRegistry",
      revision: facts.revision,
      counts: facts.provider_counts,
      providers: facts.providers
    })

    json!(Path.join(out, "wasm/federation.json"), ctx.federation)
    File.write!(Path.join(out, "revision.txt"), facts.revision <> "\n")
    File.write!(Path.join(out, ".nojekyll"), "")
  end

  defp json!(file, data) do
    File.mkdir_p!(Path.dirname(file))
    File.write!(file, Jason.encode_to_iodata!(data, pretty: true))
  end

  @doc ~S"""
  The base path in the form links need: one leading and one trailing slash.

      iex> Sig.Site.normalize_base("sig")
      "/sig/"
      iex> Sig.Site.normalize_base("/")
      "/"
  """
  @spec normalize_base(String.t()) :: String.t()
  def normalize_base(base) do
    case String.trim(base, "/") do
      "" -> "/"
      path -> "/#{path}/"
    end
  end
end
