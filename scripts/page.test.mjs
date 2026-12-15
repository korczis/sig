// Tests of scripts/page.mjs (node --test; CI requires every line of it to run): the page and its
// llms.txt are rendered from a planted site whose api/ holds one of each kind of record, with the
// real template site/index.html, so a placeholder the template and page.mjs disagree on fails here.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import {
  cellNote,
  data,
  el,
  esc,
  featureTags,
  fill,
  href,
  https,
  llms,
  main,
  values,
} from './page.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const TEMPLATE = join(ROOT, 'site', 'index.html');
const COMMIT = 'c'.repeat(40);
const COLUMNS = ['tested', 'mcp'];

const FEATURES = {
  columns: COLUMNS,
  gaps: 1,
  features: [
    {
      id: 'whole',
      path: '.ai/repo/features/whole.md',
      title: 'Whole',
      short_title: 'Whole <b>',
      headline: 'On every surface',
      summary: 'S',
      status: 'stable',
      tags: ['one'],
      cells: {
        tested: { state: 'ok', evidence: 'e2e/x.spec.ts:1' },
        mcp: { state: 'n/a', reason: 'no data' },
      },
    },
    {
      id: 'owed',
      path: '.ai/repo/features/owed.md',
      title: 'Owed',
      short_title: 'Owed',
      headline: 'Has a gap',
      summary: 'S',
      status: 'planned',
      tags: [],
      cells: { tested: { state: 'gap', issue: 'I099' }, mcp: { state: 'gap', issue: null } },
    },
  ],
};

const PROJECTS = {
  source: 'https://api.github.com/users/korczis/repos',
  hub: 'https://korczis.github.io/',
  fetched_at: '2026-12-14T12:00:00Z',
  projects: [
    {
      name: 'full',
      description: 'A "quoted" <project>',
      url: 'https://github.com/korczis/full',
      pages: 'https://korczis.github.io/full/',
      topics: ['a', 'b'],
      language: 'Rust',
      supervised: true,
    },
    {
      name: 'bare',
      description: '',
      url: 'https://github.com/korczis/bare',
      pages: null,
      topics: [],
      language: null,
      supervised: false,
    },
  ],
};

const WEBMCP = {
  api: 'https://github.com/webmachinelearning/webmcp',
  tools: [
    {
      name: 'find',
      title: 'Find',
      description: 'Finds',
      inputSchema: { type: 'object', properties: { q: {}, n: {} } },
    },
    { name: 'none', title: 'None', description: 'Takes nothing', inputSchema: { type: 'object' } },
  ],
};

const OPENAPI = {
  servers: [{ url: 'https://korczis.github.io/sig' }],
  paths: {
    '/api/health.json': { get: { summary: 'The commit' } },
    '/api/features.json': { get: { summary: 'Every feature' } },
  },
};

/** A built site with one api/ file of each kind. */
function site() {
  const dir = mkdtempSync(join(tmpdir(), 'sig-page-'));
  mkdirSync(join(dir, 'api'));
  const files = {
    'features.json': FEATURES,
    'projects.json': PROJECTS,
    'webmcp.json': WEBMCP,
    'openapi.json': OPENAPI,
    'knowledge.json': { records: [{}, {}, {}] },
  };
  for (const [f, doc] of Object.entries(files)) {
    writeFileSync(join(dir, 'api', f), JSON.stringify(doc));
  }
  return dir;
}

test('esc, https, href and el keep markup and other schemes off the page', () => {
  const escaped = '&lt;a href=&quot;x&quot; title=&#39;y&#39;&gt;&amp;&lt;/a&gt;';
  assert.equal(esc(`<a href="x" title='y'>&</a>`), escaped);
  assert.equal(esc(null), '');
  assert.equal(https('https://a.example/?x=1&y=2'), 'https://a.example/?x=1&y=2');
  assert.equal(href('https://a.example/?x=1&y=2'), 'https://a.example/?x=1&amp;y=2');
  for (const bad of ['javascript:alert(1)', 'http://a.example/', 'https://a b', undefined]) {
    assert.throws(() => https(bad), /is not an https address/);
  }
  const a = el('a', { href: 'x"y', title: undefined }, '<i>t</i>');
  assert.equal(a, '<a href="x&quot;y"><i>t</i></a>');
  assert.equal(el('option', { value: '' }, 'Every'), '<option value="">Every</option>');
  assert.equal(el('br', {}), '<br></br>');
});

test('cellNote and featureTags say what a cell and a feature hold', () => {
  assert.equal(cellNote({ state: 'ok', evidence: 'f:1' }), 'evidence: f:1');
  assert.equal(cellNote({ state: 'n/a', reason: 'r' }), 'not applicable: r');
  assert.equal(cellNote({ state: 'gap', issue: 'I001' }), 'owed by I001');
  assert.equal(cellNote({ state: 'gap', issue: null }), 'owed, no issue yet');
  const [whole, owed] = FEATURES.features;
  assert.deepEqual(featureTags(whole, COLUMNS), ['complete']);
  assert.deepEqual(featureTags(owed, COLUMNS), ['gap', 'gap-tested', 'gap-mcp']);
});

