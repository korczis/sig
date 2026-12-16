// The components of the SIG site: every page's markup, rendered at build time from the specs
// scripts/routes.mjs derives. Static markup carries every fact, so a crawler or a reader without
// JavaScript sees it all; Alpine (site/src/app.js) and Flowbite only add behaviour to it (the
// filters, the search, the tabs, the theme, the menu, the dropdown, the accordion).
//
// The markup is adapted from the Flowbite Pro marketing blocks (Headers, Hero, Feature, CTA, FAQ
// and Footer sections) and the application blocks (Read sections, Advanced tables, Breadcrumb,
// Pagination), written with Flowbite v4's semantic design tokens: bg-neutral-primary(-soft),
// bg-neutral-secondary-soft, text-heading, text-body, text-fg-brand, bg-brand, border-default
// and rounded-base, which carry their own dark values. Every internal address comes from the one
// link function (ctx.link); every value is escaped.
import { esc, inline, markdown } from './markdown.mjs';
import { KIND, KINDS, SOURCE, inSentence } from './routes.mjs';

/** An element: its tag, its attributes (escaped; an absent one left out) and its inner HTML. */
export function el(tag, attrs, inner = '') {
  const list = Object.entries(attrs)
    .filter(([, v]) => v !== undefined && v !== false)
    .map(([k, v]) => (v === true ? ` ${k}` : ` ${k}="${esc(v)}"`))
    .join('');
  return `<${tag}${list}>${inner}</${tag}>`;
}

export const C = {
  container: 'mx-auto w-full max-w-screen-xl px-4 lg:px-6',
  card: 'rounded-base border border-default bg-neutral-primary-soft p-5 shadow-xs sm:p-6',
  h2: 'text-h2 mb-4 font-extrabold tracking-tight text-balance text-heading',
  h3: 'mb-2 text-xl font-bold tracking-tight text-heading',
  lead: 'text-lg leading-8 text-body text-pretty sm:text-xl',
  body: 'text-base leading-7 text-body',
  muted: 'text-sm text-body-subtle',
  link:
    'font-medium text-fg-brand underline-offset-2 hover:underline focus:outline-none ' +
    'focus-visible:ring-4 focus-visible:ring-brand-medium rounded-xs',
  button:
    'inline-flex min-h-11 items-center justify-center gap-2 rounded-base border ' +
    'border-transparent bg-brand px-5 py-2.5 text-base font-medium text-white shadow-xs ' +
    'hover:bg-brand-strong focus:outline-none focus:ring-4 focus:ring-brand-medium',
  secondary:
    'inline-flex min-h-11 items-center justify-center gap-2 rounded-base border ' +
    'border-default-medium bg-neutral-secondary-medium px-5 py-2.5 text-base font-medium ' +
    'text-heading shadow-xs hover:bg-neutral-tertiary-medium focus:outline-none focus:ring-4 ' +
    'focus:ring-neutral-tertiary',
  input:
    'block w-full rounded-base border border-default-medium bg-neutral-secondary-medium ' +
    'px-3 py-2.5 text-base text-heading shadow-xs placeholder:text-body-subtle ' +
    'focus:border-brand focus:ring-brand',
};

/** A heading's link: the whole line is its 44 px tap target. */
export const HEADING_LINK =
  'inline-flex min-h-11 min-w-11 items-center rounded-xs hover:text-fg-brand ' +
  'hover:underline focus:outline-none focus-visible:ring-4 focus-visible:ring-brand-medium';

const TONE = {
  brand: 'bg-brand-softer text-fg-brand-strong',
  gray: 'bg-neutral-secondary-medium text-heading',
  success: 'bg-success-soft text-fg-success-strong',
  danger: 'bg-danger-soft text-fg-danger-strong',
  warning: 'bg-warning-soft text-fg-warning',
};
export const STATE_TONE = { ok: 'success', 'n/a': 'gray', gap: 'danger' };

/** A Flowbite badge. */
export function badge(text, tone = 'gray', title = undefined) {
  return el(
    'span',
    {
      class: `inline-flex items-center rounded-sm px-2 py-0.5 text-sm font-medium ${TONE[tone]}`,
      title,
    },
    esc(text),
  );
}

