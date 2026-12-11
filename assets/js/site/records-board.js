// The board of the ideas and of the knowledge garden (the port of IdeasLive and GardenLive).
// The collection's records are put on a blackboard in sig_core.wasm (`bb.put`, namespace
// `ideas` or `garden`), as the Phoenix pages posted theirs to the Blackboard; a new idea or
// seed is another `bb.put`, a vote or a watering a `bb.update` that merges into the value
// (revision + 1). The search is `bb.search`. What the reader did is a list of actions kept in
// the URL hash (`board=`, next to the table filter's keys), replayed on load, so a board is a
// link.
import { createCore, decodeState, encodeState } from './sig-core.mjs';

/** The garden's growth stages, in order (GardenLive's `next_growth_stage/1`). */
export const STAGES = ['seed', 'sprout', 'growing', 'flowering', 'mature', 'wisdom'];

export function nextStage(stage) {
  const i = STAGES.indexOf(stage);
  return i < 0 || i === STAGES.length - 1 ? 'wisdom' : STAGES[i + 1];
}

const KINDS = {
  ideas: {
    facet: 'category',
    action: 'Vote',
    seed: (r) => ({ title: r.title, category: r.kind, votes: 0, href: r.href }),
    added: (a) => ({ title: a.title, category: a.kind, votes: 0 }),
    act: (v) => ({ votes: (v.votes ?? 0) + 1 }),
    badge: (v) => `${v.votes} votes`,
    rank: (a, b) => b.value.votes - a.value.votes,
  },
  garden: {
    facet: 'type',
    action: 'Water',
    seed: (r) => ({ title: r.title, type: r.kind, stage: 'mature', href: r.href }),
    added: (a) => ({ title: a.title, type: a.kind, stage: 'seed' }),
    act: (v) => ({ stage: nextStage(v.stage) }),
    badge: (v) => v.stage,
    rank: (a, b) => STAGES.indexOf(b.value.stage) - STAGES.indexOf(a.value.stage),
  },
};

const panel = document.getElementById('board');
const ns = panel.dataset.board;
const kind = KINDS[ns];
const seed = JSON.parse(document.getElementById('board-seed').textContent);
const status = document.getElementById('board-status');
const result = document.getElementById('board-result');
const form = document.getElementById('board-form');
const q = document.getElementById('board-q');
const facet = document.getElementById('board-filter');
const maximize = document.getElementById('board-maximize');
const MAX_CLASSES = ['fixed', 'inset-0', 'z-50', 'overflow-auto', 'rounded-none'];
let core = null;
let actions = [];
let max = false;

function params() {
  return new URLSearchParams(location.hash.slice(1));
}

function save() {
  const p = params();
  if (actions.length) p.set('board', encodeState(actions)); else p.delete('board');
  for (const [key, el] of [['bq', q], ['bf', facet]]) {
    if (el.value.trim()) p.set(key, el.value.trim()); else p.delete(key);
  }
  if (max) p.set('bmax', '1'); else p.delete('bmax');
  const hash = p.toString();
  history.replaceState(null, '', hash ? `#${hash}` : location.pathname);
}

function bb(op, fields = {}) {
  return core.evaluate({ op, board: `docs-${ns}`, as: 'reader', now: Date.now(), ...fields });
}

/** Applies one action to the board; returns what happened. */
function apply(a) {
  if (a.op === 'add') {
    const answer = bb('bb.put', { doc: { id: a.id, ns, bb_id: 'board', value: kind.added(a) } });
    return answer.ok ? `added ${a.title}` : answer.error;
  }
  const got = bb('bb.get', { id: a.id });
  if (!got.ok) return got.error;
  const answer = bb('bb.update', { id: a.id, patch: { value: kind.act(got.doc.value) } });
  return answer.ok ? `${kind.action.toLowerCase()}: ${got.doc.value.title} (revision ${answer.doc.meta.rev})`
    : answer.error;
}

function render() {
  const query = q.value.trim();
  let items = query
    ? bb('bb.search', { query, limit: 1000 }).items
    : bb('bb.list', { limit: 1000 }).items;
  if (facet.value) items = items.filter((d) => d.value[kind.facet] === facet.value);
  if (!query) items.sort((a, b) => kind.rank(a, b) || a.value.title.localeCompare(b.value.title));
  const list = document.getElementById('board-items');
  list.replaceChildren(...items.map((d) => {
    const li = document.createElement('li');
    li.dataset.item = d.id;
    li.className = 'flex items-start justify-between gap-3 rounded-lg border border-gray-200 ' +
      'p-3 dark:border-gray-700';
    const text = document.createElement('div');
    const title = d.value.href ? document.createElement('a') : document.createElement('span');
    if (d.value.href) {
      title.href = `${panel.dataset.base}${d.value.href}`;
      title.className = 'hover:underline';
    }
    title.classList.add('font-medium', 'text-gray-900', 'dark:text-white');
    title.textContent = d.value.title;
    const meta = document.createElement('p');
    meta.className = 'text-xs text-gray-600 dark:text-gray-300';
    meta.textContent = `${d.value[kind.facet] ?? ''} · `;
    const badge = document.createElement('span');
    badge.dataset.badge = '';
    badge.textContent = kind.badge(d.value);
    meta.append(badge);
    text.append(title, meta);
    const act = document.createElement('button');
    act.type = 'button';
    act.dataset.act = d.id;
    act.className = 'shrink-0 rounded-lg border border-gray-300 px-2 py-1 text-xs font-medium ' +
      'text-gray-900 hover:bg-gray-100 dark:border-gray-600 dark:text-white dark:hover:bg-gray-700';
    act.textContent = kind.action;
    act.setAttribute('aria-label', `${kind.action} ${d.value.title}`);
    li.append(text, act);
    return li;
  }));
  document.getElementById('board-shown').textContent = String(items.length);
  save();
}

function run(a) {
  result.textContent = apply(a);
  actions.push(a);
  render();
}

function load() {
  bb('bb.reset');
  for (const r of seed) {
    bb('bb.put', { doc: { id: r.id, ns, bb_id: 'records', value: kind.seed(r) } });
  }
  for (const a of actions) apply(a);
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
  const p = params();
  actions = decodeState(p.get('board') ?? '') ?? [];
  q.value = p.get('bq') ?? '';
  facet.value = p.get('bf') ?? '';
  const bytes = await fetch(panel.dataset.wasmUrl).then((r) => r.arrayBuffer());
  core = await createCore(bytes);
  load();
  status.textContent = `sig_core.wasm loaded in this tab (contract ${core.contract}): ` +
    `${seed.length} records on the board, ${actions.length} actions replayed`;
  render();
  form.addEventListener('submit', (e) => {
    e.preventDefault();
    const title = form.title.value.trim();
    if (!title) return;
    run({ op: 'add', id: `${ns}-${Date.now().toString(36)}`, title, kind: form.kind.value });
    form.title.value = '';
  });
  document.getElementById('board-items').addEventListener('click', (e) => {
    const b = e.target.closest('[data-act]');
    if (b) run({ op: 'act', id: b.dataset.act });
  });
  q.addEventListener('input', render);
  facet.addEventListener('change', render);
  document.getElementById('board-reset').addEventListener('click', () => {
    actions = [];
    load();
    result.textContent = 'the board holds the records again';
    render();
  });
}

maximize.addEventListener('click', () => setMaximized(!max));
document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && max) setMaximized(false); });
if (params().get('bmax') === '1') setMaximized(true);
main().catch((error) => { status.textContent = `The module could not run here: ${error.message}`; });
