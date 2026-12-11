// The hooks the site's markup gives the suite, in one place. They are the element ids and data
// attributes `lib/sig/site/templates/*.html.eex` and `assets/js/site/*.js` render; a change on
// either side changes this file, and e2e/README.md lists them as the contract.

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
