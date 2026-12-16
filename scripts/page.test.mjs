// Tests of scripts/page.mjs (node --test; CI requires every line and branch of it to run): the
// site is built from a planted repository and its api/ files (scripts/fixtures/site.mjs) with the
// real templates site/layout.html and site/landing.html, so a placeholder the templates and
// page.mjs disagree on fails here; every page, card and derived file is written.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { COMMIT, ROOT, plant, siteData } from './fixtures/site.mjs';
import {
  build,
  cellNote,
  context,
  data,
  faq,
  featureTags,
  fill,
  href,
  https,
  landingValues,
  llms,
  main,
  projectsCarried,
  render,
  words,
} from './page.mjs';
import { site } from './routes.mjs';

const d = siteData();
const s = site(d);
const page = (route) => s.pages.find((p) => p.route === route);

function sink() {
  const out = {
    text: '',
    write: (t) => {
      out.text += t;
    },
  };
  return out;
}

test('https and href keep every other scheme off the page', () => {
  assert.equal(https('https://a.example/?x=1&y=2'), 'https://a.example/?x=1&y=2');
  assert.equal(href('https://a.example/?x=1&y=2'), 'https://a.example/?x=1&amp;y=2');
  for (const bad of ['javascript:alert(1)', 'http://a.example/', 'https://a b', undefined]) {
    assert.throws(() => https(bad), /is not an https address/);
  }
});

test('cellNote, featureTags and the questions say what the data holds', () => {
  assert.equal(cellNote({ state: 'ok', evidence: 'f:1' }), 'evidence: f:1');
  assert.equal(cellNote({ state: 'n/a', reason: 'r' }), 'not applicable: r');
  assert.equal(cellNote({ state: 'gap', issue: 'I001' }), 'owed by I001');
  assert.equal(cellNote({ state: 'gap', issue: null }), 'owed, no issue yet');
  const [whole, owed] = d.features.features;
  assert.deepEqual(featureTags(whole, d.features.columns), ['complete']);
  assert.deepEqual(featureTags(owed, d.features.columns), [
    'gap',
    'gap-tested',
    'gap-mcp',
    'gap-api',
  ]);
  const questions = faq(d);
  assert.equal(questions.length, 6);
  assert.match(questions[4].a, /registers 2 read-only WebMCP tools \(`find`, `none`\)/);
  assert.match(questions[4].a, /`sig mcp` serves 2 tools over stdio \(`look_up`, `list_all`\)/);
  assert.deepEqual(
    [[], ['a'], ['a', 'b'], ['a', 'b', 'c']].map(words),
    ['', 'a', 'a and b', 'a, b and c'],
  );
});

test('data reads the api/ files, the intents and the fronts that exist', () => {
  const { root, dir } = plant();
  const read = data(dir, root);
  assert.equal(read.knowledge.commit, COMMIT);
  assert.deepEqual(
    read.intents.map((i) => [i.file, i.data.kind]),
    [['share/intents/alpha.beta.yaml', 'alpha.beta']],
  );
  assert.equal(read.fronts['.ai/repo/adrs/0001-a.md'].status, 'accepted');
  // The CI model: the gates and the workflows of the planted root, not its README.
  assert.deepEqual(
    read.ci.gates.map((g) => g.id),
    ['checks', 'checks-self-test', 'lonely', 'shipped'],
  );
  assert.deepEqual(
    read.ci.workflows.map((w) => w.file),
    ['.github/workflows/ci.yml', '.github/workflows/pages.yml'],
  );
  assert.equal(
    '.ai/repo/adrs/0002-b.md' in read.fronts,
    false,
    'a file the tree lacks has no front',
  );
  assert.equal(
    '.ai/repo/project/issues/I001.yaml' in read.fronts,
    false,
    'YAML has no front matter',
  );
});

