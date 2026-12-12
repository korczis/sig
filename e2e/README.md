# e2e: the SIG page in a real browser

Playwright checks of the page `scripts/site.sh` builds: the commit it names (`revision.txt`,
`api/health.json`, the footer link), its content, the menu at desktop and phone widths, no
console error, WCAG 2.2 AA in light and dark, and no sideways scroll. `tests/api.spec.ts`
reads the static API as a client does: every path of `api/openapi.json` must answer JSON that
its 200 response's schema accepts (ajv, JSON Schema 2020-12), and `api/knowledge.json` must
hold only this repository's public `.ai` layer at the served commit. `tests/ask.spec.ts` types a
question into Ask SIG and requires cited records, the question in the address, WCAG 2.2 AA and
no console error, and V8 coverage of every line of `assets/ask.js`, failure paths included.

Production (`.github/workflows/verify.yml` runs it after every deploy):

    BASE_URL=https://korczis.github.io/sig/ EXPECTED_SHA=<sha> yarn test

A local build:

    yarn --cwd site install --frozen-lockfile
    scripts/site.sh _site
    python3 -m http.server -d _site 8099 &
    cd e2e && yarn install --frozen-lockfile && npx playwright install chromium
    BASE_URL=http://127.0.0.1:8099/ EXPECTED_SHA="$(git rev-parse HEAD)" yarn test
