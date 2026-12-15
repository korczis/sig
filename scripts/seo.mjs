// The head of every page, derived from its route (scripts/routes.mjs) and nothing typed per page:
// the title, the meta description, the canonical address, OpenGraph and Twitter cards with the
// page's own image (og/<name>.png, scripts/og.mjs), and schema.org JSON-LD: WebSite,
// SoftwareSourceCode and FAQPage on the landing, CollectionPage with its ItemList on a catalogue,
// the kind's type on an entity page (TechArticle, HowTo with its steps, CreativeWork,
// SoftwareSourceCode), and a BreadcrumbList on every page below the landing. The not-found page
// is noindex and has no canonical. Every value is escaped; JSON-LD cannot close its script.
import { esc } from './markdown.mjs';
import { KIND, SITE, SOURCE, clip, ogName } from './routes.mjs';

const NAME = 'SIG';
/** The longest title a search engine shows whole. */
export const MAX_TITLE = 65;

/** The document title: the page's own, with its id where the plan names it, then SIG, in at most
 * MAX_TITLE characters. */
export function docTitle(p) {
  if (p.kind === 'landing') return p.title;
  const id = ['issue', 'milestone', 'adr'].includes(p.kind) ? `${p.short}: ` : '';
  const suffix = ` · ${NAME}`;
  return `${id}${clip(p.title, MAX_TITLE - id.length - suffix.length)}${suffix}`;
}

/** JSON for a script element: `<` escaped, so no text can end the element. */
export const ldJson = (value) => JSON.stringify(value).replaceAll('<', '\\u003c');

const url = (route) => `${SITE}${route}`;
const WEBSITE = { '@id': `${SITE}#website` };

function breadcrumbs(p) {
  const items = [...p.crumbs, [p.route, p.short]].map(([route, name], i) => ({
    '@type': 'ListItem',
    position: i + 1,
    name,
    item: url(route),
  }));
  return { '@type': 'BreadcrumbList', itemListElement: items };
}

/** The JSON-LD graph of a page; `faq` is the landing's questions, `s` the site. */
export function jsonLd(p, s, faq = []) {
  if (p.kind === 'landing') {
    return [
      {
        '@type': 'WebSite',
        ...WEBSITE,
        url: SITE,
        name: NAME,
        description: p.description,
        inLanguage: 'en',
        potentialAction: {
          '@type': 'SearchAction',
          target: { '@type': 'EntryPoint', urlTemplate: `${SITE}?q={search_term_string}#ask` },
          'query-input': 'required name=search_term_string',
        },
      },
      {
        '@type': 'SoftwareSourceCode',
        '@id': `${SITE}#software`,
        name: NAME,
        url: SITE,
        description: p.description,
        codeRepository: SOURCE,
        programmingLanguage: ['Rust', 'JavaScript'],
        runtimePlatform: 'WebAssembly',
        license: 'https://opensource.org/licenses/MIT',
        version: s.commit,
      },
      {
        '@type': 'FAQPage',
        '@id': `${SITE}#faq`,
        mainEntity: faq.map((q) => ({
          '@type': 'Question',
          name: q.q,
          acceptedAnswer: { '@type': 'Answer', text: q.a },
        })),
      },
    ];
  }
  if (p.kind === 'notfound') {
    return [{ '@type': 'WebPage', name: p.title, description: p.description, isPartOf: WEBSITE }];
  }
  const base = {
    '@id': url(p.route),
    url: url(p.route),
    description: p.description,
    isPartOf: WEBSITE,
    inLanguage: 'en',
  };
  if (p.kind === 'catalogue') {
    const items = p.members.map((key, i) => {
      const e = s.entities.get(key);
      return { '@type': 'ListItem', position: i + 1, url: url(e.route), name: e.title };
    });
    return [
      {
        '@type': 'CollectionPage',
        ...base,
        name: p.title,
        mainEntity: { '@type': 'ItemList', numberOfItems: items.length, itemListElement: items },
      },
      breadcrumbs(p),
    ];
  }
  const type = KIND[p.kind].schema;
  const entity = { '@type': type, ...base, name: p.title };
  if (type === 'TechArticle' || type === 'CreativeWork') entity.headline = p.title.slice(0, 110);
  if (p.date) entity.datePublished = String(p.date);
  if (p.kind === 'intent') {
    entity.step = p.intent.steps.map((st, i) => ({
      '@type': 'HowToStep',
      position: i + 1,
      name: st.id,
      text: st.requires?.length ? `After ${st.requires.join(' and ')}.` : 'First.',
    }));
  }
  if (p.kind === 'project') {
    entity.codeRepository = p.project.url;
    if (p.project.language) entity.programmingLanguage = p.project.language;
  } else entity.isBasedOn = `${SOURCE}/blob/${s.commit}/${p.source}`;
  return [entity, breadcrumbs(p)];
}

/** The tags of a page's head (inside <head>, after charset and viewport). */
export function head(p, s, faq = []) {
  const title = docTitle(p);
  const image = `${SITE}og/${ogName(p.route)}.png`;
  const alt = `${p.title}, ${NAME}`;
  const indexable = p.kind !== 'notfound';
  const type = p.kind === 'landing' || p.kind === 'catalogue' || !indexable ? 'website' : 'article';
  const meta = (attr, key, value) => `<meta ${attr}="${key}" content="${esc(value)}">`;
  const graph = { '@context': 'https://schema.org', '@graph': jsonLd(p, s, faq) };
  return [
    `<title>${esc(title)}</title>`,
    meta('name', 'description', p.description),
    indexable
      ? `<link rel="canonical" href="${esc(url(p.route))}">`
      : meta('name', 'robots', 'noindex, follow'),
    ...(indexable ? [meta('name', 'robots', 'index, follow, max-image-preview:large')] : []),
    meta('property', 'og:type', type),
    meta('property', 'og:site_name', NAME),
    meta('property', 'og:locale', 'en_US'),
    meta('property', 'og:title', title),
    meta('property', 'og:description', p.description),
    meta('property', 'og:url', url(indexable ? p.route : '')),
    meta('property', 'og:image', image),
    meta('property', 'og:image:type', 'image/png'),
    meta('property', 'og:image:width', '1200'),
    meta('property', 'og:image:height', '630'),
    meta('property', 'og:image:alt', alt),
    meta('name', 'twitter:card', 'summary_large_image'),
    meta('name', 'twitter:title', title),
    meta('name', 'twitter:description', p.description),
    meta('name', 'twitter:image', image),
    meta('name', 'twitter:image:alt', alt),
    `<script type="application/ld+json">${ldJson(graph)}</script>`,
  ].join('\n    ');
}
