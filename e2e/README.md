# e2e: production verification of the GitHub Pages site

A Playwright suite that judges the static site `mix site.build` writes to `_site/` and GitHub
Pages serves at <https://korczis.github.io/sig/>. It starts no server: it reads the site at
`BASE_URL` in a real Chromium, as a reader does.
[`.github/workflows/verify.yml`](../.github/workflows/verify.yml) runs it from a GitHub runner
after every deploy (`pages.yml` calls it with `sha` and `base_url`), and anyone can run it by hand.

## What it proves

| Spec | Proves |
| --- | --- |
| `global-setup.ts`, `global-teardown.ts` | The run is pinned to the served commit: `revision.txt` must equal `EXPECTED_SHA` before any test, and still equal it after the last one. If production redeployed during the run, the run fails as **void**. |
| `tests/revision.spec.ts` | `revision.txt` is a 40-hex commit equal to `EXPECTED_SHA`. |
| `tests/crawl.spec.ts` | From the landing page, every same-origin link under the base path is followed (nothing is listed by hand). Every page answers 200, logs no console error or uncaught exception, and loads every request it makes. Every asset it names (script, stylesheet, icon, image, frame) answers 200, and every `page#id` link names an element on that page. The full list of broken links is printed and attached as `crawl.json`. |
| `tests/landing.spec.ts` | The landing page shows its derived numbers. They agree with the data the site publishes: the provider counts (total, live, stub) match `api/providers.json`, whose `revision` is `EXPECTED_SHA`. The API operation count matches `api/openapi.json`, and the decision count matches the pages its own link lists. Every capability card links somewhere, and every link on it loads cleanly. A GitHub source link must answer; a GitHub 429 is retried, then recorded as *not judged*. |
| `tests/wasm.spec.ts` | The sig-core wasm32 demo loads. A pasted `.envrc` gives a statement table: `export API_TOKEN=…` is flagged secret-like, and an `eval` of unknown output is `opaque` and alone turns review on. No value is ever shown. `plan.verify` accepts a forward order and reports `edge_points_backward` for a backward edge. The URL hash restores the state after a reload and in a fresh tab. Maximize fills the viewport and survives a reload, and Escape restores the panel. |
| `tests/api.spec.ts` | Swagger UI renders one operation block per operation in `api/openapi.json`. The providers page, found through the landing page's link, lists every entry in `api/providers.json`. Its text filter narrows the table and survives a reload (URL hash), its status filter shows exactly the live providers, and clearing both shows every row again. |
| `tests/a11y.spec.ts` | axe finds no serious or critical violation on the landing page, the wasm demo or the API reference. On the API page, Swagger UI's own `#swagger-ui .opblock-tag-section` is excluded (a `nested-interactive` finding in the vendored library's markup; the spec says why). |

The run passes on its exit code alone. Progress lines prove nothing.

## The contract the site provides

The tests read the ids and data attributes the site's templates
(`lib/sig/site/templates/*.html.eex`) and scripts (`assets/js/site/*.js`) render. They are all
named in one file, [`lib/contract.ts`](lib/contract.ts), so a change on either side is one edit:

- `revision.txt`: the 40-hex commit the site was built from. `api/providers.json` carries the same
  value in `revision`.
- Landing: `a[data-stat="<label>"]`, one per derived number, with the number as its text. The
  labels the agreement test reads are `OSINT providers`, `live providers`, `provider stubs`,
  `API operations` and `architecture decisions`. The capability cards are the parents of the `h3`
  headings in the section headed "What SIG is made of". The landing page links to `providers/`.
- wasm demo (`wasm/`):
  - `#demo` is the maximizable panel and `#demo-maximize` its button (`aria-pressed`).
  - `#demo-status` reads `sig_core.wasm loaded in this tab (contract N)` once the module runs.
  - `#envrc-input` is analysed on input. `#envrc-lines tr` holds one row per statement, with
    cells for line, kind, declaration, secret-like, conditional and providers.
  - `#stat-statements`, `#stat-secret`, `#stat-opaque` and `#stat-review` (`yes` or `no`).
  - `#steps-input` takes `name: dep, dep` lines and `#order-input` comma-separated names.
    `#plan-result` shows `order verified` or the error sig-core returns.
  - The state, including the maximized view, lives in `location.hash`.
- API (`api/`): Swagger UI's `#swagger-ui .opblock` blocks, operations listed (`docExpansion`
  other than `none`).
- Providers (`providers/`): `#provider-q`, `#provider-status` and `#provider-rows tr` (a row
  filtered out is `hidden`). `#provider-shown` holds the count shown. The filter state lives in
  the URL hash.

## Run it

Node is pinned in [`../.node-version`](../.node-version) (`engines.node`). Yarn is 1.x.

```sh
cd e2e
yarn install --frozen-lockfile
npx playwright install chromium        # --with-deps on a fresh Linux host
```

### Against a local build

```sh
# from the repository root
mix docs && mix site.build --base /
ulimit -n 8192              # python's server answers 404 when it runs out of file descriptors
python3 -m http.server -d _site 8099 --bind 127.0.0.1 &
SERVER=$!; trap 'kill $SERVER' EXIT

cd e2e
BASE_URL=http://127.0.0.1:8099/ EXPECTED_SHA=$(cat ../_site/revision.txt) yarn test
```

To serve it under the production base path `/sig/`, which also proves that no link escapes the
base, build into a `sig/` folder and serve its parent:

```sh
mix site.build --out /tmp/sigroot/sig
python3 -m http.server -d /tmp/sigroot 8099 --bind 127.0.0.1 &
BASE_URL=http://127.0.0.1:8099/sig/ EXPECTED_SHA=$(cat /tmp/sigroot/sig/revision.txt) yarn test
```

A local server shares the machine with the browser, so this proves the build, not production.

### Against production

```sh
cd e2e
BASE_URL=https://korczis.github.io/sig/ \
EXPECTED_SHA=$(curl -fsS "https://korczis.github.io/sig/revision.txt?nocache=$RANDOM") \
yarn test
```

From GitHub, which is another host than the server, as the owner's rule asks:

```sh
gh workflow run verify.yml -f sha="$(git rev-parse origin/main)" \
  -f base_url=https://korczis.github.io/sig/
```

### Options and outputs

- `CRAWL_CONCURRENCY` (default 6) sets how many browser pages the crawler keeps open at once.
- `yarn typecheck` type-checks the suite. CI runs it before the tests.
- `yarn report` opens the HTML report (`playwright-report/`). On failure, CI uploads that report
  and `test-results/` (traces, screenshots, `crawl.json`) as the artifact
  `playwright-report-<sha>`.
