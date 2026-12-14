// Ask SIG: the page answers a question from this repository's public knowledge records, in the
// browser. It loads sig_core.wasm (SIG's Rust core, scripts/wasm.sh) and api/knowledge.json
// (scripts/knowledge.sh), ranks the records with the core's `know.search` op (BM25) through its
// C ABI (sig_alloc, sig_eval, sig_free), and renders the best record as the answer and every hit
// as a cited card. The question lives in the address (?q=): a link reopens the same answer, and
// Back returns to the previous one. Built by scripts/site.sh into assets/ask.js; every line runs
// in e2e/tests/ask.spec.ts.
const LIMIT = 6;
const SOURCE = 'https://github.com/korczis/sig/blob';
// Flowbite Pro classes: the blog-section card, its badge, muted text and the inline link.
const CARD = 'rounded-lg bg-white p-6 shadow-md dark:bg-gray-800';
const BADGE =
  'rounded-sm bg-primary-100 px-2.5 py-0.5 text-xs font-medium text-primary-800 ' +
  'dark:bg-primary-900 dark:text-primary-300';
const MUTED = 'text-sm text-gray-600 dark:text-gray-300';
const LINK = 'font-medium text-primary-700 hover:underline dark:text-primary-300';

const form = document.getElementById('ask-form');
const input = document.getElementById('ask-q');
const button = document.getElementById('ask-submit');
const status = document.getElementById('ask-status');
const answer = document.getElementById('ask-answer');
const results = document.getElementById('ask-results');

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

async function fetched(url) {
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

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function citation(hit, commit) {
  const link = el('a', `break-all font-mono text-sm ${LINK}`, hit.path);
  link.href = `${SOURCE}/${commit}/${hit.path}`;
  return link;
}

/** A Flowbite card (the Pro blog-section card) for the n-th cited record. */
function card(hit, n, commit) {
  const item = el('li');
  const article = el(
    'article',
    `flex h-full flex-col gap-3 border border-gray-200 dark:border-gray-700 ${CARD}`,
  );
  const head = el('div', `flex items-center justify-between ${MUTED}`);
  head.append(el('span', BADGE, hit.kind), el('span', '', `[${n}] score ${hit.score}`));
  const title = el('h3', 'text-xl font-bold tracking-tight text-gray-900 dark:text-white');
  title.textContent = hit.title;
  const summary = el('p', 'line-clamp-4 text-gray-600 dark:text-gray-300', hit.summary);
  const foot = el('div', 'mt-auto flex flex-col gap-1 border-t border-gray-200 pt-3');
  foot.classList.add('dark:border-gray-700');
  foot.append(citation(hit, commit), el('span', MUTED, `Matched: ${hit.matched.join(', ')}`));
  article.append(head, title, summary, foot);
  item.append(article);
  return item;
}

/** The answer: the best record's summary, cited as [1]. */
function lead(hit, commit) {
  const article = el('article', `border border-primary-200 dark:border-primary-800 ${CARD}`);
  article.setAttribute('aria-labelledby', 'ask-answer-title');
  const title = el('h3', 'mb-2 text-lg font-semibold text-gray-900 dark:text-white', 'Answer');
  title.id = 'ask-answer-title';
  const text = el('p', 'mb-3 text-gray-700 dark:text-gray-200', `${hit.summary || hit.title} [1]`);
  const source = el('p', MUTED, `[1] ${hit.title}: `);
  source.append(citation(hit, commit));
  article.append(title, text, source);
  return article;
}

function render(state, query) {
  answer.replaceChildren();
  answer.hidden = true;
  results.replaceChildren();
  const { records, commit } = state.knowledge;
  if (!query) {
    const short = commit.slice(0, 7);
    status.textContent = `Ready: ${records.length} public records from commit ${short}.`;
    return;
  }
  let hits;
  try {
    ({ hits } = state.evaluate({ op: 'know.search', query, limit: LIMIT, records }));
  } catch (e) {
    status.textContent = `Ask SIG could not rank the records: ${e.message}`;
    return;
  }
  if (!hits.length) {
    status.textContent = `No public record matches "${query}". Try other words.`;
    return;
  }
  const n = records.length;
  status.textContent = `${hits.length} records cited for "${query}", ranked over ${n}.`;
  answer.append(lead(hits[0], commit));
  answer.hidden = false;
  results.append(...hits.map((hit, i) => card(hit, i + 1, commit)));
}

function asked() {
  return (new URLSearchParams(window.location.search).get('q') ?? '').trim();
}

async function main() {
  input.value = asked();
  button.disabled = true;
  let state;
  try {
    state = await load();
  } catch (e) {
    status.textContent = `Ask SIG could not load: ${e.message}`;
    return;
  }
  button.disabled = false;
  render(state, input.value);
  form.addEventListener('submit', (event) => {
    event.preventDefault();
    const query = input.value.trim();
    const url = new URL(window.location.href);
    if (query) url.searchParams.set('q', query);
    else url.searchParams.delete('q');
    url.hash = 'ask';
    window.history.pushState(null, '', url);
    render(state, query);
  });
  window.addEventListener('popstate', () => {
    input.value = asked();
    render(state, input.value);
  });
}

main();
