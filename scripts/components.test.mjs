// Tests of scripts/components.mjs (node --test; CI requires every line and branch of it to run):
// every component of the site renders the specs scripts/routes.mjs derived from the planted data,
// escaped, with every internal address from the one link function.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  C,
  badge,
  breadcrumb,
  cataloguePage,
  el,
  entityCard,
  entityPage,
  facts,
  footerLinks,
  icon,
  linkRules,
  navLinks,
  notFoundPage,
  pageHeader,
  prevNext,
  rich,
  section,
} from './components.mjs';
import { siteData } from './fixtures/site.mjs';
import { context } from './page.mjs';
import { site } from './routes.mjs';

const d = siteData();
const s = site(d);
const page = (route) => s.pages.find((p) => p.route === route);
const at = (route) => context(s, page(route), d);

test('el, badge and icon', () => {
  assert.equal(
    el('a', { href: 'x"y', title: undefined, hidden: true, open: false }, '<i>t</i>'),
    '<a href="x&quot;y" hidden><i>t</i></a>',
  );
  assert.match(
    badge('<b>'),
    /^<span class="[^"]*bg-neutral-secondary-medium text-heading">&lt;b&gt;<\/span>$/,
  );
  assert.match(badge('ok', 'success', 'why'), /title="why">ok</);
  assert.match(icon('M0 0'), /^<svg class="h-6 w-6" aria-hidden="true"/);
});

test('rich: entity links, URLs, code, badges and text; a link alone is a 44 px target', () => {
  const ctx = at('issues/i002/');
  const alone = rich([{ key: 'issue:I001' }], ctx);
  assert.match(
    alone,
    /^<a class="[^"]*inline-flex min-h-11 min-w-11[^"]*" href="\.\.\/\.\.\/issues\/i001\/">I001<\/a>$/,
  );
  const sentence = rich(
    [
      { text: 'see ' },
      { key: 'issue:I001', text: 'it' },
      { url: 'https://e.x/', text: 'e' },
      { code: '<c>' },
      { badge: 'b', tone: 'brand' },
    ],
    ctx,
  );
  assert.match(
    sentence,
    /^see <a class="font-medium[^"]*rounded-xs" href="\.\.\/i001\/|^see <a class="font-medium[^"]*" href="\.\.\/\.\.\/issues\/i001\/">it<\/a>/,
  );
  assert.doesNotMatch(sentence, /min-h-11/);
  assert.match(
    sentence,
    /<a class="[^"]*break-all" href="https:\/\/e.x\/">e<\/a><code[^>]*>&lt;c&gt;<\/code><span/,
  );
});

test('the page header: breadcrumb, badges, the plan id, the lead or the description, actions', () => {
  const ctx = at('issues/i001/');
  const crumbs = breadcrumb(ctx, page('issues/i001/'));
  assert.match(crumbs, /^<nav class="mb-4 flex" aria-label="Breadcrumb">/);
  assert.match(crumbs, /href="\.\.\/\.\.\/"><svg[^>]*>.*<\/svg>Home<\/a>/);
  assert.match(crumbs, /href="\.\.\/\.\.\/issues\/">Issues<\/a>/);
  assert.match(crumbs, /aria-current="page"><svg.*I001<\/span><\/li>/);
  const issue = pageHeader(ctx, page('issues/i001/'), 'ACTIONS');
  assert.match(issue, />Issue<\/span>.*>p1<\/span>/);
  assert.match(issue, /<span class="block font-mono[^"]*">I001<\/span>The first issue<\/h1>/);
  assert.doesNotMatch(issue, /Build what ADR/, 'the lead says it, below');
  assert.match(issue, /ACTIONS<\/div>/);
  const bare = pageHeader(at('projects/bare/'), page('projects/bare/'));
  assert.doesNotMatch(bare, /mb-3 flex flex-wrap/, 'no badges');
  assert.doesNotMatch(bare, /mt-6 flex/, 'no actions');
  assert.match(
    pageHeader(at('records/x-readme/'), page('records/x-readme/')),
    /<p class="[^"]*max-w-3xl">Same words/,
  );
});

