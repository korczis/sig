# sig-site

The static GitHub Pages site of SIG (ADR 0003), ported from the Elixir `mix site.build`
(`Sig.Site.*`, deleted once this crate's output was proven equal to it). `sig site build` in
sig-cli calls `sig_site::build` with the port ledger it computes in-process.

```sh
cargo build --release -p sig-cli
RUSTDOCFLAGS='-D warnings' cargo doc --no-deps --workspace   # target/doc, served at docs/api/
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
| Former routes | `lib/sig_web/router.ex` and `redirect_controller.ex`, led through the port ledger to their pages (`views::redirects`) |
| Documentation | `README.md`, `MVP.md`, `AGENTS.md`, `CLAUDE.md` (the `@documents` of the documentation controller), `docs/requirements`, `docs/ideas`, `docs/garden`, `LICENSE.md` |
| Labs | `share/labs/labs.yaml`, the scenario catalogue the labs pages held as module attributes |
| Rust API reference | `target/doc` (`--docs`), the rustdoc of the workspace; its index lists `crates/*/Cargo.toml` |
| Coverage | `cover/cobertura.xml`, the report CI's `elixir` job uploads; `pages.yml` downloads it from the same run (absent locally: the page says so) |

## Modules

| Module | Ported from | What it does |
| --- | --- | --- |
| `lib` | `Sig.Site`, `Mix.Tasks.Site.Build` | `build`: facts, assets, pages, the API files and other data files, then the link check |
| `facts` | `Sig.Site.Facts` | every derived number |
| `providers` | `Sig.Site.Facts.providers/1` | the catalogue from `share/osint/providers/*.yaml` |
| `adrs` | `Sig.Site.Adrs` | discovery, title, status, Markdown to HTML with links rewritten |
| `assets` | `Sig.Site.Assets`, `SigWeb.SwaggerController` | stylesheet, scripts, Swagger UI (served from the site, "Try it out" on GET), `sig_core.wasm`, federation data |
| `rustdoc` | new (replaces the ExDoc copy) | the workspace's crates, the rustdoc copied to `docs/api/` with the implementors files rustdoc omits, the index page `docs/api/` |
| `pages` | `Sig.Site.Pages` and the EEx templates | minijinja templates in `templates/*.html.jinja` |
| `link_check` | `Sig.Site.LinkCheck` | every internal `href`/`src` and fragment must resolve under the base |
| `port` | new | the ledger shaped for `port/` and the landing's "Port to Rust" section |
| `fixture` | new | a copy of the repository's inputs with stand-ins for the toolchain, for tests |
| `views::docs` | `Sig.Documentation.**`, `DocumentationController`, `DocsLive`, `AdrsLive`, `RequirementsLive`, `IdeasLive`, `GardenLive`, `LicenseLive` | the collections, their records' metadata and pages |
| `views::search` | `Sig.MeiliSearch.**` | `api/search.json`, the index the search page loads |
| `views::quality` | `CoverageLive` | the Cobertura report, the tests declared, `api/quality.json` |
| `views::osint` | `OsintLive.**`, `OSINTLive.**` | the OSINT page's catalogue filters |
| `views::labs` | `LabsLive.**`, `DemoLive.**`, `TraitsLive.**` | the labs catalogue |
| `views::redirects` | `RedirectController` | former routes: static redirects and the 404 page's rules |
| `pages` (layout, components) | `SigWeb`, `Layouts`, `CoreComponents`, `Components.*`, `LiveHelpers`, `PageController` | the layout with its menus and navbar search, the shared components (`templates/components.html.jinja`) |

## Pages beyond the Elixir build

- `port/`: the port ledger. Totals, one table per wave with an area per row (status,
  modules, lines, a stacked ported/dropped bar), drill-down to the area's modules linked to
  their source, filters (text, status, wave) and the open area in the URL hash, maximizable
  (Escape restores). `api/port.json` (written by the static API) is the ledger JSON it
  renders. The landing shows the headline and a bar per wave.
- `blackboard/`: a live board on the `bb.*` ops of `sig_core.wasm` (put, get, list, search,
  delete, verify, replay, reset) in the browser. The WAL, the search, the open document and the
  maximized view live in the URL hash, so a link restores the board by replay; a WAL that does
  not verify is refused. Nothing is uploaded. Its message log, subscription events, stats and
  persistence test are the Phoenix demo page.
- `osint/`: the unified OSINT search run by the browser on `osint.*` (input, select, plan,
  parse, merge): the browser asks the registries itself; the catalogue with region, category
  and status filters, the entity lookup, JSON and CSV export; query and choice in the hash.
- `labs/` and `labs/traits/`: the scenario catalogue; a started lab is its context and an
  agent per role on the wasm board (WAL in the hash). The traits page is `agents.traits` and
  `agents.profile` of sig-agents: values set, experiences, a blank slate, predictions.
- `docs/`: the hub, a page per collection (filters in the hash) and per record, the licence
  reader (search, bookmarks, read marks), and boards for the ideas and the garden on the wasm
  blackboard.
- `search/` (and the navbar's search): `api/search.json` searched with `bb.search` in the
  browser, a chip per index.
- `docs/api/`: the Rust API reference, the rustdoc of every crate with an index of the crates;
  the link check covers its pages too (a source page's line range `#12-34` names line 12).
- `quality/`: coverage from CI's Cobertura report, the tests declared per place, the ledger;
  `api/quality.json`.
- `404.html` and the redirects: a former Phoenix route without parameters redirects to its page;
  the 404 page says where any other went, from rules derived from the router and the ledger.

## Tests

`cargo test -p sig-site`: unit tests per module, and `tests/build.rs`, a whole build on
`fixture` (every page, the link check, derived numbers against their sources, the port page
against its JSON, a broken rustdoc link, a bad revision). Where Node, curl, the yarn packages
and the rustdoc output (`target/doc`) are present it also runs the real build and `tests/sig_core_harness.mjs` on
the built module (`SIG_SITE_FULL=1` makes their absence a failure). The Playwright suite in
`e2e/` judges the served site (`port.spec.ts`, `blackboard.spec.ts`, `osint.spec.ts`,
`labs.spec.ts`, `docs.spec.ts`, `search.spec.ts`, `quality.spec.ts`, `redirects.spec.ts` and the
rest).

Templates keep the Elixir output byte for byte: values are escaped as `Plug.HTML.html_escape/1`
did, `nil` prints as nothing, and a line holding only a block tag keeps its newline (EEx
`trim: true`).
