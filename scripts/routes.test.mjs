// Tests of scripts/routes.mjs (node --test; CI requires every line and branch of it to run): one
// route per public entity, derived from the planted data of scripts/fixtures/site.mjs, with the one
// link function refusing what does not exist, and the sitemap, robots.txt and search index from the
// same routes.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { COMMIT, siteData } from './fixtures/site.mjs';
import {
  KIND,
  KINDS,
  SITE,
  clip,
  describe,
  fileOf,
  mentions,
  ogName,
  recordSlug,
  relative,
  robots,
  searchIndex,
  site,
  sitemap,
} from './routes.mjs';

test('the helpers: clip, describe, slugs, files, cards and relative addresses', () => {
  assert.equal(clip('  a  b  '), 'a b');
  assert.equal(clip('one two three four', 12), 'one two…');
  assert.equal(clip('abcdefghijkl', 5), 'a…', 'a word longer than the room is cut');
  assert.equal(clip(undefined), '');
  assert.equal(describe('x'.repeat(60), 'never'), 'x'.repeat(60));
  assert.equal(
    describe('Short.', 'A thing of SIG, said at length so that it is long enough.'),
    'Short. A thing of SIG, said at length so that it is long enough.',
  );
  assert.equal(
    describe('', 'Only what it is, long enough to stand alone as a description.'),
    'Only what it is, long enough to stand alone as a description.',
  );
  assert.equal(recordSlug('.ai/repo/ci/README.md'), 'ci-readme');
  assert.equal(recordSlug('.ai/repo/project/issues/I001.yaml'), 'project-issues-i001');
  assert.equal(fileOf(''), 'index.html');
  assert.equal(fileOf('issues/i017/'), 'issues/i017/index.html');
  assert.equal(fileOf('404.html'), '404.html');
  assert.deepEqual(['', 'features/', 'issues/i017/', '404.html'].map(ogName), [
    'index',
    'features',
    'issues-i017',
    '404',
  ]);
  assert.equal(relative('', ''), './');
  assert.equal(relative('', '#ask'), './#ask');
  assert.equal(relative('issues/i017/', ''), '../../');
  assert.equal(relative('issues/i017/', 'features/x/#top'), '../../features/x/#top');
  assert.equal(relative('features/', 'features/x/'), '../features/x/');
  assert.equal(relative('404.html', 'features/'), 'features/');
  assert.deepEqual(
    KINDS.map((k) => k.dir),
    ['features', 'intents', 'decisions', 'milestones', 'issues', 'records', 'projects'],
  );
  assert.equal(KIND.adr.schema, 'TechArticle');
});

test("mentions link the plan's ids that exist and leave the rest as text", () => {
  const has = (k) => ['issue:I001', 'milestone:M001', 'adr:adr-0001'].includes(k);
  assert.deepEqual(mentions('I001 needs M001 and ADR 0001; I777 and ADR 0009 do not exist.', has), [
    { key: 'issue:I001', text: 'I001' },
    { text: ' needs ' },
    { key: 'milestone:M001', text: 'M001' },
    { text: ' and ' },
    { key: 'adr:adr-0001', text: 'ADR 0001' },
    { text: '; I777 and ADR 0009 do not exist.' },
  ]);
  assert.deepEqual(mentions('ends with I001', has), [
    { text: 'ends with ' },
    { key: 'issue:I001', text: 'I001' },
  ]);
});

