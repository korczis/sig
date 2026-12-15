# e2e: the SIG page in a real browser

Playwright checks of the page `scripts/site.sh` builds, at 1280 px and 390 px in light and at
1280 px in dark (`playwright.config.ts`):

- `tests/site.spec.ts`: the commit it names (`revision.txt`, `api/health.json`, the footer link),
  its sections, the menu at desktop and phone widths with the owner's hub, the capabilities of
  "What SIG is now", `llms.txt`, no console error, WCAG 2.2 AA and no sideways scroll.
- `tests/api.spec.ts` reads the static API as a client does: every path of `api/openapi.json` must
  answer JSON that its 200 response's schema accepts (ajv, JSON Schema 2020-12),
  `api/knowledge.json` must hold only this repository's public `.ai` layer at the served commit,
  and `api/features.json`, `api/projects.json` and `api/webmcp.json` must agree with the build.
- `tests/ask.spec.ts` types a question into Ask SIG and requires cited records, the question in
  the address, WCAG 2.2 AA and no console error; an agent's submit of the declarative WebMCP form
  (`SubmitEvent.agentInvoked`, `respondWith()`) gets the same answer.
- `tests/landing.spec.ts`: the features grid, the existence heatmap and the project cards are
  exactly `api/features.json` and `api/projects.json`; a heatmap cell opens its feature; the
  filters narrow the grid and the heatmap and live in the address; dark mode toggles, is
  remembered and redraws the heatmap, with WCAG 2.2 AA in both themes; the heatmap maximizes and
  Escape restores it.
- `tests/webmcp.spec.ts` installs a fake `document.modelContext` (and `navigator.modelContext`
  of an earlier draft) before the page's scripts run, as no shipped browser exposes WebMCP
  without a flag: every tool of `api/webmcp.json` registers, `know_search` and `know_ask` answer
  with records ranked by the real `sig_core.wasm`, an invalid call is an error the agent can
  read, a refused registration is reported, and without WebMCP the same tools are on
  `window.sigTools`.

The desktop run also requires every line of the page's scripts to run (V8 coverage, merged over
the loads of one test, failure paths included; `tests/coverage.ts`): `assets/ask.js` and
`assets/core.js`, `assets/landing.js` and `assets/viz.js`, `assets/tools.js` and
`assets/webmcp.js`.

Production (`.github/workflows/verify.yml` runs it after every deploy):

    BASE_URL=https://korczis.github.io/sig/ EXPECTED_SHA=<sha> yarn test

A local build:

    yarn --cwd site install --frozen-lockfile
    scripts/site.sh _site
    python3 -m http.server -d _site 8099 &
    cd e2e && yarn install --frozen-lockfile && npx playwright install chromium
    BASE_URL=http://127.0.0.1:8099/ EXPECTED_SHA="$(git rev-parse HEAD)" yarn test

Without cargo, build from the live page's core and records instead (the page then names their
commit, so leave `EXPECTED_SHA` unset), and from the recorded GitHub answer:

    mkdir -p /tmp/prebuilt
    curl -fsSo /tmp/prebuilt/sig_core.wasm https://korczis.github.io/sig/assets/sig_core.wasm
    curl -fsSo /tmp/prebuilt/knowledge.json https://korczis.github.io/sig/api/knowledge.json
    SIG_SITE_PREBUILT=/tmp/prebuilt SIG_PROJECTS_FIXTURE=scripts/fixtures/github.json \
      scripts/site.sh _site
