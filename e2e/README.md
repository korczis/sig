# e2e: production verification of the GitHub Pages site

A Playwright suite that judges the static site `sig site build` writes to `_site/` and GitHub
Pages serves at <https://korczis.github.io/sig/>. It starts no server: it reads the site at
`BASE_URL` in a real Chromium, as a reader does.
[`.github/workflows/verify.yml`](../.github/workflows/verify.yml) runs it from a GitHub runner
after every deploy (`pages.yml` calls it with `sha` and `base_url`), and anyone can run it by hand.

## What it proves

| Spec | Proves |
| --- | --- |
| `global-setup.ts`, `global-teardown.ts` | The run is pinned to the served commit: `revision.txt` must equal `EXPECTED_SHA` before any test, and still equal it after the last one. If production redeployed during the run, the run fails as **void**. |
| `tests/revision.spec.ts` | `revision.txt` is a 40-hex commit equal to `EXPECTED_SHA`. |
| `tests/crawl.spec.ts` | From the landing page, every same-origin link under the base path is followed (nothing is listed by hand). Every page answers 200, logs no console error or uncaught exception, and loads every request it makes. Every asset it names (script, stylesheet, icon, image, frame) answers 200, and every `page#id` link names an element on that page. The full list of broken links is printed and attached as `crawl.json`. A 5xx or network failure is retried twice (after 1 s and 3 s), because a CDN edge that answers 503 once is not a broken site; a URL that loaded only on a retry is listed in the summary line, and a 4xx is never retried. |
| `tests/crawl-retry.spec.ts` | The crawler itself, against a local server that fails on purpose: a page that answers 503 once is retried and listed, one that keeps answering 503 and a 404 are problems, and the 404 is asked only once. |
| `tests/landing.spec.ts` | The landing page shows its derived numbers. They agree with the data the site publishes: the provider counts (total, live, stub) match the static API's `api/osint/providers.json`, built from `EXPECTED_SHA` (`api/health.json`'s `commit`). The API operation count matches `api/openapi.json`, and the decision count matches the pages its own link lists. Every capability card links somewhere, and every link on it loads cleanly. A GitHub source link must answer; a GitHub 429 is retried, then recorded as *not judged*. |
| `tests/wasm.spec.ts` | The sig-core wasm32 demo loads. A pasted `.envrc` gives a statement table: `export API_TOKEN=…` is flagged secret-like, and an `eval` of unknown output is `opaque` and alone turns review on. No value is ever shown. `plan.verify` accepts a forward order and reports `edge_points_backward` for a backward edge. The URL hash restores the state after a reload and in a fresh tab. Maximize fills the viewport and survives a reload, and Escape restores the panel. |
| `tests/api.spec.ts` | Swagger UI renders one operation block per operation in `api/openapi.json`, and its "Try it out" on `/api/health.json` fetches the file from the site and shows 200 with `EXPECTED_SHA`. The providers page, found through the landing page's link, lists every entry in `api/osint/providers.json`. Its text filter narrows the table and survives a reload (URL hash), its status filter shows exactly the live providers, and clearing both shows every row again. |
| `tests/port.spec.ts` | The port ledger as a reader sees it. The landing's "Port to Rust" headline (done, ported and dropped percent, lines, modules) and every wave's done percent equal `api/port.json`. The port page's totals, waves and every area row (status, wave, modules, lines, done percent) equal it too. The area with the most modules opens to exactly its modules; the status and wave filters show exactly the matching areas; a module name finds its area; the filters and the open area survive a reload (URL hash). The table maximizes, survives a reload, and Escape restores it. |
| `tests/blackboard.spec.ts` | The live blackboard in `sig_core.wasm` (`bb.*`). Documents put through the form are listed, counted and found by `bb.search`; opening one shows `bb.get`; the WAL verifies with its hash chain. A reload replays the WAL from the URL hash into the same board (count, search, open document), and a deep link opened fresh does too. Delete, replay and empty work; a WAL tampered in the link is refused with `checksum_mismatch` and not replayed. The panel maximizes, survives a reload, and Escape restores it. |
| `tests/api-files.spec.ts` | The static JSON API (`sig api build`) as a client sees it: `api/health.json` is `{status: "ok", service: "sig", commit: EXPECTED_SHA}`; `api/openapi.json` is OpenAPI 3.1 naming `EXPECTED_SHA` (`x-revision`) with the base path as its server; every path it describes, a templated one once per value of its enum (every provider), answers 200 with JSON, and `api/index.json` lists exactly those files. A 5xx is retried twice; the failures are listed together. |
| `tests/osint.spec.ts` | The OSINT search in the browser, with the registries stubbed by `page.route` (ARES answers with the subject fixture of `crates/sig-osint/tests`, every other registry host fails as one that refuses a browser does), so no real registry is asked. A name search over three chosen providers asks each, merges the answers by id (two results) and keeps the query and the choice in the link; a reload searches again; JSON and CSV export the merged results; Clear empties them. Without a choice the query selects the providers, a refusing registry is an error row and a provider that needs an API key answers `api_key_missing`. The entity lookup, the region and text filters of the catalogue, the choose buttons, and maximize with Escape. |
| `tests/labs.spec.ts` | The labs: a category and a scenario chosen by link, a lab started with an edited parameter puts its context and its four agents on the board, a scenario known only by name starts too, a reload replays both labs from the link, Stop and Stop every lab delete them, maximize with Escape. The traits page, reached from the labs: category tabs, a value set by its range (pinned through later experiences), two experiences, predictions, the state kept through a reload, the profile exported, the blank slate, maximize with Escape. |
| `tests/docs.spec.ts` | The documentation hub's record count is its collections' counts, and each collection page has that many rows. A collection's text filter narrows the rows and survives a reload; a record page leads to its neighbours and back. The ADR index filters by status and text in the link. The licence reader refuses a search under three letters, finds a section by a word of its title, bookmarks it, marks it read, opens it from its table of contents, and keeps all of it through a reload. The ideas board adds an idea and votes twice, replays the three actions from the link, and starts over; the garden board waters a new seed to a sprout. |
| `tests/search.spec.ts` | `api/search.json` is the index (`sig.search.index/v1`, a document per provider among the rest). The navbar's search leads to `search/?q=`; the provider index chip narrows the hits to that index; the query and the index survive a reload with the terms marked; the panel maximizes; a provider hit leads to the provider catalogue filtered on it. |
| `tests/quality.spec.ts` | The quality page shows what `api/quality.json` holds: the declared ExUnit and Rust tests, a row per test place, the ledger's done percent; and the coverage report (headline, a row per file, the band filter in the link, maximize) or the note that the build has none. |
| `tests/redirects.spec.ts` | The former Phoenix routes, read from the 404 page's own rules: `/coverage`, `/traits`, `/demo` and `/license` redirect to their pages; the 404 page says where a route with parameters went (a link to its page, or the port area of what it became), and says nothing for a path that never was a route. |
| `tests/a11y.spec.ts` | axe finds no serious or critical violation on the landing page, the wasm demo, the blackboard, the port ledger, the OSINT search, the labs (a scenario open), the traits page, the search (with hits), the quality page, the documentation hub, the ideas with their board, the licence reader, the ADR index or the API reference. On the API page, two parts of Swagger UI's own markup are excluded, each with its reason in the spec: `#swagger-ui .opblock-tag-section` (a `nested-interactive` finding) and `#swagger-ui section.models` (the "Expand all" buttons of OpenAPI 3.1 schemas, below the contrast ratio in the library's stylesheet). |