test('every public entity has one route, and a record that is another entity is that page', () => {
  const s = site(siteData());
  assert.equal(s.commit, COMMIT);
  const routes = s.pages.map((p) => p.route);
  assert.deepEqual(routes, [
    '',
    'features/',
    'features/whole/',
    'features/owed/',
    'intents/',
    'intents/alpha-beta/',
    'decisions/',
    'decisions/adr-0001/',
    'decisions/adr-0002/',
    'milestones/',
    'milestones/m001/',
    'milestones/m002/',
    'issues/',
    'issues/i001/',
    'issues/i002/',
    'records/',
    'records/rules-project-alpha-v1/',
    'records/workflows-plan/',
    'records/workflows-readme/',
    'records/x-readme/',
    'records/y-readme/',
    'projects/',
    'projects/full-site/',
    'projects/bare/',
    '404.html',
  ]);
  // The feature record is the feature's page; no second page renders the same file.
  assert.equal(s.pageOfSource('.ai/repo/features/whole.md').key, 'feature:whole');
  assert.equal(s.pageOfSource('.ai/repo/nothing.md'), null);
  // Every title and description is its own; a repeated one says where it comes from.
  const titles = s.pages.map((p) => p.title);
  assert.equal(new Set(titles).size, titles.length);
  assert.ok(titles.includes('Use cases (x/README.md)'));
  const descriptions = s.pages.map((p) => p.description);
  assert.equal(new Set(descriptions).size, descriptions.length);
  for (const d of descriptions) assert.ok(d.length >= 50 && d.length <= 170, d);
  // Breadcrumbs, previous and next follow each kind's order: milestones by their order.
  const m1 = s.entities.get('milestone:M001');
  assert.deepEqual(m1.crumbs, [
    ['', 'Home'],
    ['milestones/', 'Milestones'],
  ]);
  assert.equal(m1.prev, null);
  assert.equal(m1.next, 'milestone:M002');
  assert.equal(
    s.entities.get('feature:whole').next,
    'feature:owed',
    'features keep their weight order',
  );
  assert.equal(
    s.entities.get('project:full.site').next,
    'project:bare',
    'projects keep their order',
  );
});

test('each kind is composed of its facts and sections, every mention a link or plain code', () => {
  const s = site(siteData());
  const e = (key) => s.entities.get(key);
  const whole = e('feature:whole');
  assert.equal(whole.surfaces, '2 of 3');
  assert.deepEqual(
    whole.sections.map((x) => x.component),
    ['lead', 'surfaces', 'prose', 'entities', 'list'],
  );
  assert.deepEqual(whole.sections[3].keys, ['feature:owed']);
  assert.deepEqual(whole.sections[4].items, [
    { key: 'adr:adr-0001' },
    { code: 'adr-9999' },
    { key: 'record:rules-project-alpha-v1' },
    { code: 'project.missing' },
  ]);
  assert.deepEqual(
    e('feature:owed').sections.map((x) => x.component),
    ['lead', 'surfaces', 'entities', 'list'],
  );
  const intent = e('intent:alpha.beta');
  assert.deepEqual(intent.sections[1].steps, [
    { id: 'first', requires: [] },
    { id: 'second', requires: ['first'] },
  ]);
  assert.deepEqual(intent.facts[0].value, [{ code: 'public' }]);
  const m1 = e('milestone:M001');
  assert.deepEqual(
    m1.facts.map((f) => f.value[0]),
    [
      { badge: 'open', tone: 'gray' },
      { text: '1' },
      { badge: 'p1', tone: 'gray' },
      { text: 'none' },
      { text: '2026-12-10' },
    ],
  );
  assert.deepEqual(m1.sections.at(-1).keys, ['issue:I001']);
  const m2 = e('milestone:M002');
  assert.equal(m2.sections[0].component, 'list', 'no outcome, no lead');
  assert.deepEqual(m2.facts[2].value, [{ text: 'not stated' }]);
  assert.deepEqual(m2.facts[3].value, [{ key: 'milestone:M001' }]);
  const i1 = e('issue:I001');
  assert.deepEqual(i1.sections[0], { component: 'lead', text: i1.plan.objective });
  assert.deepEqual(i1.sections.at(-1).keys, ['issue:I002'], 'the issues that depend on it');
  assert.deepEqual(i1.badges, [
    { badge: 'done 2026-12-14', tone: 'success' },
    { badge: 'p1', tone: 'gray' },
  ]);
  assert.deepEqual(i1.sections.at(-2), {
    component: 'list',
    title: 'Evidence',
    items: [
      [
        { text: 'acceptance: the suite passed' },
        { text: ' (' },
        { url: 'https://github.com/korczis/sig/actions/runs/1', text: 'the run' },
        { text: ')' },
        { text: ' at ' },
        { code: '789dff3' },
      ],
    ],
  });
  const i2 = e('issue:I002');
  assert.deepEqual(i2.facts[0].value, [{ badge: 'started', tone: 'warning' }]);
  assert.deepEqual(i2.facts[2].value, [{ text: 'not stated' }]);
  assert.deepEqual(i2.facts[4].value, [{ key: 'issue:I001' }]);
  assert.deepEqual(i2.facts[5].value, [{ text: 'none' }], 'no scope');
  assert.deepEqual(
    i2.sections.at(-2).items,
    [[{ text: 'acceptance: a local run' }]],
    'no https run',
  );
  assert.deepEqual(i2.sections[0], { component: 'list', title: 'Why', items: [[]] });
  const adr1 = e('adr:adr-0001');
  assert.deepEqual(adr1.facts[0].value, [{ badge: 'accepted', tone: 'brand' }]);
  assert.equal(adr1.date, '2026-12-10');
  assert.deepEqual(adr1.sections.at(-1).keys, ['feature:whole']);
  const adr2 = e('adr:adr-0002');
  assert.deepEqual(
    adr2.facts.slice(0, 2).map((f) => f.value),
    [[{ text: 'not stated' }], [{ text: 'not stated' }]],
  );
  const rule = e('record:rules-project-alpha-v1');
  assert.deepEqual(rule.sections[0], {
    component: 'lead',
    text: 'The planted rule says what it requires.',
  });
  assert.deepEqual(rule.facts[1].value, [{ badge: 'blocking', tone: 'gray' }]);
  assert.equal(e('record:x-readme').sections[0].component, 'prose');
  const full = e('project:full.site');
  assert.deepEqual(
    full.facts.map((f) => f.value[0].text),
    [
      'github.com/korczis/full.site',
      'korczis.github.io/full.site/',
      'Rust',
      undefined,
      '2026-12-13',
    ],
  );
  const bare = e('project:bare');
  assert.deepEqual(
    bare.facts.slice(1, 4).map((f) => f.value),
    [[{ text: 'none' }], [{ text: 'not stated' }], [{ text: 'none' }]],
  );
  assert.equal(bare.sections[0].text, 'No description on GitHub.');
  assert.deepEqual(bare.badges, []);
});

