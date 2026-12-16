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
  ciIndex,
  clip,
  describe,
  fileOf,
  inSentence,
  mentions,
  names,
  ogName,
  recordSlug,
  relative,
  robots,
  searchIndex,
  site,
  sitemap,
} from './routes.mjs';

test('inSentence: a label in lower case but its acronyms (I038)', () => {
  assert.equal(inSentence('CI gates'), 'CI gates');
  assert.equal(inSentence('Knowledge records'), 'knowledge records');
  assert.equal(inSentence('The MCP tools, API (v2) and I/O'), 'the MCP tools, API (v2) and I/O');
  assert.equal(inSentence('A'), 'a', 'one capital is a word, not an acronym');
});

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
    [
      'features',
      'intents',
      'decisions',
      'milestones',
      'issues',
      'rules',
      'gates',
      'workflows',
      'jobs',
      'records',
      'projects',
    ],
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
  // A project rule's id is a mention too, ending before a sentence's full stop.
  const rules = (k) => k === 'rule:project.alpha';
  assert.deepEqual(mentions('Rule project.alpha. Not project.gone.', rules), [
    { text: 'Rule ' },
    { key: 'rule:project.alpha', text: 'project.alpha' },
    { text: '. Not project.gone.' },
  ]);
  assert.equal(names('see project.alpha.', 'project.alpha'), true);
  assert.equal(names('see project.alphabet', 'project.alpha'), false);
  assert.equal(names('x.project.alpha', 'project.alpha'), false);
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
    'rules/',
    'rules/project-alpha/',
    'rules/project-beta/',
    'gates/',
    'gates/checks/',
    'gates/checks-self-test/',
    'gates/lonely/',
    'gates/shipped/',
    'workflows/',
    'workflows/ci/',
    'workflows/pages/',
    'jobs/',
    'jobs/ci-build/',
    'jobs/ci-hosted/',
    'jobs/pages-ci/',
    'jobs/pages-deploy/',
    'jobs/pages-other/',
    'records/',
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
  // A catalogue's lead names its kind in a sentence, acronyms kept (issue I038: "22 ci gates").
  assert.match(s.pages.find((p) => p.route === 'gates/').description, /^\d+ CI gates of SIG\. /);
  assert.match(s.pages.find((p) => p.route === 'issues/').description, /^\d+ issues of SIG\. /);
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
    { key: 'rule:project.alpha' },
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
  const rule = e('rule:project.alpha');
  assert.deepEqual(rule.sections[0], {
    component: 'lead',
    text: 'The planted rule says what it requires.',
  });
  assert.deepEqual(rule.facts[1].value, [{ badge: 'blocking', tone: 'brand' }]);
  assert.equal(e('record:x-readme').sections[0].component, 'prose');
  // A record with a class and a statement, and no summary of its own.
  const classed = siteData();
  classed.knowledge.records.find((r) => r.path === '.ai/repo/workflows/plan.md').summary = '';
  classed.fronts['.ai/repo/workflows/plan.md'] = { class: 'guide', statement: 'Plan first.' };
  const plan = site(classed).entities.get('record:workflows-plan');
  assert.deepEqual(plan.badges[1], { badge: 'guide', tone: 'gray' });
  assert.deepEqual(plan.facts[1], { label: 'Class', value: [{ badge: 'guide', tone: 'gray' }] });
  assert.deepEqual(plan.sections[0], { component: 'lead', text: 'Plan first.' });
  assert.match(plan.description, /^Taking work from the plan\. A document record/);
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