test('values renders every card, option and row from the site data, escaped', () => {
  const v = values(data(site()), COMMIT);
  assert.equal(v.commit_short, 'ccccccc');
  assert.deepEqual(
    [v.record_count, v.feature_count, v.surface_count, v.gap_count, v.project_count],
    ['3', '2', '2', '1', '2'],
  );
  assert.match(v.features, /<li id="feature-whole" class="scroll-mt-24[^"]*" data-text="whole /);
  assert.match(v.features, /data-tags="gap gap-tested gap-mcp"/);
  assert.match(v.features, /Whole &lt;b&gt;/);
  assert.match(v.features, /title="owed by I099">tested: gap</);
  assert.match(v.features, new RegExp(`href="https://github.com/korczis/sig/blob/${COMMIT}/`));
  assert.match(v.feature_options, /^<option value="">Every feature<\/option>/);
  assert.match(v.feature_options, /<option value="gap-mcp">A gap on mcp<\/option>$/);
  assert.match(v.projects, /data-tags="supervised pages"/);
  assert.match(v.projects, /A &quot;quoted&quot; &lt;project&gt;/);
  assert.match(v.projects, /aria-label="full site">Site</);
  assert.match(v.projects, /#a #b/);
  assert.match(v.projects, /<li data-text="bare  " data-tags=""><article/, 'no tags, no language');
  assert.match(v.projects, /No description on GitHub\./);
  assert.doesNotMatch(v.projects, /aria-label="bare site"/);
  assert.equal(v.projects_fetched, '2026-12-14');
  assert.equal(v.hub, 'https://korczis.github.io/');
  assert.match(v.tools, /<td class="px-4 py-3 font-mono">q, n<\/td>/);
  assert.match(v.tools, /<td class="px-4 py-3 font-mono">none<\/td>/);
  assert.equal(v.api_count, '2');
  assert.match(v.api_files, /href="api\/health.json">api\/health.json<\/a>/);
  const javascript = { ...PROJECTS.projects[1], url: 'javascript:alert(1)' };
  const d = { ...data(site()), projects: { ...PROJECTS, projects: [javascript] } };
  assert.throws(() => values(d, COMMIT), /is not an https address/);
});

test('fill refuses a placeholder that is unknown, unused or left over', () => {
  assert.equal(fill('<p>{{a}} {{b}} {{a}}</p>', { a: '1', b: '2' }), '<p>1 2 1</p>');
  assert.throws(() => fill('{{a}} {{c}}', { a: '1' }), /names \{\{c\}\}, unknown/);
  assert.throws(() => fill('{{a}}', { a: '1', b: '2' }), /\{\{b\}\} is never used/);
  assert.throws(() => fill('{{a}} {{Upper}}', { a: '1' }), /keeps a placeholder/);
});

test('llms describes SIG, its API, tools, features and projects for a language model', () => {
  const template = readFileSync(TEMPLATE, 'utf8');
  const text = llms(data(site()), template, COMMIT);
  assert.match(text, /^# SIG\n\n> \S/);
  assert.match(text, new RegExp(`built from commit ${COMMIT} of https://github.com/korczis/sig`));
  const base = 'https://korczis.github.io/sig/';
  assert.ok(text.includes(`- [api/health.json](${base}api/health.json): The commit`));
  assert.match(text, /- find\(q, n\): Find\. Finds/);
  assert.match(text, /- none\(\): None\. Takes nothing/);
  assert.ok(text.includes(`- [Whole <b>](${base}#feature-whole): On every surface`));
  assert.match(text, /- \[full\]\(https:\/\/korczis.github.io\/full\/\): A "quoted" <project>/);
  assert.match(text, /- \[bare\]\(https:\/\/github.com\/korczis\/bare\)\n/);
  assert.match(text, /- \[The owner's hub\]\(https:\/\/korczis.github.io\/\)/);
  assert.throws(() => llms(data(site()), '<html></html>', COMMIT), /no meta description/);
});

function sink() {
  const s = { text: '', write: (t) => { s.text += t; } };
  return s;
}

test('the command line writes index.html and llms.txt, and refuses bad use', () => {
  const dir = site();
  let err = sink();
  assert.equal(main([TEMPLATE, dir, COMMIT], err), 0, err.text);
  const html = readFileSync(join(dir, 'index.html'), 'utf8');
  assert.doesNotMatch(html, /\{\{/);
  assert.match(html, /id="feature-owed"/);
  assert.match(readFileSync(join(dir, 'llms.txt'), 'utf8'), /^# SIG/);
  assert.match(err.text, /from 2 features, 2 projects and 2 tools/);
  err = sink();
  assert.equal(main([TEMPLATE, dir, 'HEAD'], err), 1);
  assert.match(err.text, /'HEAD' is not a 40-hex commit/);
  err = sink();
  assert.equal(main([TEMPLATE, join(dir, 'missing'), COMMIT], err), 1);
  assert.match(err.text, /ENOENT/);
  err = sink();
  assert.equal(main([TEMPLATE], err), 2);
  assert.match(err.text, /^usage:/);
  const r = spawnSync(process.execPath, [join(ROOT, 'scripts', 'page.mjs')], { encoding: 'utf8' });
  assert.equal(r.status, 2);
  assert.match(r.stderr, /^usage:/);
});
