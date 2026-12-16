// Tests of scripts/api.mjs and scripts/knowledge.sh (node --test; CI requires every line of
// api.mjs to run). The privacy claim of api/knowledge.json is proved twice: knowledge() refuses
// every index that holds anything but this repository's public layer, and knowledge.sh, run with a
// HOME whose ~/dev and private SIG home hold a canary marked public, never reads either.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import {
  check,
  knowledge,
  main,
  REPOSITORY,
  resolve as resolveRefs,
  SCHEMA,
  WEBMCP_SCHEMA,
  webmcp,
} from './api.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const COMMIT = 'a'.repeat(40);
const CANARY = 'SIGCANARYPRIVATEKNOWLEDGE';

function entry(path, domain = 'public') {
  return { domain, id: path, kind: 'context', title: `T ${path}`, summary: 'S', text: 'X', path };
}

function layer(repo, domain, records) {
  return { root: '/tmp/r', repo, domain, records, skipped: [], errors: [] };
}

function index(...layers) {
  const body = { schema: 'sig/know-index/v1', roots: [], layers };
  return { generated_at: 'now', digest: 'd', body };
}

const PUBLIC = layer('sig', 'public', [
  entry('.ai/repo/README.md'),
  entry('.ai/repo/adrs/0006.md'),
]);

test('knowledge keeps the public layer of this repository, record fields only', () => {
  const k = knowledge(index(PUBLIC), COMMIT);
  assert.deepEqual(Object.keys(k), ['schema', 'repository', 'commit', 'domain', 'records']);
  assert.equal(k.schema, SCHEMA);
  assert.equal(k.repository, REPOSITORY);
  assert.equal(k.commit, COMMIT);
  assert.equal(k.domain, 'public');
  assert.deepEqual(k.records[0], {
    id: '.ai/repo/README.md',
    kind: 'context',
    title: 'T .ai/repo/README.md',
    summary: 'S',
    text: 'X',
    path: '.ai/repo/README.md',
  });
  assert.equal(JSON.stringify(k).includes('/tmp/r'), false, 'the scan root never reaches the page');
});