test('a rule id in rendered prose links to its page, but on that page and inside a link', () => {
  const code = (id) => `<code class="c">${id}</code>`;
  const linked = `<a href="x">${code('project.beta')}</a>`;
  const html = `${code('project.alpha')} ${code('project.gone')} ${linked}`;
  assert.equal(
    linkRules(html, at('features/owed/')),
    `<a class="${C.link}" href="../../rules/project-alpha/">${code('project.alpha')}</a> ` +
      `${code('project.gone')} ${linked}`,
  );
  assert.equal(linkRules(code('project.alpha'), at('rules/project-alpha/')), code('project.alpha'));
  // The rule pages of the planted site: alpha links beta and never itself.
  const alpha = entityPage(at('rules/project-alpha/'), page('rules/project-alpha/'));
  assert.match(alpha, /href="\.\.\/\.\.\/rules\/project-beta\/"><code[^>]*>project.beta</);
  assert.doesNotMatch(alpha, /href="\.\.\/\.\.\/rules\/project-alpha\/"><code/);
});

test('facts, entity cards, and every kind of section', () => {
  const ctx = at('features/owed/');
  assert.match(
    facts(ctx, [{ label: 'L', value: [{ text: 'v' }] }]),
    /<dt[^>]*>L<\/dt><dd[^>]*>v<\/dd>/,
  );
  assert.match(
    entityCard(ctx, 'feature:whole'),
    /<h3[^>]*><a[^>]*href="\.\.\/\.\.\/features\/whole\/">Whole, on every surface/,
  );
  assert.doesNotMatch(entityCard(ctx, 'feature:whole'), /font-mono text-sm/);
  assert.match(
    entityCard(ctx, 'issue:I001', 'h2'),
    /<span class="font-mono text-sm text-body-subtle">I001<\/span>.*<h2/,
  );
  const bare = entityCard(ctx, 'feature:whole', 'h2', false);
  assert.doesNotMatch(
    bare,
    /flex flex-wrap items-center gap-2/,
    'in a catalogue, no kind and no id',
  );
  assert.match(
    bare,
    /<p class="[^"]*">On every surface, a headline long enough to describe it well\.<\/p>/,
  );
  const sec = (spec) => section(ctx, spec, 0);
  assert.match(
    sec({ component: 'lead', text: '<x>' }),
    /data-component="lead"><p[^>]*>&lt;x&gt;<\/p>/,
  );
  assert.match(
    sec({
      component: 'lead',
      text: 'x',
      nodes: [{ text: 'Rule ' }, { key: 'rule:project.alpha' }],
    }),
    /"lead"><p[^>]*>Rule <a class="[^"]*" href="\.\.\/\.\.\/rules\/project-alpha\/">project\.alpha</,
  );
  const prose = sec({
    component: 'prose',
    markdown: '[p](plan.md)',
    base: '.ai/repo/workflows/README.md',
  });
  assert.match(
    prose,
    /<h2 id="section-0"[^>]*>The record<\/h2>.*href="\.\.\/\.\.\/records\/workflows-plan\/"/,
  );
  const surfaces = sec({
    component: 'surfaces',
    ...d.features,
    cells: {
      tested: { state: 'ok', evidence: 'e:1' },
      mcp: { state: 'n/a', reason: 'none' },
      api: { state: 'gap', issue: 'I001' },
    },
  });
  assert.match(
    surfaces,
    /tested: ok.*<code[^>]*>e:1<\/code>.*mcp: n\/a.*none.*api: gap.*owed by <a[^>]*href="\.\.\/\.\.\/issues\/i001\/">I001/,
  );
  const owed = sec({
    component: 'surfaces',
    columns: ['a', 'b'],
    cells: {
      a: { state: 'gap', issue: 'I999' },
      b: { state: 'gap', issue: null },
    },
  });
  assert.match(owed, /owed by I999.*owed, no issue yet/);
  const steps = sec({
    component: 'steps',
    steps: [
      { id: 'a', requires: [] },
      { id: 'b', requires: ['a', '<x>'] },
    ],
  });
  assert.match(steps, />Runs first\.<.*>After a and &lt;x&gt;\.</);
  assert.equal(sec({ component: 'entities', title: 'T', keys: [] }), '');
  assert.match(
    sec({ component: 'entities', title: 'T', keys: ['issue:I001'] }),
    /aria-label="T"><li><article/,
  );
  assert.equal(sec({ component: 'list', title: 'T', items: [[]] }), '');
  assert.match(
    sec({ component: 'list', title: 'T', items: [[{ text: 'x' }]] }),
    /<ul class="list-disc[^"]*"><li>x<\/li><\/ul>/,
  );
});