/** An icon of 24x24 outline path data. */
export function icon(d, cls = 'h-6 w-6') {
  return (
    `<svg class="${cls}" aria-hidden="true" xmlns="http://www.w3.org/2000/svg" fill="none" ` +
    `viewBox="0 0 24 24"><path stroke="currentColor" stroke-linecap="round" ` +
    `stroke-linejoin="round" stroke-width="2" d="${d}"/></svg>`
  );
}
export const ICON = {
  chevron: 'm9 5 7 7-7 7',
  back: 'm15 19-7-7 7-7',
  home: 'm4 12 8-8 8 8M6 10.5V19a1 1 0 0 0 1 1h3v-3a1 1 0 0 1 1-1h2a1 1 0 0 1 1 1v3h3a1 1 0 0 0 ' +
    '1-1v-8.5',
  external:
    'M18 14v4.833A1.166 1.166 0 0 1 16.833 20H5.167A1.167 1.167 0 0 1 4 18.833V7.167A1.166 ' +
    '1.166 0 0 1 5.167 6h4.618m4.447-2H20v5.768m-7.889 2.121 7.778-7.778',
  ask:
    'M8 10h.01M12 10h.01M16 10h.01M9 16H5a2 2 0 01-2-2V6a2 2 0 012-2h14a2 2 0 012 2v8a2 2 0 ' +
    '01-2 2h-5l-5 5v-5z',
};

/** Inline content: text, entity links (through the link function), URLs, code and badges. */
export function rich(nodes, ctx) {
  // A link inside a sentence stays inline; a link on its own is a 44 px tap target.
  const sentence = nodes.some((n) => n.text !== undefined && !n.key && !n.url);
  const link = sentence ? C.link : `${C.link} inline-flex min-h-11 min-w-11 items-center`;
  return nodes
    .map((n) => {
      if (n.key) {
        const e = ctx.site.entities.get(n.key);
        return el('a', { class: link, href: ctx.link(n.key) }, esc(n.text ?? e.short));
      }
      if (n.url) return el('a', { class: `${link} break-all`, href: n.url }, esc(n.text));
      if (n.code !== undefined)
        return el(
          'code',
          {
            class:
              'rounded-sm bg-neutral-tertiary px-1 py-0.5 font-mono text-[0.9em] text-heading ' +
              'break-words',
          },
          esc(n.code),
        );
      if (n.badge !== undefined) return badge(n.badge, n.tone);
      return esc(n.text);
    })
    .join('');
}

/** The Pro breadcrumb of a page below the landing. */
export function breadcrumb(ctx, p) {
  const sep = icon(ICON.chevron, 'h-4 w-4 shrink-0 text-body-subtle rtl:rotate-180');
  const items = p.crumbs.map(([route, name], i) => {
    const a = el(
      'a',
      {
        class:
          'inline-flex min-h-11 min-w-11 items-center gap-1.5 text-sm font-medium text-body ' +
          'hover:text-fg-brand',
        href: ctx.link(route),
      },
      (i === 0 ? icon(ICON.home, 'h-4 w-4') : '') + esc(name),
    );
    return el('li', { class: 'inline-flex items-center gap-1.5' }, (i ? sep : '') + a);
  });
  const current = el(
    'li',
    { class: 'inline-flex min-w-0 items-center gap-1.5', 'aria-current': 'page' },
    sep + el('span', { class: 'truncate text-sm font-medium text-body-subtle' }, esc(p.short)),
  );
  return el(
    'nav',
    { class: 'mb-4 flex', 'aria-label': 'Breadcrumb' },
    el(
      'ol',
      { class: 'inline-flex min-w-0 flex-wrap items-center gap-x-1.5' },
      [...items, current].join(''),
    ),
  );
}

/** The page header (Pro page header): breadcrumb, badges, h1, lead and actions. */
export function pageHeader(ctx, p, actions = '') {
  const badges = p.badges.length
    ? el(
        'div',
        { class: 'mb-3 flex flex-wrap items-center gap-2' },
        [badge(KIND[p.kind].label, 'brand'), ...p.badges.map((b) => badge(b.badge, b.tone))].join(
          '',
        ),
      )
    : '';
  const id = ['issue', 'milestone', 'adr'].includes(p.kind)
    ? el('span', { class: 'block font-mono text-lg font-semibold text-fg-brand' }, esc(p.short))
    : '';
  return el(
    'section',
    { class: 'border-b border-default bg-neutral-secondary-soft' },
    el(
      'div',
      { class: `${C.container} py-8 lg:py-12` },
      [
        breadcrumb(ctx, p),
        badges,
        el(
          'h1',
          {
            class: 'text-h1 mb-4 max-w-4xl font-extrabold tracking-tight text-balance text-heading',
          },
          id + esc(p.title),
        ),
        // A page whose first section is its lead says it there, in full, not twice.
        p.sections && p.sections[0].component === 'lead'
          ? ''
          : el('p', { class: `${C.lead} max-w-3xl` }, esc(p.description)),
        actions ? el('div', { class: 'mt-6 flex flex-col gap-3 sm:flex-row' }, actions) : '',
      ].join(''),
    ),
  );
}

