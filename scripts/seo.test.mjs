// Tests of scripts/seo.mjs (node --test; CI requires every line and branch of it to run): every
// page's title, description, canonical address, OpenGraph and Twitter cards and JSON-LD, derived
// from its route.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { siteData } from './fixtures/site.mjs';
import { SITE, site } from './routes.mjs';
import { MAX_TITLE, docTitle, head, jsonLd, ldJson } from './seo.mjs';

const s = site(siteData());
const page = (route) => s.pages.find((p) => p.route === route);
const types = (graph) => graph.map((n) => n['@type']);

test('a title names the page, its plan id, and SIG, within the length a search engine shows', () => {
  assert.equal(
    docTitle(page('')),
    'SIG: a private receptionist answering from documented knowledge',
  );
  assert.equal(docTitle(page('issues/i001/')), 'I001: The first issue · SIG');
  assert.equal(docTitle(page('features/whole/')), 'Whole, on every surface · SIG');
  const long = docTitle(page('issues/i002/'));
  assert.ok(long.length <= MAX_TITLE, long);
  assert.match(long, /^I002: The second issue, .*… · SIG$/);
  for (const p of s.pages)
    assert.ok(docTitle(p).length <= MAX_TITLE && docTitle(p).length >= 10, docTitle(p));
});

test('JSON-LD: the landing, a catalogue, every kind of entity and the 404 page', () => {
  assert.equal(ldJson({ a: '</script>' }), '{"a":"\\u003c/script>"}');
  const landing = jsonLd(page(''), s, [{ q: 'Q?', a: 'A.' }]);
  assert.deepEqual(types(landing), ['WebSite', 'SoftwareSourceCode', 'FAQPage']);
  assert.equal(landing[0].potentialAction.target.urlTemplate, `${SITE}?q={search_term_string}#ask`);
  assert.deepEqual(landing[2].mainEntity, [
    { '@type': 'Question', name: 'Q?', acceptedAnswer: { '@type': 'Answer', text: 'A.' } },
  ]);
  assert.deepEqual(jsonLd(page(''), s)[2].mainEntity, [], 'no questions given');
  const catalogue = jsonLd(page('issues/'), s);
  assert.deepEqual(types(catalogue), ['CollectionPage', 'BreadcrumbList']);
  assert.equal(catalogue[0].mainEntity.numberOfItems, 2);
  assert.deepEqual(catalogue[0].mainEntity.itemListElement[0], {
    '@type': 'ListItem',
    position: 1,
    url: `${SITE}issues/i001/`,
    name: 'The first issue',
  });
  assert.deepEqual(
    catalogue[1].itemListElement.map((i) => i.item),
    [SITE, `${SITE}issues/`],
  );
  const [issue, crumbs] = jsonLd(page('issues/i001/'), s);
  assert.equal(issue['@type'], 'CreativeWork');
  assert.equal(issue.headline, 'The first issue');
  assert.equal(issue.datePublished, '2026-12-12');
  assert.match(
    issue.isBasedOn,
    /^https:\/\/github.com\/korczis\/sig\/blob\/c{40}\/\.ai\/repo\/project\/issues\/I001.yaml$/,
  );
  assert.deepEqual(
    crumbs.itemListElement.map((i) => i.name),
    ['Home', 'Issues', 'I001'],
  );
  const [howTo] = jsonLd(page('intents/alpha-beta/'), s);
  assert.equal(howTo['@type'], 'HowTo');
  assert.equal(howTo.headline, undefined);
  assert.deepEqual(
    howTo.step.map((x) => x.text),
    ['First.', 'After first.'],
  );
  const [article] = jsonLd(page('decisions/adr-0002/'), s);
  assert.equal(article['@type'], 'TechArticle');
  assert.equal(article.datePublished, undefined);
  const [full] = jsonLd(page('projects/full-site/'), s);
  assert.deepEqual(
    [full['@type'], full.codeRepository, full.programmingLanguage, full.isBasedOn],
    ['SoftwareSourceCode', 'https://github.com/korczis/full.site', 'Rust', undefined],
  );
  assert.equal(jsonLd(page('projects/bare/'), s)[0].programmingLanguage, undefined);
  assert.deepEqual(types(jsonLd(page('404.html'), s)), ['WebPage']);
});

test('the head: canonical, robots, OpenGraph, Twitter and JSON-LD; the 404 page is not indexed', () => {
  const html = head(page('issues/i001/'), s);
  assert.match(html, /^<title>I001: The first issue · SIG<\/title>/);
  assert.match(html, new RegExp(`<link rel="canonical" href="${SITE}issues/i001/">`));
  assert.match(html, /<meta name="robots" content="index, follow, max-image-preview:large">/);
  assert.match(html, /<meta property="og:type" content="article">/);
  assert.match(html, new RegExp(`<meta property="og:image" content="${SITE}og/issues-i001.png">`));
  assert.match(html, /<meta name="twitter:card" content="summary_large_image">/);
  const ld = JSON.parse(/<script type="application\/ld\+json">(.*)<\/script>/.exec(html)[1]);
  assert.equal(ld['@context'], 'https://schema.org');
  assert.match(head(page('features/'), s), /og:type" content="website"/);
  assert.match(head(page(''), s, [{ q: 'Q', a: 'A' }]), /"FAQPage"/);
  const missing = head(page('404.html'), s);
  assert.doesNotMatch(missing, /rel="canonical"/);
  assert.match(missing, /<meta name="robots" content="noindex, follow">/);
  assert.match(missing, new RegExp(`og:url" content="${SITE}"`));
  assert.match(missing, /og:type" content="website"/);
});
