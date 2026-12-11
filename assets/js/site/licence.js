// The licence reader (`docs/licence/`, the port of LicenseLive): search the sections, open one,
// bookmark sections and mark them read. The state lives in the URL hash
// (`#s=<section>&q=<search>&b=<id>,<id>&r=<id>,<id>`), so a reading position is a link; a plain
// `#<heading-id>` (the licence's own table of contents) opens that section too.
const form = document.getElementById('licence-form');
const input = document.getElementById('licence-q');
const found = document.getElementById('licence-found');
const sections = [...document.querySelectorAll('[data-section]')];
const total = sections.filter((s) => s.dataset.section !== 'preamble').length;
const MIN = 3;
let state = read();

function list(v) {
  return v ? v.split(',').filter((x) => x !== '') : [];
}

function read() {
  const raw = location.hash.slice(1);
  if (raw !== '' && !raw.includes('=')) return { s: decodeURIComponent(raw), q: '', b: [], r: [] };
  const p = new URLSearchParams(raw);
  return { s: p.get('s') ?? '', q: p.get('q') ?? '', b: list(p.get('b')), r: list(p.get('r')) };
}

function save() {
  const p = new URLSearchParams();
  if (state.s) p.set('s', state.s);
  if (state.q) p.set('q', state.q);
  if (state.b.length) p.set('b', state.b.join(','));
  if (state.r.length) p.set('r', state.r.join(','));
  const hash = p.toString();
  history.replaceState(null, '', hash ? `#${hash}` : location.pathname);
}

/** The sections whose text holds the query (case-insensitive), when it has 3+ letters. */
export function search(q) {
  const needle = q.trim().toLowerCase();
  if (needle.length < MIN) return null;
  return sections.filter((s) => s.textContent.toLowerCase().includes(needle));
}

function toggle(listName, id) {
  const l = state[listName];
  state[listName] = l.includes(id) ? l.filter((x) => x !== id) : [...l, id];
}

function render() {
  const hits = search(state.q);
  for (const s of sections) {
    s.hidden = hits !== null && !hits.includes(s);
    const id = s.dataset.section;
    const bm = s.querySelector('[data-bookmark]');
    const rd = s.querySelector('[data-read]');
    if (bm) {
      const on = state.b.includes(id);
      bm.setAttribute('aria-pressed', String(on));
      bm.textContent = on ? 'Bookmarked' : 'Bookmark';
    }
    if (rd) {
      const on = state.r.includes(id);
      rd.setAttribute('aria-pressed', String(on));
      rd.textContent = on ? 'Read' : 'Mark read';
    }
    s.classList.toggle('ring-2', id === state.s);
    s.classList.toggle('ring-primary-500', id === state.s);
  }
  for (const li of document.querySelectorAll('[data-toc]')) {
    li.hidden = hits !== null && !hits.some((h) => h.dataset.section === li.dataset.toc);
    li.classList.toggle('font-semibold', state.b.includes(li.dataset.toc));
  }
  if (hits === null) {
    found.textContent = state.q ? `Type at least ${MIN} letters to search` : '';
  } else {
    found.textContent = `${hits.length} of ${sections.length} sections match "${state.q}"`;
  }
  const read = state.r.filter((id) => sections.some((s) => s.dataset.section === id)).length;
  document.getElementById('licence-read').textContent = String(read);
  const bar = document.getElementById('licence-progress');
  bar.setAttribute('aria-valuenow', String(read));
  bar.firstElementChild.style.width = `${total ? (100 * read) / total : 0}%`;
  save();
}

function open(id, scroll = true) {
  state.s = id;
  render();
  const target = sections.find((s) => s.dataset.section === id) ?? document.getElementById(id);
  if (scroll && target) target.scrollIntoView({ block: 'start' });
}

input.value = state.q;
form.addEventListener('submit', (e) => e.preventDefault());
input.addEventListener('input', () => { state.q = input.value.trim(); render(); });
document.addEventListener('click', (e) => {
  const bm = e.target.closest('[data-bookmark]');
  const rd = e.target.closest('[data-read]');
  const toc = e.target.closest('[data-toc] a');
  if (bm) { toggle('b', bm.dataset.bookmark); render(); }
  if (rd) { toggle('r', rd.dataset.read); render(); }
  if (toc) { e.preventDefault(); open(toc.parentElement.dataset.toc); }
});
window.addEventListener('hashchange', () => {
  const next = read();
  if (location.hash.includes('=')) { state = next; input.value = state.q; render(); return; }
  // a link of the licence's own table of contents names a heading inside a section
  const heading = document.getElementById(next.s);
  const section = heading?.closest('[data-section]');
  open(section ? section.dataset.section : next.s);
});
if (state.s) open(state.s); else render();