/** The facts of an entity as a Pro description list card. */
export function facts(ctx, items) {
  const rows = items.map((f) =>
    el(
      'div',
      { class: 'flex flex-col gap-1 py-3 first:pt-0 last:pb-0' },
      el('dt', { class: 'text-sm font-medium text-body-subtle' }, esc(f.label)) +
        el(
          'dd',
          { class: 'flex flex-wrap items-center gap-1.5 text-base text-heading' },
          rich(f.value, ctx),
        ),
    ),
  );
  return el(
    'section',
    { class: C.card, 'aria-labelledby': 'facts-title', 'data-component': 'facts' },
    el('h2', { id: 'facts-title', class: 'mb-4 text-lg font-bold text-heading' }, 'Facts') +
      el('dl', { class: 'divide-y divide-default' }, rows.join('')),
  );
}

/** A card of one entity, linked to its page. */
export function entityCard(ctx, key, headingLevel = 'h3', withKind = true) {
  const e = ctx.site.entities.get(key);
  // The plan's ids (I017, M004, ADR 0006) say which one; in a catalogue the kind goes unsaid.
  const id = ['issue', 'milestone', 'adr'].includes(e.kind)
    ? el('span', { class: 'font-mono text-sm text-body-subtle' }, esc(e.short))
    : '';
  const top = (withKind ? badge(KIND[e.kind].label, 'brand') : '') + id;
  return el(
    'article',
    { class: `${C.card} flex h-full flex-col gap-2` },
    [
      top ? el('div', { class: 'flex flex-wrap items-center gap-2' }, top) : '',
      el(
        headingLevel,
        { class: 'text-lg font-semibold text-heading' },
        el('a', { class: HEADING_LINK, href: ctx.link(key) }, esc(e.title)),
      ),
      el('p', { class: C.body }, esc(e.description)),
    ].join(''),
  );
}

/**
 * Rendered prose with every inline code span that names a project rule (`project.x`) linked to
 * the rule's page, but on that page itself and inside a link already.
 */
export function linkRules(html, ctx) {
  return html.replace(
    /(?<!<a [^>]*>)<code class="[^"]*">(project\.[a-z0-9-]+)<\/code>/g,
    (span, id) => {
      const key = `rule:${id}`;
      if (!ctx.site.entities.has(key) || ctx.site.entities.get(key).route === ctx.from) return span;
      return el('a', { class: C.link, href: ctx.link(key) }, span);
    },
  );
}

const sectionTitle = (title, id) =>
  el('h2', { id, class: 'mb-4 text-2xl font-bold tracking-tight text-heading' }, esc(title));

