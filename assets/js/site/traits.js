// The traits page (the port of TraitsLive.Index): sig-agents' trait catalogue and one
// agent's profile, computed in sig_core.wasm. `agents.profile` is a pure function of what the
// reader did: a blank slate or not, the experiences in order, and the values set (pinned:
// applied after the experiences). That is all the state, and it lives in the URL hash, so a
// reload or a link gives the same profile.
import { createCore, decodeState, encodeState } from './sig-core.mjs';

const panel = document.getElementById('traits');
const status = document.getElementById('traits-status');
const result = document.getElementById('traits-result');
const maximize = document.getElementById('traits-maximize');
const MAX_CLASSES = ['fixed', 'inset-0', 'z-50', 'overflow-auto', 'rounded-none'];
const BLANK = { agent: 'demo_agent', category: 'cognitive', q: '', set: {}, ev: [], tr: false,
  pred: false, max: false };
let state = { ...BLANK, ...(decodeState(location.hash) ?? {}) };
let core = null;
let catalog = null;
let last = null;

/** `snake_case` -> `Snake Case` (TraitsLive's `format_trait_name/1`). */
export function label(name) {
  return name.split('_').map((w) => w.charAt(0).toUpperCase() + w.slice(1)).join(' ');
}

/** The `agents.profile` request of a state. */
export function profileRequest(s) {
  const req = { op: 'agents.profile', agent_id: s.agent || 'demo_agent', now: 0,
    evolve: s.ev.map((kind) => ({ kind })), set: s.set, situation: { context: 'general' } };
  if (s.tr) req.tabula_rasa = [];
  return req;
}

function save() {
  history.replaceState(null, '', `#${encodeState(state)}`);
}

function say(text, tone = 'gray') {
  const tones = { gray: 'text-gray-600 dark:text-gray-300', green: 'text-green-700 dark:text-green-400',
    red: 'text-red-700 dark:text-red-400' };
  result.className = `mb-4 text-sm ${tones[tone]}`;
  result.textContent = text;
}

/** TraitsLive's intensity bands for the bar colour. */
function bar(v) {
  if (v >= 0.8) return 'bg-green-600 dark:bg-green-500';
  if (v >= 0.6) return 'bg-blue-600 dark:bg-blue-500';
  if (v >= 0.4) return 'bg-yellow-400';
  return 'bg-red-600 dark:bg-red-500';
}

function renderCategories() {
  document.getElementById('traits-categories').replaceChildren(...catalog.categories.map((c) => {
    const li = document.createElement('li');
    li.className = 'me-2';
    li.setAttribute('role', 'presentation');
    const b = document.createElement('button');
    b.type = 'button';
    b.role = 'tab';
    b.dataset.category = c;
    const on = c === state.category;
    b.setAttribute('aria-selected', String(on));
    b.className = on
      ? 'inline-block rounded-t-lg border-b-2 border-primary-600 p-3 text-primary-700 dark:border-primary-500 dark:text-primary-300'
      : 'inline-block rounded-t-lg border-b-2 border-transparent p-3 text-gray-600 hover:border-gray-300 hover:text-gray-900 dark:text-gray-300 dark:hover:text-white';
    b.textContent = label(c);
    b.addEventListener('click', () => { state.category = c; render(); });
    li.append(b);
    return li;
  }));
}

function renderTraits(scores) {
  const q = state.q.toLowerCase();
  const names = Object.keys(catalog.traits).filter((n) => q
    ? n.toLowerCase().includes(q) || label(n).toLowerCase().includes(q)
    : catalog.traits[n].category === state.category);
  document.getElementById('traits-empty').hidden = names.length > 0;
  document.getElementById('traits-list').replaceChildren(...names.map((n) => {
    const v = scores[n];
    const li = document.createElement('li');
    li.dataset.trait = n;
    li.className = 'rounded-lg border border-gray-200 p-3 dark:border-gray-700';
    const head = document.createElement('div');
    head.className = 'mb-1 flex items-center justify-between gap-2';
    const lab = document.createElement('label');
    lab.htmlFor = `trait-${n}`;
    lab.className = 'font-medium text-gray-900 dark:text-white';
    lab.textContent = label(n);
    const val = document.createElement('span');
    val.className = 'font-mono text-sm text-gray-700 dark:text-gray-300';
    val.dataset.value = '';
    val.textContent = `${v.toFixed(2)}${n in state.set ? ' (set)' : ''}`;
    head.append(lab, val);
    const desc = document.createElement('p');
    desc.className = 'mb-2 text-xs text-gray-600 dark:text-gray-300';
    desc.textContent = `${catalog.traits[n].description} · ${label(catalog.traits[n].category)}`;
    const track = document.createElement('div');
    track.className = 'mb-2 h-2.5 w-full rounded-full bg-gray-200 dark:bg-gray-700';
    track.setAttribute('aria-hidden', 'true');
    const fill = document.createElement('div');
    fill.className = `h-2.5 rounded-full ${bar(v)}`;
    fill.style.width = `${Math.round(v * 100)}%`;
    track.append(fill);
    const range = document.createElement('input');
    range.type = 'range';
    range.id = `trait-${n}`;
    range.min = '0';
    range.max = '1';
    range.step = '0.01';
    range.value = String(v);
    range.className = 'h-2 w-full cursor-pointer appearance-none rounded-lg bg-gray-200 dark:bg-gray-700';
    range.addEventListener('change', () => {
      state.set = { ...state.set, [n]: Number(range.value) };
      say(`Trait ${n} set to ${Number(range.value).toFixed(2)}`, 'green');
      render();
    });
    li.append(head, desc, track, range);
    return li;
  }));
}