test('an entity page, previous and next, a catalogue and the 404 page', () => {
  const first = entityPage(at('milestones/m001/'), page('milestones/m001/'));
  assert.match(
    first,
    /aria-label="More milestones"><span class="hidden sm:block"><\/span><a rel="next"/,
  );
  assert.match(first, /href="\.\.\/\.\.\/\?q=M001%20The%20first%20milestone#ask"/);
  assert.match(
    first,
    /href="https:\/\/github.com\/korczis\/sig\/blob\/c{40}\/\.ai\/repo\/project\/milestones\/M001.yaml">.*Read the source/,
  );
  const last = prevNext(at('milestones/m002/'), page('milestones/m002/'));
  assert.match(
    last,
    /<a rel="prev"[^>]*href="\.\.\/\.\.\/milestones\/m001\/"><span[^>]*>Previous<\/span>.*<span class="hidden sm:block"><\/span><\/nav>$/,
  );
  const project = entityPage(at('projects/full-site/'), page('projects/full-site/'));
  assert.match(project, /href="\.\.\/\.\.\/\?q=full\.site#ask"/);
  assert.match(project, /href="https:\/\/github.com\/korczis\/full.site">.*Open the repository/);
  const issues = cataloguePage(at('issues/'), page('issues/'));
  assert.match(
    issues,
    /x-data="filter\(\{ list: &#39;catalogue-list&#39;, text: &#39;filter&#39;, sort: &#39;sort&#39; \}\)"/,
  );
  assert.match(issues, /<option value="date">Newest first<\/option>/);
  assert.match(issues, /data-date="2026-12-12" data-order="0"/);
  assert.match(issues, /role="status" x-text="summary">2 of 2 shown</);
  const features = cataloguePage(at('features/'), page('features/'));
  assert.doesNotMatch(features, /Newest first/);
  assert.match(features, /data-date=""/);
  const missing = notFoundPage(at('404.html'));
  assert.match(missing, /<h1[^>]*>This page does not exist<\/h1>/);
  assert.match(
    missing,
    /href="\.\/"[^>]*>Back to the start|class="[^"]*" href="\.\/">Back to the start/,
  );
  assert.match(missing, /href="features\/">Every feature/);
  assert.equal(C.card.includes('rounded-base'), true);
});

test('the menu marks the current kind, and the footer links every catalogue', () => {
  const onIssue = navLinks(at('issues/i001/'), page('issues/i001/'));
  assert.match(
    onIssue,
    /href="\.\.\/\.\.\/issues\/" aria-current="page"><span>Issues<\/span><span[^>]*>2<\/span>/,
  );
  assert.match(onIssue, /href="\.\.\/\.\.\/#ask">Ask SIG/);
  assert.doesNotMatch(onIssue, /text-fg-brand" href="\.\.\/\.\.\/features\/"/);
  const onFeatures = navLinks(at('features/'), page('features/'));
  assert.match(onFeatures, /text-fg-brand" href="\.\.\/features\/" aria-current="page">Features</);
  const onLanding = navLinks(at(''), page(''));
  assert.doesNotMatch(onLanding, /aria-current/);
  const footer = footerLinks(at('issues/'));
  for (const text of [
    'Features',
    'Knowledge records',
    'Ask SIG',
    'OpenAPI',
    'Sitemap',
    'The owner&#39;s hub',
  ]) {
    assert.ok(footer.includes(`>${text}</a>`), text);
  }
  assert.match(footer, /href="\.\.\/api\/openapi.json">OpenAPI/);
});
