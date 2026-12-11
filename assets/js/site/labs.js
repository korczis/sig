// The labs page (the port of LabsLive.Index and LabsLive.CategoryView): pick a category and a
// scenario, edit its parameters, start it. A start puts the lab's context and one agent per
// role (with the role's capabilities) on a blackboard in sig_core.wasm, under `lab:<id>`, as
// the Phoenix page posted them to the Blackboard; a stop deletes them. The category, the
// scenario, the maximized view and the board's write-ahead log live in the URL hash, so a
// reload replays the WAL and a link shows the same running labs.
import { createCore, decodeState, encodeState } from './sig-core.mjs';

const BOARD = 'labs';
const panel = document.getElementById('labs');
const status = document.getElementById('labs-status');
const result = document.getElementById('labs-result');
const maximize = document.getElementById('labs-maximize');
const MAX_CLASSES = ['fixed', 'inset-0', 'z-50', 'overflow-auto', 'rounded-none'];
let core = null;
let wal = [];
let max = false;

function bb(op, fields = {}) {
  return core.evaluate({ op, board: BOARD, as: 'owner', now: Date.now(), ...fields });
}

function params() {
  return new URLSearchParams(location.hash.slice(1));
}

function save() {
  const p = params();
  if (wal.length) p.set('board', encodeState(wal)); else p.delete('board');
  if (max) p.set('max', '1'); else p.delete('max');
  const hash = p.toString();
  history.replaceState(null, '', hash ? `#${hash}` : location.pathname);
}

function say(text, tone = 'gray') {
  const tones = {
    gray: 'text-gray-600 dark:text-gray-300',
    green: 'text-green-700 dark:text-green-400',
    red: 'text-red-700 dark:text-red-400',
  };
  result.className = `mb-4 text-sm ${tones[tone]}`;
  result.textContent = text;
}

/** The lab document and agent documents the board holds, by lab id. */
export function labsOf(docs) {
  const labs = new Map();
  for (const d of docs) {
    if (d.kind === 'lab_context') labs.set(d.id, { doc: d, agents: [] });
  }
  for (const d of docs) {
    if (d.kind === 'agent' && labs.has(d.value?.lab)) labs.get(d.value.lab).agents.push(d);
  }
  return labs;
}

function docs() {
  return bb('bb.list', { filters: [{ ns: 'labs' }], limit: 1000 }).items;
}

function cell(text, className = 'px-4 py-2') {
  const td = document.createElement('td');
  td.className = className;
  td.textContent = text;
  return td;
}

function stop(id) {
  const gone = docs().filter((d) => d.bb_id === `lab:${id}`);
  for (const d of gone) bb('bb.delete', { id: d.id });
  return gone.length;
}

/** Shows the hash's category and scenario, and the running labs. */
function render() {
  const p = params();
  const category = p.get('category') ?? '';
  const scenario = p.get('scenario') ?? '';
  for (const a of document.querySelectorAll('[data-category]')) {
    a.setAttribute('aria-current', String(a.dataset.category === category));
  }
  const title = document.querySelector(`[data-category="${CSS.escape(category)}"] h3`);
  document.getElementById('labs-category-title').textContent = title ? `in ${title.textContent}` : '';
  for (const li of document.querySelectorAll('[data-scenario]')) {
    li.hidden = category !== '' && li.dataset.of !== category;
    li.querySelector('a').setAttribute('aria-current', String(li.dataset.scenario === scenario));
  }
  let shown = false;
  for (const art of document.querySelectorAll('[data-detail]')) {
    art.hidden = art.dataset.detail !== `${category}/${scenario}`;
    shown ||= !art.hidden;
  }
  document.getElementById('labs-pick').hidden = shown;

  const labs = labsOf(docs());
  const running = new Set([...labs.values()].map((l) => l.doc.value.scenario));
  for (const li of document.querySelectorAll('[data-scenario]')) {
    li.querySelector('[data-running-badge]').hidden = !running.has(li.dataset.scenario);
  }
  document.getElementById('labs-running').replaceChildren(...[...labs.values()].map((l) => {
    const tr = document.createElement('tr');
    tr.className = 'border-b border-gray-200 dark:border-gray-700';
    tr.dataset.lab = l.doc.id;
    const actions = cell('');
    const b = document.createElement('button');
    b.type = 'button';
    b.dataset.action = 'stop';
    b.className = 'font-medium text-primary-700 hover:underline dark:text-primary-300';
    b.textContent = 'Stop';
    b.addEventListener('click', () => {
      say(`Stopped ${l.doc.id}: ${stop(l.doc.id)} documents deleted from the board`, 'green');
      refresh();
    });
    actions.append(b);
    tr.append(cell(l.doc.id, 'px-4 py-2 font-mono'), cell(l.doc.value.title),
      cell(l.agents.map((a) => a.value.role).join(', ')), cell(l.doc.value.status), actions);
    return tr;
  }));
  document.getElementById('labs-none').hidden = labs.size > 0;
  document.getElementById('labs-running-count').textContent = String(labs.size);
}

