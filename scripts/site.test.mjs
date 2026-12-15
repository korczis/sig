// Tests of scripts/site.sh's local preview (node --test): SIG_SITE_PREBUILT=<dir> builds the page
// from a prebuilt sig_core.wasm and knowledge.json without cargo, names the commit those records
// came from, and is refused wherever CI or GITHUB_ACTIONS is set, so a deployed page always builds
// both itself. The related projects come from scripts/fixtures/github.json: nothing reaches GitHub.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const BUILT = 'd'.repeat(40);
const WASM = Buffer.from([0, 0x61, 0x73, 0x6d, 1, 0, 0, 0]);

/** A prebuilt directory: a wasm module and knowledge records from `commit`, minus `without`. */
function prebuilt(commit = BUILT, without = '') {
  const dir = mkdtempSync(join(tmpdir(), 'sig-prebuilt-'));
  if (without !== 'sig_core.wasm') writeFileSync(join(dir, 'sig_core.wasm'), WASM);
  if (without !== 'knowledge.json') {
    const record = {
      id: 'x',
      kind: 'context',
      title: 'X',
      summary: 'S',
      text: 'T',
      path: '.ai/repo/x.md',
    };
    const knowledge = { schema: 'sig/knowledge/v1', commit, domain: 'public', records: [record] };
    writeFileSync(join(dir, 'knowledge.json'), JSON.stringify(knowledge));
  }
  return dir;
}

/** site.sh into a fresh directory, outside CI unless `env` says otherwise. */
function site(env, args = []) {
  const out = join(mkdtempSync(join(tmpdir(), 'sig-site-')), '_site');
  const clean = { ...process.env };
  for (const k of ['CI', 'GITHUB_ACTIONS', 'GITHUB_TOKEN', 'SIG_SITE_PREBUILT']) delete clean[k];
  const fixture = join(ROOT, 'scripts', 'fixtures', 'github.json');
  const r = spawnSync('sh', [join(ROOT, 'scripts', 'site.sh'), out, ...args], {
    encoding: 'utf8',
    env: { ...clean, SIG_PROJECTS_FIXTURE: fixture, ...env },
  });
  return { ...r, out };
}

test('a prebuilt preview builds the page from the records it was given', () => {
  const dir = prebuilt();
  const r = site({ SIG_SITE_PREBUILT: dir });
  assert.equal(r.status, 0, r.stderr);
  const file = (f) => readFileSync(join(r.out, f));
  assert.equal(file('revision.txt').toString(), `${BUILT}\n`, 'the commit of the records');
  assert.deepEqual(JSON.parse(file('api/health.json')), { status: 'ok', commit: BUILT });
  assert.deepEqual(file('assets/sig_core.wasm'), WASM);
  assert.equal(JSON.parse(file('api/knowledge.json')).commit, BUILT);
  assert.equal(JSON.parse(file('api/projects.json')).projects.length, 4, 'from the fixture');
  const mcp = JSON.parse(file('api/mcp.json'));
  assert.equal(mcp.commit, BUILT, 'the MCP tools are labelled with the commit of the build');
  assert.ok(mcp.tools.length > 0, 'read from the server source of the tree');
  for (const f of [
    'api/features.json',
    'api/webmcp.json',
    'api/search.json',
    'llms.txt',
    'sitemap.xml',
    'robots.txt',
    '404.html',
    'records/x/index.html',
    'og/records-x.png',
    'assets/site.css',
    'assets/app.js',
    'assets/alpine.esm.js',
    'assets/inter.woff2',
  ]) {
    assert.ok(existsSync(join(r.out, f)), f);
  }
  assert.doesNotMatch(file('index.html').toString(), /\{\{[a-z_]+\}\}/);
  assert.match(r.stdout, /links: \d+ pages, one per route, every internal link resolves/);
  assert.match(file('.nojekyll').toString(), /without Jekyll/);
  assert.match(r.stdout, new RegExp(`site.sh: built .* from ${BUILT.slice(0, 7)}`));
  const same = site({ SIG_SITE_PREBUILT: dir }, [BUILT]);
  assert.equal(same.status, 0, 'the commit of the records may be named');
});

test('a prebuilt preview is refused in CI, without its files, or for another commit', () => {
  const dir = prebuilt();
  for (const env of [{ CI: 'true' }, { GITHUB_ACTIONS: 'true' }]) {
    const r = site({ ...env, SIG_SITE_PREBUILT: dir });
    assert.equal(r.status, 2);
    assert.match(r.stderr, /SIG_SITE_PREBUILT is for a local preview; CI builds/);
  }
  for (const f of ['sig_core.wasm', 'knowledge.json']) {
    const r = site({ SIG_SITE_PREBUILT: prebuilt(BUILT, f) });
    assert.equal(r.status, 2);
    assert.match(r.stderr, new RegExp(`has no ${f.replace('.', '\\.')}`));
  }
  const other = site({ SIG_SITE_PREBUILT: dir }, ['e'.repeat(40)]);
  assert.equal(other.status, 2);
  assert.match(other.stderr, new RegExp(`knowledge.json is from ${BUILT}, not e{40}`));
  const notHex = site({ SIG_SITE_PREBUILT: prebuilt('HEAD') });
  assert.equal(notHex.status, 2);
  assert.match(notHex.stderr, /'HEAD' is not a 40-hex commit/);
});

test('the page needs its JS dependencies installed', () => {
  const r = spawnSync('sh', ['-c', 'cd "$0" && test -d site/node_modules/echarts', ROOT]);
  assert.equal(r.status, 0, 'yarn --cwd site install ran');
  const shadow = mkdtempSync(join(tmpdir(), 'sig-shadow-'));
  mkdirSync(join(shadow, 'scripts'));
  writeFileSync(join(shadow, 'scripts', 'site.sh'), readFileSync(join(ROOT, 'scripts', 'site.sh')));
  const run = spawnSync('sh', [join(shadow, 'scripts', 'site.sh'), join(shadow, 'out'), BUILT], {
    encoding: 'utf8',
    env: { PATH: process.env.PATH },
  });
  assert.equal(run.status, 2);
  assert.match(run.stderr, /run 'yarn --cwd site install --frozen-lockfile' first/);
});
