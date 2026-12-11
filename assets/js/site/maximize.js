// A maximizable panel, shared by the pages that need nothing else from a script: a button
// `data-maximize="<panel id>"` fills the viewport with the panel and Escape restores it. The
// maximized panel lives in the URL hash (`max=<panel id>`, next to the page's other keys), so
// a reload or a link keeps it.
const MAX_CLASSES = ['fixed', 'inset-0', 'z-50', 'overflow-auto', 'rounded-none'];
const buttons = [...document.querySelectorAll('[data-maximize]')];

function set(button, on) {
  const panel = document.getElementById(button.dataset.maximize);
  for (const c of MAX_CLASSES) panel.classList.toggle(c, on);
  document.body.classList.toggle('overflow-hidden', on);
  button.setAttribute('aria-pressed', String(on));
  button.querySelector('span').textContent = on ? 'Exit full view (Esc)' : 'Maximize';
  const p = new URLSearchParams(location.hash.slice(1));
  if (on) p.set('max', button.dataset.maximize); else p.delete('max');
  const hash = p.toString();
  history.replaceState(null, '', hash ? `#${hash}` : location.pathname);
}

for (const b of buttons) {
  b.addEventListener('click', () => set(b, b.getAttribute('aria-pressed') !== 'true'));
}
document.addEventListener('keydown', (e) => {
  if (e.key !== 'Escape') return;
  for (const b of buttons) if (b.getAttribute('aria-pressed') === 'true') set(b, false);
});
const open = new URLSearchParams(location.hash.slice(1)).get('max');
const start = buttons.find((b) => b.dataset.maximize === open);
if (start) set(start, true);
