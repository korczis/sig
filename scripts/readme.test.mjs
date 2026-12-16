// Tests of scripts/readme.mjs (node --test; `just site-check` requires every line and branch of it
// to run): the derived regions over a planted tree with every kind of data, each refusal, the
// hook, the self-test, the command line, and this repository's own documents.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import {
  hook,
  label,
  main,
  NAMES,
  plan,
  REGIONS,
  render,
  run,
  scalar,
  selfTest,
  sources,
  tree,
  wrap,
} from './readme.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const SCRIPT = path.join(ROOT, 'scripts/readme.mjs');

const README = [
  '# Planted',
  '',
  ...Object.keys(REGIONS).flatMap((r) => [
    `<!-- derived:begin ${r} -->`,
    `<!-- derived:end ${r} -->`,
    '',
  ]),
  '<!-- derived:names mcp-tools -->',
  '| Tool | What |',
  '| --- | --- |',
  '| `know_search` | search |',
  '| `know_ask` | ask |',
  '',
  '<!-- derived:names webmcp-tools -->',
  '| Tool | What |',
  '| --- | --- |',
  '| `get_health` | the build |',
  '',
].join('\n');

const issue = (id, milestone, extra = []) =>
  [
    `id: "${id}"`,
    `milestone: "${milestone}"`,
    `title: "${id}; a #1 <step> \\"quoted\\""`,
    ...extra,
    '',
  ].join('\n');

/** The files of a planted repository with every kind of data the regions read. */
function files() {
  return {
    'README.md': README,
    'Cargo.toml': '[workspace]\nmembers = ["crates/sig-core", "crates/sig-cli"]\n',
    'crates/sig-core/Cargo.toml': 'name = "sig-core"\ndescription = "The core | pure."\n',
    'crates/sig-cli/Cargo.toml': 'name = "sig-cli"\ndescription = "The host."\n',
    'crates/sig-cli/src/main.rs': [
      'const USAGE: &str = "usage:',
      '  sig setup',
      '  sig run <kind> --text \\"<intent>\\"',
      '  sig dev <scan|list>";',
      '',
    ].join('\n'),
    'crates/sig-cli/src/mcp/mod.rs': [
      '    json!([',
      '        {"name": "know_search",',
      '        {"name": "know_ask",',
      '    "serverInfo": {"name": "sig", "title": "x"},',
      '',
    ].join('\n'),
    'crates/sig-core/src/lib.rs': [
      'enum Request {',
      '    #[serde(rename = "policy.read")]',
      '    Read,',
      '    #[serde(rename = "know.search")]',
      '    Search,',
      '}',
      '',
    ].join('\n'),
    'share/intents/a.answer.yaml': [
      '# comment',
      'kind: a.answer',
      'summary: Answer a question',
      'steps:',
      '  - { id: one }',
      '  - { id: two, requires: [one] }',
      '',
    ].join('\n'),
    'share/intents/a.answer.rhai': 'fn one() {}\n',
    'site/api/webmcp.json': JSON.stringify({ tools: [{ name: 'get_health' }] }),
    'site/api/openapi.json': JSON.stringify({ paths: { '/api/health.json': {} } }),
    '.ai/repo/features/README.md': '# Features\n',
    '.ai/repo/features/light.md':
      '---\nid: light\nshort_title: Light\nstatus: stable\nweight: 1\nheadline: "Light."\n---\n',
    '.ai/repo/features/heavy.md':
      '---\nid: heavy\nshort_title: Heavy\nstatus: beta\nweight: 9\nheadline: Heavy.\n---\n',
    '.ai/repo/adrs/README.md': '# ADRs\n',
    '.ai/repo/adrs/0001-first.md':
      '---\nid: adr-0001\ntitle: First\nstatus: accepted\ndate: 2026-12-10\n' +
      'tags:\n  - x\n---\n# 1\n',
    '.ai/repo/ci/gates.yaml': [
      'version: 1',
      'gates:',
      '  # a comment',
      '  - id: rust',
      '    job: rust',
      '    runs: cargo test',
      '    summary: it builds',
      '  - id: x',
      '    job: gates',
      '    runs: bash scripts/gates/x.sh',
      '    summary: "x holds"',
      '  - id: x-self-test',
      '    job: gates',
      '    runs: bash scripts/gates/x.sh --self-test',
      '    summary: x refuses',
      '  - id: gone',
      '    job: gates',
      '    runs: bash scripts/gone.sh',
      '    summary: gone',
      '  - id: published',
      '    job: gates',
      '    at-finish: true',
      '    runs: bash scripts/gates/x.sh --published',
      '    summary: served',
      'classes:',
      '  - id: everything',
      "    paths: ['**']",
      '',
    ].join('\n'),
    'scripts/gates/x.sh': 'true\n',
    '.github/workflows/ci.yml': [
      'name: CI',
      'on:',
      '  push:',
      '    name: not a job',
      'jobs:',
      '  rust:',
      '    name: Rust',
      '  gates:',
      '    name: Gates',
      '    steps:',
      '      - name: a step',
      '  lint:',
      '    runs-on: x',
      '',
    ].join('\n'),
    '.github/workflows/pages.yml': [
      'jobs:',
      '  ci:',
      '    uses: ./.github/workflows/ci.yml',
      '  build:',
      '    name: Build',
      '    needs: ci',
      '  deploy:',
      '    needs: [build, ci]',
      '',
    ].join('\n'),
    '.githooks/pre-commit': [
      '#!/usr/bin/env bash',
      '# runs majordomus doctor',
      'echo "majordomus is required"',
      'majordomus doctor || exit $?',
      'git diff --cached | node "$(pwd)/scripts/readme.mjs" --hook',
      '',
    ].join('\n'),
    '.githooks/pre-push': 'bash "$(pwd)/scripts/gates/x.sh" --pre-push\n',
    Justfile: [
      '# The file',
      'set shell := ["bash", "-c"]',
      '',
      'default:',
      '    just --list',
      '',
      '# Ask it',
      '# in two lines',
      'ask question audience="public":',
      '    true',
      '',
      '# Check it',
      'check: default',
      '    true',
      '',
    ].join('\n'),
    '.ai/repo/project/milestones/M1.yaml': 'id: "M1"\ntitle: "First"\norder: 2\n',
    '.ai/repo/project/milestones/M2.yaml': 'id: "M2"\ntitle: "Second"\norder: 1\n',
    '.ai/repo/project/milestones/M3.yaml': 'id: "M3"\ntitle: "Empty"\norder: 3\n',
    '.ai/repo/project/issues/I1.yaml': issue('I1', 'M1', [
      'completed_at: 2026-12-15',
      'started_at: x',
    ]),
    '.ai/repo/project/issues/I2.yaml': issue('I2', 'M1', ['depends_on: ["I1"]', 'started_at: x']),
    '.ai/repo/project/issues/I3.yaml': issue('I3', 'M2', ['depends_on: ["I1"]']),
    '.ai/repo/project/issues/I4.yaml': issue('I4', 'M2', ['depends_on: ["I2", "I3"]']),
  };
}

