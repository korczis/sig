# e2e: the SIG site in a real browser

Playwright checks of the site `scripts/site.sh` builds, at 1280 px and 390 px in light and at
1280 px in dark (`playwright.config.ts`):

- `tests/routes.spec.ts` loads every route of `api/search.json` (the routes `scripts/routes.mjs`
  derives: the landing, a catalogue per kind, a page per public entity), in shards: each answers
  200 with one h1, its canonical address, OpenGraph and Twitter tags, JSON-LD that parses, a
  breadcrumb below the landing, its components mounted (an entity's facts and sections, a
  catalogue's Alpine filter), WCAG 2.2 AA, no sideways scroll and no console error. It also
  requires the routes to be `sitemap.xml` and `robots.txt` to name it, one title and description
  per page, an entity page's mentions and neighbours linked, and `404.html` to link home.
- `tests/tap.spec.ts` walks every page of `sitemap.xml` at 390 px, in shards, and refuses a
  visible link, button or input under 44x44 CSS px, but a link inside running prose (the
  site-audit's `responsive.tap-targets`, measured by `tests/tap.ts`); it first proves the check
  refuses a planted 17 px table link and spares a link in a sentence.
- `tests/comments.spec.ts` walks every page of `sitemap.xml` (the same walk, `tests/sitemap.ts`),
  in shards, and refuses a page whose visible text shows an HTML comment: `derived:begin`,
  `derived:end`, `<!--` or `&lt;!--` (issue I038, the derived-region markers of the records'
  Markdown); it first proves the check refuses a comment shown as text and spares one in markup.
- `tests/ci.spec.ts` loads the page of every gate, project rule, workflow and job of
  `api/ci.json` (its h1, facts, rules and jobs), follows the landing to the CI gates catalogue
  (whose lead keeps the acronym, "CI gates", never "ci gates": issue I038) and a gate's page, its
  job, its self-test, a job's reason to run on the self-hosted runner and the decision behind it,
  a workflow's jobs in needs order, a rule id in a record to its rule's page, and the landing's
  self-hosted runner card to ADR 0007.
- `tests/site.spec.ts`: the commit it names (`revision.txt`, `api/health.json`, the footer link),
  the landing's sections, the Pro marketing navbar collapsing under `lg` into Flowbite's collapse
  and opening and closing again at 390 px, the Explore dropdown, the sitemap footer, the
  capabilities of "What SIG is now", the MCP view naming every tool of `api/mcp.json` (the tools
  `sig mcp` serves, read from its source), `llms.txt` with every page and every tool, WCAG 2.2 AA
  and no sideways scroll.
- `tests/app.spec.ts`: Alpine is self-hosted and mounts on every page; the navbar's search finds
  a page and Enter opens it; a catalogue filters and sorts and keeps both in the address; the
  tabs follow the arrow keys and live in the address.
- `tests/api.spec.ts` reads the static API as a client does: every path of `api/openapi.json` must
  answer JSON that its 200 response's schema accepts (ajv, JSON Schema 2020-12),
  `api/knowledge.json` must hold only this repository's public `.ai` layer at the served commit,
  and `api/features.json`, `api/projects.json`, `api/webmcp.json` and `api/mcp.json` must agree
  with the build.
- `tests/ask.spec.ts` types a question into Ask SIG and requires cited records, each linked to its
  file and to its own page, the question in the address, WCAG 2.2 AA and no console error; an
  agent's submit of the declarative WebMCP form (`SubmitEvent.agentInvoked`, `respondWith()`)
  gets the same answer.
- `tests/landing.spec.ts`: the features grid, the existence heatmap and the project cards are
  exactly `api/features.json` and `api/projects.json`; a heatmap cell opens its feature's page;
  the Alpine filters narrow the grid and the heatmap and live in the address; dark mode toggles,
  is remembered and redraws the heatmap, with WCAG 2.2 AA in both themes; the heatmap maximizes
  and Escape restores it.
- `tests/webmcp.spec.ts` installs a fake `document.modelContext` (and `navigator.modelContext`
  of an earlier draft) before the page's scripts run, as no shipped browser exposes WebMCP
  without a flag: every tool of `api/webmcp.json` registers (on the landing and on every other
  page), `know_search` and `know_ask` answer with records ranked by the real `sig_core.wasm`,
  `search_site` ranks the pages, an invalid call is an error the agent can read, a refused
  registration is reported, and without WebMCP the same tools are on `window.sigTools`.

The desktop run also requires every line of the site's scripts to run (V8 coverage, merged over
the loads of one test, failure paths included; `tests/coverage.ts`): `assets/app.js` and
`assets/search.js`, `assets/ask.js` and `assets/core.js`, `assets/landing.js` and
`assets/viz.js`, `assets/tools.js` and `assets/webmcp.js`.

Production (`.github/workflows/verify.yml` runs it after every deploy):

    BASE_URL=https://korczis.github.io/sig/ EXPECTED_SHA=<sha> yarn test

A local build (`rsvg-convert` renders the Open Graph cards: `brew install librsvg`):

    yarn --cwd site install --frozen-lockfile
    scripts/site.sh _site
    python3 -m http.server -d _site 8099 &
    cd e2e && yarn install --frozen-lockfile && npx playwright install chromium
    BASE_URL=http://127.0.0.1:8099/ EXPECTED_SHA="$(git rev-parse HEAD)" yarn test

Every address of the site is relative, so the same build serves from the root of a local server
and under `/sig/` on GitHub Pages; serve it under `/sig/` (a directory with a `sig` link to
`_site`) to judge it exactly as production does.

Without cargo, build from the live site's core and records instead (the site then names their
commit, so leave `EXPECTED_SHA` unset), and from the recorded GitHub answer:

    mkdir -p /tmp/prebuilt
    curl -fsSo /tmp/prebuilt/sig_core.wasm https://korczis.github.io/sig/assets/sig_core.wasm
    curl -fsSo /tmp/prebuilt/knowledge.json https://korczis.github.io/sig/api/knowledge.json
    SIG_SITE_PREBUILT=/tmp/prebuilt SIG_PROJECTS_FIXTURE=scripts/fixtures/github.json \
      scripts/site.sh _site