test("the context resolves a record's links: its page, the file on GitHub, or nothing", () => {
  const ctx = context(s, page('records/workflows-readme/'), d);
  assert.equal(ctx.root, '../../');
  assert.equal(context(s, page(''), d).root, '');
  assert.equal(ctx.counts.issue, 2);
  const base = '.ai/repo/workflows/README.md';
  assert.equal(ctx.resolve('#top', base), '#top');
  assert.equal(ctx.resolve('https://example.com/', base), 'https://example.com/');
  assert.equal(ctx.resolve('mailto:someone', base), null);
  assert.equal(ctx.resolve('http://example.com/', base), null);
  assert.equal(ctx.resolve('../../../../outside', base), null);
  assert.equal(ctx.resolve('plan.md', base), '../../records/workflows-plan/');
  assert.equal(ctx.resolve('plan.md#start', base), '../../records/workflows-plan/#start');
  assert.equal(
    ctx.resolve('../policy.yaml', base),
    `https://github.com/korczis/sig/blob/${COMMIT}/.ai/repo/policy.yaml`,
  );
  assert.equal(
    ctx.resolve('../policy.yaml#k', base),
    `https://github.com/korczis/sig/blob/${COMMIT}/.ai/repo/policy.yaml#k`,
  );
});

test("the landing's values: every card, bar, option, row and question from the data", () => {
  const v = landingValues(d, s, context(s, page(''), d));
  assert.deepEqual(
    [v.record_count, v.feature_count, v.page_count, v.surface_count, v.gap_count],
    ['13', '2', String(s.pages.length - 1), '3', '3'],
  );
  // A feature card's headline links the decision and the issue it names.
  assert.match(
    v.features,
    /owed as <a class="[^"]*" href="issues\/i001\/">I001<\/a> decides \(<a [^>]*>ADR 0001<\/a>\)<\/p>/,
  );
  assert.equal(v.matrix_height, String(2 * 32 + 110));
  assert.match(v.surface_bars, /tested<\/span><span class="text-body">1 of 2<\/span>.*width: 50%/s);
  assert.match(v.features, /<li id="feature-whole" class="scroll-mt-24[^"]*" data-text="whole /);
  assert.match(v.features, /data-tags="gap gap-tested gap-mcp gap-api"/);
  assert.match(v.features, /href="features\/whole\/">Whole &lt;b&gt;<\/a>/);
  assert.match(v.features, /title="owed by I001">tested: gap</);
  assert.match(v.feature_options, /<option value="gap-api">A gap on api<\/option>$/);
  assert.equal(v.features_page, 'features/');
  assert.equal(v.decisions_page, 'decisions/');
  assert.match(v.kinds, /href="issues\/".*>Issues<\/span><span[^>]*>2<\/span>/s);
  assert.match(v.projects, /data-tags="supervised pages"/);
  assert.match(v.projects, /href="projects\/full-site\/">full.site<\/a>/);
  assert.match(v.projects, /aria-label="full.site site">Site</);
  assert.match(v.projects, /#a #b/);
  assert.match(v.projects, /<li data-tags=""><article/);
  assert.doesNotMatch(v.projects, /data-text/, 'a project card shows every word it matches');
  assert.doesNotMatch(v.features, / title="evidence:/, 'only a gap carries its note');
  assert.match(v.projects, /No description on GitHub\./);
  assert.match(v.tools, /<td class="px-4 py-3 font-mono">q, n<\/td>/);
  assert.match(v.tools, /<td class="px-4 py-3 font-mono">none<\/td>/);
  assert.match(v.api_files, /href="api\/health.json">api\/health.json<\/a>/);
  assert.equal(v.mcp_count, '2');
  assert.equal(
    v.mcp_list,
    '<code class="font-mono text-heading">look_up</code> and ' +
      '<code class="font-mono text-heading">list_all</code>',
  );
  assert.match(v.mcp_tools, /data-mcp-tool="look_up"><th scope="row"[^>]*>look_up<\/th>/);
  assert.match(v.mcp_tools, /Look a &quot;term&quot; up<\/span>/);
  assert.match(v.mcp_tools, /<code[^>]*>code<\/code>/, 'a description is inline Markdown');
  assert.match(v.mcp_tools, /font-mono">term \(required\), audience<\/td>/);
  assert.match(v.mcp_tools, /data-mcp-tool="list_all">.*font-mono">none<\/td>/s);
  assert.equal(v.mcp_source, d.mcp.source);
  assert.match(v.mcp_source, /^https:\/\/github\.com\/korczis\/sig\/blob\/c{40}\/crates\//);
  assert.match(v.faq, /aria-expanded="true".*aria-expanded="false"/s);
  assert.match(v.faq, /<div id="faq-body-1" class="hidden"/);
  const javascript = { ...d.projects.projects[1], url: 'javascript:alert(1)' };
  const bad = { ...d, projects: { ...d.projects, projects: [javascript] } };
  assert.throws(() => landingValues(bad, s, context(s, page(''), d)), /is not an https address/);
});

test('the landing dates the related projects to their read and names a carried copy', () => {
  const v = landingValues(d, s, context(s, page(''), d));
  assert.equal(v.projects_fetched, '2026-12-14');
  assert.equal(v.projects_carried, '', 'a build that read GitHub itself says nothing more');
  const fallback = {
    from: 'https://korczis.github.io/sig/api/projects.json',
    reason: 'https://api.github.com/users/korczis/repos answered HTTP 403',
    at: '2026-12-16T17:40:00.000Z',
  };
  const carried = { ...d, projects: { ...d.projects, fallback } };
  const c = landingValues(carried, s, context(s, page(''), carried));
  assert.equal(c.projects_fetched, '2026-12-14', 'the date of the read, never of this build');
  assert.equal(
    c.projects_carried,
    ' (carried on 2026-12-16 from <a class="font-medium text-fg-brand underline-offset-2 ' +
      'hover:underline" href="https://korczis.github.io/sig/api/projects.json">the deployed ' +
      'page</a>, because the GitHub API refused that build)',
  );
  assert.equal(projectsCarried(undefined), '');
  assert.throws(() => projectsCarried({ ...fallback, from: 'javascript:x' }), /https/);
});

test('fill refuses a placeholder that is unknown or unused, and fills in one pass', () => {
  assert.equal(fill('<p>{{a}} {{b}} {{a}}</p>', { a: '1', b: '{{b}}' }), '<p>1 {{b}} 1</p>');
  assert.throws(() => fill('{{a}} {{c}}', { a: '1' }, 't.html'), /t.html names \{\{c\}\}, unknown/);
  assert.throws(() => fill('{{a}}', { a: '1', b: '2' }), /template: \{\{b\}\} is never used/);
});

test('render puts every kind of page into the one shell', () => {
  const templates = {
    layout: readFileSync(join(ROOT, 'site', 'layout.html'), 'utf8'),
    landing: readFileSync(join(ROOT, 'site', 'landing.html'), 'utf8'),
  };
  const landing = render(page(''), s, d, templates);
  assert.doesNotMatch(landing, /echarts.min.js/, 'ECharts loads only when the matrix is seen');
  assert.match(landing, /<script type="module" src="assets\/landing.js"><\/script>/);
  assert.match(landing, /"FAQPage"/);
  assert.match(landing, /<link rel="stylesheet" href="assets\/site.css" \/>/);
  const issue = render(page('issues/i001/'), s, d, templates);
  assert.match(issue, /<link rel="stylesheet" href="\.\.\/\.\.\/assets\/site.css" \/>/);
  assert.doesNotMatch(issue, /echarts/);
  assert.match(render(page('issues/'), s, d, templates), /id="catalogue-list"/);
  const missing = render(page('404.html'), s, d, templates);
  assert.match(missing, /<script>\(function \(\) \{ var b = document.createElement\('base'\)/);
  assert.match(missing, /noindex, follow/);
});

test('llms.txt names the API, the tools and every page at its canonical address', () => {
  const text = llms(d, s);
  assert.match(text, /^# SIG\n\n> SIG is the owner's private receptionist/);
  assert.ok(text.includes(`built from commit ${COMMIT} of https://github.com/korczis/sig`));
  assert.ok(
    text.includes('- [api/health.json](https://korczis.github.io/sig/api/health.json): The commit'),
  );
  assert.match(text, /- find\(q, n\): Find\. Finds/);
  assert.match(text, /- none\(\): None\. Takes nothing/);
  assert.ok(text.includes('## MCP tools of sig mcp\n\nOn the owner'));
  assert.match(text, /- look_up\(term, audience\): Look a "term" up\. Finds a/);
  assert.match(text, /- list_all\(\): List all\. Lists everything\./);
  assert.ok(text.includes('## Issues\n\nThe plan in work'));
  assert.ok(text.includes('- [The first issue](https://korczis.github.io/sig/issues/i001/): '));
  assert.ok(text.includes("- [The owner's hub](https://korczis.github.io/)"));
});

test('build writes every page, card and derived file; main reports and refuses bad use', () => {
  const { root, dir } = plant();
  let err = sink();
  assert.equal(main([dir, COMMIT, '--root', root], err), 0, err.text);
  assert.match(err.text, /^page: 41 pages \(28 entities\), their cards, sitemap.xml/);
  assert.match(err.text, /api\/search.json and api\/ci.json\n$/);
  for (const f of [
    'index.html',
    'issues/i001/index.html',
    'issues/index.html',
    '404.html',
    'og/issues-i001.png',
    'sitemap.xml',
    'robots.txt',
    'llms.txt',
    'api/search.json',
    'api/ci.json',
    'gates/checks/index.html',
    'rules/project-alpha/index.html',
    'workflows/ci/index.html',
    'jobs/ci-build/index.html',
  ]) {
    assert.ok(existsSync(join(dir, f)), f);
  }
  const ci = JSON.parse(readFileSync(join(dir, 'api', 'ci.json'), 'utf8'));
  assert.equal(ci.schema, 'sig/ci/v1');
  assert.deepEqual(
    ci.workflows.map((w) => w.jobs.length),
    [2, 3],
  );
  const index = JSON.parse(readFileSync(join(dir, 'api', 'search.json'), 'utf8'));
  assert.equal(index.schema, 'sig/search/v1');
  assert.equal(index.pages.length, 40);
  assert.doesNotMatch(readFileSync(join(dir, 'index.html'), 'utf8'), /\{\{[a-z_]+\}\}/);
  err = sink();
  assert.equal(main([dir, 'HEAD', '--root', root], err), 1);
  assert.match(err.text, /'HEAD' is not a 40-hex commit/);
  err = sink();
  assert.equal(main([dir, 'd'.repeat(40), '--root', root], err), 1);
  assert.match(err.text, /api\/knowledge.json is from c{40}, not d{40}/);
  err = sink();
  assert.equal(main([dir, COMMIT, '--root', root], err, 'no-such-renderer-sig'), 1);
  assert.match(err.text, /could not run \(ENOENT\)/);
  err = sink();
  assert.equal(main([dir], err), 2);
  assert.match(err.text, /^usage:/);
  rmSync(join(root, 'site', 'landing.html'));
  writeFileSync(join(root, 'site', 'landing.html'), '{{unknown}}');
  err = sink();
  assert.equal(main([dir, COMMIT, '--root', root], err), 1);
  assert.match(err.text, /site\/landing.html names \{\{unknown\}\}, unknown/);
  const r = spawnSync(process.execPath, [join(ROOT, 'scripts', 'page.mjs')], { encoding: 'utf8' });
  assert.equal(r.status, 2);
  assert.match(r.stderr, /^usage:/);
});
