// The hooks the site's markup gives the suite, in one place. They are the element ids and data
// attributes `crates/sig-site/templates/*.html.jinja` and `assets/js/site/*.js` render; a
// change on either side changes this file, and e2e/README.md lists them as the contract.

export const LANDING = {
  /** One link per derived number in the "SIG in numbers" list; its text is the number. */
  stat: 'a[data-stat]',
  /** The heading of the capability section; each card is the parent of an h3 under it. */
  capabilitiesHeading: 'What SIG is made of',
};

export const WASM = {
  /** The maximizable panel, with its data-wasm-url and data-federation-url. */
  panel: '#demo',
  /** Text "sig_core.wasm loaded in this tab (contract N)" once the module runs. */
  status: '#demo-status',
  ready: /sig_core\.wasm loaded in this tab \(contract \d+\)/,
  maximize: '#demo-maximize',
  envrc: '#envrc-input',
  /** One row per statement; cells: line, kind, declares, secret-like, conditional, providers. */
  rows: '#envrc-lines tr',
  statStatements: '#stat-statements',
  statSecret: '#stat-secret',
  statOpaque: '#stat-opaque',
  /** "yes" when review_required, else "no". */
  statReview: '#stat-review',
  /** One step per line, `name: dep, dep`. */
  steps: '#steps-input',
  /** Step names, comma-separated. */
  order: '#order-input',
  /** "order verified", or the error sig-core returned. */
  planResult: '#plan-result',
};

export const API = {
  operation: '#swagger-ui .opblock',
  title: '#swagger-ui .title',
  /** Swagger UI's own controls: expand an operation, "Try it out", "Execute", the answer. */
  summary: '.opblock-summary',
  tryOut: 'button.try-out__btn',
  execute: 'button.execute',
  liveResponse: '.live-responses-table',
};

export const PROVIDERS = {
  /** The search input; the filter state lives in the URL hash (#q=…&status=…&country=…). */
  query: '#provider-q',
  status: '#provider-status',
  /** One row per provider; a filtered-out row is `hidden`. */
  rows: '#provider-rows tr',
  /** The number of rows shown. */
  shown: '#provider-shown',
};

export const PORT = {
  /** Landing: one element per headline number of the port ledger; its text is the number. */
  landingStat: '[data-port-stat]',
  /** Landing and port page: a wave's done percent, `data-wave-done="<wave>"`. */
  waveDone: '[data-wave-done]',
  /** Port page: the totals, `data-port-total="<key of totals>"`; `#port-done` is the headline. */
  total: '[data-port-total]',
  done: '#port-done',
  /** The filter state lives in the URL hash (#q=…&status=…&wave=…&area=…&max=1). */
  query: '#port-q',
  status: '#port-status',
  wave: '#port-wave',
  shown: '#port-shown',
  /** One row per area (`data-area`, `data-status`, `data-wave`); a filtered-out row is hidden. */
  rows: 'tr[data-area]',
  /** Inside an area row: its modules, lines and done percent. */
  modules: '[data-area-modules]',
  lines: '[data-area-lines]',
  areaDone: '[data-area-done]',
  /** The button that opens an area's modules, and the row it opens. */
  drill: (area: string) => `[data-drill="${area}"]`,
  moduleRows: (area: string) => `tr[data-modules-of="${area}"] tr[data-module]`,
  panel: '#port-panel',
  maximize: '#port-maximize',
};

export const BLACKBOARD = {
  /** The maximizable panel, with its data-wasm-url. */
  panel: '#bb',
  /** "sig_core.wasm loaded in this tab (contract N, sig.blackboard/1)" once the board runs. */
  status: '#bb-status',
  ready: /sig_core\.wasm loaded in this tab \(contract \d+, sig\.blackboard\/1\)/,
  maximize: '#bb-maximize',
  /** The bb.put form and its fields. */
  ns: '#bb-ns',
  topic: '#bb-topic',
  id: '#bb-id',
  kind: '#bb-kind',
  value: '#bb-value',
  put: '#bb-put',
  /** What the last action did. */
  result: '#bb-result',
  /** bb.list or, with a query, bb.search: one row per document (`data-id`). */
  search: '#bb-search',
  rows: '#bb-rows tr',
  count: '#bb-count',
  walCount: '#bb-wal-count',
  head: '#bb-head',
  verify: '#bb-verify',
  replay: '#bb-replay',
  reset: '#bb-reset',
  /** bb.get of the opened document, as JSON. */
  doc: '#bb-doc',
};

/** The blackboard page's message log, subscription and stats (the port of DemoLive). */
export const BLACKBOARD_LOG = {
  emitText: '#bb-msg-text',
  emitNs: '#bb-msg-ns',
  emitTopic: '#bb-msg-topic',
  emit: '#bb-emit',
  /** One item per message, newest first (`data-message`). */
  messages: '#bb-messages li[data-message]',
  /** One item per event the subscription drained (`data-event` is the operation). */
  events: '#bb-events li[data-event]',
  /** `bb.stats`: `data-bb-stat="engine|memory_bytes|messages|subscribers"`. */
  stat: (name: string) => `[data-bb-stat="${name}"]`,
  persist: '#bb-persist',
};

