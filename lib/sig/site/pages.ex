defmodule Sig.Site.Pages do
  @moduledoc """
  The HTML pages of the static site, rendered from the EEx templates in
  `lib/sig/site/templates/` (Flowbite Pro marketing navbar and footer around Pro blocks).

  Every internal link is `base <> path`, so the site works under any base path: `/sig/` on
  GitHub Pages, `/` when served locally. Every value from data goes through `h/1`.
  """

  require EEx

  @templates Path.join(__DIR__, "templates")
  @pages ~w(layout landing providers adrs_index adr api wasm not_found)

  for page <- @pages do
    file = Path.join(@templates, "#{page}.html.eex")
    @external_resource file
    EEx.function_from_file(:defp, :"render_#{page}", file, [:assigns], trim: true)
  end

  @doc """
  Writes every page into `ctx.out`: the landing, the provider catalogue, the ADR index and one
  page per ADR, the API page, the wasm demo and the 404 page. Returns their paths, relative
  to `ctx.out`.
  """
  @spec write_all!(map()) :: [String.t()]
  def write_all!(ctx) do
    blob = "#{ctx.facts.repo_url}/blob/#{ctx.facts.revision}"

    adr_pages =
      for adr <- ctx.adrs do
        body = Sig.Site.Adrs.render(adr, ctx.adrs, blob)
        {"adrs/#{adr.slug}.html", adr.title, :adrs, render_adr(page(ctx, adr: adr, body: body))}
      end

    pages =
      [
        {"index.html", "SIG: OSINT over Czech public registries", :home,
         render_landing(page(ctx))},
        {"providers/index.html", "OSINT providers", :providers, render_providers(page(ctx))},
        {"adrs/index.html", "Architecture decisions", :adrs, render_adrs_index(page(ctx))},
        {"api/index.html", "API reference", :api, render_api(page(ctx))},
        {"wasm/index.html", "sig-core in your browser", :wasm, render_wasm(page(ctx))},
        {"404.html", "Page not found", nil, render_not_found(page(ctx))}
      ] ++ adr_pages

    for {path, title, active, content} <- pages do
      html = render_layout(page(ctx, title: title, active: active, content: content))
      file = Path.join(ctx.out, path)
      File.mkdir_p!(Path.dirname(file))
      File.write!(file, html)
      path
    end
  end

  defp page(ctx, extra \\ []) do
    Map.merge(ctx, Map.new(extra))
  end

  @doc "HTML-escapes a value for a template."
  @spec h(term()) :: String.t()
  def h(value), do: value |> to_string() |> Plug.HTML.html_escape()

  @doc "An internal URL under the base path."
  @spec u(map(), String.t()) :: String.t()
  def u(assigns, path), do: h(assigns.base <> path)

  @doc "A link to a repository path on GitHub at the built revision."
  @spec src(map(), String.t()) :: String.t()
  def src(assigns, path),
    do: h("#{assigns.facts.repo_url}/blob/#{assigns.facts.revision}/#{path}")

  @doc "A link to a repository directory on GitHub at the built revision."
  @spec tree(map(), String.t()) :: String.t()
  def tree(assigns, path),
    do: h("#{assigns.facts.repo_url}/tree/#{assigns.facts.revision}/#{path}")

  @doc "The navbar entries: label, path under the base, and the page key that marks it active."
  @spec nav() :: [{String.t(), String.t(), atom()}]
  def nav do
    [
      {"Home", "", :home},
      {"Providers", "providers/", :providers},
      {"ADRs", "adrs/", :adrs},
      {"API", "api/", :api},
      {"Docs", "docs/api/", :docs},
      {"wasm demo", "wasm/", :wasm}
    ]
  end

  @doc """
  The landing's capability cards: title, an icon path (Heroicons outline, 24px), the text with
  its derived numbers, and the links (label, already escaped href) that lead to each one.
  """
  @spec capabilities(map()) :: [map()]
  def capabilities(assigns) do
    f = assigns.facts
    c = f.provider_counts
    live = f.providers |> Enum.filter(& &1.live) |> Enum.map_join(", ", & &1.name)

    [
      %{
        title: "OSINT over Czech registries",
        icon:
          "M20.25 6.375c0 2.278-3.694 4.125-8.25 4.125S3.75 8.653 3.75 6.375m16.5 0c0-2.278-3.694-4.125-8.25-4.125S3.75 4.097 3.75 6.375m16.5 0v11.25c0 2.278-3.694 4.125-8.25 4.125s-8.25-1.847-8.25-4.125V6.375",
        text:
          "#{c.total} providers behind one behaviour: #{c.live} with a live data source " <>
            "(#{live}), #{c.stub} generated stubs that answer " <>
            "only when named. The coordinator fans a search out over the live ones in parallel.",
        links: [
          {"Provider catalogue", u(assigns, "providers/")},
          {"ADR-0025", adr(assigns, "adr-0025-osint")},
          {"Source", tree(assigns, "lib/sig/osint")}
        ]
      },
      %{
        title: "Blackboard",
        icon:
          "M3.75 6A2.25 2.25 0 0 1 6 3.75h2.25A2.25 2.25 0 0 1 10.5 6v2.25a2.25 2.25 0 0 1-2.25 2.25H6a2.25 2.25 0 0 1-2.25-2.25V6ZM3.75 15.75A2.25 2.25 0 0 1 6 13.5h2.25a2.25 2.25 0 0 1 2.25 2.25V18a2.25 2.25 0 0 1-2.25 2.25H6A2.25 2.25 0 0 1 3.75 18v-2.25ZM13.5 6a2.25 2.25 0 0 1 2.25-2.25H18A2.25 2.25 0 0 1 20.25 6v2.25A2.25 2.25 0 0 1 18 10.5h-2.25a2.25 2.25 0 0 1-2.25-2.25V6ZM13.5 15.75a2.25 2.25 0 0 1 2.25-2.25H18a2.25 2.25 0 0 1 2.25 2.25V18A2.25 2.25 0 0 1 18 20.25h-2.25A2.25 2.25 0 0 1 13.5 18v-2.25Z",
        text:
          "The multi-agent backbone: envelopes on a bus, policies, a write-ahead log and " <>
            "pluggable storage (ETS live), with protocols for encoding, search and projection.",
        links: [
          {"ADR-0010", adr(assigns, "adr-0010")},
          {"Source", tree(assigns, "lib/blackboard")}
        ]
      },
      %{
        title: "Agents and LLM backends",
        icon:
          "M8.25 3v1.5M4.5 8.25H3m18 0h-1.5M4.5 12H3m18 0h-1.5m-15 3.75H3m18 0h-1.5M8.25 19.5V21M12 3v1.5m0 15V21m3.75-18v1.5m0 15V21m-9-1.5h10.5a2.25 2.25 0 0 0 2.25-2.25V6.75a2.25 2.25 0 0 0-2.25-2.25H6.75A2.25 2.25 0 0 0 4.5 6.75v10.5a2.25 2.25 0 0 0 2.25 2.25Z",
        text:
          "Agents register and are coordinated by one engine, composed from traits. " <>
            "#{length(f.llm_backends)} LLM backends (#{Enum.join(f.llm_backends, ", ")}) " <>
            "sit behind one client with retries and circuit breakers.",
        links: [
          {"ADR-0005", adr(assigns, "adr-0005")},
          {"ADR-0003", adr(assigns, "adr-0003-traits")},
          {"Source", tree(assigns, "lib/sig/llm")}
        ]
      },
      %{
        title: "LiveView labs",
        icon:
          "M9.75 3.104v5.714a2.25 2.25 0 0 1-.659 1.591L5 14.5M9.75 3.104c-.251.023-.501.05-.75.082m.75-.082a24.301 24.301 0 0 1 4.5 0m0 0v5.714c0 .597.237 1.17.659 1.591L19.8 15.3M14.25 3.104c.251.023.501.05.75.082M19.8 15.3l-1.57.393A9.065 9.065 0 0 1 12 15a9.065 9.065 0 0 0-6.23-.693L5 14.5m14.8.8 1.402 1.402c1.232 1.232.65 3.318-1.067 3.611A48.309 48.309 0 0 1 12 21c-2.773 0-5.491-.235-8.135-.687-1.718-.293-2.3-2.379-1.067-3.61L5 14.5",
        text:
          "#{f.liveview_routes} LiveView routes in the Phoenix app: labs, OSINT search, the " <>
            "blackboard, chat and dashboards. The app runs locally; it has no public host now.",
        links: [{"Source", tree(assigns, "lib/sig_web/live")}]
      },
      %{
        title: "Rust agent and wasm32 core",
        icon: "M17.25 6.75 22.5 12l-5.25 5.25m-10.5 0L1.5 12l5.25-5.25m7.5-3-4.5 16.5",
        text:
          "sig-core is pure policy, draft composition, redaction and plan verification, " <>
            "native and as wasm32 behind a C ABI; sig-cli is the sig host with a Rhai engine. " <>
            "#{f.rust_tests} Rust tests.",
        links: [
          {"Run it in your browser", u(assigns, "wasm/")},
          {"ADR 0001", adr(assigns, "ai-0001")},
          {"Source", tree(assigns, "crates")}
        ]
      },
      %{
        title: "sig dev federation",
        icon: "M7.5 21 3 16.5m0 0L7.5 12M3 16.5h13.5m0-13.5L21 7.5m0 0L16.5 12M21 7.5H7.5",
        text:
          "One read-only view of every repository under a development root: toolchains, " <>
            "tasks, .envrc statements, credential providers, without executing anything. " <>
            "#{length(assigns.federation.detectors)} credential and environment providers " <>
            "are detected.",
        links: [
          {"Try dev.envrc", u(assigns, "wasm/")},
          {"ADR 0002", adr(assigns, "ai-0002")},
          {"Federation data", src(assigns, "share/dev/federation.yaml")}
        ]
      },
      %{
        title: "Documented API",
        icon:
          "M14.25 9.75 16.5 12l-2.25 2.25m-4.5 0L7.5 12l2.25-2.25M6 20.25h12A2.25 2.25 0 0 0 20.25 18V6A2.25 2.25 0 0 0 18 3.75H6A2.25 2.25 0 0 0 3.75 6v12A2.25 2.25 0 0 0 6 20.25Z",
        text:
          "#{f.api_operations} OpenAPI operations (health, OSINT, blackboard, search, chat), " <>
            "rendered from SigWeb.ApiSpec, plus the ExDoc reference of every module.",
        links: [
          {"API reference", u(assigns, "api/")},
          {"openapi.json", u(assigns, "api/openapi.json")},
          {"ExDoc", u(assigns, "docs/api/")}
        ]
      }
    ]
  end

  @doc "The distinct countries of the provider catalogue, for the filter."
  @spec countries([map()]) :: [String.t()]
  def countries(providers) do
    providers |> Enum.map(& &1.country) |> Enum.reject(&is_nil/1) |> Enum.uniq() |> Enum.sort()
  end

  @doc "The text a provider row is searched by."
  @spec search_text(map()) :: String.t()
  def search_text(p) do
    [p.id, p.name, p.module, p.country, p.region, p.category | p.features]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
    |> String.downcase()
  end

  @doc "The ADR whose slug starts with `prefix` (a link target of the landing page)."
  @spec adr(map(), String.t()) :: String.t()
  def adr(assigns, prefix) do
    %{slug: slug} = Enum.find(assigns.adrs, &String.starts_with?(&1.slug, prefix))
    u(assigns, "adrs/#{slug}.html")
  end
end