test('a rule is its statement, its class, its validator, its dependencies and its gates', () => {
  const s = site(siteData());
  const e = (key) => s.entities.get(key);
  const alpha = e('rule:project.alpha');
  assert.equal(alpha.route, 'rules/project-alpha/');
  assert.deepEqual(
    alpha.facts.map((f) => f.value[0]),
    [
      { code: 'project.alpha@1' },
      { badge: 'blocking', tone: 'brand' },
      { text: 'not stated' },
      { text: 'none: its gates and its reviewers enforce it' },
      { text: 'none' },
      alpha.facts[5].value[0],
    ],
  );
  const keys = (x, title) => x.sections.find((sec) => sec.title === title).keys;
  assert.deepEqual(keys(alpha, 'Gates that enforce it'), ['gate:checks']);
  assert.deepEqual(keys(alpha, 'Rules that depend on it'), ['rule:project.beta']);
  assert.deepEqual(keys(alpha, 'Features that rest on it'), ['feature:whole']);
  const beta = e('rule:project.beta');
  assert.equal(beta.sections[0].component, 'entities', 'no statement, no lead');
  assert.deepEqual(beta.facts[0].value, [{ code: 'project.beta' }]);
  assert.deepEqual(beta.facts[3].value, [{ code: 'beta.check' }]);
  assert.deepEqual(beta.facts[4].value, [{ key: 'rule:project.alpha' }, { code: 'fleet.other' }]);
  assert.deepEqual(beta.badges, [{ badge: 'active', tone: 'gray' }]);
  // The gate `checks` is named by beta's text: it enforces beta as well.
  assert.deepEqual(keys(beta, 'Gates that enforce it'), ['gate:checks']);
  // A validator block that names no validator says the block is there.
  const bare = siteData();
  bare.fronts['.ai/repo/rules/project/beta.md']['x-majordomus'] = { other: 1 };
  assert.deepEqual(site(bare).entities.get('rule:project.beta').facts[3].value, [
    { code: 'x-majordomus' },
  ]);
});

test('a gate is what must hold, its command, its job, its self-test and its rules', () => {
  const data = siteData();
  // A feature whose existence cell cites the gate's line is a feature the gate holds.
  data.features.features[0].cells.tested = {
    state: 'ok',
    evidence: '.ai/repo/ci/gates.yaml:6 (gate checks runs e2e/x.spec.ts:1)',
  };
  const s = site(data);
  const e = (key) => s.entities.get(key);
  const keys = (x, title) => x.sections.find((sec) => sec.title === title).keys;
  const checks = e('gate:checks');
  assert.equal(checks.title, 'The checks gate');
  assert.equal(checks.source, '.ai/repo/ci/gates.yaml#L6');
  assert.deepEqual(checks.badges, [{ badge: 'job: build', tone: 'brand' }]);
  assert.deepEqual(
    checks.facts.map((f) => f.label),
    ['Runs in', 'Command', 'Its self-test', 'Selected by', 'Record'],
  );
  assert.deepEqual(checks.facts[0].value, [{ key: 'job:ci.build' }]);
  assert.deepEqual(checks.facts[2].value, [{ key: 'gate:checks-self-test' }]);
  assert.equal(checks.sections[0].text, 'What must hold: everything planted holds');
  assert.deepEqual(checks.sections[1].items[0][1], {
    key: 'rule:project.alpha',
    text: 'project.alpha',
  });
  assert.deepEqual(keys(checks, 'Rules it enforces'), [
    'rule:project.alpha',
    'rule:project.beta',
  ]);
  assert.deepEqual(keys(checks, 'Features it holds on every surface'), ['feature:whole']);
  const test = e('gate:checks-self-test');
  assert.deepEqual(test.facts[2], { label: 'Tests the gate', value: [{ key: 'gate:checks' }] });
  assert.equal(test.sections[1].component, 'entities', 'no comment, no why');
  const lonely = e('gate:lonely');
  assert.deepEqual(lonely.facts[0].value, [{ code: 'nowhere' }]);
  // Backticks mark code; an odd one out marks nothing.
  assert.deepEqual(lonely.sections[0].nodes.slice(1), [
    { code: 'project.gone' },
    { text: ')' },
  ]);
  assert.deepEqual(e('gate:shipped').sections[0].nodes, [
    { text: 'What must hold: the build is served, a lone ` aside' },
  ]);
  const shipped = e('gate:shipped');
  assert.deepEqual(shipped.badges, [
    { badge: 'at finish', tone: 'brand' },
    { badge: 'network', tone: 'gray' },
  ]);
  assert.deepEqual(shipped.facts[0].value, [{ code: 'majordomus finish --outcome completed' }]);
  assert.deepEqual(shipped.facts[2].value, [{ text: 'none' }], 'selected by no class');
  assert.deepEqual(shipped.facts[3], { label: 'Network', value: [{ text: 'reads production' }] });
  // A self-test of no gate tests nothing; without a pull-request workflow a gate names its job.
  const odd = siteData();
  odd.ci.gates.push({ ...odd.ci.gates[2], id: 'orphan-self-test', job: null, line: 30 });
  odd.ci.workflows[0].triggers = [];
  const o = site(odd).entities;
  assert.deepEqual(o.get('gate:orphan-self-test').facts[0].value, [{ code: 'null' }]);
  assert.equal(o.get('gate:orphan-self-test').facts[2].label, 'Selected by');
  assert.deepEqual(o.get('gate:checks').facts[0].value, [{ code: 'build' }]);
  assert.deepEqual(keys(o.get('job:ci.build'), 'Gates it runs'), []);
});

