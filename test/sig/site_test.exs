defmodule Sig.SiteTest do
  # Builds the whole site once (tailwind, scripts/wasm.sh, provider discovery) into a tmp dir
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Sig.Site.{Facts, LinkCheck}

  doctest Sig.Site

  @root File.cwd!()
  @base "/sig/"

  setup_all do
    tmp = Path.join(System.tmp_dir!(), "sig-site-#{System.unique_integer([:positive])}")
    out = Path.join(tmp, "site")
    docs = Path.join(tmp, "exdoc")
    File.mkdir_p!(docs)
    # ExDoc is a dev dependency; a two-page stand-in with a relative link takes its place
    File.write!(Path.join(docs, "index.html"), ~s(<a href="Sig.html">Sig</a>))
    File.write!(Path.join(docs, "Sig.html"), ~s(<a href="index.html#top">i</a>))

    log =
      capture_io(fn ->
        Mix.Tasks.Site.Build.run(["--out", out, "--base", @base, "--docs", docs])
      end)

    on_exit(fn -> File.rm_rf!(tmp) end)
    %{out: out, log: log, facts: Facts.derive(@root), tmp: tmp}
  end

  defp read!(out, path), do: File.read!(Path.join(out, path))

  describe "mix site.build" do
    test "writes every page and data file", %{out: out, log: log} do
      for path <- ~w(index.html 404.html providers/index.html adrs/index.html api/index.html
                     api/openapi.json api/providers.json wasm/index.html wasm/sig_core.wasm
                     wasm/federation.json docs/api/index.html docs/api/Sig.html
                     assets/site.css assets/flowbite.min.js assets/site/site.js
                     assets/site/sig-core.mjs assets/site/wasm-demo.js
                     api/swagger-ui/swagger-ui-bundle.js revision.txt .nojekyll) do
        assert File.regular?(Path.join(out, path)), "missing #{path}"
      end

      assert log =~ "every internal link of the site resolves, the ExDoc pages included"
      assert read!(out, "docs/api/docs_config.js") =~ ~s("url":"/sig/docs/api/")
    end

    test "every internal href and src resolves under the base path", %{out: out} do
      assert LinkCheck.run(out, @base) == []
      # and the pages really use the base: no root-relative link outside /sig/
      refute read!(out, "index.html") =~ ~s(href="/assets)
      assert read!(out, "index.html") =~ ~s(href="/sig/providers/")
    end

    test "revision.txt is the 40-hex commit", %{out: out, facts: facts} do
      revision = out |> read!("revision.txt") |> String.trim()
      assert revision =~ ~r/\A[0-9a-f]{40}\z/
      assert revision == facts.revision
    end

    test "openapi.json parses and carries the API paths", %{out: out, facts: facts} do
      spec = out |> read!("api/openapi.json") |> Jason.decode!()
      assert spec["openapi"] =~ ~r/^3\./
      assert Map.has_key?(spec["paths"], "/api/osint/providers")
      assert Map.has_key?(spec["paths"], "/api/blackboard/emit")
      assert Facts.count_operations(spec) == facts.api_operations
      assert facts.api_operations > 10
      # only the Phoenix app serves the API; no dormant Fly host is advertised
      assert Enum.map(spec["servers"], & &1["url"]) == ["/", "http://localhost:4000"]
    end

    test "providers.json matches the registry", %{out: out} do
      json = out |> read!("api/providers.json") |> Jason.decode!()
      registry = Sig.OSINT.ProviderRegistry.list_providers()
      live = Enum.count(registry, &(Map.get(&1.metadata, :live) != false))

      assert length(json["providers"]) == length(registry)

      assert json["counts"] == %{
               "total" => length(registry),
               "live" => live,
               "stub" => length(registry) - live
             }

      assert Enum.count(json["providers"], & &1["live"]) == live
      ares = Enum.find(json["providers"], &(&1["id"] == "ares"))

      assert %{"live" => true, "country" => "CZ", "source" => "lib/sig/osint/providers/ares.ex"} =
               ares
    end

    test "the landing's numbers are the derived values", %{out: out, facts: facts} do
      html = read!(out, "index.html")
      adrs = Sig.Site.Adrs.discover(@root)

      for {value, label} <- [
            {facts.provider_counts.total, "OSINT providers"},
            {facts.provider_counts.live, "live providers"},
            {facts.provider_counts.stub, "provider stubs"},
            {length(adrs), "architecture decisions"},
            {facts.api_operations, "API operations"},
            {facts.exunit_tests, "ExUnit tests declared"},
            {facts.rust_tests, "Rust tests declared"},
            {facts.liveview_routes, "LiveView routes"}
          ] do
        assert html =~ ~s(data-stat="#{label}">#{value}</a>), "#{label} is not #{value}"
      end

      assert facts.provider_counts.live > 0 and facts.provider_counts.stub > 0
      assert facts.llm_backends == ["Anthropic", "LMStudio", "Ollama", "OpenAI"]
      assert html =~ Enum.join(facts.llm_backends, ", ")
    end

    test "the provider page lists every provider with its filters", %{out: out, facts: facts} do
      html = read!(out, "providers/index.html")
      rows = Regex.scan(~r/<tr class="[^"]*" data-search=/, html)
      assert length(rows) == facts.provider_counts.total
      assert html =~ ~s(data-status="live")
      assert html =~ ~s(<option value="CZ">CZ</option>)
    end

    test "every ADR has a page and an index entry", %{out: out} do
      adrs = Sig.Site.Adrs.discover(@root)
      index = read!(out, "adrs/index.html")
      collections = adrs |> Enum.map(& &1.collection) |> Enum.uniq()

      assert collections == ["docs/adrs", ".ai/repo/adrs"]
      refute Enum.any?(adrs, &(&1.source == "docs/adrs/adr-0000.md"))

      for adr <- adrs do
        assert File.regular?(Path.join(out, "adrs/#{adr.slug}.html"))
        assert index =~ "/sig/adrs/#{adr.slug}.html"
      end

      ai =
        read!(out, "adrs/ai-0003-sig-moves-to-github-with-a-fresh-history-and-github-pages.html")

      assert ai =~ "accepted"
      assert ai =~ "GitHub Pages"
    end

    test "the wasm page names the module it serves and the demo's contract", %{out: out} do
      html = read!(out, "wasm/index.html")
      wasm = read!(out, "wasm/sig_core.wasm")
      sha = Base.encode16(:crypto.hash(:sha256, wasm), case: :lower)

      assert html =~ sha
      assert html =~ "#{byte_size(wasm)} bytes"
      assert html =~ "nothing is uploaded"
      assert html =~ ~s(id="demo-maximize")

      federation = out |> read!("wasm/federation.json") |> Jason.decode!()
      assert Enum.any?(federation["detectors"], &(&1["provider"] == "keychain"))
      assert [_ | _] = federation["secret_vars"]
    end

    test "sig-core.mjs drives the built wasm module", %{out: out} do
      {log, status} =
        System.cmd(
          "node",
          [
            "test/sig/site/sig_core_harness.mjs",
            Path.join(out, "wasm/sig_core.wasm"),
            Path.join(out, "wasm/federation.json"),
            sig_core_contract()
          ],
          stderr_to_stdout: true
        )

      assert status == 0, log
    end

    test "the API page says the API has no public host", %{out: out} do
      html = read!(out, "api/index.html")
      assert html =~ "Documented here, served only by the Phoenix app."
      assert html =~ ~s(data-spec-url="/sig/api/openapi.json")
    end
  end

  describe "errors" do
    test "a broken link inside the ExDoc output fails the build", %{tmp: tmp} do
      docs = Path.join(tmp, "exdoc-broken")
      File.mkdir_p!(docs)
      File.write!(Path.join(docs, "index.html"), ~s(<a href="Sig.html">Sig</a>))
      File.write!(Path.join(docs, "Sig.html"), ~s(<a href="../root/MISSING.md">x</a>))

      assert_raise ArgumentError,
                   ~r/1 broken internal link\(s\):\n  docs\/api\/Sig.html: ..\/root\/MISSING.md/,
                   fn ->
                     Sig.Site.build(out: Path.join(tmp, "broken-site"), base: @base, docs: docs)
                   end
    end

    test "a missing ExDoc output fails with the remedy", %{tmp: tmp} do
      assert_raise ArgumentError, ~r/run `mix docs` first/, fn ->
        Sig.Site.Assets.copy_docs!(Path.join(tmp, "nowhere"), Path.join(tmp, "x"), "/")
      end
    end

    test "missing site packages fail with the remedy", %{tmp: tmp} do
      assert_raise ArgumentError, ~r/run `yarn install` in assets/, fn ->
        Sig.Site.Assets.scripts!(tmp, Path.join(tmp, "y"))
      end
    end

    test "a failing wasm build fails with its log", %{tmp: tmp} do
      File.mkdir_p!(Path.join(tmp, "scripts"))
      File.write!(Path.join(tmp, "scripts/wasm.sh"), "echo no cargo here; exit 2\n")

      assert_raise ArgumentError, ~r/scripts\/wasm.sh failed:\nno cargo here/, fn ->
        Sig.Site.Assets.wasm!(tmp, Path.join(tmp, "z"))
      end
    end

    test "a revision that is not a commit is refused" do
      previous = System.get_env("GITHUB_SHA")
      System.put_env("GITHUB_SHA", "not-a-sha")

      on_exit(fn ->
        if previous,
          do: System.put_env("GITHUB_SHA", previous),
          else: System.delete_env("GITHUB_SHA")
      end)

      assert_raise ArgumentError, ~r/not a commit: not-a-sha/, fn -> Facts.revision(@root) end
    end
  end

  describe "Adrs" do
    setup %{tmp: tmp} do
      root = Path.join(tmp, "adrs-root")
      File.mkdir_p!(Path.join(root, "docs/adrs"))
      File.mkdir_p!(Path.join(root, ".ai/repo/adrs"))
      File.write!(Path.join(root, "docs/adrs/adr-0000.md"), "# ADR-NNNN: [Title]\n")

      File.write!(Path.join(root, "docs/adrs/adr-0007-untitled.md"), """
      **Status:** Proposed

      See [the other](../../.ai/repo/adrs/0001-other.md#why), [code](../../lib/a%20b.ex)
      and [top](#status).
      """)

      File.write!(Path.join(root, ".ai/repo/adrs/0001-other.md"), """
      ---
      status: accepted
      ---
      # 1. Other
      """)

      File.write!(Path.join(root, ".ai/repo/adrs/README.md"), "# Not an ADR\n")
      %{root: root}
    end

    test "discovers both collections, titles, statuses and links between them", %{root: root} do
      [untitled, other] = adrs = Sig.Site.Adrs.discover(root)

      assert %{slug: "adr-0007-untitled", title: "adr-0007-untitled.md", status: "Proposed"} =
               untitled

      assert %{slug: "ai-0001-other", title: "1. Other", status: "accepted", number: "0001"} =
               other

      html = Sig.Site.Adrs.render(untitled, adrs, "https://git.example/blob/abc")
      assert html =~ ~s(href="ai-0001-other.html#why")
      assert html =~ ~s(href="https://git.example/blob/abc/lib/a%20b.ex")
      assert html =~ ~s(href="#status")
    end
  end

  describe "LinkCheck" do
    setup %{tmp: tmp} do
      out = Path.join(tmp, "links")
      File.mkdir_p!(Path.join(out, "a"))
      File.write!(Path.join(out, "a/index.html"), ~s(<h2 id="f">F</h2><a name="old">o</a>))
      File.write!(Path.join(out, "x.css"), "")

      File.write!(Path.join(out, "index.html"), """
      <a href="/b/a/">ok</a> <a href="a/">ok</a> <link href="x.css"> <a href="#top">ok</a>
      <a href="https://example.com/">ok</a> <a href="//cdn.example/x.js">ok</a>
      <a href="mailto:a@example.com">ok</a> <a href="a/?q=1#f">ok</a>
      <a href="/a/">outside the base</a> <a href="/b/missing.html">missing</a>
      <a href="../x.css">above the root</a> <img src="nope.png"> <a href="a/../x.css">ok</a>
      <h1 id="here">h</h1> <a href="#here">ok</a> <a href="#">ok</a> <a href="#gone">gone</a>
      <a href="a/index.html#old">ok</a> <a href="/b/a/#f">ok</a> <a href="a/#nope">no id</a>
      <a href="x.css#any">not HTML</a> <a href="a/#status=live">page state</a>
      <a href="X.css">wrong case</a> <a href="A/">wrong case</a> <a href="/b/a/INDEX.html">case</a> <a href="http://localhost:4000%22">unparseable</a>
      """)

      %{out: out}
    end

    test "reports every broken internal link and nothing else", %{out: out} do
      broken = out |> LinkCheck.run("/b/") |> Enum.map(& &1.link) |> Enum.sort()

      assert broken == [
               "#gone",
               "../x.css",
               "/a/",
               "/b/a/INDEX.html",
               "/b/missing.html",
               "A/",
               "X.css",
               "a/#nope",
               "http://localhost:4000%22",
               "nope.png"
             ]
    end

    test "ensure!/1 raises with the list" do
      assert LinkCheck.ensure!([]) == :ok

      assert_raise ArgumentError, ~r/1 broken internal link\(s\):\n  index.html: \/a\//, fn ->
        LinkCheck.ensure!([%{page: "index.html", link: "/a/"}])
      end
    end
  end

  # The wasm contract the Rust core declares (`pub const CONTRACT` in crates/sig-core), so the
  # harness follows a contract bump instead of pinning a number.
  defp sig_core_contract do
    [_, contract] =
      Regex.run(~r/pub const CONTRACT: u32 = (\d+);/, File.read!("crates/sig-core/src/lib.rs"))

    contract
  end
end
