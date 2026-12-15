// Tests of scripts/mcp.mjs (node --test; CI requires every line and branch of it to run): the
// tools are read from the real server's source the way scripts/readme.mjs reads them, a source
// whose tools() and TOOLS disagree is refused, and a site built from a planted repository
// (scripts/fixtures/site.mjs) is refused when its api/mcp.json, landing or llms.txt misses a tool
// the planted server serves, or lists one it does not.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { COMMIT, MCP, MCP_SOURCE, ROOT, plant } from './fixtures/site.mjs';
import { NAME, SOURCE, check, document, main, same, tools, unescape } from './mcp.mjs';
import { main as page } from './page.mjs';

function sink() {
  const out = {
    text: '',
    write: (t) => {
      out.text += t;
    },
  };
  return out;
}

const real = readFileSync(join(ROOT, SOURCE), 'utf8');

test('the real server: every tool readme.mjs reads, with its words and its arguments', () => {
  const list = tools(real);
  assert.deepEqual(
    list.map((t) => t.name),
    [...real.matchAll(NAME)].map((m) => m[1]),
    'the same names as the `{"name": ...` lines scripts/readme.mjs reads',
  );
  assert.ok(list.length > 0);
  for (const t of list) {
    assert.ok(t.title.length > 0 && t.description.length > 0, t.name);
    assert.doesNotMatch(t.description, /\\|\n/, `${t.name}: continuations are joined`);
    assert.ok(t.arguments.includes('audience'), `${t.name} takes the audience`);
    for (const r of t.required) assert.ok(t.arguments.includes(r), `${t.name}: ${r}`);
  }
});

test('unescape reads a Rust string body', () => {
  assert.equal(unescape('a \\\n      b'), 'a b');
  assert.equal(unescape('a \\"q\\" \\\\ z'), 'a "q" \\ z');
  assert.equal(unescape('plain'), 'plain');
});

test('tools reads the planted source and refuses one that disagrees with itself', () => {
  assert.deepEqual(tools(MCP_SOURCE), MCP.tools);
  const without = (from, to = '') => MCP_SOURCE.replace(from, to);
  const cases = [
    [without('fn tools() -> Value {', 'fn other() -> Value {'), /has no fn tools\(\)/],
    [without(/\{"name": "/g, '{"id": "'), /tools\(\) names no tool/],
    [without('const TOOLS:', 'const OTHER:'), /has no TOOLS table/],
    [without('    ("look_up", &["term", "audience"]),\n'), /look_up of tools\(\) is not in TOOLS/],
    [without('("list_all", &[]),', '("list_all", &[]),\n    ("gone", &[]),'), /gone of TOOLS/],
    [without('"title": "List all",'), /tool list_all has no title/],
    [without('"description": "Lists everything.",'), /tool list_all has no description/],
  ];
  for (const [source, reason] of cases) assert.throws(() => tools(source), reason);
});

test('document names the commit and the source at it', () => {
  const { root } = plant();
  assert.deepEqual(document(root, COMMIT), MCP);
  assert.throws(() => document(root, 'HEAD'), /'HEAD' is not a 40-hex commit/);
});

test('same refuses a list that misses or adds a tool', () => {
  same('x', ['a', 'b'], ['b', 'a']);
  assert.throws(() => same('x', ['a'], ['a', 'b']), /b is served by .+ but x does not list it/);
  assert.throws(() => same('x', ['a', 'c'], ['a']), /c is listed by x but .+ does not serve it/);
});

/** A planted repository and the site built from it, as scripts/site.sh builds it. */
function built() {
  const { root, dir } = plant();
  const err = sink();
  assert.equal(main(['build', join(dir, 'api', 'mcp.json'), COMMIT, '--root', root], err), 0);
  assert.match(err.text, /^mcp: 2 tools of sig mcp -> /);
  assert.equal(page([dir, COMMIT, '--root', root], err), 0, err.text);
  return { root, dir };
}

const PLANTED = [
  ['    ("list_all", &[]),\n', '    ("list_all", &[]),\n    ("planted", &[]),\n'],
  [
    '    ])\n}',
    '        {"name": "planted",\n         "title": "P",\n         "description": "D.",\n' +
      '         "inputSchema": {"type": "object"}},\n    ])\n}',
  ],
];

test('the build refuses a site that misses a tool the server serves, on every surface', () => {
  const { root, dir } = built();
  assert.deepEqual(check(dir, root), ['look_up', 'list_all']);
  const index = readFileSync(join(dir, 'index.html'), 'utf8');
  assert.match(index, /<tr class="[^"]*" data-mcp-tool="look_up"><th scope="row"[^>]*>look_up</);
  assert.match(index, /term \(required\), audience</);
  assert.match(index, /<code class="font-mono text-heading">look_up<\/code> and <code/);

  // A tool planted in the server: api/mcp.json derived again, the page not yet.
  const source = join(root, SOURCE);
  writeFileSync(source, PLANTED.reduce((s, [a, b]) => s.replace(a, b), MCP_SOURCE));
  const err = sink();
  assert.equal(main(['build', join(dir, 'api', 'mcp.json'), COMMIT, '--root', root], err), 0);
  assert.equal(main(['check', dir, '--root', root], err), 1);
  assert.match(err.text, /mcp: planted is served by .+mod\.rs but index\.html does not list it/);

  // The landing built again names it; an llms.txt without its section is refused next.
  assert.equal(page([dir, COMMIT, '--root', root], sink()), 0);
  assert.deepEqual(check(dir, root), ['look_up', 'list_all', 'planted']);
  const llms = readFileSync(join(dir, 'llms.txt'), 'utf8');
  writeFileSync(join(dir, 'llms.txt'), llms.replace('## MCP tools', '## Other tools'));
  assert.throws(() => check(dir, root), /look_up is served by .+ but llms\.txt does not list it/);
  writeFileSync(join(dir, 'llms.txt'), llms);

  // The server loses it again: every surface that still lists it is refused, the API first.
  writeFileSync(source, MCP_SOURCE);
  assert.throws(() => check(dir, root), /planted is listed by api\/mcp\.json but .+ does not/);
  assert.equal(main(['build', join(dir, 'api', 'mcp.json'), COMMIT, '--root', root], sink()), 0);
  assert.throws(() => check(dir, root), /planted is listed by index\.html but .+ does not serve/);
});

test('main checks, reports and refuses bad use', () => {
  const { root, dir } = built();
  let err = sink();
  assert.equal(main(['check', dir, '--root', root], err), 0);
  assert.match(err.text, /^mcp: api\/mcp.json, the landing and llms.txt name all 2 tools\n$/);
  err = sink();
  assert.equal(main(['check', dir], err), 1, 'the real server is not the planted one');
  assert.match(err.text, /is served by crates\/sig-cli\/src\/mcp\/mod\.rs but api\/mcp\.json/);
  err = sink();
  assert.equal(main(['build', join(dir, 'x.json'), 'HEAD'], err), 1);
  assert.match(err.text, /'HEAD' is not a 40-hex commit/);
  for (const argv of [[], ['check'], ['build', 'x'], ['other', 'x']]) {
    err = sink();
    assert.equal(main(argv, err), 2);
    assert.match(err.text, /^usage:/);
  }
  const r = spawnSync(process.execPath, [join(ROOT, 'scripts', 'mcp.mjs')], { encoding: 'utf8' });
  assert.equal(r.status, 2);
  assert.match(r.stderr, /^usage:/);
});
