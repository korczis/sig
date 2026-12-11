// The blackboard page: a live sig-blackboard board inside sig_core.wasm (the core's `bb.*`
// operations), driven from the DOM. Nothing leaves the tab. The state (the board's WAL lines,
// the search, the open document and the maximized view) lives in the URL hash, so a reload
// replays the WAL into the same board and a link shares it.
import { createCore, decodeState, encodeState } from './sig-core.mjs';

const BOARD = 'tab';
const AS = 'owner';
const panel = document.getElementById('bb');
const status = document.getElementById('bb-status');
const result = document.getElementById('bb-result');
const form = document.getElementById('bb-put-form');
const search = document.getElementById('bb-search');
const maximize = document.getElementById('bb-maximize');
const MAX_CLASSES = ['fixed', 'inset-0', 'z-50', 'overflow-auto', 'rounded-none'];
let state = { wal: [], q: '', sel: '', max: false, ...decodeState(location.hash) };
let core = null;

/** One `bb.*` request against this tab's board. */
export function bb(op, fields = {}) {
  return core.evaluate({ op, board: BOARD, as: AS, now: Date.now(), ...fields });
}

/** A document from the form: the value is JSON when it parses, else `{ text }`. */
export function docFromForm(f) {
  let value;
  try {
    value = JSON.parse(f.value.value);
  } catch {
    value = { text: f.value.value };
  }
  const doc = { ns: f.ns.value.trim(), bb_id: f.topic.value.trim(), value };
  if (f.kind.value.trim()) doc.kind = f.kind.value.trim();
  if (f.id.value.trim()) doc.id = f.id.value.trim();
  return doc;
}

function save() {
  history.replaceState(null, '', `#${encodeState(state)}`);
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

function cell(text, className = 'px-4 py-2') {
  const td = document.createElement('td');
  td.className = className;
  td.textContent = text;
  return td;
}

function button(label, action) {
  const b = document.createElement('button');
  b.type = 'button';
  b.className = 'mr-3 font-medium text-primary-700 hover:underline dark:text-primary-300';
  b.textContent = label;
  b.dataset.action = action;
  return b;
}

function preview(value) {
  const text = typeof value?.text === 'string' ? value.text : JSON.stringify(value);
  return text.length > 80 ? `${text.slice(0, 77)}...` : text;
}

function show(id) {
  state.sel = id;
  const out = document.getElementById('bb-doc');
  if (!id) {
    out.textContent = 'Open a document to see it as the board stores it.';
    return;
  }
  const answer = bb('bb.get', { id });
  out.textContent = answer.ok ? JSON.stringify(answer.doc, null, 2) : `${answer.error}: ${id}`;
}

function refresh() {
  const items = state.q
    ? bb('bb.search', { query: state.q, limit: 1000 }).items
    : bb('bb.list', { limit: 1000 }).items;
  const all = bb('bb.list', { limit: 1 }).pagination.total_count;
  const wal = bb('bb.wal');
  state.wal = wal.lines;
  document.getElementById('bb-count').textContent = String(all);
  document.getElementById('bb-wal-count').textContent = String(wal.last_seq);
  document.getElementById('bb-head').textContent = wal.head || '-';
  const rows = document.getElementById('bb-rows');
  rows.replaceChildren(...items.map((doc) => {
    const tr = document.createElement('tr');
    tr.className = 'border-b border-gray-200 bg-white dark:border-gray-700 dark:bg-gray-800';
    tr.dataset.id = doc.id;
    tr.append(
      cell(doc.id, 'px-4 py-2 font-mono'), cell(doc.ns), cell(doc.bb_id), cell(doc.kind ?? ''),
      cell(String(doc.meta?.rev ?? 0)), cell(preview(doc.value)),
    );
    const actions = cell('', 'px-4 py-2 whitespace-nowrap');
    const open = button('Open', 'open');
    open.addEventListener('click', () => { show(doc.id); save(); });
    const del = button('Delete', 'delete');
    del.addEventListener('click', () => {
      const answer = bb('bb.delete', { id: doc.id });
      say(answer.ok ? `Deleted ${doc.id} (WAL record ${answer.wal_seq})` : answer.error,
        answer.ok ? 'green' : 'red');
      if (state.sel === doc.id) show('');
      refresh();
    });
    actions.append(open, del);
    tr.append(actions);
    return tr;
  }));
  document.getElementById('bb-empty').hidden = items.length > 0;
  save();
}

function setMaximized(on) {
  for (const c of MAX_CLASSES) panel.classList.toggle(c, on);
  document.body.classList.toggle('overflow-hidden', on);
  maximize.setAttribute('aria-pressed', String(on));
  maximize.querySelector('span').textContent = on ? 'Exit full view (Esc)' : 'Maximize';
  state.max = on;
  save();
}

function replay(lines) {
  return bb('bb.replay', { wal: lines });
}

async function main() {
  const bytes = await fetch(panel.dataset.wasmUrl).then((r) => r.arrayBuffer());
  core = await createCore(bytes);
  const contract = core.evaluate({ op: 'bb.contract' }).contract;
  if (state.wal.length) {
    const answer = replay(state.wal);
    if (answer.ok) {
      say(`Replayed ${answer.replay.count} WAL records from the link into ${answer.docs} documents`);
    } else {
      say(`The WAL in the link does not verify: ${answer.integrity.errors[0]?.reason}`, 'red');
      bb('bb.reset');
    }
  } else {
    bb('bb.reset');
  }
  status.textContent = `sig_core.wasm loaded in this tab (contract ${core.contract}, ${contract})`;
  search.value = state.q;
  refresh();
  show(state.sel);
  save();

  form.addEventListener('submit', (event) => {
    event.preventDefault();
    const answer = bb('bb.put', { doc: docFromForm(form) });
    if (answer.ok) {
      say(`Put ${answer.doc.id} (revision ${answer.doc.meta.rev}, WAL record ${answer.wal_seq})`,
        'green');
      form.id.value = '';
      form.value.value = '';
    } else {
      say(`Refused: ${answer.error}`, 'red');
    }
    refresh();
  });
  search.addEventListener('input', () => { state.q = search.value.trim(); refresh(); });
  document.getElementById('bb-verify').addEventListener('click', () => {
    const answer = bb('bb.verify', { wal: state.wal });
    say(answer.ok
      ? `WAL verified: ${state.wal.length} records, the hash chain is intact`
      : `WAL refused: ${answer.integrity.errors.map((e) => e.reason).join(', ')}`,
    answer.ok ? 'green' : 'red');
  });
  document.getElementById('bb-replay').addEventListener('click', () => {
    const answer = replay(state.wal);
    say(`Replayed ${answer.replay.count} WAL records into ${answer.docs} documents`,
      answer.ok ? 'green' : 'red');
    refresh();
    show(state.sel);
  });
  document.getElementById('bb-reset').addEventListener('click', () => {
    bb('bb.reset');
    state = { ...state, wal: [], sel: '', q: '' };
    search.value = '';
    say('The board is empty');
    refresh();
    show('');
  });
}

maximize.addEventListener('click', () => setMaximized(!state.max));
document.addEventListener('keydown', (event) => {
  if (event.key === 'Escape' && state.max) setMaximized(false);
});
if (state.max) setMaximized(true);
main().catch((error) => {
  status.textContent = `The module could not run here: ${error.message}`;
});
