defmodule Mix.Tasks.Site.Build do
  @shortdoc "Builds the static GitHub Pages site into _site/"

  @moduledoc """
  Builds the static GitHub Pages site (production, `.ai/repo/adrs/0003`) with `Sig.Site`.

      mix docs                  # the ExDoc output the site copies into docs/api/
      mix site.build            # _site/, served under /sig/ (https://korczis.github.io/sig/)
      mix site.build --base /   # for a local server: python3 -m http.server -d _site 8099

  ## Options

    * `--out DIR` - the output directory (default `_site`, git-ignored); emptied first
    * `--base PATH` - the URL path the site is served under (default `/sig/`)
    * `--docs DIR` - the ExDoc output to copy (default `priv/static/docs/api`)

  ## Needs

  The site packages (`yarn install` in `assets/`), the tailwind CLI (installed on first use),
  Rust with the `wasm32-unknown-unknown` target and Node (`scripts/wasm.sh`), and the ExDoc
  output. Every number on the pages is derived from the code; every internal link, the ExDoc
  pages included, is checked against the output under the base path, and a broken one fails
  the task. A Markdown extra that links to a file ExDoc does not publish uses the file's
  GitHub URL (`https://github.com/korczis/sig/blob/main/...`).
  """

  use Mix.Task

  @switches [out: :string, base: :string, docs: :string]

  @impl Mix.Task
  def run(args) do
    {opts, _rest} = OptionParser.parse!(args, strict: @switches)
    Mix.Task.run("app.config")
    _ = Application.load(:sig)

    summary = Sig.Site.build(Keyword.put_new(opts, :out, "_site"))
    counts = summary.facts.provider_counts

    Mix.shell().info("""
    site: #{summary.out} (base #{summary.base}, revision #{summary.facts.revision})
      pages: #{length(summary.pages)}, ADRs: #{summary.adrs}
      providers: #{counts.total} (#{counts.live} live, #{counts.stub} stub)
      API operations: #{summary.facts.api_operations}, sig_core.wasm: #{summary.wasm.bytes} bytes
      every internal link of the site resolves, the ExDoc pages included
    """)
  end
end
