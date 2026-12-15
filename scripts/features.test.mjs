// Tests of scripts/features.mjs (node --test; CI requires every line of it to run): the document
// is built from a planted tree of feature records, and from this repository's own.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { features, frontMatter, main, REPOSITORY, SCHEMA } from './features.mjs';
import { COLUMNS } from './gates/existence.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const COMMIT = 'b'.repeat(40);

function record(id) {
  return [
    '---',
    'schema: feature/v1',
    `id: ${id}`,
    `title: The ${id} feature`,
    `short_title: ${id}`,
    `headline: "${id} does a thing, \\"quoted\\""`,
    'summary: "A summary."',
    'status: stable',
    `weight: ${id === 'heavy' ? 60 : 10}`,
    'tags: [one, "two"]',
    'related: []',
    '---',
    '',
    '## Existence',
    '',
    `- Terms: \`${id}-term\``,
    '- mcp: not applicable, planted',
    '',
  ].join('\n');
}

/** A tree with two feature records, a README naming one of them, and an empty baseline. */
function tree(records = { heavy: record('heavy'), light: record('light') }) {
  const dir = mkdtempSync(join(tmpdir(), 'sig-features-'));
  mkdirSync(join(dir, '.ai/repo/features'), { recursive: true });
  mkdirSync(join(dir, 'scripts/gates'), { recursive: true });
  for (const [id, text] of Object.entries(records)) {
    writeFileSync(join(dir, `.ai/repo/features/${id}.md`), text);
  }
  writeFileSync(join(dir, '.ai/repo/features/README.md'), '# not a feature\n');
  writeFileSync(join(dir, 'README.md'), 'The light-term is documented.\n');
  writeFileSync(join(dir, 'scripts/gates/existence-baseline.json'), '{"gaps": []}\n');
  return dir;
}

test('frontMatter reads the scalars and lists the feature records use', () => {
  const text =
    '---\na: plain words\nb: "quoted: \\"yes\\""\nc: [x, "y z"]\nd: []\ne: 42\nf: -1.5\n---\n';
  assert.deepEqual(frontMatter('f.md', text), {
    a: 'plain words',
    b: 'quoted: "yes"',
    c: ['x', 'y z'],
    d: [],
    e: 42,
    f: -1.5,
  });
  assert.throws(() => frontMatter('f.md', 'no front matter'), /f\.md: no front matter/);
  const continued = '---\na: 1\n  continued\n---\n';
  assert.throws(() => frontMatter('f.md', continued), /f\.md:3: not a "key: value" line/);
});

test('features joins each record with its row of the existence matrix, heaviest first', () => {
  const doc = features(tree(), COMMIT);
  assert.equal(doc.schema, SCHEMA);
  assert.equal(doc.repository, REPOSITORY);
  assert.equal(doc.commit, COMMIT);
  assert.deepEqual(doc.columns, COLUMNS);
  assert.deepEqual(doc.features.map((f) => f.id), ['heavy', 'light']);
  const [heavy, light] = doc.features;
  assert.equal(heavy.path, '.ai/repo/features/heavy.md');
  assert.equal(heavy.headline, 'heavy does a thing, "quoted"');
  assert.deepEqual(heavy.tags, ['one', 'two']);
  assert.deepEqual(heavy.related, []);
  assert.deepEqual(heavy.cells.mcp, { state: 'n/a', reason: 'planted' });
  assert.equal(heavy.cells.documented.state, 'gap');
  assert.equal(light.cells.documented.state, 'ok');
  assert.match(light.cells.documented.evidence, /^README\.md:1$/);
  // Every column but mcp is a gap for heavy, and every one but documented and mcp for light.
  assert.equal(doc.gaps, COLUMNS.length - 1 + COLUMNS.length - 2);
});

test('features breaks a tie of weight by id, and refuses a record it cannot use', () => {
  const tie = features(tree({ b: record('b'), a: record('a') }), COMMIT);
  assert.deepEqual(tie.features.map((f) => f.id), ['a', 'b']);
  assert.throws(() => features(tree(), 'HEAD'), /'HEAD' is not a 40-hex commit/);
  const wrongId = record('x').replace('id: x', 'id: y');
  assert.throws(() => features(tree({ x: wrongId }), COMMIT), /x\.md: id 'y' is not its file name/);
  const noStatus = record('x').replace('status: stable\n', '');
  assert.throws(() => features(tree({ x: noStatus }), COMMIT), /x\.md: no status/);
});

function sink() {
  const s = { text: '', write: (t) => { s.text += t; } };
  return s;
}

test('the command line writes api/features.json for this repository and refuses bad use', () => {
  const out = join(mkdtempSync(join(tmpdir(), 'sig-features-')), 'features.json');
  let err = sink();
  assert.equal(main([out, COMMIT], err), 0, err.text);
  const doc = JSON.parse(readFileSync(out, 'utf8'));
  const ids = doc.features.map((f) => f.id);
  assert.ok(ids.includes('webmcp-tools'), 'this repository is the default root');
  assert.match(err.text, /features: \d+ features, \d+ gap\(s\)/);
  err = sink();
  assert.equal(main([out, COMMIT, '--root', tree()], err), 0);
  assert.equal(JSON.parse(readFileSync(out, 'utf8')).features.length, 2);
  err = sink();
  assert.equal(main([out, 'nope', '--root', tree()], err), 1);
  assert.match(err.text, /not a 40-hex commit/);
  err = sink();
  assert.equal(main([out], err), 2);
  assert.match(err.text, /^usage:/);
  const script = join(ROOT, 'scripts', 'features.mjs');
  const r = spawnSync(process.execPath, [script], { encoding: 'utf8' });
  assert.equal(r.status, 2);
  assert.match(r.stderr, /^usage:/);
});
