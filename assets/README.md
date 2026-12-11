# Assets

The browser side of Sig: one stylesheet and one JavaScript bundle, built by `mix` from this
directory into `priv/static/assets/`.

## Build

```bash
yarn --cwd assets install --frozen-lockfile   # Flowbite, from yarn.lock (the Node.js of `.node-version`, Yarn 1)
mix assets.setup                              # downloads the tailwind and esbuild binaries
mix assets.build                              # css/app.css and js/app.js into priv/static/assets
mix assets.deploy                             # the same, minified and digested (the Dockerfiles)
```

`mix phx.server` in development rebuilds both on change through the watchers in
`config/dev.exs`.

- **CSS**: `css/app.css` is a Tailwind CSS v4 entry. It imports Flowbite 4's theme variables,
  loads `@plugin "flowbite/plugin"`, the typography plugin (inside the tailwind binary) and the
  `hero-*` icon plugin in `vendor/heroicons.js`, and scans `lib/`, `js/` and Flowbite with
  `@source`. Its `@theme` holds the `primary` and `gray` palettes, the Inter and JetBrains Mono
  fonts, and the Tailwind v3 values of the scales v4 renamed (`shadow-sm`, `rounded`,
  `rounded-lg`, `blur-sm`, ring width and colour), so markup written for Tailwind v3 keeps its
  look. The app's own design tokens are `--sig-*` custom properties, apart from Tailwind's.
- **JavaScript**: `js/app.js` is the esbuild entry. It imports `phoenix`, `phoenix_html` and
  `phoenix_live_view` from `deps/` (through `NODE_PATH`), and `initFlowbite` from Flowbite for
  the drawers, dropdowns, modals and tooltips.
- **Static site** (`sig site build`, `crates/sig-site`): `css/site.css` is a second Tailwind
  entry that scans only `crates/sig-site/templates/` and `js/site/`; the site serves
  `js/site/*` as ES modules as they are (`sig-core.mjs` is the `sig_core.wasm` C ABI and the
  state codec of the demo and the blackboard, run by `crates/sig-site/tests/sig_core_harness.mjs`;
  `blackboard.js` drives the `bb.*` ops; `port.js` filters the port ledger), Flowbite's own
  `dist/flowbite.min.js` and Swagger UI from `swagger-ui-dist`, so no page loads a script from
  a CDN.
- **UI kit**: Flowbite (the owner's Flowbite Pro markup) on Tailwind; Flowbite 3 and later need
  Tailwind v4, so `package.json` pins `flowbite ^4`.

## Contents

<!-- contents:begin -->
- [css/](css/) - `app.css`, the Tailwind v4 entry, and `site.css`, the static site's
- [js/](js/) - `app.js`, the esbuild entry, the LiveView chat hooks, and `site/`, the static
  site's scripts
- [package.json](package.json) - the JavaScript packages (Flowbite, Swagger UI for the site)
- [vendor/](vendor/) - `heroicons.js`, the `hero-*` icon plugin of `css/app.css`
- [yarn.lock](yarn.lock) - the locked package versions
<!-- contents:end -->

`node_modules/` is ignored by git. `mix docs.sync --check` keeps this list equal to the
directory.