The run passes on its exit code alone. Progress lines prove nothing.

## The contract the site provides

The tests read the ids and data attributes the site's templates
(`crates/sig-site/templates/*.html.jinja`) and scripts (`assets/js/site/*.js`) render. They are all
named in one file, [`lib/contract.ts`](lib/contract.ts), so a change on either side is one edit:

- `revision.txt`: the 40-hex commit the site was built from. `api/health.json` carries the same
  value in `commit`, `api/openapi.json` in `x-revision` and `api/index.json` in `revision`.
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
  other than `none`), with "Try it out" on GET (`supportedSubmitMethods`): an operation opens on
  `.opblock-summary`, `button.try-out__btn` and `button.execute` run it, and
  `.live-responses-table` shows the answer. The static API's files are those
  `api/openapi.json` describes and `api/index.json` lists.
- Providers (`providers/`): `#provider-q`, `#provider-status` and `#provider-rows tr` (a row
  filtered out is `hidden`). `#provider-shown` holds the count shown. The filter state lives in
  the URL hash.
- Port ledger: `api/port.json` is the ledger (`sig.port.ledger/v1`). On the landing,
  `[data-port-stat="<key>"]` holds `totals.<key>` for `done_percent`, `ported_percent`,
  `dropped_percent`, `lines` and `modules`, and `[data-wave-done="<wave>"]` a wave's
  `counts.done_percent`. On `port/`: `#port-done` and `[data-port-total="<key>"]` hold the
  totals; `tr[data-area]` is one row per area (`data-status`, `data-wave`) with
  `[data-area-modules]`, `[data-area-lines]` and `[data-area-done]`; `[data-drill="<id>"]` opens
  `tr[data-modules-of="<id>"]`, whose `tr[data-module]` rows are the area's modules;
  `#port-q`, `#port-status`, `#port-wave` filter and `#port-shown` counts; `#port-panel`
  maximizes with `#port-maximize`. The state lives in the URL hash.