export const OSINT = {
  panel: '#osint',
  status: '#osint-status',
  ready: /sig_core\.wasm loaded in this tab \(contract \d+\): \d+ providers, \d+ live/,
  maximize: '#osint-maximize',
  name: '#osint-name',
  ico: '#osint-ico',
  type: '#osint-type',
  run: '#osint-run',
  clear: '#osint-clear',
  /** The query, the selection and how it was searched. */
  plan: '#osint-plan',
  /** One row per provider asked (`data-answer`, `data-status`). */
  answers: '#osint-answers tr',
  /** One row per merged result (`data-result` is its IČO or id). */
  results: '#osint-results tr',
  count: '#osint-count',
  /** The catalogue: filters, choose buttons, one row per provider shown (`data-provider`). */
  providerQuery: '#osint-pq',
  region: '#osint-region',
  category: '#osint-category',
  live: '#osint-live',
  providers: '#osint-providers tr',
  shown: '#osint-shown',
  chosen: '#osint-chosen',
  choosePrimary: '#osint-select-primary',
  chooseNone: '#osint-select-none',
  entityProvider: '#osint-entity-provider',
  entityId: '#osint-entity-id',
  entityRun: '#osint-entity-run',
  /** The entity, as JSON (`data-status` ok or error). */
  entity: '#osint-entity',
  exportJson: '#osint-export-json',
  exportCsv: '#osint-export-csv',
  activity: '#osint-activity li',
};

export const LABS = {
  panel: '#labs',
  status: '#labs-status',
  ready: /sig_core\.wasm loaded in this tab \(contract \d+\)/,
  maximize: '#labs-maximize',
  result: '#labs-result',
  /** Category cards (`data-category`, `aria-current` when chosen). */
  category: (id: string) => `a[data-category="${id}"]`,
  /** Scenario items (`data-scenario`, `data-of` its category; hidden outside the category). */
  scenarios: '#labs-scenarios li[data-scenario]',
  scenario: (id: string) => `#labs-scenarios li[data-scenario="${id}"]`,
  /** The detail of `<category>/<scenario>`, with its start form. */
  detail: (key: string) => `article[data-detail="${key}"]`,
  start: '[data-start]',
  /** One row per running lab (`data-lab`), with its stop button. */
  running: '#labs-running tr[data-lab]',
  runningCount: '#labs-running-count',
  stopAll: '#labs-stop-all',
  docs: '#labs-docs',
  wal: '#labs-wal',
  traitsLink: '#labs-traits-link',
};

export const TRAITS = {
  panel: '#traits',
  status: '#traits-status',
  ready: /sig_core\.wasm loaded in this tab \(contract \d+\): \d+ traits in \d+ categories/,
  maximize: '#traits-maximize',
  result: '#traits-result',
  /** Category tabs (`data-category`, `aria-selected`). */
  tab: (c: string) => `#traits-categories [data-category="${c}"]`,
  /** One item per trait shown (`data-trait`), with its range input and `[data-value]`. */
  traits: '#traits-list li[data-trait]',
  trait: (t: string) => `#traits-list li[data-trait="${t}"]`,
  query: '#traits-q',
  experience: '#traits-experience',
  evolve: '#traits-evolve button[type="submit"]',
  history: '#traits-history li',
  reset: '#traits-reset',
  predictions: '#traits-predictions',
  behaviours: '#traits-behaviours li[data-prediction]',
  setCount: '#traits-set-count',
  evolutions: '#traits-evolutions',
};

export const QUALITY = {
  /** The headline coverage, when the build has a report; else `#quality-no-report`. */
  percent: '#quality-percent',
  noReport: '#quality-no-report',
  /** One row per test place (`data-tests`, `data-kind`, `[data-test-count]`). */
  tests: 'tr[data-tests]',
  exunit: '[data-quality="exunit"]',
  rust: '[data-quality="rust"]',
  done: '[data-quality="done"]',
};

export const SEARCH = {
  panel: '#search',
  status: '#search-status',
  ready: /sig_core\.wasm loaded in this tab/,
  maximize: '#search-maximize',
  query: '#search-q',
  /** Index chips (`button[data-index]` with a `[data-count]`). */
  index: (uid: string) => `#search-indexes button[data-index="${uid}"]`,
  /** One item per hit (`data-hit` its id, `data-index`). */
  hits: '#search-results li[data-hit]',
  shown: '#search-shown',
  /** The navbar's search form, on every page. */
  nav: '#nav-search',
};

export const DOCS = {
  /** Hub: one card per collection (`data-collection`). */
  collection: (id: string) => `a[data-collection="${id}"]`,
  stat: (name: string) => `[data-docs-stat="${name}"]`,
  /** A collection: the filter form and one row per record (`data-record`). */
  query: '#record-filters [name="q"]',
  status: '#record-filters [name="status"]',
  rows: 'tr[data-record]',
  shown: '#record-shown',
  meta: '#record-meta',
  /** The ADR index's filter. */
  adrQuery: '#adr-filters [name="q"]',
  adrRows: 'tr[data-adr]',
  adrShown: '#adr-shown',
};

export const LICENCE = {
  query: '#licence-q',
  found: '#licence-found',
  read: '#licence-read',
  /** One article per section (`data-section`), with `[data-bookmark]` and `[data-read]`. */
  sections: 'article[data-section]',
  section: (id: string) => `article[data-section="${id}"]`,
  toc: '#licence-toc li[data-toc]',
};

export const BOARD = {
  panel: '#board',
  status: '#board-status',
  ready: /sig_core\.wasm loaded in this tab \(contract \d+\): \d+ records on the board/,
  title: '#board-title',
  kind: '#board-kind',
  add: '#board-add',
  query: '#board-q',
  filter: '#board-filter',
  shown: '#board-shown',
  result: '#board-result',
  /** One item per record (`data-item`), its action button `[data-act]`, `[data-badge]`. */
  items: '#board-items li[data-item]',
  reset: '#board-reset',
  maximize: '#board-maximize',
};

export const NOT_FOUND = {
  /** Where an old route went: a link, or what it became and why. */
  moved: '#moved',
};
