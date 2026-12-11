// The blackboard page: a live sig-blackboard board inside sig_core.wasm (the core's `bb.*`
// operations), driven from the DOM. Nothing leaves the tab. The state (the board's WAL lines,
// the emitted messages, the search, the open document and the maximized view) lives in the URL
// hash, so a reload replays the WAL into the same board, emits the messages again, and a link
// shares it. A subscription to every topic feeds the event list, as PubSub fed the Phoenix page.
import { createCore, decodeState, encodeState } from './sig-core.mjs';

const BOARD = 'tab';
const PROBE = 'tab-probe';
const AS = 'owner';
const panel = document.getElementById('bb');
const status = document.getElementById('bb-status');
const result = document.getElementById('bb-result');
const form = document.getElementById('bb-put-form');
const search = document.getElementById('bb-search');
const maximize = document.getElementById('bb-maximize');
const MAX_CLASSES = ['fixed', 'inset-0', 'z-50', 'overflow-auto', 'rounded-none'];
let state = { wal: [], msgs: [], q: '', sel: '', max: false, ...decodeState(location.hash) };
let core = null;
let sub = null;

/** One `bb.*` request against this tab's board (or the one `fields.board` names). */
export function bb(op, fields = {}) {
  return core.evaluate({ op, board: BOARD, as: AS, now: Date.now(), ...fields });
}

/** A fresh subscription to every topic of the board: a reset or replay replaces the board. */
function subscribe() {
  sub = bb('bb.subscribe').sub;
  document.getElementById('bb-events').replaceChildren();
}

/** Appends a message to the (ns, topic) log; `t` is its time, kept so a replay keeps order. */
function emit(m) {
  return bb('bb.emit', { ns: m.ns, topic: m.topic, payload: { text: m.text, sender: 'ui_user' },
    now: m.t });
}

function messages() {
  const pairs = [...new Set(state.msgs.map((m) => JSON.stringify([m.ns, m.topic])))]
    .map((p) => JSON.parse(p));
  const items = pairs.flatMap(([ns, topic]) => bb('bb.fetch', { ns, topic, limit: 50 }).items);
  items.sort((a, b) => b.inserted_at - a.inserted_at || b.seq - a.seq);
  const list = document.getElementById('bb-messages');
  list.replaceChildren(...items.slice(0, 50).map((m) => {
    const li = document.createElement('li');
    li.className = 'rounded-lg border border-gray-200 bg-white p-2 dark:border-gray-700 ' +
      'dark:bg-gray-800';
    li.dataset.message = m.id;
    const where = document.createElement('span');
    where.className = 'mr-2 font-mono text-xs text-gray-600 dark:text-gray-300';
    where.textContent = `${m.ns}/${m.topic} #${m.seq}`;
    const text = document.createElement('span');
    text.className = 'text-gray-900 dark:text-white';
    text.textContent = m.payload?.text ?? JSON.stringify(m.payload);
    li.append(where, text);
    return li;
  }));
  document.getElementById('bb-messages-empty').hidden = items.length > 0;
}

function events() {
  const answer = bb('bb.drain', { sub });
  const list = document.getElementById('bb-events');
  for (const ev of answer.events ?? []) {
    const li = document.createElement('li');
    li.dataset.event = ev.op;
    li.textContent = `${ev.wal_seq} ${ev.op} ${ev.doc.ns}/${ev.doc.bb_id} ${ev.doc.id}`;
    list.prepend(li);
  }
  while (list.children.length > 50) list.lastElementChild.remove();
}

function stats() {
  const s = bb('bb.stats');
  for (const dd of document.querySelectorAll('[data-bb-stat]')) {
    dd.textContent = String(s[dd.dataset.bbStat] ?? '-');
  }
}

/**
 * The Phoenix demo's persistence test, without a restart to wait for: a probe document is
 * put, the WAL is verified and replayed into a second, fresh board, and both boards must
 * hold the same documents under the same hash-chain head.
 */
function persistence() {
  const id = `probe-${Date.now().toString(36)}`;
  const put = bb('bb.put', {
    doc: { id, ns: 'demo', bb_id: 'system_test', kind: 'probe', value: { test_id: id } },
  });
  refresh();
  const verify = bb('bb.verify', { wal: state.wal });
  const replay = bb('bb.replay', { board: PROBE, wal: state.wal });
  const here = bb('bb.list', { limit: 1 }).pagination.total_count;
  const there = bb('bb.list', { board: PROBE, limit: 1 }).pagination.total_count;
  const same = bb('bb.wal').head === bb('bb.wal', { board: PROBE }).head;
  bb('bb.reset', { board: PROBE });
  if (put.ok && verify.ok && replay.ok && here === there && same) {
    say(`Persistence verified: ${id} is WAL record ${put.wal_seq}; a fresh board replayed ` +
      `from the WAL holds the same ${there} documents under the same head`, 'green');
  } else {
    say(`Persistence failed: ${here} documents here, ${there} after replay`, 'red');
  }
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
  messages();
  events();
  stats();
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
  subscribe();
  for (const m of state.msgs) emit(m);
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
  const emitForm = document.getElementById('bb-emit-form');
  emitForm.addEventListener('submit', (event) => {
    event.preventDefault();
    const m = { ns: emitForm.ns.value.trim(), topic: emitForm.topic.value.trim(),
      text: emitForm.text.value, t: Date.now() };
    const answer = emit(m);
    if (answer.ok) {
      state.msgs.push(m);
      say(`Emitted message ${answer.message.seq} to ${m.ns}/${m.topic}`, 'green');
      emitForm.text.value = '';
    } else {
      say(`Refused: ${answer.error}`, 'red');
    }
    refresh();
  });
  document.getElementById('bb-persist').addEventListener('click', persistence);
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
    subscribe();
    for (const m of state.msgs) emit(m);
    say(`Replayed ${answer.replay.count} WAL records into ${answer.docs} documents`,
      answer.ok ? 'green' : 'red');
    refresh();
    show(state.sel);
  });
  document.getElementById('bb-reset').addEventListener('click', () => {
    bb('bb.reset');
    subscribe();
    state = { ...state, wal: [], msgs: [], sel: '', q: '' };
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
