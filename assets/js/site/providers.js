// The provider catalogue page: filter the rows by text, status and country. The filter
// lives in the URL hash (`#q=ares&status=live&country=CZ`), so a filtered view is a link.
const form = document.getElementById('provider-filters');
const rows = [...document.querySelectorAll('#provider-rows tr')];
const shown = document.getElementById('provider-shown');

function read() {
  const params = new URLSearchParams(location.hash.slice(1));
  form.q.value = params.get('q') ?? '';
  form.status.value = params.get('status') ?? '';
  form.country.value = params.get('country') ?? '';
}

function filter() {
  const q = form.q.value.trim().toLowerCase();
  const status = form.status.value;
  const country = form.country.value;
  let count = 0;
  for (const row of rows) {
    const match = (q === '' || row.dataset.search.includes(q))
      && (status === '' || row.dataset.status === status)
      && (country === '' || row.dataset.country === country);
    row.hidden = !match;
    if (match) count += 1;
  }
  shown.textContent = String(count);
  const params = new URLSearchParams();
  if (q) params.set('q', q);
  if (status) params.set('status', status);
  if (country) params.set('country', country);
  history.replaceState(null, '', params.size ? `#${params}` : location.pathname);
}

form.addEventListener('input', filter);
form.addEventListener('submit', (event) => event.preventDefault());
window.addEventListener('hashchange', () => { read(); filter(); });
read();
filter();
