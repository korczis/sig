// The OSINT page (`osint/`, the port of OsintLive.Index and OSINTLive.Search): the unified
// registry search of sig-osint, run in this tab. sig_core.wasm decides everything; the page
// only makes the HTTP requests it plans, from the browser, straight to the registries:
//
//   osint.input   the query (one field: its text; several: a structured query) -> providers
//   osint.select  the chosen providers that serve the search type (or every live one)
//   osint.plan    per provider: the request to make, or the answer without one
//   osint.parse   per answer: the results, or the error the provider's definition names
//   osint.merge   all answers -> deduplicated results with per-provider metadata
//
// The query, the search type, the chosen providers, the catalogue filters and the maximized
// view live in the URL hash; a link with a query runs the search on load. Nothing is sent to
// this site.
import { createCore } from './sig-core.mjs';

const panel = document.getElementById('osint');
const status = document.getElementById('osint-status');
const form = document.getElementById('osint-form');
const filters = document.getElementById('osint-filters');
const entityForm = document.getElementById('osint-entity-form');
const maximize = document.getElementById('osint-maximize');
const MAX_CLASSES = ['fixed', 'inset-0', 'z-50', 'overflow-auto', 'rounded-none'];
// headers a page may not set, or that would make a registry refuse the browser's preflight
const BROWSER_SETS = new Set(['user-agent']);
let core = null;
let providers = [];
let chosen = new Set();
let last = null;
let max = false;

function ev(request) {
  return core.evaluate(request);
}

function log(text) {
  const li = document.createElement('li');
  li.textContent = `${new Date().toISOString().slice(11, 19)} ${text}`;
  document.getElementById('osint-activity').prepend(li);
}

// --- state in the hash ----------------------------------------------------------------------

function read() {
  const p = new URLSearchParams(location.hash.slice(1));
  for (const k of ['name', 'ico', 'address']) form[k].value = p.get(k) ?? '';
  form.type.value = p.get('type') ?? 'all';
  for (const k of ['pq', 'region', 'category', 'live']) {
    const el = filters.querySelector(`[name="${k === 'pq' ? 'q' : k}"]`);
    el.value = p.get(k) ?? '';
  }
  chosen = new Set((p.get('providers') ?? '').split(',').filter((x) => x !== ''));
  max = p.get('max') === '1';
}

function save() {
  const p = new URLSearchParams();
  for (const k of ['name', 'ico', 'address']) if (form[k].value.trim()) p.set(k, form[k].value.trim());
  if (form.type.value !== 'all') p.set('type', form.type.value);
  if (chosen.size) p.set('providers', [...chosen].sort().join(','));
  for (const k of ['pq', 'region', 'category', 'live']) {
    const v = filters.querySelector(`[name="${k === 'pq' ? 'q' : k}"]`).value.trim();
    if (v) p.set(k, v);
  }
  if (max) p.set('max', '1');
  const hash = p.toString();
  history.replaceState(null, '', hash ? `#${hash}` : location.pathname);
}

// --- the search -----------------------------------------------------------------------------

/** The unified search input of the form: one field is its text, several a structured map. */
export function searchInput(fields) {
  const given = Object.entries(fields).filter(([, v]) => v.trim() !== '');
  if (given.length === 0) return null;
  if (given.length === 1) return given[0][1].trim();
  return Object.fromEntries(given.map(([k, v]) => [k, v.trim()]));
}

/** Makes one planned request from the browser; the answer as osint.parse takes it. */
async function fetchPlanned(req) {
  const headers = Object.fromEntries(req.headers.filter(([k]) => !BROWSER_SETS.has(k.toLowerCase())));
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), req.timeout_ms);
  try {
    const res = await fetch(req.url, { method: req.method, headers, body: req.body, signal: ctrl.signal,
      mode: 'cors', credentials: 'omit' });
    return { status: res.status, body: await res.text() };
  } finally {
    clearTimeout(timer);
  }
}

