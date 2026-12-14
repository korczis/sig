# e2e: the SIG page in a real browser

Playwright checks of the page `scripts/site.sh` builds: the commit it names (`revision.txt`,
`api/health.json`, the footer link), its content, the menu at desktop and phone widths, no
console error, WCAG 2.2 AA in light and dark, and no sideways scroll.

Production (`.github/workflows/verify.yml` runs it after every deploy):

    BASE_URL=https://korczis.github.io/sig/ EXPECTED_SHA=<sha> yarn test

A local build:

    yarn --cwd site install --frozen-lockfile
    scripts/site.sh _site
    python3 -m http.server -d _site 8099 &
    cd e2e && yarn install --frozen-lockfile && npx playwright install chromium
    BASE_URL=http://127.0.0.1:8099/ EXPECTED_SHA="$(git rev-parse HEAD)" yarn test
