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