/** One section of an entity page from its spec. */
export function section(ctx, spec, n) {
  const id = `section-${n}`;
  const wrap = (inner, title) =>
    el(
      'section',
      {
        class: 'scroll-mt-24',
        'aria-labelledby': title ? id : undefined,
        'data-component': spec.component,
      },
      (title ? sectionTitle(title, id) : '') + inner,
    );
  if (spec.component === 'lead') {
    return wrap(
      el(
        'p',
        {
          class: `${C.lead} rounded-base border border-default border-s-4 border-s-brand ` +
            'bg-neutral-primary-soft p-5 shadow-xs',
        },
        // A lead that names entities (a rule id, an ADR) carries them as linked mentions.
        spec.nodes ? rich(spec.nodes, ctx) : esc(spec.text),
      ),
    );
  }
  if (spec.component === 'prose') {
    return wrap(
      el(
        'div',
        { class: 'max-w-none' },
        linkRules(markdown(spec.markdown, { href: (t) => ctx.resolve(t, spec.base) }), ctx),
      ),
      'The record',
    );
  }
  if (spec.component === 'surfaces') {
    const items = spec.columns.map((c) => {
      const cell = spec.cells[c];
      const note =
        cell.state === 'ok'
          ? [{ code: cell.evidence }]
          : cell.state === 'n/a'
            ? [{ text: cell.reason }]
            : cell.issue && ctx.site.entities.has(`issue:${cell.issue}`)
              ? [{ text: 'owed by ' }, { key: `issue:${cell.issue}` }]
              : [{ text: cell.issue ? `owed by ${cell.issue}` : 'owed, no issue yet' }];
      return el(
        'li',
        { class: `${C.card} flex flex-col gap-2` },
        el(
          'div',
          { class: 'flex items-center justify-between gap-2' },
          el('span', { class: 'font-semibold text-heading' }, esc(c)) +
            badge(`${c}: ${cell.state}`, STATE_TONE[cell.state]),
        ) + el('p', { class: `${C.muted} break-words` }, rich(note, ctx)),
      );
    });
    return wrap(
      el(
        'ul',
        { class: 'grid grid-cols-1 gap-4 sm:grid-cols-2', 'aria-label': 'On every surface' },
        items.join(''),
      ),
      'On every surface',
    );
  }
  if (spec.component === 'steps') {
    const items = spec.steps.map((s, i) =>
      el(
        'li',
        { class: 'mb-8 ms-6 last:mb-0' },
        [
          el(
            'span',
            {
              class:
                'absolute -start-4 flex h-8 w-8 items-center justify-center rounded-full ' +
                'bg-brand-softer font-semibold text-fg-brand-strong ring-4 ring-neutral-primary',
            },
            String(i + 1),
          ),
          el('h3', { class: 'mb-1 font-mono text-lg font-semibold text-heading' }, esc(s.id)),
          el(
            'p',
            { class: C.body },
            s.requires.length ? `After ${s.requires.map(esc).join(' and ')}.` : 'Runs first.',
          ),
        ].join(''),
      ),
    );
    return wrap(
      el('ol', { class: 'relative ms-4 border-s border-default' }, items.join('')),
      'Steps, in an order AlgoGlyph verifies',
    );
  }
  if (spec.component === 'entities') {
    if (!spec.keys.length) return '';
    const cards = spec.keys.map((k) => el('li', {}, entityCard(ctx, k)));
    return wrap(
      el(
        'ul',
        { class: 'grid grid-cols-1 gap-4 md:grid-cols-2', 'aria-label': spec.title },
        cards.join(''),
      ),
      spec.title,
    );
  }
  const items = spec.items.filter((x) => x.length).map((x) => el('li', {}, rich(x, ctx)));
  if (!items.length) return '';
  return wrap(
    el('ul', { class: 'list-disc space-y-2 ps-6 text-base leading-7 text-body' }, items.join('')),
    spec.title,
  );
}

/** Previous and next within the kind (Pro pagination). */
export function prevNext(ctx, p) {
  const one = (key, rel, label) => {
    if (!key) return el('span', { class: 'hidden sm:block' }, '');
    const e = ctx.site.entities.get(key);
    return el(
      'a',
      {
        rel,
        class: `${C.card} group flex min-h-11 flex-1 flex-col gap-1 hover:border-brand ` +
          (rel === 'next' ? 'sm:text-end' : ''),
        href: ctx.link(key),
      },
      el('span', { class: C.muted }, label) +
        el('span', { class: 'font-semibold text-heading group-hover:text-fg-brand' }, esc(e.title)),
    );
  };
  return el(
    'nav',
    {
      class: 'mt-12 flex flex-col gap-4 sm:flex-row',
      'aria-label': `More ${inSentence(KIND[p.kind].plural)}`,
    },
    one(p.prev, 'prev', 'Previous') + one(p.next, 'next', 'Next'),
  );
}

/** The page of one entity. */
export function entityPage(ctx, p) {
  const question = p.short === p.title ? p.title : `${p.short} ${p.title}`;
  const ask = `${ctx.link('')}?q=${encodeURIComponent(question)}#ask`;
  const source = /^https:/.test(p.source)
    ? p.source
    : `${SOURCE}/blob/${ctx.site.commit}/${p.source}`;
  const buttons =
    el('a', { class: C.button, href: ask }, icon(ICON.ask, 'h-5 w-5') + 'Ask SIG about it') +
    el(
      'a',
      { class: C.secondary, href: source },
      icon(ICON.external, 'h-5 w-5') +
        (p.kind === 'project' ? 'Open the repository' : 'Read the source'),
    );
  const sections = p.sections.map((sp, n) => section(ctx, sp, n)).filter(Boolean);
  return (
    pageHeader(ctx, p, buttons) +
    el(
      'div',
      { class: `${C.container} py-10 lg:py-14` },
      el(
        'div',
        { class: 'grid grid-cols-1 gap-10 lg:grid-cols-3' },
        el('div', { class: 'min-w-0 space-y-10 lg:col-span-2' }, sections.join('')) +
          el(
            'div',
            { class: 'min-w-0 space-y-6 lg:sticky lg:top-24 lg:self-start' },
            facts(ctx, p.facts),
          ),
      ) + prevNext(ctx, p),
    )
  );
}