/** A planted repository in a temporary directory (not a git work tree), with `changes` applied. */
function plant(changes = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'sig-readme-fixture-'));
  for (const [f, text] of Object.entries({ ...files(), ...changes })) {
    if (text === null) continue;
    fs.mkdirSync(path.dirname(path.join(dir, f)), { recursive: true });
    fs.writeFileSync(path.join(dir, f), text);
  }
  fs.mkdirSync(path.join(dir, 'node_modules/x'), { recursive: true });
  fs.writeFileSync(path.join(dir, 'node_modules/x/README.md'), '<!-- derived:begin nothing -->\n');
  fs.symlinkSync(path.join(dir, 'README.md'), path.join(dir, 'LINK.md'));
  return dir;
}

function logger() {
  const lines = [];
  const log = (l) => lines.push(l);
  log.text = () => lines.join('\n');
  return log;
}

test('a planted tree is rewritten, then current, and the regions say what the data says', () => {
  const dir = plant();
  const log = logger();
  assert.equal(run(dir, { write: true, log }), 0);
  assert.match(log.text(), /1 file\(s\) with derived regions, 8 rewritten/);
  assert.equal(run(dir, { write: false, log }), 0);
  const md = fs.readFileSync(path.join(dir, 'README.md'), 'utf8').replace(/\n {2}(?=\S)/g, ' ');
  // glance: counts and links read from the data
  assert.match(md, /\*\*3 commands\*\*/);
  assert.match(md, /\*\*2 core operations\*\*.*`policy\.read`, `know\.search`/);
  assert.match(
    md,
    /\*\*1 intent\*\* .*\[`a\.answer`\]\(share\/intents\/a\.answer\.yaml\) \(2 steps: Answer/,
  );
  assert.match(md, /\[Heavy\]\(\.ai\/repo\/features\/heavy\.md\), \[Light\]/);
  assert.match(md, /and the plan: 1 of 4 issues done over 3 milestones/);
  // architecture: a command with choices lists them, a label is escaped for Mermaid
  assert.match(md, /cmd_dev\["sig dev: scan list"\]/);
  assert.match(md, /#quot;#lt;intent#gt;#quot;/);
  // gates: the figure and the table, hooks and jobs included
  assert.match(md, /job_lint\["job lint:<br\/>no gate"\]/);
  assert.match(md, /pages_ci --> pages_build/);
  assert.match(md, /pages_ci --> pages_deploy/);
  assert.match(md, /pre-commit:<br\/>majordomus doctor<br\/>scripts\/readme\.mjs --hook/);
  assert.match(
    md,
    /\| \[`x`\]\(scripts\/gates\/x\.sh\) \| CI job `gates`, `pre-push` hook \(`--pre-push`\) \|/,
  );
  assert.match(md, /\| \[`x-self-test`\]\(scripts\/gates\/x\.sh\) \| CI job `gates` \|/);
  assert.match(md, /\| `gone` \| CI job `gates` \|/);
  assert.match(md, /\| `rust` \| CI job `rust` \|/);
  assert.match(
    md,
    /\| \[`published`\]\(scripts\/gates\/x\.sh\) \| `majordomus finish`, `pre-push`/,
  );
  assert.match(md, /majordomus finish<br\/>--outcome completed:<br\/>published/);
  // plan: derived status, order, progress, the next ready issue
  assert.match(md, /1 done, 1 active, 1 ready, 1 blocked; the next ready issue is I3,/);
  assert.match(md, /\| \[M2\][^\n]*\n\| \[M1\][^\n]*\n\| \[M3\]/);
  assert.match(md, /`█████░░░░░` 1\/2 \| active/);
  assert.match(md, /`░░░░░░░░░░` 0\/2 \| planned/);
  assert.match(md, /`░░░░░░░░░░` 0\/0 \| planned/);
  assert.match(md, /class I1 done\s+class I2 active\s+class I3 ready\s+class I4 blocked/);
  assert.match(md, /I1#59; a #35;1<br\/>#lt;step#gt;<br\/>#quot;quoted#quot;/);
  assert.match(md, /I4\.yaml\) \| M2 \| [^|]+ \| blocked \| I2, I3 \|/);
  assert.match(md, /\| \[I1\][^\n]*\| none \|/);
  // recipes, crates, ADRs, features
  assert.match(md, /\| `just ask question audience="public"` \| Ask it in two lines \|/);
  assert.match(md, /\| `just check` \| Check it \|/);
  assert.doesNotMatch(md, /just default|just set/);
  assert.match(md, /\| \[`sig-core`\]\(crates\/sig-core\) \| The core \\\| pure\. \|/);
  assert.match(
    md,
    /\| \[0001\]\(\.ai\/repo\/adrs\/0001-first\.md\) \| First \| accepted \| 2026-12-10 \|/,
  );
  assert.match(md, /\| \[Heavy\][^\n]*\n\| \[Light\]/);
});

test('a finished plan names no next issue, and a milestone of done issues is done', () => {
  const done = ['completed_at: x'];
  const dir = plant({
    '.ai/repo/project/issues/I2.yaml': issue('I2', 'M1', ['depends_on: ["I1"]', ...done]),
    '.ai/repo/project/issues/I3.yaml': issue('I3', 'M2', done),
    '.ai/repo/project/issues/I4.yaml': issue('I4', 'M2', done),
  });
  const t = tree(dir);
  const { milestones } = plan(t);
  assert.deepEqual(
    milestones.map((m) => m.status),
    ['done', 'done', 'planned'],
  );
  assert.match(REGIONS.plan.render(t, 'README.md'), /4 done, 0 active, 0 ready, 0 blocked\./);
});

test('each malformed source is refused with the file that is wrong', () => {
  const cases = [
    [{ 'Cargo.toml': '[workspace]\n' }, /Cargo\.toml: no workspace members/],
    [
      { 'crates/sig-cli/Cargo.toml': 'name = "sig-cli"\n' },
      /crates\/sig-cli\/Cargo\.toml: no description/,
    ],
    [{ 'Cargo.toml': 'members = ["crates/sig-cli"]\n' }, /no crate sig-core in Cargo\.toml/],
    [{ 'crates/sig-cli/src/main.rs': 'fn main() {}\n' }, /main\.rs: no USAGE constant/],
    [{ 'crates/sig-core/src/lib.rs': 'pub fn eval() {}\n' }, /lib\.rs: no enum Request/],
    [{ '.ai/repo/adrs/0001-first.md': '# no front matter\n' }, /0001-first\.md: no front matter/],
    [
      { '.ai/repo/project/issues/I4.yaml': issue('I4', 'M2', ['depends_on: ["I9"]']) },
      /I4\.yaml: depends on I9/,
    ],
    [{ '.ai/repo/project/issues/I4.yaml': issue('I4', 'M9') }, /I4\.yaml: milestone M9 is missing/],
    [{ 'site/api/openapi.json': null }, /site\/api\/openapi\.json is missing/],
  ];
  for (const [changes, says] of cases) {
    const log = logger();
    assert.equal(run(plant(changes), { write: false, log }), 1, String(says));
    assert.match(log.text(), says);
  }
});

test('a region without its end or of no name, and a names mark that does not hold', () => {
  const bad = [
    '<!-- derived:begin plan -->',
    '<!-- derived:end gates -->',
    '<!-- derived:begin nothing -->',
    '<!-- derived:end nothing -->',
    '<!-- derived:names nothing -->',
    '<!-- derived:names api-files -->',
    '| File |',
    '| --- |',
    '| no backticks |',
    '| `api/other.json` |',
    '<!-- derived:names mcp-tools -->',
    '',
    '<!-- derived:begin crates -->',
  ].join('\n');
  const dir = plant({ 'README.md': bad });
  const log = logger();
  assert.equal(run(dir, { write: true, log }), 1);
  const text = log.text();
  assert.match(text, /README\.md:1: the region plan has no end marker of its own/);
  assert.match(text, /README\.md:3: no region is called nothing/);
  assert.match(text, /README\.md:5: no set of names is called nothing/);
  assert.match(text, /README\.md:6: the api-files table does not name api\/health\.json/);
  assert.match(text, /README\.md:6: the api-files table names api\/other\.json, which is not one/);
  assert.match(text, /README\.md:11: no table with rows follows the mcp-tools mark/);
  assert.match(text, /README\.md:13: the region crates has no end marker of its own/);
  assert.equal(fs.readFileSync(path.join(dir, 'README.md'), 'utf8'), bad);
});

test('the hook checks only when Markdown or data a region reads is staged, and rewrites', () => {
  const dir = plant();
  let log = logger();
  assert.equal(hook(dir, 'foo.txt\n\nsite/src/app.js\n', log), 0);
  assert.match(log.text(), /nothing staged that a derived region reads/);
  for (const staged of ['notes.md\n', 'Cargo.toml\n', 'share/intents/b.yaml\n']) {
    log = logger();
    const fresh = plant();
    assert.equal(hook(fresh, staged, log), 1, staged);
    assert.match(log.text(), /stale and are rewritten; review and stage them/);
    assert.equal(hook(fresh, staged, logger()), 0, staged);
  }
});

test('sources name every file and directory a region reads, and the generator itself', () => {
  const all = sources();
  for (const r of [...Object.values(REGIONS), ...Object.values(NAMES)]) {
    for (const f of r.reads) assert.ok(all.includes(f), f);
  }
  assert.ok(all.includes('scripts/readme.mjs'));
  assert.deepEqual(all, [...all].sort());
});

test('the self-test holds on a planted tree and fails where a defect cannot be planted', () => {
  const ok = plant();
  run(ok, { write: true, log: logger() });
  let log = logger();
  assert.equal(selfTest(ok, log), 0);
  assert.match(log.text(), /every case holds/);
  log = logger();
  assert.equal(selfTest(plant({ 'README.md': '# No regions\n' }), log), 1);
  assert.match(log.text(), /FAIL a hand edit inside a region is refused \(exit 0\)/);
  assert.match(log.text(), /readme --self-test: \d+ case\(s\) failed/);
});

test('wrap, label and scalar', () => {
  assert.equal(wrap('a b c', 3), 'a b\nc');
  assert.equal(wrap('a `b c` [d e](f g)', 3), 'a\n`b c`\n[d e](f g)');
  assert.equal(wrap('averylongword b', 4, '  '), 'averylongword\n  b');
  assert.equal(label('a `b` #1; "c" <d>', 100), 'a b #35;1#59; #quot;c#quot; #lt;d#gt;');
  assert.deepEqual(scalar('[]'), []);
  assert.deepEqual(scalar('["a", b]'), ['a', 'b']);
  assert.equal(scalar('"x: y"'), 'x: y');
  assert.equal(scalar(' plain '), 'plain');
});

test('a git work tree is read from git: an untracked file counts, a deleted one does not', () => {
  const dir = plant();
  const git = (...args) => execFileSync('git', args, { cwd: dir, stdio: 'ignore' });
  git('init', '-q');
  git('add', '-A');
  fs.rmSync(path.join(dir, 'Justfile'));
  fs.writeFileSync(path.join(dir, 'new.md'), '# new\n');
  const t = tree(dir);
  assert.ok(t.has('new.md'));
  assert.ok(!t.has('Justfile'));
  assert.ok(t.has('LINK.md'));
  // An unmerged path (a conflict) is listed by git once per stage, and read once.
  const blob = execFileSync('git', ['hash-object', '-w', 'README.md'], { cwd: dir })
    .toString()
    .trim();
  git('update-index', '--force-remove', 'README.md');
  execFileSync('git', ['update-index', '--index-info'], {
    cwd: dir,
    input: [1, 2, 3].map((n) => `100644 ${blob} ${n}\tREADME.md\n`).join(''),
  });
  assert.equal(tree(dir).files.filter((f) => f === 'README.md').length, 1);
  const walked = tree(plant());
  assert.ok(!walked.has('LINK.md') && !walked.has('node_modules/x/README.md'));
});

test('the command line: modes, --root, usage, and the hook reading stdin', () => {
  const dir = plant();
  let log = logger();
  assert.equal(main(['--root', dir, '--check'], { log }), 1);
  assert.match(log.text(), /STALE README\.md:3: glance \(run `just readme`\)/);
  assert.equal(main(['--root', dir], { log }), 0);
  assert.equal(main(['--root', dir, '--check'], { log }), 0);
  assert.equal(main(['--root', dir, '--hook'], { log, stdin: () => 'README.md\n' }), 0);
  log = logger();
  assert.equal(main(['--sources'], { log }), 0);
  assert.match(log.text(), /^\.ai\/repo\/adrs$/m);
  log = logger();
  assert.equal(main(['--check', '--hook'], { log }), 2);
  assert.match(log.text(), /^usage: node scripts\/readme\.mjs/);
  log = logger();
  assert.equal(main(['--root', plant(), '--self-test'], { log }), 1);
  const cli = spawnSync(process.execPath, [SCRIPT, '--hook', '--root', dir], {
    input: 'unrelated.txt\n',
    encoding: 'utf8',
  });
  assert.equal(cli.status, 0, cli.stderr);
  assert.match(cli.stdout, /nothing staged that a derived region reads/);
});

test('a target linked into a host cache is ignored like the directory it replaces', () => {
  // scripts/runner.sh cache links target into the runner's cache volume; git must not list that
  // link, or copyTree copies a directory and the self-test fails (Pages run 49878759524, EISDIR).
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'sig-readme-link-'));
  const cache = fs.mkdtempSync(path.join(os.tmpdir(), 'sig-readme-cache-'));
  execFileSync('git', ['init', '-q', dir]);
  fs.copyFileSync(path.join(ROOT, '.gitignore'), path.join(dir, '.gitignore'));
  fs.writeFileSync(path.join(dir, 'README.md'), '# Linked\n');
  fs.symlinkSync(cache, path.join(dir, 'target'));
  assert.deepEqual(tree(dir).files, ['.gitignore', 'README.md']);
  fs.rmSync(dir, { recursive: true, force: true });
  fs.rmSync(cache, { recursive: true, force: true });
});

test('this repository: every derived region is current, and its self-test holds', () => {
  const log = logger();
  assert.equal(main(['--check'], { log }), 0, log.text());
  assert.equal(selfTest(ROOT, logger()), 0);
  const t = tree(ROOT);
  const { text, stale, errors } = render(t, 'README.md');
  assert.deepEqual([stale, errors], [[], []]);
  assert.equal(text, t.read('README.md'));
});
