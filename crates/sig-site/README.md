# sig-site

The static GitHub Pages site of SIG (ADR 0003), ported from the Elixir `mix site.build`
(`Sig.Site.*`). `sig site build` in sig-cli calls `sig_site::build` with the port ledger it
computes in-process.

```sh
cargo build --release -p sig-cli
mix docs                                   # the ExDoc output it copies (while Elixir exists)
(cd assets && yarn install --frozen-lockfile)
./target/release/sig site build            # _site/, served under /sig/
./target/release/sig site build --base / --out /tmp/site   # for a local server
```

## What it reads (files only, never the BEAM)

| Fact | Source |
| --- | --- |
| Providers | `lib/sig/osint/providers/**/*.ex` (the `provider_info/0` map of every module declaring a provider behaviour) and `share/osint/providers/*.yaml` (the providers ported to data; a file replaces the Elixir entry with its id) |
| OpenAPI | `share/api/openapi.json`, written from `SigWeb.ApiSpec` by `scripts/openapi.sh`; CI runs `scripts/openapi.sh --check` |
| LiveView routes | `lib/sig_web/router.ex`: distinct `live` paths under their `scope` prefixes, plus the three `live_dashboard` routes |
| LLM backends | `Sig.LLM.Impl.*Backend` module names under `lib/`, the test backend aside |
| Test counts | `test "`/`property "` in `test/**/*_test.exs`, `#[test]` in `crates/**/*.rs` |
| ADRs | `docs/adrs/adr-NNNN-*.md` and `.ai/repo/adrs/NNNN-*.md`, rendered with comrak |
| Revision | `GITHUB_SHA`, else `git rev-parse HEAD` |
| Stylesheet | `assets/css/site.css` through the tailwind CLI `.tailwind-version` pins (`scripts/tailwind.sh`) |

## Modules

| Module | Ported from | What it does |
| --- | --- | --- |
| `lib` | `Sig.Site`, `Mix.Tasks.Site.Build` | `build`: facts, assets, pages, data files, then the link check |
| `facts` | `Sig.Site.Facts` | every derived number |
| `providers` | `Sig.Site.Facts.providers/1` | the catalogue from Elixir sources and YAML data |
| `adrs` | `Sig.Site.Adrs` | discovery, title, status, Markdown to HTML with links rewritten |
| `assets` | `Sig.Site.Assets` | ExDoc copy, stylesheet, scripts, `sig_core.wasm`, federation data |
| `pages` | `Sig.Site.Pages` and the EEx templates | minijinja templates in `templates/*.html.jinja` |
| `link_check` | `Sig.Site.LinkCheck` | every internal `href`/`src` and fragment must resolve under the base |

Templates keep the Elixir output byte for byte: values are escaped as `Plug.HTML.html_escape/1`
did, `nil` prints as nothing, and a line holding only a block tag keeps its newline (EEx
`trim: true`).