/** A catalogue: every entity of a kind, filterable and sortable (Alpine `filter`). */
export function cataloguePage(ctx, p) {
  const kind = KIND[p.of];
  const members = p.members.map((key) => ctx.site.entities.get(key));
  const dated = members.some((e) => e.date);
  const items = members.map((e, i) =>
    el(
      'li',
      {
        'data-text': `${e.short} ${e.text}`.toLowerCase(),
        'data-title': e.title.toLowerCase(),
        'data-date': e.date ? String(e.date) : '',
        'data-order': String(i),
      },
      entityCard(ctx, e.key, 'h2', false),
    ),
  );
  const sort = [
    ['order', 'In order'],
    ['title', 'By title'],
  ].concat(dated ? [['date', 'Newest first']] : []);
  const total = `${members.length} of ${members.length} shown`;
  const form = el(
    'form',
    {
      class: 'mb-8 flex flex-col gap-3 sm:flex-row sm:items-center',
      role: 'search',
      'aria-label': `Filter the ${inSentence(kind.plural)}`,
      'x-data': `filter({ list: 'catalogue-list', text: 'filter', sort: 'sort' })`,
      '@submit.prevent': '',
    },
    [
      el(
        'label',
        { for: 'catalogue-text', class: 'sr-only' },
        `Words in ${inSentence(kind.plural)}`,
      ),
      el('input', {
        id: 'catalogue-text',
        name: 'filter',
        type: 'search',
        autocomplete: 'off',
        placeholder: `Filter the ${inSentence(kind.plural)}`,
        class: `${C.input} sm:max-w-xs`,
        'x-model': 'text',
        '@input': 'changed()',
      }).replace('></input>', '>'),
      el('label', { for: 'catalogue-sort', class: 'sr-only' }, 'Sort'),
      el(
        'select',
        {
          id: 'catalogue-sort',
          name: 'sort',
          class: `${C.input} sm:max-w-48`,
          'x-model': 'sort',
          '@change': 'changed()',
        },
        sort.map(([v, l]) => el('option', { value: v }, esc(l))).join(''),
      ),
      el('p', { class: C.muted, role: 'status', 'x-text': 'summary' }, total),
    ].join(''),
  );
  return (
    pageHeader(ctx, { ...p, badges: [] }) +
    el(
      'div',
      { class: `${C.container} py-10 lg:py-14` },
      form +
        el(
          'ul',
          {
            id: 'catalogue-list',
            class: 'grid grid-cols-1 gap-6 md:grid-cols-2 lg:grid-cols-3',
            'aria-label': kind.plural,
          },
          items.join(''),
        ),
    )
  );
}

/** The not-found page (Pro 404 block). */
export function notFoundPage(ctx) {
  return el(
    'section',
    { class: 'bg-neutral-primary' },
    el(
      'div',
      {
        class: `${C.container} flex min-h-[60vh] flex-col items-center justify-center py-16 ` +
          'text-center',
      },
      [
        el(
          'p',
          { class: 'mb-4 text-7xl font-extrabold tracking-tight text-fg-brand lg:text-9xl' },
          '404',
        ),
        el(
          'h1',
          { class: 'text-h1 mb-4 font-bold tracking-tight text-heading' },
          'This page does not exist',
        ),
        el(
          'p',
          { class: `${C.lead} mb-8 max-w-xl` },
          'Every page of SIG is in its sitemap and its search. Search above, or start from one ' +
            'of these.',
        ),
        el(
          'div',
          { class: 'flex flex-col gap-3 sm:flex-row' },
          el('a', { class: C.button, href: ctx.link('') }, 'Back to the start') +
            el('a', { class: C.secondary, href: ctx.link('features/') }, 'Every feature'),
        ),
      ].join(''),
    ),
  );
}

