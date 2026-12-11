// The sig-core demo page: the DOM around sig-core.mjs. Everything runs in this tab; nothing
// typed here leaves it. The state (texts and the maximized view) lives in the URL hash.
import {
  analyzeEnvrc, createCore, decodeState, defaultState, encodeState, envrcRows, verifyPlan,
} from './sig-core.mjs';

const demo = document.getElementById('demo');
const envrc = document.getElementById('envrc-input');
const steps = document.getElementById('steps-input');
const order = document.getElementById('order-input');
const maximize = document.getElementById('demo-maximize');
const status = document.getElementById('demo-status');
const MAX_CLASSES = ['fixed', 'inset-0', 'z-50', 'overflow-auto', 'rounded-none'];
let state = { ...defaultState(), ...decodeState(location.hash) };

function cell(text, className = 'px-4 py-2') {
  const td = document.createElement('td');
  td.className = className;
  td.textContent = text;
  return td;
}

function badge(text, tone) {
  const tones = {
    red: 'bg-red-100 text-red-800 dark:bg-red-900 dark:text-red-300',
    green: 'bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-300',
    gray: 'bg-gray-100 text-gray-800 dark:bg-gray-700 dark:text-gray-300',
  };
  const span = document.createElement('span');
  span.className = `rounded-md px-2.5 py-0.5 text-xs font-medium ${tones[tone]}`;
  span.textContent = text;
  return span;
}

function setMaximized(on) {
  for (const c of MAX_CLASSES) demo.classList.toggle(c, on);
  document.body.classList.toggle('overflow-hidden', on);
  maximize.setAttribute('aria-pressed', String(on));
  maximize.querySelector('span').textContent = on ? 'Exit full view (Esc)' : 'Maximize';
  state.max = on;
  save();
}

function save() {
  history.replaceState(null, '', `#${encodeState(state)}`);
}

function render(core, federation) {
  const result = analyzeEnvrc(core, envrc.value, federation);
  document.getElementById('stat-statements').textContent = String(result.statements);
  document.getElementById('stat-secret').textContent = String(result.secretLike);
  document.getElementById('stat-opaque').textContent = String(result.opaque);
  document.getElementById('stat-review').textContent = result.reviewRequired ? 'yes' : 'no';
  document.getElementById('stat-confidence').textContent = result.confidence;
  const body = document.getElementById('envrc-lines');
  body.replaceChildren(...envrcRows(result.answer).map((row) => {
    const tr = document.createElement('tr');
    tr.className = 'border-b border-gray-200 bg-white dark:border-gray-700 dark:bg-gray-800';
    tr.append(cell(String(row.line)), cell(row.kind), cell(row.detail, 'px-4 py-2 font-mono'));
    const secret = cell('');
    secret.append(row.secretLike ? badge('secret-like', 'red') : badge('no', 'gray'));
    tr.append(secret, cell(row.conditional ? 'yes' : 'no'), cell(row.providers.join(', ')));
    return tr;
  }));

  const plan = verifyPlan(core, steps.value, order.value);
  const out = document.getElementById('plan-result');
  out.replaceChildren(plan.ok ? badge('order verified', 'green') : badge(plan.error, 'red'));
  state = { ...state, envrc: envrc.value, steps: steps.value, order: order.value };
  save();
}

async function main() {
  envrc.value = state.envrc;
  steps.value = state.steps;
  order.value = state.order;
  const [bytes, federation] = await Promise.all([
    fetch(demo.dataset.wasmUrl).then((r) => r.arrayBuffer()),
    fetch(demo.dataset.federationUrl).then((r) => r.json()),
  ]);
  const core = await createCore(bytes);
  status.textContent = `sig_core.wasm loaded in this tab (contract ${core.contract})`;
  for (const input of [envrc, steps, order]) {
    input.addEventListener('input', () => render(core, federation));
  }
  document.getElementById('demo-reset').addEventListener('click', () => {
    state = { ...defaultState(), max: state.max };
    envrc.value = state.envrc;
    steps.value = state.steps;
    order.value = state.order;
    render(core, federation);
  });
  render(core, federation);
}

maximize.addEventListener('click', () => setMaximized(!state.max));
document.addEventListener('keydown', (event) => {
  if (event.key === 'Escape' && state.max) setMaximized(false);
});
if (state.max) setMaximized(true);
main().catch((error) => {
  status.textContent = `The module could not run here: ${error.message}`;
});
