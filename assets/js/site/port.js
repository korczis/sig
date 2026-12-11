// The port ledger page: filter the areas by text, status and wave, open an area for its
// modules, maximize the table. The state lives in the URL hash
// (`#q=osint&status=todo&wave=1&area=osint&max=1`), so a view is a link.
const form = document.getElementById('port-filters');
const panel = document.getElementById('port-panel');
const maximize = document.getElementById('port-maximize');
const shown = document.getElementById('port-shown');
const rows = [...document.querySelectorAll('tr[data-area]')];
const groups = [...document.querySelectorAll('tbody[data-wave-group]')];
const MAX_CLASSES = ['fixed', 'inset-0', 'z-50', 'overflow-auto', 'rounded-none'];
let open = '';
let max = false;

function modulesOf(id) {
  return document.querySelector(`tr[data-modules-of="${CSS.escape(id)}"]`);
}

const names = new Map();
function moduleNames(id) {
  if (!names.has(id)) {
    names.set(id, [...modulesOf(id).querySelectorAll('tr[data-module]')]
      .map((tr) => tr.dataset.module.toLowerCase()));
  }
  return names.get(id);
}

function read() {
  const params = new URLSearchParams(location.hash.slice(1));
  form.q.value = params.get('q') ?? '';
  form.status.value = params.get('status') ?? '';
  form.wave.value = params.get('wave') ?? '';
  open = params.get('area') ?? '';
  max = params.get('max') === '1';
}

function save() {
  const params = new URLSearchParams();
  const q = form.q.value.trim().toLowerCase();
  if (q) params.set('q', q);
  if (form.status.value) params.set('status', form.status.value);
  if (form.wave.value) params.set('wave', form.wave.value);
  if (open) params.set('area', open);
  if (max) params.set('max', '1');
  history.replaceState(null, '', params.size ? `#${params}` : location.pathname);
}

function render() {
  const q = form.q.value.trim().toLowerCase();
  const status = form.status.value;
  const wave = form.wave.value;
  let count = 0;
  for (const row of rows) {
    // the area's own words, or the name of one of its modules
    const match = (q === '' || row.dataset.search.toLowerCase().includes(q)
      || moduleNames(row.dataset.area).some((m) => m.includes(q)))
      && (status === '' || row.dataset.status === status)
      && (wave === '' || row.dataset.wave === wave);
    row.hidden = !match;
    const id = row.dataset.area;
    const expanded = match && id === open;
    modulesOf(id).hidden = !expanded;
    row.querySelector('[data-drill]').setAttribute('aria-expanded', String(expanded));
    if (match) count += 1;
  }
  for (const group of groups) {
    const any = rows.some((r) => !r.hidden && r.dataset.wave === group.dataset.waveGroup);
    group.querySelector('tr[data-wave-row]').hidden = !any;
  }
  shown.textContent = String(count);
  for (const c of MAX_CLASSES) panel.classList.toggle(c, max);
  document.body.classList.toggle('overflow-hidden', max);
  maximize.setAttribute('aria-pressed', String(max));
  maximize.querySelector('span').textContent = max ? 'Exit full view (Esc)' : 'Maximize';
  save();
}

for (const row of rows) {
  row.querySelector('[data-drill]').addEventListener('click', () => {
    open = open === row.dataset.area ? '' : row.dataset.area;
    render();
  });
}
form.addEventListener('input', render);
form.addEventListener('submit', (event) => event.preventDefault());
maximize.addEventListener('click', () => { max = !max; render(); });
document.addEventListener('keydown', (event) => {
  if (event.key === 'Escape' && max) { max = false; render(); }
});
window.addEventListener('hashchange', () => { read(); render(); });
read();
render();