- Blackboard (`blackboard/`): `#bb-status` reads `sig_core.wasm loaded in this tab (contract N,
  sig.blackboard/1)` once the board runs. The form `#bb-ns`, `#bb-topic`, `#bb-id`, `#bb-kind`,
  `#bb-value` and `#bb-put` puts a document; `#bb-result` says what happened. `#bb-rows tr`
  (`data-id`, with `[data-action="open"]` and `[data-action="delete"]`) lists the board or what
  `#bb-search` finds; `#bb-count`, `#bb-wal-count` and `#bb-head` describe the board and its WAL;
  `#bb-doc` shows the opened document; `#bb-verify`, `#bb-replay` and `#bb-reset` act on the WAL.
  `#bb` maximizes with `#bb-maximize`. The state (the WAL lines, the search, the open document,
  the maximized view) lives in the URL hash. The message log (the port of the demo page):
  `#bb-msg-ns`, `#bb-msg-topic`, `#bb-msg-text` and `#bb-emit` emit a message,
  `#bb-messages li[data-message]` lists them newest first, `#bb-events li[data-event]` the
  events the subscription drained (`data-event` is the WAL op), `[data-bb-stat="<key>"]` the
  `bb.stats` numbers, and `#bb-persist` runs the persistence test.
- Every other page names its hooks in `lib/contract.ts`: `OSINT` (`osint/`), `LABS` (`labs/`),
  `TRAITS` (`labs/traits/`), `QUALITY` (`quality/`, and `api/quality.json`), `SEARCH`
  (`search/`, `api/search.json`, and the navbar's `#nav-search`), `DOCS` (`docs/`, its
  collections and the ADR index's filter), `LICENCE` (`docs/licence/`), `BOARD` (the boards
  of `docs/ideas/` and `docs/garden/`) and `NOT_FOUND` (`404.html`: `#moved`, and its rules in
  `script#redirect-rules`). Each page keeps its state in the URL hash and its panel maximizes
  with Escape to restore it.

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
mix docs && (cd assets && yarn install --frozen-lockfile)
cargo build --release -p sig-cli && ./target/release/sig site build --base /
ulimit -n 8192              # python's server answers 404 when it runs out of file descriptors
python3 -m http.server -d _site 8099 --bind 127.0.0.1 &
SERVER=$!; trap 'kill $SERVER' EXIT

cd e2e
BASE_URL=http://127.0.0.1:8099/ EXPECTED_SHA=$(cat ../_site/revision.txt) yarn test
```

To serve it under the production base path `/sig/`, which also proves that no link escapes the
base, build into a `sig/` folder and serve its parent:

```sh
./target/release/sig site build --out /tmp/sigroot/sig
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