test('knowledge refuses anything that is not this public layer', () => {
  const refusals = [
    [index(layer('sig', 'personal', [entry('.ai/repo/a.md', 'personal')])), /domain 'personal'/],
    [index(layer('sig', 'client', [entry('.ai/repo/a.md', 'client')])), /domain 'client'/],
    [index(layer('sig', 'public', [entry('.ai/repo/a.md'), entry('.ai/repo/b.md', 'client')])),
      /b\.md: record in domain 'client'/],
    [index(PUBLIC, layer('other', 'public', [entry('.ai/repo/a.md')])), /2 layers/],
    [index(), /0 layers/],
    [index(layer('other', 'public', [entry('.ai/repo/a.md')])), /layer of 'other'/],
    [index(layer('sig', 'public', [entry('.ai/local/a.md')])), /not under \.ai\/repo\//],
    [index({ ...PUBLIC, errors: ['malformed_front_matter: x'] }), /do not parse/],
    [{ body: { schema: 'other', layers: [] } }, /not a sig\/know-index\/v1 index/],
    [null, /not a sig\/know-index\/v1 index/],
  ];
  for (const [idx, reason] of refusals) assert.throws(() => knowledge(idx, COMMIT), reason);
  assert.throws(() => knowledge(index(PUBLIC), 'HEAD'), /not a 40-hex commit/);
});

function site(paths, files) {
  const dir = mkdtempSync(join(tmpdir(), 'sig-api-'));
  const doc = { openapi: '3.1.0', paths: {} };
  for (const p of paths) {
    const content = { 'application/json': { schema: {} } };
    doc.paths[p] = { get: { responses: { 200: { content } } } };
  }
  mkdirSync(join(dir, 'api', 'sub'), { recursive: true });
  writeFileSync(join(dir, 'api', 'openapi.json'), JSON.stringify(doc));
  for (const [f, text] of Object.entries(files)) writeFileSync(join(dir, f), text);
  return dir;
}

test('check requires every api/ file to be a path of openapi.json, and the reverse', () => {
  const all = ['/api/health.json', '/api/openapi.json', '/api/sub/x.json'];
  const files = { 'api/health.json': '{}', 'api/sub/x.json': '[]' };
  assert.deepEqual(check(site(all, files)), all);
  assert.throws(() => check(site(all.slice(0, 2), files)), /\/api\/sub\/x\.json is served but/);
  const missing = { 'api/health.json': '{}' };
  assert.throws(() => check(site(all, missing)), /x\.json is described .* not served/);
  assert.throws(() => check(site(all, { ...files, 'api/health.json': '{' })), SyntaxError);
  const dir = site(all, files);
  const doc = JSON.parse(readFileSync(join(dir, 'api', 'openapi.json'), 'utf8'));
  doc.paths['/api/health.json'].get.responses['200'].content = {};
  writeFileSync(join(dir, 'api', 'openapi.json'), JSON.stringify(doc));
  assert.throws(() => check(dir), /health\.json has no application\/json schema/);
});

function sink() {
  const s = { text: '', write: (t) => { s.text += t; } };
  return s;
}

test('the command line writes knowledge, checks a site and refuses bad use', () => {
  const dir = mkdtempSync(join(tmpdir(), 'sig-api-'));
  const idx = join(dir, 'index.json');
  writeFileSync(idx, JSON.stringify(index(PUBLIC)));
  let out = sink();
  let err = sink();
  assert.equal(main(['knowledge', idx, COMMIT], out, err), 0);
  assert.equal(JSON.parse(out.text).records.length, 2);

  writeFileSync(idx, JSON.stringify(index(layer('sig', 'personal', []))));
  out = sink();
  assert.equal(main(['knowledge', idx, COMMIT], out, err), 1);
  assert.equal(out.text, '', 'a refused index writes nothing');
  assert.match(err.text, /domain 'personal'/);

  err = sink();
  assert.equal(main(['check', site(['/api/openapi.json'], {})], sink(), err), 0);
  assert.match(err.text, /1 files, each described/);
  err = sink();
  assert.equal(main(['nope'], sink(), err), 2);
  assert.match(err.text, /^usage:/);
  // The module runs as a command too.
  const r = spawnSync(process.execPath, [join(ROOT, 'scripts', 'api.mjs')], { encoding: 'utf8' });
  assert.equal(r.status, 2);
  assert.match(r.stderr, /^usage:/);
});

// An OpenAPI document with two paths and the schemas the tools below refer to.
const OK = (schema) => ({ 200: { content: { 'application/json': { schema } } } });
const OPENAPI = {
  openapi: '3.1.0',
  paths: {
    '/api/x.json': {
      get: {
        summary: 'The x',
        description: 'What x holds',
        responses: OK({ $ref: '#/components/schemas/X' }),
      },
    },
    '/api/bare.json': { get: { responses: OK({ type: 'array' }) } },
  },
  components: {
    schemas: {
      X: { type: 'object', properties: { n: { $ref: '#/components/schemas/N' } } },
      N: { type: 'integer', minimum: 0 },
      In: { type: 'object', properties: { q: { type: 'string' } }, additionalProperties: false },
      'a/b~c': { type: 'string' },
      Loop: { $ref: '#/components/schemas/Loop' },
    },
  },
};

test('resolve replaces every $ref of openapi.json, keeps its siblings, refuses a bad one', () => {
  const x = { $ref: 'openapi.json#/components/schemas/X', title: 't' };
  assert.deepEqual(resolveRefs(x, OPENAPI), {
    type: 'object',
    properties: { n: { type: 'integer', minimum: 0 } },
    title: 't',
  });
  const escaped = [{ $ref: '#/components/schemas/a~1b~0c' }, 1, null];
  assert.deepEqual(resolveRefs(escaped, OPENAPI), [{ type: 'string' }, 1, null]);
  const bad = (ref) => () => resolveRefs({ $ref: ref }, OPENAPI);
  assert.throws(bad('other.json#/x'), /is not a pointer into/);
  assert.throws(bad('#/components/schemas/Loop'), /refers to itself/);
  assert.throws(bad('#/components/nothing/here'), /names nothing/);
});

test('webmcp derives each tool from its OpenAPI path or its own words, refuses a bad one', () => {
  const input = { $ref: 'openapi.json#/components/schemas/In' };
  const object = { type: 'object' };
  const own = { name: 'own', title: 'Own', description: 'Its own', inputSchema: object };
  const catalogue = {
    api: 'https://github.com/webmachinelearning/webmcp',
    tools: [
      { name: 'get_x', title: 'Get x', path: '/api/x.json', inputSchema: input },
      { name: 'get_bare', title: 'B', path: '/api/bare.json', description: 'Mine',
        inputSchema: input },
      own,
    ],
  };
  const doc = webmcp(catalogue, OPENAPI);
  assert.equal(doc.schema, WEBMCP_SCHEMA);
  assert.equal(doc.api, catalogue.api);
  const [x, bare, mine] = doc.tools;
  assert.deepEqual(x, {
    name: 'get_x',
    title: 'Get x',
    description: 'The x. What x holds',
    inputSchema: OPENAPI.components.schemas.In,
    outputSchema: { type: 'object', properties: { n: { type: 'integer', minimum: 0 } } },
    annotations: { readOnlyHint: true },
  });
  assert.equal(bare.description, 'Mine', 'a description of its own wins');
  assert.deepEqual(bare.outputSchema, { type: 'array' });
  assert.equal(mine.outputSchema, undefined, 'without a path or an output schema, none');
  const refused = (tools, d = OPENAPI) => () => webmcp({ api: 'a', tools }, d);
  assert.throws(refused([{ ...own, name: 'Bad-Name' }]), /tool name 'Bad-Name' is not/);
  assert.throws(refused([{ ...own, name: undefined }]), /tool name 'undefined' is not/);
  assert.throws(refused([own, own]), /tool own is declared twice/);
  assert.throws(refused([{ ...own, path: '/api/none.json' }]), /\/api\/none\.json is no path/);
  assert.throws(refused([{ ...own, title: '' }]), /tool own has no title or description/);
  assert.throws(refused([{ ...own, description: undefined }]), /no title or description/);
  assert.throws(refused([{ ...own, inputSchema: { type: 'string' } }]), /is not an object/);
  assert.throws(refused([{ ...own, inputSchema: undefined }]), /is not an object/);
  const silent = { ...OPENAPI, paths: { '/api/bare.json': OPENAPI.paths['/api/bare.json'] } };
  const wordless = { ...own, description: undefined, path: '/api/bare.json' };
  assert.throws(refused([wordless], silent), /no title or description/);
  assert.throws(refused([]), /declares no tool/);
});

test('the command line derives api/webmcp.json from this repository', () => {
  const out = sink();
  const err = sink();
  const catalogue = join(ROOT, 'site', 'api', 'webmcp.json');
  const doc = join(ROOT, 'site', 'api', 'openapi.json');
  assert.equal(main(['webmcp', catalogue, doc], out, err), 0, err.text);
  const tools = JSON.parse(out.text).tools;
  const names = [
    'know_search', 'know_ask', 'list_features', 'list_projects', 'search_site', 'get_health',
    'get_ci',
  ];
  assert.deepEqual(tools.map((t) => t.name), names);
  assert.ok(tools.every((t) => !JSON.stringify(t).includes('$ref')), 'every $ref is resolved');
  assert.equal(main(['webmcp', catalogue, join(ROOT, 'README.md')], sink(), sink()), 1);
});

test('knowledge.sh reads this repository at the commit, not ~/dev or the private SIG home', () => {
  const bin = resolve(ROOT, process.env.SIG_BIN ?? 'target/debug/sig');
  const home = mkdtempSync(join(tmpdir(), 'sig-home-'));
  try {
    // A supervised repository under ~/dev and a private SIG home that would make it public.
    const canary = join(home, 'dev', 'canary');
    mkdirSync(join(canary, '.ai', 'repo'), { recursive: true });
    writeFileSync(join(canary, '.ai', 'manifest.yaml'), 'schema: ai-repository/v1\n');
    const doc = `---\nid: c\ntitle: ${CANARY}\n---\n${CANARY}\n`;
    writeFileSync(join(canary, '.ai', 'repo', 'README.md'), doc);
    execFileSync('git', ['init', '-q'], { cwd: canary });
    execFileSync('git', ['add', '-A'], { cwd: canary });
    const sigHome = join(home, '.local', 'share', 'sig');
    mkdirSync(sigHome, { recursive: true });
    const cfg = readFileSync(join(ROOT, 'site', 'api', 'know.config.yaml'), 'utf8')
      .replace('roots: []', 'roots: ["~/dev"]')
      .replace('{ glob: "sig", domain: public }', '{ glob: "*", domain: public }');
    writeFileSync(join(sigHome, 'config.yaml'), `# ${CANARY}\n${cfg}`);

    const git = { cwd: ROOT, encoding: 'utf8' };
    const commit = execFileSync('git', ['rev-parse', 'HEAD'], git).trim();
    const out = join(home, 'knowledge.json');
    execFileSync('sh', [join(ROOT, 'scripts', 'knowledge.sh'), commit, out], {
      // node by its own path: a version manager's shim would look for itself under the fake HOME.
      env: {
        ...process.env,
        HOME: home,
        SIG_HOME: sigHome,
        SIG_BIN: bin,
        PATH: `${dirname(process.execPath)}:${process.env.PATH}`,
      },
      stdio: ['ignore', 'inherit', 'inherit'],
    });
    const text = readFileSync(out, 'utf8');
    assert.equal(text.includes(CANARY), false, 'nothing from ~/dev or the private SIG home');
    const k = JSON.parse(text);
    assert.equal(k.commit, commit);
    const tree = ['ls-tree', '-r', '--name-only', commit, '.ai/repo'];
    const tracked = execFileSync('git', tree, git).split('\n');
    assert.ok(k.records.length > 0);
    for (const r of k.records) assert.ok(tracked.includes(r.path), `${r.path} is tracked`);
    assert.ok(k.records.some((r) => r.path.startsWith('.ai/repo/adrs/0006-')), 'ADR 0006 is there');
    const usage = spawnSync('sh', [join(ROOT, 'scripts', 'knowledge.sh')], { encoding: 'utf8' });
    assert.equal(usage.status, 2);
  } finally {
    rmSync(home, { recursive: true, force: true });
  }
});