function refresh() {
  const w = bb('bb.wal');
  wal = w.lines;
  document.getElementById('labs-wal').textContent = String(w.last_seq);
  document.getElementById('labs-docs').textContent =
    String(bb('bb.list', { limit: 1 }).pagination.total_count);
  render();
  save();
}

/** Starts the scenario of a detail form: its context and its agents onto the board. */
function start(form) {
  const [category, scenario] = form.dataset.labForm.split('/');
  const article = form.closest('[data-detail]');
  const id = `lab-${Date.now().toString(36)}`;
  const parameters = Object.fromEntries(new FormData(form).entries());
  const agents = [...article.querySelectorAll('[data-agent]')].map((li) => ({
    role: li.dataset.agent,
    capabilities: li.dataset.capabilities.split(',').filter((c) => c !== ''),
  }));
  const topic = `lab:${id}`;
  const ctx = bb('bb.put', { doc: { id, ns: 'labs', bb_id: topic, kind: 'lab_context',
    value: { category, scenario, title: article.querySelector('h3').textContent, parameters,
      status: 'active', agents: agents.map((a) => a.role) } } });
  if (!ctx.ok) {
    say(`Refused: ${ctx.error}`, 'red');
    return;
  }
  for (const a of agents) {
    bb('bb.put', { doc: { id: `${id}-${a.role}`, ns: 'labs', bb_id: topic, kind: 'agent',
      value: { lab: id, ...a } } });
  }
  say(`Started ${id}: the context and ${agents.length} agents are on the board under ${topic}`,
    'green');
  refresh();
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
  const bytes = await fetch(panel.dataset.wasmUrl).then((r) => r.arrayBuffer());
  core = await createCore(bytes);
  const saved = decodeState(params().get('board') ?? '');
  bb('bb.reset');
  if (Array.isArray(saved) && saved.length) {
    const answer = bb('bb.replay', { wal: saved });
    if (answer.ok) say(`Replayed ${answer.replay.count} WAL records from the link`);
    else {
      say('The board in the link does not verify; starting empty', 'red');
      bb('bb.reset');
    }
  }
  status.textContent = `sig_core.wasm loaded in this tab (contract ${core.contract})`;
  for (const f of document.querySelectorAll('[data-lab-form]')) {
    f.addEventListener('submit', (e) => { e.preventDefault(); start(f); });
  }
  document.getElementById('labs-stop-all').addEventListener('click', () => {
    const labs = [...labsOf(docs()).keys()];
    for (const id of labs) stop(id);
    say(`Stopped ${labs.length} labs`, 'green');
    refresh();
  });
  // a category or scenario link replaces the hash: keep the board and the view in it
  window.addEventListener('hashchange', () => { render(); save(); });
  refresh();
}

max = params().get('max') === '1';
if (max) setMaximized(true);
maximize.addEventListener('click', () => setMaximized(!max));
document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && max) setMaximized(false); });
main().catch((error) => {
  status.textContent = `The module could not run here: ${error.message}`;
});