/** One provider's operation, as a ProviderResult of osint.merge. */
async function ask(provider, operation, query) {
  const started = performance.now();
  const result = (fields) => ({ provider, execution_time_ms: Math.round(performance.now() - started),
    results: [], ...fields });
  const plan = ev({ op: 'osint.plan', provider, operation, query });
  if (plan.step === 'done') return { ...result({ status: 'ok', results: plan.results }), request: 'none' };
  if (plan.step === 'error') return { ...result({ status: 'error', error: plan.error }), request: 'none' };
  const request = `${plan.method} ${new URL(plan.url).host}`;
  try {
    const answer = await fetchPlanned(plan);
    const parsed = ev({ op: 'osint.parse', provider, operation, query, status: answer.status,
      body: answer.body });
    return parsed.ok
      ? { ...result({ status: 'ok', results: parsed.results }), request }
      : { ...result({ status: 'error', error: parsed.error }), request };
  } catch (error) {
    const why = error.name === 'AbortError' ? 'timeout' : 'the browser could not ask it (CORS or network)';
    return { ...result({ status: error.name === 'AbortError' ? 'timeout' : 'error', error: why }), request };
  }
}

function cell(text, className = 'px-4 py-2') {
  const td = document.createElement('td');
  td.className = className;
  td.textContent = text;
  return td;
}

function renderAnswers(answers) {
  document.getElementById('osint-answers').replaceChildren(...answers.map((a) => {
    const tr = document.createElement('tr');
    tr.className = 'border-b border-gray-200 dark:border-gray-700';
    tr.dataset.answer = a.provider;
    tr.dataset.status = a.status;
    const tone = a.status === 'ok' ? 'text-green-700 dark:text-green-400' : 'text-red-700 dark:text-red-400';
    tr.append(cell(a.provider, 'px-4 py-2 font-mono'), cell(a.request ?? ''),
      cell(a.status === 'ok' ? 'ok' : `${a.status}: ${a.error}`, `px-4 py-2 ${tone}`),
      cell(String(a.results.length)), cell(String(a.execution_time_ms)));
    return tr;
  }));
}

/** A result's address as text: providers give a string or a structured address. */
export function addressText(a) {
  if (a === null || a === undefined) return '';
  if (typeof a === 'string') return a;
  return a.text ?? [a.street, a.city, a.postal_code].filter(Boolean).join(', ');
}

function renderResults(merged) {
  const rows = merged?.results ?? [];
  document.getElementById('osint-count').textContent = String(rows.length);
  document.getElementById('osint-total').textContent = String(merged?.metadata?.total_results ?? 0);
  document.getElementById('osint-results').replaceChildren(...rows.map((r) => {
    const tr = document.createElement('tr');
    tr.className = 'border-b border-gray-200 dark:border-gray-700';
    tr.dataset.result = r.ico ?? r.id ?? '';
    const src = cell('', 'px-4 py-2');
    if (typeof r.source_url === 'string' && r.source_url.startsWith('https://')) {
      const a = document.createElement('a');
      a.href = r.source_url;
      a.rel = 'noopener';
      a.className = 'font-medium text-primary-700 hover:underline dark:text-primary-300';
      a.textContent = 'Source';
      src.append(a);
    }
    tr.append(cell(r.name ?? r.title ?? JSON.stringify(r).slice(0, 80), 'px-4 py-2 font-medium text-gray-900 dark:text-white'),
      cell(r.ico ?? '', 'px-4 py-2 font-mono'), cell(addressText(r.address)),
      cell(r.__provider__ ?? r.provider ?? ''),
      src);
    return tr;
  }));
}