/** The items of the main menu, with the current one marked. */
export function navLinks(ctx, p) {
  const current = p.kind === 'catalogue' ? p.of : p.kind;
  const item =
    'flex min-h-11 items-center rounded-base px-3 py-2 text-base font-medium text-heading ' +
    'hover:bg-neutral-tertiary lg:min-h-0 lg:p-0 lg:hover:bg-transparent lg:hover:text-fg-brand';
  const a = (href, text, on) =>
    el(
      'li',
      {},
      el(
        'a',
        {
          class: `${item} ${on ? 'text-fg-brand' : ''}`,
          href,
          'aria-current': on ? 'page' : undefined,
        },
        esc(text),
      ),
    );
  const explore = KINDS.map((k) =>
    el(
      'li',
      {},
      el(
        'a',
        {
          class:
            'flex min-h-11 items-center justify-between gap-4 px-4 py-2 text-base text-body ' +
            'hover:bg-neutral-tertiary-medium hover:text-heading',
          href: ctx.link(`${k.dir}/`),
          'aria-current': current === k.kind ? 'page' : undefined,
        },
        el('span', {}, esc(k.plural)) +
          el('span', { class: 'text-sm text-body-subtle' }, String(ctx.counts[k.kind])),
      ),
    ),
  );
  return [
    a(ctx.link('#ask'), 'Ask SIG', false),
    a(ctx.link('features/'), 'Features', current === 'feature'),
    // Wide, Flowbite's dropdown; narrow, the catalogues in the menu's own flow, covering nothing.
    el(
      'li',
      { class: 'hidden lg:block' },
      [
        el(
          'button',
          {
            id: 'explore-button',
            type: 'button',
            'data-dropdown-toggle': 'explore-menu',
            'data-dropdown-placement': 'bottom-start',
            class: `${item} w-full justify-between gap-1 lg:w-auto`,
          },
          'Explore' + icon('m19 9-7 7-7-7', 'h-4 w-4'),
        ),
        el(
          'div',
          {
            id: 'explore-menu',
            class:
              'z-50 hidden w-64 overflow-hidden rounded-base border border-default ' +
              'bg-neutral-primary-medium shadow-lg',
          },
          el('ul', { class: 'py-2', 'aria-labelledby': 'explore-button' }, explore.join('')),
        ),
      ].join(''),
    ),
    el(
      'li',
      { class: 'lg:hidden' },
      el(
        'p',
        {
          id: 'explore-heading',
          class: 'px-3 pt-3 pb-1 text-sm font-semibold uppercase tracking-wide text-body-subtle',
        },
        'Explore',
      ) +
        el(
          'ul',
          {
            class:
              'grid grid-cols-1 rounded-base border border-default bg-neutral-secondary-soft ' +
              'py-1 sm:grid-cols-2',
            'aria-labelledby': 'explore-heading',
          },
          explore.join(''),
        ),
    ),
    a(ctx.link('#api'), 'API', false),
    a(ctx.link('#faq'), 'FAQ', false),
  ].join('');
}

/** The columns of the Pro sitemap footer. */
export function footerLinks(ctx) {
  const col = (title, links) =>
    el(
      'div',
      {},
      el(
        'h2',
        { class: 'mb-4 text-sm font-semibold uppercase tracking-wide text-heading' },
        esc(title),
      ) +
        el(
          'ul',
          { class: 'space-y-1 text-body' },
          links
            .map(([href, text]) =>
              el(
                'li',
                {},
                el(
                  'a',
                  {
                    class:
                      'inline-flex min-h-11 min-w-11 items-center hover:text-fg-brand ' +
                      'hover:underline',
                    href,
                  },
                  esc(text),
                ),
              ),
            )
            .join(''),
        ),
    );
  return [
    col(
      'Explore',
      KINDS.map((k) => [ctx.link(`${k.dir}/`), k.plural]),
    ),
    col('Use SIG', [
      [ctx.link('#ask'), 'Ask SIG'],
      [ctx.link('#features'), 'The existence matrix'],
      [ctx.link('#api'), 'API, MCP and WebMCP'],
      [ctx.link('#faq'), 'Questions'],
    ]),
    col('Resources', [
      ['https://github.com/korczis/sig', 'Source'],
      ['https://github.com/korczis/sig/blob/main/README.md', 'README'],
      [`${ctx.root}api/openapi.json`, 'OpenAPI'],
      [`${ctx.root}llms.txt`, 'llms.txt'],
      [`${ctx.root}sitemap.xml`, 'Sitemap'],
      [ctx.hub, "The owner's hub"],
    ]),
  ].join('');
}
