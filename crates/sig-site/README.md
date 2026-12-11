# sig-site

The static GitHub Pages site of SIG (ADR 0003), ported from the Elixir `mix site.build`
(`Sig.Site.*`, deleted once this crate's output was proven equal to it). `sig site build` in
sig-cli calls `sig_site::build` with the port ledger it computes in-process.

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
| Providers | `share/osint/providers/*.yaml`, the providers as data `sig osint` runs (one file per provider, its name the id) |
| Static JSON API | `Options::api`, the files `sig api build` generates (`crates/sig-cli/src/api`), handed in by `sig site build`; written under `api/` before the link check. Its `api/openapi.json` is required: the API page renders it in Swagger UI and the landing counts its operations |
| LiveView routes | `lib/sig_web/router.ex`: distinct `live` paths under their `scope` prefixes, plus the three `live_dashboard` routes |
| LLM backends | `Sig.LLM.Impl.*Backend` module names under `lib/`, the test backend aside |
| Test counts | `test "`/`property "` in `test/**/*_test.exs`, `#[test]` in `crates/**/*.rs` |
| ADRs | `docs/adrs/adr-NNNN-*.md` and `.ai/repo/adrs/NNNN-*.md`, rendered with comrak |
| Revision | `GITHUB_SHA`, else `git rev-parse HEAD` (`Options.revision` names one) |
| Port ledger | `sig port status` (`share/port/map.yaml`), passed in by sig-cli |
| Stylesheet | `assets/css/site.css` through the tailwind CLI `.tailwind-version` pins (`scripts/tailwind.sh`) |

## Modules

| Module | Ported from | What it does |
| --- | --- | --- |
| `lib` | `Sig.Site`, `Mix.Tasks.Site.Build` | `build`: facts, assets, pages, the API files and other data files, then the link check |
| `facts` | `Sig.Site.Facts` | every derived number |
| `providers` | `Sig.Site.Facts.providers/1` | the catalogue from `share/osint/providers/*.yaml` |
| `adrs` | `Sig.Site.Adrs` | discovery, title, status, Markdown to HTML with links rewritten |
| `assets` | `Sig.Site.Assets`, `SigWeb.SwaggerController` | ExDoc copy, stylesheet, scripts, Swagger UI (served from the site, "Try it out" on GET), `sig_core.wasm`, federation data |
| `pages` | `Sig.Site.Pages` and the EEx templates | minijinja templates in `templates/*.html.jinja` |
| `link_check` | `Sig.Site.LinkCheck` | every internal `href`/`src` and fragment must resolve under the base |
| `port` | new | the ledger shaped for `port/` and the landing's "Port to Rust" section |
| `fixture` | new | a copy of the repository's inputs with stand-ins for the toolchain, for tests |

## Pages beyond the Elixir build

- `port/`: the port ledger. Totals, one table per wave with an area per row (status,
  modules, lines, a stacked ported/dropped bar), drill-down to the area's modules linked to
  their source, filters (text, status, wave) and the open area in the URL hash, maximizable
  (Escape restores). `api/port.json` (written by the static API) is the ledger JSON it
  renders. The landing shows the headline and a bar per wave.
- `blackboard/`: a live board on the `bb.*` ops of `sig_core.wasm` (put, get, list, search,
  delete, verify, replay, reset) in the browser. The WAL, the search, the open document and the
  maximized view live in the URL hash, so a link restores the board by replay; a WAL that does
  not verify is refused. Nothing is uploaded.

## Tests

`cargo test -p sig-site`: unit tests per module, and `tests/build.rs`, a whole build on
`fixture` (every page, the link check, derived numbers against their sources, the port page
against its JSON, a broken ExDoc link, a bad revision). Where Node, curl, the yarn packages and
the ExDoc output are present it also runs the real build and `tests/sig_core_harness.mjs` on
the built module (`SIG_SITE_FULL=1` makes their absence a failure). The Playwright suite in
`e2e/` judges the served site (`port.spec.ts`, `blackboard.spec.ts` and the rest).

Templates keep the Elixir output byte for byte: values are escaped as `Plug.HTML.html_escape/1`
did, `nil` prints as nothing, and a line holding only a block tag keeps its newline (EEx
`trim: true`).