async function search() {
  const input = searchInput({ name: form.name.value, ico: form.ico.value, address: form.address.value });
  save();
  if (input === null) {
    status.textContent = 'Give a name, an ID or an address';
    return;
  }
  const unified = ev({ op: 'osint.input', input });
  if (!unified.ok) {
    status.textContent = unified.error;
    return;
  }
  const named = chosen.size ? [...chosen] : unified.providers.length ? unified.providers : null;
  const ids = ev({ op: 'osint.select', named, search_type: form.type.value }).providers;
  const how = chosen.size ? 'the chosen providers' : unified.providers.length
    ? 'the providers the query selects' : 'every live provider';
  document.getElementById('osint-plan').textContent =
    `Query ${JSON.stringify(unified.query)} searched as "${unified.search}" over ${how} that ` +
    `serve "${form.type.value}": ${ids.join(', ') || 'none'}.`;
  status.textContent = `Asking ${ids.length} providers`;
  log(`search "${unified.search}" -> ${ids.length} providers`);
  const started = performance.now();
  const answers = await Promise.all(ids.map((id) => ask(id, 'search', unified.search)));
  renderAnswers(answers);
  const merged = ev({ op: 'osint.merge', strategy: 'all',
    execution_time_ms: Math.round(performance.now() - started),
    answers: answers.map(({ request, ...a }) => a) });
  last = { query: unified.query, search: unified.search, answers, merged };
  renderResults(merged);
  const ok = answers.filter((a) => a.status === 'ok').length;
  status.textContent = `Done: ${ok} of ${answers.length} providers answered, ` +
    `${merged.results.length} results`;
  for (const a of answers) log(`${a.provider}: ${a.status}${a.error ? ` (${a.error})` : ''}, ${a.results.length}`);
}

async function entity() {
  const provider = entityForm.provider.value;
  const id = entityForm.id.value.trim();
  const out = document.getElementById('osint-entity');
  if (!provider || !id) return;
  log(`entity ${id} at ${provider}`);
  const answer = await ask(provider, 'entity', id);
  out.dataset.status = answer.status;
  out.textContent = answer.status === 'ok'
    ? JSON.stringify(answer.results.length === 1 ? answer.results[0] : answer.results, null, 2)
    : `${answer.status}: ${answer.error}`;
}

// --- the catalogue --------------------------------------------------------------------------

function shownProviders() {
  const q = filters.q.value.trim().toLowerCase();
  const region = filters.region.value;
  const category = filters.category.value;
  const live = filters.live.value;
  return providers.filter((p) => {
    const text = `${p.id} ${p.name} ${(p.features ?? []).join(' ')}`.toLowerCase();
    return (q === '' || q.split(/\s+/).every((t) => text.includes(t)))
      && (region === '' || (p.region ?? '').toLowerCase() === region)
      && (category === '' || (p.category ?? '').toLowerCase() === category)
      && (live === '' || (live === 'live') === Boolean(p.live));
  });
}

function renderProviders() {
  const shown = shownProviders();
  document.getElementById('osint-shown').textContent = String(shown.length);
  document.getElementById('osint-chosen').textContent = String(chosen.size);
  document.getElementById('osint-providers').replaceChildren(...shown.map((p) => {
    const tr = document.createElement('tr');
    tr.className = 'border-b border-gray-200 dark:border-gray-700';
    tr.dataset.provider = p.id;
    const box = document.createElement('input');
    box.type = 'checkbox';
    box.checked = chosen.has(p.id);
    box.className = 'h-4 w-4 rounded border-gray-300 text-primary-600 focus:ring-primary-500 ' +
      'dark:border-gray-600 dark:bg-gray-700';
    box.setAttribute('aria-label', `Choose ${p.name}`);
    box.addEventListener('change', () => {
      if (box.checked) chosen.add(p.id); else chosen.delete(p.id);
      document.getElementById('osint-chosen').textContent = String(chosen.size);
      save();
    });
    const first = cell('', 'px-4 py-2');
    first.append(box);
    const name = document.createElement('th');
    name.scope = 'row';
    name.className = 'px-4 py-2 font-medium text-gray-900 dark:text-white';
    name.textContent = p.name;
    const id = document.createElement('span');
    id.className = 'ml-1 font-mono text-xs font-normal text-gray-600 dark:text-gray-300';
    id.textContent = p.id;
    name.append(id);
    tr.append(first, name, cell(p.region ?? ''), cell(p.category ?? ''),
      cell(p.live ? 'live' : 'stub'), cell((p.operations ?? []).join(', ')));
    return tr;
  }));
  save();
}