test('the one link function writes every address and refuses what does not exist', () => {
  const s = site(siteData());
  assert.equal(s.link('issues/i001/', 'milestone:M001'), '../../milestones/m001/');
  assert.equal(s.link('', 'features/'), 'features/');
  assert.equal(s.link('features/whole/', '#ask'), '../../#ask');
  assert.equal(s.link('', 'https://example.com/x'), 'https://example.com/x');
  assert.throws(() => s.link('', 'issue:I404'), /no entity issue:I404/);
  assert.throws(() => s.link('', 'nowhere/'), /no route 'nowhere\/'/);
});

test('a broken derivation is refused: a twice-derived entity, a shared route, a stale relation', () => {
  const twice = siteData();
  twice.projects.projects.push(structuredClone(twice.projects.projects[1]));
  assert.throws(() => site(twice), /project:bare is derived twice/);
  const clash = siteData();
  clash.projects.projects[1].name = 'full-site';
  assert.throws(() => site(clash), /two pages share the route projects\/full-site\//);
  const stale = siteData();
  stale.features.features[1].related = ['gone'];
  assert.throws(() => site(stale), /related 'gone' is no feature/);
  // Without intents or fronts the site still derives.
  const bare = siteData();
  delete bare.intents;
  delete bare.fronts;
  assert.equal(site(bare).entities.has('intent:alpha.beta'), false);
});

test('the search index, sitemap.xml and robots.txt come from the same routes', () => {
  const s = site(siteData());
  const index = searchIndex(s);
  assert.equal(index.length, s.pages.length - 1, 'every page but the 404');
  assert.deepEqual(index[0], {
    path: '',
    kind: 'Page',
    title: s.landing.title,
    description: s.landing.description,
    text: `Home ${s.landing.description}`,
  });
  assert.equal(index.find((p) => p.path === 'issues/').kind, 'Page');
  const issue = index.find((p) => p.path === 'issues/i001/');
  assert.equal(issue.kind, 'Issue');
  assert.equal(issue.source, '.ai/repo/project/issues/I001.yaml');
  assert.match(issue.text, /^I001 The first issue/);
  assert.equal(
    'source' in index.find((p) => p.path === 'projects/bare/'),
    false,
    'a URL is no source',
  );
  const xml = sitemap(s);
  assert.match(xml, /^<\?xml version="1.0" encoding="UTF-8"\?>\n<urlset /);
  assert.ok(xml.includes(`<url><loc>${SITE}</loc></url>`));
  assert.ok(xml.includes(`<url><loc>${SITE}issues/i001/</loc><lastmod>2026-12-12</lastmod></url>`));
  assert.doesNotMatch(xml, /404/);
  assert.equal((xml.match(/<url>/g) ?? []).length, index.length);
  assert.equal(robots(), `User-agent: *\nAllow: /\n\nSitemap: ${SITE}sitemap.xml\n`);
});
