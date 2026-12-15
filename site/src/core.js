// SIG's core in the browser, shared by Ask SIG (ask.js) and the WebMCP tools (tools.js): it loads
// sig_core.wasm (SIG's Rust core, scripts/wasm.sh) and api/knowledge.json (scripts/knowledge.sh)
// once per page, ranks the records with the core's `know.search` op (BM25) through its C ABI
// (sig_alloc, sig_eval, sig_free), and turns the hits into an answer cited by file at the commit.
// No DOM: the callers render.
const SOURCE = 'https://github.com/korczis/sig/blob';
export const LIMIT = 6;

/** One JSON request through the module's C ABI; a refusal of the core is thrown. */
function evaluator(x) {
  return (request) => {
    const bytes = new TextEncoder().encode(JSON.stringify(request));
    const ptr = x.sig_alloc(bytes.length);
    new Uint8Array(x.memory.buffer, ptr, bytes.length).set(bytes);
    const out = x.sig_eval(ptr, bytes.length);
    const view = new DataView(x.memory.buffer);
    const code = view.getUint8(out);
    const len = view.getUint32(out + 1, true);
    const text = new TextDecoder().decode(new Uint8Array(x.memory.buffer, out + 5, len));
    x.sig_free(ptr, bytes.length);
    x.sig_free(out, 5 + len);
    if (code !== 0) throw new Error(text);
    return JSON.parse(text);
  };
}

/** A file of the site, or a refusal naming it and its HTTP status. */
export async function fetched(url) {
  const response = await fetch(url);
  if (!response.ok) throw new Error(`${url} answered HTTP ${response.status}`);
  return response;
}

async function load() {
  const [wasm, knowledge] = await Promise.all([
    fetched('assets/sig_core.wasm').then((r) => r.arrayBuffer()),
    fetched('api/knowledge.json').then((r) => r.json()),
  ]);
  const { instance } = await WebAssembly.instantiate(wasm, {});
  return { evaluate: evaluator(instance.exports), knowledge };
}

let loading;
/** The core and the public records, loaded once for the page. */
export function core() {
  loading ??= load();
  return loading;
}

/** The link to a record's file at the commit the records were built from. */
export function source(path, commit) {
  return `${SOURCE}/${commit}/${path}`;
}

/** The best `limit` public records for `query`, each with the link to its file. */
export function search(state, query, limit = LIMIT) {
  const { records, commit } = state.knowledge;
  const { hits } = state.evaluate({ op: 'know.search', query, limit, records });
  return hits.map((hit) => ({ ...hit, url: source(hit.path, commit) }));
}

/** The answer to `question`: the best record's summary (else its title), and every citation. */
export function answer(state, question, limit = LIMIT) {
  const citations = search(state, question, limit);
  const best = citations[0];
  const text = best ? `${best.summary || best.title} [1]` : null;
  return { question, commit: state.knowledge.commit, answer: text, citations };
}