function exportFile(kind) {
  if (!last) {
    status.textContent = 'Search first, then export the results';
    return;
  }
  let text;
  let type;
  if (kind === 'json') {
    text = JSON.stringify({ query: last.query, search: last.search, ...last.merged }, null, 2);
    type = 'application/json';
  } else {
    const cols = ['name', 'ico', 'dic', 'address', 'legal_form', 'established', '__provider__', 'source_url'];
    const q = (v) => `"${String(v ?? '').replace(/"/g, '""')}"`;
    const value = (r, c) => (c === 'address' ? addressText(r.address) : r[c]);
    text = [cols.map(q).join(','),
      ...last.merged.results.map((r) => cols.map((c) => q(value(r, c))).join(','))]
      .join('\n');
    type = 'text/csv';
  }
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([text], { type }));
  a.download = `sig-osint-${last.search.replace(/[^\w-]+/g, '_')}.${kind}`;
  document.body.append(a);
  a.click();
  a.remove();
  log(`exported ${kind}`);
}

function setMaximized(on) {
  for (const c of MAX_CLASSES) panel.classList.toggle(c, on);
  document.body.classList.toggle('overflow-hidden', on);
  maximize.setAttribute('aria-pressed', String(on));
  maximize.querySelector('span').textContent = on ? 'Exit full view (Esc)' : 'Maximize';
  max = on;
  save();
}

async function main() {
  read();
  if (max) setMaximized(true);
  const bytes = await fetch(panel.dataset.wasmUrl).then((r) => r.arrayBuffer());
  core = await createCore(bytes);
  providers = ev({ op: 'osint.providers' }).providers;
  const types = [...new Set(providers.flatMap((p) => p.data_types ?? []))].sort();
  const current = new URLSearchParams(location.hash.slice(1)).get('type') ?? 'all';
  for (const t of types) form.type.add(new Option(t, t));
  form.type.value = current;
  const withEntity = providers.filter((p) => (p.operations ?? []).includes('entity') && p.live);
  for (const p of withEntity) entityForm.provider.add(new Option(`${p.name} (${p.id})`, p.id));
  status.textContent = `sig_core.wasm loaded in this tab (contract ${core.contract}): ` +
    `${providers.length} providers, ${providers.filter((p) => p.live).length} live`;
  renderProviders();
  form.addEventListener('submit', (e) => { e.preventDefault(); search(); });
  entityForm.addEventListener('submit', (e) => { e.preventDefault(); entity(); });
  filters.addEventListener('input', renderProviders);
  filters.addEventListener('submit', (e) => e.preventDefault());
  document.getElementById('osint-clear').addEventListener('click', () => {
    form.reset();
    last = null;
    renderAnswers([]);
    renderResults(null);
    document.getElementById('osint-plan').textContent = 'No search yet.';
    save();
  });
  document.getElementById('osint-select-shown').addEventListener('click', () => {
    for (const p of shownProviders()) chosen.add(p.id);
    renderProviders();
  });
  document.getElementById('osint-select-primary').addEventListener('click', () => {
    chosen = new Set(providers.filter((p) => p.primary && p.live).map((p) => p.id));
    renderProviders();
  });
  document.getElementById('osint-select-none').addEventListener('click', () => {
    chosen = new Set();
    renderProviders();
  });
  document.getElementById('osint-export-json').addEventListener('click', () => exportFile('json'));
  document.getElementById('osint-export-csv').addEventListener('click', () => exportFile('csv'));
  if (searchInput({ name: form.name.value, ico: form.ico.value, address: form.address.value }) !== null) {
    await search();
  }
}

maximize.addEventListener('click', () => setMaximized(!max));
document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && max) setMaximized(false); });
main().catch((error) => { status.textContent = `The module could not run here: ${error.message}`; });