test('a workflow is its triggers and its jobs; a job is where it runs, why, and its gates', () => {
  const s = site(siteData());
  const e = (key) => s.entities.get(key);
  const keys = (x, title) => x.sections.find((sec) => sec.title === title).keys;
  const items = (x, title) => x.sections.find((sec) => sec.title === title).items;
  const ci = e('workflow:ci');
  assert.equal(ci.title, 'The CI workflow');
  assert.equal(ci.short, 'ci.yml');
  assert.deepEqual(ci.facts[3].value, [{ key: 'job:pages.ci' }], 'called by the pages job');
  assert.equal(ci.sections[0].component, 'lead');
  assert.deepEqual(ci.sections[0].nodes[1], { key: 'adr:adr-0001', text: 'ADR 0001' });
  assert.deepEqual(items(ci, 'Its jobs, in the order their needs give'), [
    [{ key: 'job:ci.build', text: 'Build' }, { text: ' runs first' }],
    [
      { key: 'job:ci.hosted', text: 'hosted' },
      { text: ' runs after ' },
      { key: 'job:ci.build', text: 'Build' },
    ],
  ]);
  assert.deepEqual(keys(ci, 'Its jobs'), ['job:ci.build', 'job:ci.hosted']);
  const pages = e('workflow:pages');
  assert.equal(pages.sections[0].title, 'What starts it', 'no comment, no lead');
  assert.deepEqual(pages.sections[0].items, [
    [{ code: 'push' }, { text: ': ' }, { code: 'branches: [main]' }],
    [{ code: 'workflow_call' }, { text: ': ' }, { code: 'inputs: sha, base_url' }],
  ]);
  assert.equal(pages.sections.some((x) => x.title === 'Where its jobs run'), false);
  assert.deepEqual(items(pages, 'Its jobs, in the order their needs give')[2], [
    { key: 'job:pages.other', text: 'other' },
    { text: ' runs after ' },
    { key: 'job:pages.ci', text: 'CI' },
    { text: ' and ' },
    { key: 'job:pages.deploy', text: 'Deploy' },
  ]);
  assert.deepEqual(pages.facts[3].value, [{ text: 'none' }]);
  const build = e('job:ci.build');
  assert.equal(build.route, 'jobs/ci-build/');
  assert.equal(build.title, 'Build: the build job of ci.yml');
  assert.deepEqual(build.badges, [
    { badge: 'self-hosted', tone: 'brand' },
    { badge: '30 min', tone: 'gray' },
  ]);
  assert.deepEqual(build.facts[2].value, [
    { badge: 'self-hosted', tone: 'brand' },
    { code: 'SIG_RUNNER' },
    { code: 'X64' },
  ]);
  assert.deepEqual(build.facts[3].value, [{ text: '30 minutes' }]);
  assert.deepEqual(items(build, 'Why it runs there'), [
    [{ text: 'The self-hosted runner, asking for X64.' }],
  ]);
  assert.deepEqual(items(build, 'Why its timeout'), [[{ text: 'Long, for a slow host.' }]]);
  assert.deepEqual(keys(build, 'Gates it runs'), ['gate:checks', 'gate:checks-self-test']);
  assert.deepEqual(keys(build, 'Jobs that need it'), ['job:ci.hosted']);
  assert.equal(items(build, 'Its steps').length, 5);
  const hosted = e('job:ci.hosted');
  assert.deepEqual(hosted.facts[3].value, [{ text: "GitHub's default, 360 minutes" }]);
  assert.equal(hosted.sections[0].title, 'Where it runs', 'no comment, no lead');
  assert.deepEqual(hosted.badges, [{ badge: 'hosted', tone: 'brand' }]);
  const call = e('job:pages.ci');
  assert.deepEqual(call.facts[2].value, [{ text: 'where the jobs of the workflow it calls run' }]);
  assert.deepEqual(call.facts[4], { label: 'Calls', value: [{ key: 'workflow:ci' }] });
  assert.deepEqual(call.badges, [{ badge: 'calls a workflow', tone: 'brand' }]);
  assert.deepEqual(keys(call, 'Gates it runs'), [], 'only the pull-request workflow runs gates');
  assert.deepEqual(keys(call, 'The jobs it runs'), ['job:ci.build', 'job:ci.hosted']);
  assert.deepEqual(items(e('job:pages.other'), 'The workflow it calls'), [
    [{ code: 'someone/else/.github/workflows/x.yml@v1' }],
  ]);
  assert.deepEqual(e('job:pages.other').facts[4].value, [
    { code: 'someone/else/.github/workflows/x.yml@v1' },
  ]);
});

