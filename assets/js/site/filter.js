// A filterable table, shared by the ADR index, the documentation collections and the quality
// page. The markup declares it:
//
//   <form data-filter="<name>">        text input `q`, selects named after row attributes
//   <tr data-row data-q="lowercase text" data-status="..." ...>
//   <span data-filter-shown="<name>">  the number of rows shown
//   <p data-filter-empty="<name>">     shown when nothing matches
//
// Every term of `q` must appear in `data-q`; a select keeps the rows whose `data-<field>`
// equals its value. The form's state lives in the URL hash next to whatever else the page
// keeps there (other keys are left alone), so a filtered view is a link.
export function matches(row, q, fields) {
  const text = row.dataset.q ?? '';
  const terms = q.toLowerCase().split(/\s+/).filter((t) => t !== '');
  if (!terms.every((t) => text.includes(t))) return false;
  return Object.entries(fields).every(([k, v]) => v === '' || row.dataset[k] === v);
}

function setup(form) {
  const name = form.dataset.filter;
  const scope = form.closest('[data-filter-scope]') ?? document;
  const rows = [...scope.querySelectorAll('[data-row]')];
  const shown = document.querySelector(`[data-filter-shown="${name}"]`);
  const empty = document.querySelector(`[data-filter-empty="${name}"]`);
  const controls = [...form.elements].filter((e) => e.name);

  function read() {
    const params = new URLSearchParams(location.hash.slice(1));
    for (const c of controls) c.value = params.get(c.name) ?? '';
  }

  function apply() {
    const q = form.q?.value.trim() ?? '';
    const fields = Object.fromEntries(controls.filter((c) => c.name !== 'q')
      .map((c) => [c.name, c.value]));
    let count = 0;
    for (const row of rows) {
      const ok = matches(row, q, fields);
      row.hidden = !ok;
      if (ok) count += 1;
    }
    if (shown) shown.textContent = String(count);
    if (empty) empty.hidden = count > 0;
    const params = new URLSearchParams(location.hash.slice(1));
    for (const c of controls) {
      const v = c.name === 'q' ? c.value.trim().toLowerCase() : c.value;
      if (v) params.set(c.name, v); else params.delete(c.name);
    }
    const hash = params.toString();
    history.replaceState(null, '', hash ? `#${hash}` : location.pathname + location.search);
  }

  form.addEventListener('input', apply);
  form.addEventListener('submit', (event) => event.preventDefault());
  window.addEventListener('hashchange', () => { read(); apply(); });
  read();
  apply();
}

for (const form of document.querySelectorAll('form[data-filter]')) setup(form);
