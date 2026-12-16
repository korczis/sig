// The behaviour every page of the site shares, as Alpine.js components (Alpine is self-hosted:
// assets/alpine.esm.js from site/node_modules/alpinejs, pinned in site/package.json). Flowbite JS
// keeps its own components (the menu's collapse, the Explore dropdown, the FAQ accordion); Alpine
// never drives an element a Flowbite data-* toggle drives, and renders no Flowbite component.
//   $store.theme     the dark-mode toggle: the class on <html>, remembered in localStorage
//                    'color-theme' (Flowbite's key, read before the first paint by the layout),
//                    announced with the 'dark-mode' event so a chart can redraw
//   filter({...})    a filter over a server-rendered list: words, a tag and an order, each kept
//                    in the address so a filtered view is a link; announced with 'sig:filter'
//   search           the navbar's search over api/search.json (search.js rank)
//   tabs({...})      WAI-ARIA tabs with the arrow keys, the open tab kept in the address
// Every line runs in e2e/tests/app.spec.ts (V8 coverage).
import Alpine from './alpine.esm.js';
import { at } from './core.js';
import { rank, words } from './search.js';

const html = document.documentElement;

Alpine.store('theme', {
  dark: html.classList.contains('dark'),
  toggle() {
    this.dark = !this.dark;
    html.classList.toggle('dark', this.dark);
    localStorage.setItem('color-theme', this.dark ? 'dark' : 'light');
    document.dispatchEvent(new Event('dark-mode'));
  },
});

/** Sets or deletes each of `values` in the address, keeping every other parameter. */
function remember(values) {
  const url = new URL(window.location.href);
  for (const [key, value] of Object.entries(values)) {
    if (value) url.searchParams.set(key, value);
    else url.searchParams.delete(key);
  }
  window.history.replaceState(null, '', url);
}

const ORDER = {
  order: (a, b) => Number(a.dataset.order) - Number(b.dataset.order),
  title: (a, b) => a.dataset.title.localeCompare(b.dataset.title),
  date: (a, b) => b.dataset.date.localeCompare(a.dataset.date),
};

Alpine.data('filter', ({ list, text: textParam, tag: tagParam, sort: sortParam }) => ({
  text: '',
  tag: '',
  sort: 'order',
  summary: '',
  init() {
    this.list = document.getElementById(list);
    this.items = [...this.list.children];
    // An item matches the words it shows and those its data-text adds (what it does not show).
    this.hay = new Map(
      this.items.map((i) => [i, `${i.dataset.text ?? ''} ${i.textContent}`.toLowerCase()]),
    );
    this.read();
    this.apply();
    window.addEventListener('popstate', () => {
      this.read();
      this.apply();
    });
  },
  /** The state from the address; a value the form has no option for is ignored. */
  read() {
    const params = new URLSearchParams(window.location.search);
    const allowed = (value) =>
      [...this.$root.querySelectorAll('option')].some((o) => o.value === value) ? value : '';
    this.text = params.get(textParam) ?? '';
    if (tagParam) this.tag = allowed(params.get(tagParam) ?? '');
    if (sortParam) this.sort = allowed(params.get(sortParam) ?? '') || 'order';
  },
  apply() {
    const want = words(this.text);
    let shown = 0;
    for (const item of this.items) {
      const ok =
        want.every((w) => this.hay.get(item).includes(w)) &&
        (!this.tag || item.dataset.tags.split(' ').includes(this.tag));
      item.hidden = !ok;
      shown += ok ? 1 : 0;
    }
    if (sortParam) this.list.append(...[...this.items].sort(ORDER[this.sort]));
    this.summary = `${shown} of ${this.items.length} shown`;
    window.dispatchEvent(new CustomEvent('sig:filter', { detail: { list } }));
  },
  changed() {
    const values = { [textParam]: this.text.trim() };
    if (tagParam) values[tagParam] = this.tag;
    if (sortParam) values[sortParam] = this.sort === 'order' ? '' : this.sort;
    remember(values);
    this.apply();
  },
}));

Alpine.data('search', () => ({
  query: '',
  hits: [],
  open: false,
  status: '',
  index: null,
  /** api/search.json, fetched once, when the search is first used. */
  load() {
    this.index ??= fetch(at('api/search.json')).then((r) => {
      if (!r.ok) throw new Error(`api/search.json answered HTTP ${r.status}`);
      return r.json();
    });
    return this.index;
  },
  async find() {
    const query = this.query.trim();
    if (!query) {
      this.close();
      return;
    }
    try {
      const { pages } = await this.load();
      this.hits = rank(pages, query).map((p) => ({ ...p, href: at(p.path) }));
      this.status = this.hits.length
        ? `${this.hits.length} pages match "${query}"`
        : `No page matches "${query}"`;
    } catch (e) {
      this.hits = [];
      this.status = `The search could not load: ${e.message}`;
    }
    this.open = true;
  },
  /** Enter follows the best match of what is typed, even before the typing settled. */
  async go() {
    await this.find();
    if (!this.hits.length) return;
    await this.$nextTick();
    this.$root.querySelector('#site-search-results a').click();
  },
  close() {
    this.open = false;
  },
}));

Alpine.data('tabs', ({ param, tabs }) => ({
  current: tabs[0],
  init() {
    const asked = new URLSearchParams(window.location.search).get(param);
    if (tabs.includes(asked)) this.current = asked;
  },
  is(tab) {
    return this.current === tab;
  },
  select(tab, focus = false) {
    this.current = tab;
    remember({ [param]: tab === tabs[0] ? '' : tab });
    if (focus) document.getElementById(`tab-${tab}`).focus();
  },
  /** Arrow keys move between the tabs, Home and End to the first and last. */
  key(event) {
    const i = tabs.indexOf(this.current);
    const to = { ArrowRight: i + 1, ArrowLeft: i - 1, Home: 0, End: tabs.length - 1 }[event.key];
    if (to === undefined) return;
    event.preventDefault();
    this.select(tabs[(to + tabs.length) % tabs.length], true);
  },
}));

window.Alpine = Alpine;
Alpine.start();