test('api/ci.json: every gate, rule, workflow and job with its page and its relations', () => {
  const s = site(siteData());
  const doc = ciIndex(s);
  assert.equal(doc.schema, 'sig/ci/v1');
  assert.equal(doc.commit, COMMIT);
  assert.deepEqual(doc.gates[0], {
    id: 'checks',
    job: 'build',
    runs: 'bash scripts/checks.sh',
    summary: 'everything planted holds',
    at_finish: false,
    network: false,
    note: 'Rule project.alpha: the checks hold, as the comment above the gate says.',
    classes: ['everything'],
    rules: ['project.alpha', 'project.beta'],
    page: `${SITE}gates/checks/`,
  });
  assert.deepEqual(doc.rules, [
    {
      id: 'project.alpha',
      version: '1',
      title: 'Alpha rule',
      class: 'blocking',
      statement: 'The planted rule says what it requires.',
      depends_on: [],
      gates: ['checks'],
      page: `${SITE}rules/project-alpha/`,
    },
    {
      id: 'project.beta',
      version: null,
      title: 'Beta rule',
      class: null,
      statement: null,
      depends_on: ['project.alpha@1', 'fleet.other@2'],
      gates: ['checks'],
      page: `${SITE}rules/project-beta/`,
    },
  ]);
  const [ci, pages] = doc.workflows;
  assert.equal(ci.runs_on, 'Every job runs where runs-on routes it (ADR 0001).');
  assert.equal(ci.page, `${SITE}workflows/ci/`);
  assert.equal('jobs_note' in ci, false);
  assert.deepEqual(Object.keys(ci.jobs[0]), [
    'id',
    'name',
    'about',
    'needs',
    'runs_on',
    'timeout_minutes',
    'uses',
    'steps',
    'runner',
    'page',
  ]);
  assert.equal(pages.jobs[0].page, `${SITE}jobs/pages-ci/`);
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
  delete bare.ci;
  assert.equal(site(bare).entities.has('intent:alpha.beta'), false);
  assert.equal(site(bare).entities.has('gate:checks'), false);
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
