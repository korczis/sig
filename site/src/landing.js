// The landing page's interactivity, over markup that scripts/page.mjs already rendered from the
// derived data: the dark-mode toggle (remembered in localStorage, as the Flowbite Pro shell does),
// the filters of the features grid and the project cards (each a form[data-filter-for], its
// state in the address so a filtered view is a link), and the existence heatmap (viz.js) drawn
// from api/features.json for the features the filter shows, each cell a link to its feature.
// Every line runs in e2e/tests/landing.spec.ts.
import { ecInit, frame, heatmap } from './viz.js';

const root = document.documentElement;

/** The toggle between light and dark; `onChange` redraws what depends on the theme. */
function themeToggle(button, onChange) {
  const show = () => {
    const dark = root.classList.contains('dark');
    button.setAttribute('aria-pressed', String(dark));
    document.getElementById('theme-toggle-dark-icon').classList.toggle('hidden', dark);
    document.getElementById('theme-toggle-light-icon').classList.toggle('hidden', !dark);
  };
  button.addEventListener('click', () => {
    const dark = root.classList.toggle('dark');
    localStorage.setItem('color-theme', dark ? 'dark' : 'light');
    show();
    onChange();
  });
  show();
}

const words = (text) => text.toLowerCase().split(/\s+/).filter(Boolean);

/** A filter form over the list it names: words and one tag, kept in the address. */
function filter(form, onChange) {
  const list = document.getElementById(form.dataset.filterFor);
  const count = document.getElementById(form.dataset.filterCount);
  const text = form.querySelector('input[type="search"]');
  const select = form.querySelector('select');
  const items = [...list.children];
  const read = () => {
    const params = new URLSearchParams(window.location.search);
    text.value = params.get(text.name) ?? '';
    select.value = params.get(select.name) ?? '';
    if (select.selectedIndex < 0) select.value = '';
  };
  const apply = () => {
    const want = words(text.value);
    let shown = 0;
    for (const item of items) {
      const ok =
        want.every((w) => item.dataset.text.includes(w)) &&
        (!select.value || item.dataset.tags.split(' ').includes(select.value));
      item.hidden = !ok;
      shown += ok ? 1 : 0;
    }
    count.textContent = `${shown} of ${items.length} shown`;
    onChange();
  };
  const changed = () => {
    const url = new URL(window.location.href);
    for (const field of [text, select]) {
      if (field.value.trim()) url.searchParams.set(field.name, field.value.trim());
      else url.searchParams.delete(field.name);
    }
    window.history.replaceState(null, '', url);
    apply();
  };
  form.addEventListener('submit', (event) => event.preventDefault());
  text.addEventListener('input', changed);
  select.addEventListener('change', changed);
  window.addEventListener('popstate', () => {
    read();
    apply();
  });
  read();
  apply();
}

/** The heatmap of the features the grid shows; a cell opens its feature's card. */
function matrix(features) {
  const box = document.getElementById('matrix-chart');
  const chart = ecInit(box);
  const draw = () => {
    const shown = (f) => !document.getElementById(`feature-${f.id}`).hidden;
    const rows = features.features.filter(shown);
    box.style.height = `${Math.max(rows.length, 1) * 32 + 110}px`;
    chart.resize();
    heatmap(chart, {
      rows,
      columns: features.columns,
      open: (row) => {
        window.location.hash = `feature-${row.id}`;
      },
    });
  };
  return draw;
}

async function main() {
  let draw = () => {};
  themeToggle(document.getElementById('theme-toggle'), () => draw());
  const forms = [...document.querySelectorAll('form[data-filter-for]')];
  const response = await fetch('api/features.json');
  const status = document.getElementById('matrix-status');
  if (!response.ok) {
    status.textContent = `The heatmap could not load api/features.json: HTTP ${response.status}.`;
    for (const form of forms) filter(form, () => {});
    return;
  }
  draw = matrix(await response.json());
  const byId = (id) => document.getElementById(id);
  frame(byId('matrix-frame'), byId('matrix-maximize'), 'matrix');
  for (const form of forms) filter(form, () => draw());
  status.textContent =
    'Each cell links to its feature. Hover a cell for its evidence; the cards below say the same.';
}

main();
