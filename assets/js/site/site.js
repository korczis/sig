// Every page of the static site: the theme toggle. The theme follows the system until the
// visitor picks one; the inline script in the layout's <head> applies it before paint.
const KEY = 'color-theme';
const media = window.matchMedia('(prefers-color-scheme: dark)');

function apply(dark) {
  document.documentElement.classList.toggle('dark', dark);
  document.dispatchEvent(new Event('dark-mode'));
}

document.getElementById('theme-toggle')?.addEventListener('click', () => {
  const dark = !document.documentElement.classList.contains('dark');
  localStorage.setItem(KEY, dark ? 'dark' : 'light');
  apply(dark);
});

media.addEventListener('change', (event) => {
  if (!localStorage.getItem(KEY)) apply(event.matches);
});
