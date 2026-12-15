// Tests of scripts/yaml.mjs (node --test; CI requires every line and branch of it to run): the
// YAML subset of SIG's plan, intents and front matter is read exactly, and anything else is an
// error that names its line.
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { frontMatter, parse, value } from './yaml.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');

test('scalars, flow lists and flow maps read as they are written', () => {
  assert.equal(value('"a \\"quoted\\" one"'), 'a "quoted" one');
  assert.equal(value("'it''s'"), "it's");
  assert.deepEqual(value('[a, "b, c", [d], {e: 1}]'), ['a', 'b, c', ['d'], { e: 1 }]);
  assert.deepEqual(value('{ id: x, requires: [a, b] }'), { id: 'x', requires: ['a', 'b'] });
  assert.deepEqual(value('[]'), []);
  assert.deepEqual(value(`['a\\b, c', "d\\"e"]`), ['a\\b, c', 'd"e']);
  assert.equal(value('12'), 12);
  assert.equal(value('-1.5'), -1.5);
  assert.equal(value('true'), true);
  assert.equal(value('false'), false);
  for (const v of ['null', '~', '']) assert.equal(value(v), null);
  assert.equal(value('bare words # a comment'), 'bare words');
  assert.equal(value('2026-12-14'), '2026-12-14');
});

test('an unterminated value or a line that is no "key: value" is refused with its place', () => {
  for (const bad of ['"open', "'open", '[a, b', '{a: 1']) {
    assert.throws(() => value(bad, 'f:3'), /^Error: yaml: f:3: unterminated/);
  }
  assert.throws(() => value('{not a pair}', 'f:1'), /not a "key: value": not a pair/);
  assert.throws(() => parse('just words\n', 'f'), /f:1: not a "key: value"/);
  assert.throws(() => parse('  - orphan\n', 'f'), /f:1: an indented line under no key/);
  assert.throws(() => parse('a:\n  - x\n  b: 1\n', 'f'), /f:3: a map entry in the list a/);
  assert.throws(() => parse('a:\n  b: 1\n  - x\n', 'f'), /f:3: a list item in the map a/);
  assert.throws(() => parse('a: 1\n  - x\n', 'f'), /an indented line under no key/);
});

test('a document reads its keys, block lists of scalars and maps, and one-level maps', () => {
  const doc = parse(
    [
      '# a comment',
      'id: "I001"',
      'order: 4',
      '',
      'scope:',
      '  - "site"',
      '  - { id: x }',
      'provenance:',
      '  origin: authored',
      'empty:',
      'depends_on: ["M003"]',
    ].join('\n'),
  );
  assert.deepEqual(doc, {
    id: 'I001',
    order: 4,
    scope: ['site', { id: 'x' }],
    provenance: { origin: 'authored' },
    empty: null,
    depends_on: ['M003'],
  });
  assert.deepEqual(parse('a: 1'), { a: 1 }, 'the file name defaults');
});

test('a block list of maps, as the plan records its evidence', () => {
  const doc = parse(
    [
      'evidence:',
      '  - covers: "acceptance"',
      '    type: ci',
      '    commit: 789dff3',
      '  - covers: "other"',
      'updated_at: 2026-12-15T11:24:01Z',
    ].join('\n'),
  );
  assert.deepEqual(doc, {
    evidence: [{ covers: 'acceptance', type: 'ci', commit: '789dff3' }, { covers: 'other' }],
    updated_at: '2026-12-15T11:24:01Z',
  });
  assert.throws(() => parse('a:\n  - [x]\n  b: 1\n', 'f'), /f:3: a map entry in the list a/);
});

test('every plan record and intent of this repository reads', () => {
  const dirs = ['.ai/repo/project/issues', '.ai/repo/project/milestones', 'share/intents'];
  for (const dir of dirs) {
    for (const f of readdirSync(join(ROOT, dir)).filter((x) => x.endsWith('.yaml'))) {
      const doc = parse(readFileSync(join(ROOT, dir, f), 'utf8'), `${dir}/${f}`);
      assert.ok(doc.id ?? doc.kind, f);
    }
  }
});

test('front matter is read from a Markdown record, and is {} without one', () => {
  const text = '---\nid: adr-0001\nstatus: accepted\ntags:\n  - a\n---\n\n# Title\n';
  assert.deepEqual(frontMatter(text, 'x.md'), { id: 'adr-0001', status: 'accepted', tags: ['a'] });
  assert.deepEqual(frontMatter('# No front matter\n'), {});
  assert.throws(() => frontMatter('---\nbroken\n---\n'), /markdown:1: not a "key: value"/);
});