function renderEmergent(e) {
  const box = document.getElementById('traits-emergent');
  box.hidden = !state.pred;
  document.getElementById('traits-predictions').textContent =
    state.pred ? 'Hide predictions' : 'Show predictions';
  if (!state.pred) return;
  const patterns = Object.entries(e).filter(([, v]) => typeof v === 'string');
  document.getElementById('traits-patterns').replaceChildren(...patterns.map(([k, v]) => {
    const li = document.createElement('li');
    li.dataset.pattern = k;
    li.textContent = `${label(k)}: ${v}`;
    return li;
  }));
  document.getElementById('traits-behaviours').replaceChildren(...e.behavioral_predictions.map((p) => {
    const li = document.createElement('li');
    li.dataset.prediction = p.trait;
    li.textContent = `${label(p.trait)} (${p.strength.toFixed(2)}): ` +
      p.predicted_behaviors.map((b) => b.behavior.replaceAll('_', ' ')).join(', ');
    return li;
  }));
}

function render() {
  last = core.evaluate(profileRequest(state));
  const scores = last.profile.trait_scores;
  renderCategories();
  renderTraits(scores);
  renderEmergent(last.emergent);
  document.getElementById('traits-count').textContent = String(Object.keys(scores).length);
  document.getElementById('traits-set-count').textContent = String(Object.keys(state.set).length);
  document.getElementById('traits-evolutions').textContent = String(state.ev.length);
  const top = last.emergent.primary_traits[0];
  document.getElementById('traits-dominant').textContent = top ? label(top[0]) : '-';
  const hist = [...(state.tr ? ['tabula rasa (every trait 0.50)'] : []), ...state.ev.map(label)];
  document.getElementById('traits-history').replaceChildren(...hist.map((h) => {
    const li = document.createElement('li');
    li.textContent = h;
    return li;
  }));
  if (last.refused.length) say(`Refused: ${last.refused.map((r) => r.trait).join(', ')}`, 'red');
  save();
}

function setMaximized(on) {
  for (const c of MAX_CLASSES) panel.classList.toggle(c, on);
  document.body.classList.toggle('overflow-hidden', on);
  maximize.setAttribute('aria-pressed', String(on));
  maximize.querySelector('span').textContent = on ? 'Exit full view (Esc)' : 'Maximize';
  state.max = on;
  if (core) save();
}

async function main() {
  const bytes = await fetch(panel.dataset.wasmUrl).then((r) => r.arrayBuffer());
  core = await createCore(bytes);
  catalog = core.evaluate({ op: 'agents.traits' });
  if (!catalog.categories.includes(state.category)) state.category = catalog.categories[0];
  const select = document.getElementById('traits-experience');
  for (const k of Object.keys(catalog.experiences)) select.add(new Option(label(k), k));
  status.textContent = `sig_core.wasm loaded in this tab (contract ${core.contract}): ` +
    `${catalog.count} traits in ${catalog.categories.length} categories`;
  const agent = document.getElementById('traits-agent');
  const q = document.getElementById('traits-q');
  agent.value = state.agent;
  q.value = state.q;
  agent.addEventListener('change', () => { state.agent = agent.value.trim() || 'demo_agent'; render(); });
  q.addEventListener('input', () => { state.q = q.value.trim(); render(); });
  document.getElementById('traits-evolve').addEventListener('submit', (e) => {
    e.preventDefault();
    state.ev = [...state.ev, select.value];
    say(`Traits evolved by ${label(select.value)}`, 'green');
    render();
  });
  document.getElementById('traits-reset').addEventListener('click', () => {
    state = { ...state, set: {}, ev: [], tr: true };
    say('Agent reset to tabula rasa (blank slate)', 'green');
    render();
  });
  document.getElementById('traits-predictions').addEventListener('click', () => {
    state.pred = !state.pred;
    render();
  });
  document.getElementById('traits-export').addEventListener('click', () => {
    const a = document.createElement('a');
    const text = JSON.stringify({ request: profileRequest(state), ...last }, null, 2);
    a.href = URL.createObjectURL(new Blob([text], { type: 'application/json' }));
    a.download = `sig-traits-${state.agent}.json`;
    document.body.append(a);
    a.click();
    a.remove();
    say('Profile exported', 'green');
  });
  render();
}

maximize.addEventListener('click', () => setMaximized(!state.max));
document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && state.max) setMaximized(false); });
if (state.max) setMaximized(true);
main().catch((error) => { status.textContent = `The module could not run here: ${error.message}`; });
