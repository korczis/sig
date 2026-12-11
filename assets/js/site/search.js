// The site search (`search/`): `api/search.json` (built with the site by sig-site) loaded into
// a blackboard in sig_core.wasm, one document per entry in the namespace of its index, and
// searched with `bb.search` (every term must appear, scored by occurrences). Hits whose title
// holds every term rank first, as Meilisearch's `attribute` rule did. The query, the index and
// the maximized view live in the URL hash; `?q=` (the navbar's search form) starts a search.
import { createCore } from './sig-core.mjs';

const panel = document.getElementById('search');
const status = document.getElementById('search-status');
const input = document.getElementById('search-q');
const chips = document.getElementById('search-indexes');
const results = document.getElementById('search-results');
const maximize = document.getElementById('search-maximize');
const MAX_CLASSES = ['fixed', 'inset-0', 'z-50', 'overflow-auto', 'rounded-none'];
const LIMIT = 200;
let core = null;
let index = null;
let state = { q: '', index: '', max: false };

function read() {
  const p = new URLSearchParams(location.hash.slice(1));
  const query = new URLSearchParams(location.search).get('q') ?? '';
  return { q: p.get('q') ?? query, index: p.get('index') ?? '', max: p.get('max') === '1' };
}

function save() {
  const p = new URLSearchParams();
  if (state.q) p.set('q', state.q);
  if (state.index) p.set('index', state.index);
  if (state.max) p.set('max', '1');
  const hash = p.toString();
  history.replaceState(null, '', `${location.pathname}${hash ? `#${hash}` : ''}`);
}

/** Title hits first, then the order bb.search scored. */
export function rank(items, q) {
  const terms = q.toLowerCase().split(/\s+/).filter((t) => t !== '');
  const inTitle = (d) => terms.every((t) => d.value.title.toLowerCase().includes(t));
  return items.map((d, i) => [inTitle(d) ? 0 : 1, i, d]).sort((a, b) => a[0] - b[0] || a[1] - b[1])
    .map((x) => x[2]);
}

/** The text around the first term, with every term marked (DOM nodes, never HTML). */
function snippet(text, terms) {
  const lower = text.toLowerCase();
  const at = Math.max(0, Math.min(...terms.map((t) => lower.indexOf(t)).filter((i) => i >= 0)));
  const start = Math.max(0, at - 80);
  const part = `${start > 0 ? '...' : ''}${text.slice(start, start + 240)}...`;
  const p = document.createElement('p');
  p.className = 'text-sm text-gray-600 dark:text-gray-300';
  const re = new RegExp(`(${terms.map((t) => t.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|')})`,
    'gi');
  for (const piece of part.split(re)) {
    if (terms.includes(piece.toLowerCase())) {
      const m = document.createElement('mark');
      m.className = 'bg-yellow-200 text-gray-900 dark:bg-yellow-600 dark:text-white';
      m.textContent = piece;
      p.append(m);
    } else {
      p.append(piece);
    }
  }
  return p;
}

function chip(uid, count) {
  const b = document.createElement('button');
  b.type = 'button';
  b.dataset.index = uid;
  const on = state.index === uid;
  b.setAttribute('aria-pressed', String(on));
  b.className = `rounded-lg border px-3 py-1.5 text-sm font-medium ${on
    ? 'border-primary-700 bg-primary-700 text-white dark:border-primary-600 dark:bg-primary-600'
    : 'border-gray-300 bg-white text-gray-900 hover:bg-gray-100 dark:border-gray-600 ' +
      'dark:bg-gray-800 dark:text-white dark:hover:bg-gray-700'}`;
  b.textContent = `${uid || 'all'} `;
  const n = document.createElement('span');
  n.dataset.count = '';
  n.textContent = String(count);
  b.append(n);
  b.addEventListener('click', () => { state.index = uid; run(); });
  return b;
}

function run() {
  const q = state.q.trim();
  const all = q ? bb('bb.search', { query: q, limit: 100000 }).items : [];
  const counts = new Map();
  for (const d of all) counts.set(d.ns, (counts.get(d.ns) ?? 0) + 1);
  chips.replaceChildren(chip('', all.length),
    ...index.indexes.map((i) => chip(i.uid, counts.get(i.uid) ?? 0)));
  const hits = rank(state.index ? all.filter((d) => d.ns === state.index) : all, q);
  const terms = q.toLowerCase().split(/\s+/).filter((t) => t !== '');
  results.replaceChildren(...hits.slice(0, LIMIT).map((d) => {
    const li = document.createElement('li');
    li.dataset.hit = d.id;
    li.dataset.index = d.ns;
    li.className = 'rounded-lg border border-gray-200 p-3 dark:border-gray-700';
    const a = document.createElement('a');
    a.href = `${panel.dataset.base}${d.value.href}`;
    a.className = 'font-semibold text-primary-700 hover:underline dark:text-primary-300';
    a.textContent = d.value.title;
    const badge = document.createElement('span');
    badge.className = 'ml-2 rounded-sm bg-gray-100 px-2 py-0.5 text-xs text-gray-800 ' +
      'dark:bg-gray-700 dark:text-gray-300';
    badge.textContent = d.ns;
    li.append(a, badge, snippet(d.value.text, terms));
    return li;
  }));
  document.getElementById('search-shown').textContent = String(hits.length);
  save();
}

function bb(op, fields = {}) {
  return core.evaluate({ op, board: 'search', as: 'reader', ...fields });
}

function setMaximized(on) {
  for (const c of MAX_CLASSES) panel.classList.toggle(c, on);
  document.body.classList.toggle('overflow-hidden', on);
  maximize.setAttribute('aria-pressed', String(on));
  maximize.querySelector('span').textContent = on ? 'Exit full view (Esc)' : 'Maximize';
  state.max = on;
  save();
}

async function main() {
  state = read();
  input.value = state.q;
  if (state.max) setMaximized(true);
  const [bytes, data] = await Promise.all([
    fetch(panel.dataset.wasmUrl).then((r) => r.arrayBuffer()),
    fetch(panel.dataset.indexUrl).then((r) => r.json()),
  ]);
  index = data;
  core = await createCore(bytes);
  bb('bb.reset');
  for (const d of data.documents) {
    bb('bb.put', { doc: { id: d.id, ns: d.index, bb_id: d.index,
      value: { title: d.title, text: d.text, href: d.href } } });
  }
  status.textContent = `sig_core.wasm loaded in this tab (contract ${core.contract}): ` +
    `${data.documents.length} documents in ${data.indexes.length} indexes`;
  run();
  input.addEventListener('input', () => { state.q = input.value; run(); });
  document.getElementById('search-form').addEventListener('submit', (e) => e.preventDefault());
}

maximize.addEventListener('click', () => setMaximized(!state.max));
document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && state.max) setMaximized(false); });
main().catch((error) => { status.textContent = `The search could not run here: ${error.message}`; });
