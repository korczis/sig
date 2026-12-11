# Assets

The browser side of the static site (`sig site build`, `crates/sig-site`): one Tailwind
stylesheet entry and the site's ES modules. The Phoenix application's bundle (`css/app.css`,
`js/app.js`, the LiveView chat hooks and the `hero-*` icon plugin) left with the application
([ADR 0005](../.ai/repo/adrs/0005-sig-retires-the-phoenix-application-the-port-ledger-becomes-a-record.md)).

## Build

```bash
yarn --cwd assets install --frozen-lockfile   # Flowbite and Swagger UI, from yarn.lock (the Node.js of `.node-version`, Yarn 1)
cargo run -p sig-cli -- site build --base /   # compiles css/site.css through scripts/tailwind.sh, copies js/site/
```

- **CSS**: `css/site.css` is a Tailwind CSS v4 entry that scans only
  `crates/sig-site/templates/` and `js/site/`. It imports Flowbite 4's theme and plugin; the
  tailwind standalone CLI (pinned by `.tailwind-version`, fetched and checksummed by
  `scripts/tailwind.sh` into `target/tailwind/`) ships the typography plugin.
- **JavaScript**: the site serves `js/site/*` as ES modules as they are (`sig-core.mjs` is the
  `sig_core.wasm` C ABI and the state codec of the demo and the blackboard, run by
  `crates/sig-site/tests/sig_core_harness.mjs`; `blackboard.js` drives the `bb.*` ops;
  `port.js` filters the port record), Flowbite's own `dist/flowbite.min.js` and Swagger UI from
  `swagger-ui-dist`, so no page loads a script from a CDN.
- **UI kit**: Flowbite (the owner's Flowbite Pro markup) on Tailwind; Flowbite 3 and later need
  Tailwind v4, so `package.json` pins `flowbite ^4`.

## Contents

<!-- contents:begin -->
- [css/](css/) - `site.css`, the static site's Tailwind v4 entry
- [js/](js/) - `site/`, the static site's scripts
- [package.json](package.json) - the JavaScript packages (Flowbite, Swagger UI for the site)
- [yarn.lock](yarn.lock) - the locked package versions
<!-- contents:end -->

`node_modules/` is ignored by git. `sig docs contents --check` keeps this list equal to the
directory.
