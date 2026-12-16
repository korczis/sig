#!/usr/bin/env node
// The existence matrix (rule fleet.capability-exists-on-every-surface, issue I013):
//   node scripts/gates/existence.mjs [--json] [--shrink] [--self-test] [--root DIR]
// For every feature under .ai/repo/features/ it derives, from the tree and never from a typed
// cell, whether the feature is tested, documented, enforced, on the page, deployed, and served by
// an API and an MCP tool. A feature names itself by the terms of its `## Existence` section
// (`- Terms: `a`, `b``); a cell holds when its sources name one of them. A cell that does not
// apply says why in the same section (`- api: not applicable, <reason>`).
// It fails on a gap that scripts/gates/existence-baseline.json does not list, on a listed gap
// that has closed (pay it: --shrink writes the shorter list), on a baseline entry for a cell
// that does not exist or does not apply, on a reason whose cell has evidence after all, and on
// a baseline that grew against the base commit (EXISTENCE_BASE, else the merge base with
// origin/main). --self-test plants each defect in a temporary copy and must see it refused.
// Node only, no dependency.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const COLUMNS = ['tested', 'documented', 'enforced', 'page', 'deployed', 'api', 'mcp'];
const FEATURES = '.ai/repo/features';
const BASELINE = 'scripts/gates/existence-baseline.json';
const GATES = '.ai/repo/ci/gates.yaml';
const PAGES = ['site/landing.html', 'site/layout.html'];
const SKIP = new Set(['.git', 'node_modules', 'target', '_site', 'dist']);

// --- the tree -----------------------------------------------------------------------------------

function git(root, args) {
  return execFileSync('git', args, {
    cwd: root,
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', 'pipe'],
  });
}

// Tracked files when the root is a git work tree's top, else every file of a walk.
function listFiles(root) {
  try {
    const top = git(root, ['rev-parse', '--show-toplevel']).trim();
    if (fs.realpathSync(top) === fs.realpathSync(root)) {
      return git(root, ['ls-files', '-z'])
        .split('\0')
        .filter((f) => f && fs.existsSync(path.join(root, f)));
    }
  } catch {
    // not a git work tree: walk it
  }
  const out = [];
  const walk = (dir) => {
    for (const entry of fs.readdirSync(path.join(root, dir), { withFileTypes: true })) {
      if (SKIP.has(entry.name)) continue;
      const rel = dir ? `${dir}/${entry.name}` : entry.name;
      if (entry.isDirectory()) walk(rel);
      else if (entry.isFile()) out.push(rel);
    }
  };
  walk('');
  return out.sort();
}

function tree(root) {
  const files = listFiles(root);
  const cache = new Map();
  const read = (f) => {
    if (!cache.has(f)) cache.set(f, fs.readFileSync(path.join(root, f), 'utf8'));
    return cache.get(f);
  };
  return { root, files, read, has: (f) => files.includes(f) };
}

// --- feature records ----------------------------------------------------------------------------

export function parseFeature(file, text) {
  const id = path.basename(file, '.md');
  const errors = [];
  const front = /^---\n([\s\S]*?)\n---\n/.exec(text);
  const title = front && /^short_title:\s*(.+)$/m.exec(front[1]);
  const section = /^## Existence\s*\n([\s\S]*?)(?=^## |(?![\s\S]))/m.exec(text);
  const terms = [];
  const reasons = {};
  if (!section) errors.push(`${file}: no "## Existence" section`);
  else {
    for (const line of section[1].split('\n')) {
      const t = /^- Terms:\s*(.+)$/.exec(line);
      if (t) {
        for (const m of t[1].matchAll(/`([^`]+)`/g)) terms.push(m[1]);
        continue;
      }
      const r = /^- ([a-z]+):\s*not applicable,\s*(\S.*)$/.exec(line);
      if (r) {
        if (!COLUMNS.includes(r[1]))
          errors.push(`${file}: "${r[1]}" is not a column (${COLUMNS.join(', ')})`);
        else reasons[r[1]] = r[2].trim();
        continue;
      }
      if (/^- /.test(line)) errors.push(`${file}: unreadable existence line "${line}"`);
    }
    if (!terms.length) errors.push(`${file}: "- Terms:" names no term in backticks`);
  }
  return { id, file, title: title ? title[1].trim() : id, terms, reasons, errors };
}

// --- the judges: one rule per column, each returning the first evidence found -------------------

function lineOf(text, index) {
  return text.slice(0, index).split('\n').length;
}

// The first place in `files` that names a term (case-insensitively), as "path:line".
function find(t, files, terms, { extra = [], slice = (x) => ({ text: x, offset: 0 }) } = {}) {
  for (const f of files) {
    const full = t.read(f);
    const { text, offset } = slice(full);
    const lower = text.toLowerCase();
    for (const needle of [...terms.map((x) => x.toLowerCase()), ...extra]) {
      const i = lower.indexOf(needle);
      if (i >= 0) return `${f}:${lineOf(full, offset + i)}`;
    }
  }
  return null;
}

// A Rust test invokes `sig <sub>` as an argument slice that starts with it: `&["<sub>"`.
function subcommandNeedles(terms) {
  return terms.flatMap((x) => {
    const m = /^sig ([a-z][a-z-]*)$/.exec(x);
    return m ? [`&["${m[1]}"`] : [];
  });
}

// The runners a gate's command reaches and the test sources each one runs.
function runners(t) {
  const rustTests = t.files.filter((f) => /^crates\/[^/]+\/tests\/.+\.rs$/.test(f));
  const rustUnits = t.files.filter(
    (f) => /^crates\/[^/]+\/src\/.+\.rs$/.test(f) && t.read(f).includes('#[cfg(test)]'),
  );
  const wasmScript = t.has('scripts/wasm.sh') ? t.read('scripts/wasm.sh') : '';
  const wasmChecks = [...wasmScript.matchAll(/node\s+(scripts\/\S+\.mjs)/g)]
    .map((m) => m[1])
    .filter((f) => t.has(f));
  const e2e = t.files.filter((f) => /^e2e\/tests\/.+\.ts$/.test(f));
  // A gate that runs `<script> --self-test` runs the script's own tests (scripts/runner.sh).
  const selfTests = (g) =>
    [...g.text.matchAll(/(scripts\/\S+)\s+--self-test/g)].map((m) => m[1]).filter(t.has);
  return [
    { id: 'cargo', when: /cargo (test|llvm-cov)/, files: [...rustTests, ...rustUnits] },
    { id: 'wasm', when: /scripts\/wasm\.sh/, files: wasmChecks },
    { id: 'playwright', when: /site-check|yarn test|playwright/, files: e2e },
    {
      id: 'self-test',
      when: /--self-test/,
      files: [...new Set(gates(t).flatMap(selfTests))],
      of: selfTests,
    },
  ];
}

// Only the part of a Rust source from its test module on counts as a test.
const testPart = (text) => {
  const i = text.indexOf('#[cfg(test)]');
  return i >= 0 ? { text: text.slice(i), offset: i } : { text: '', offset: 0 };
};

function testEvidence(t, files, terms) {
  for (const f of files) {
    const hit = find(t, [f], terms, {
      extra: subcommandNeedles(terms),
      slice: f.includes('/src/') ? testPart : undefined,
    });
    if (hit) return hit;
  }
  return null;
}

// gates.yaml, read just enough: each gate's id, runs and summary.
function gates(t) {
  if (!t.has(GATES)) return [];
  const out = [];
  let cur = null;
  t.read(GATES)
    .split('\n')
    .forEach((line, i) => {
      const id = /^ {2}- id:\s*(\S+)/.exec(line);
      if (id) out.push((cur = { id: id[1], line: i + 1, text: '' }));
      else if (/^\S/.test(line)) cur = null;
      else if (cur && /^ {4}(runs|summary):/.test(line)) cur.text += `${line}\n`;
    });
  return out;
}

export const JUDGES = {
  // A test that a runner runs names the feature (an argument list "<sub>" counts for `sig <sub>`);
  // a gate's `--self-test` of a script is a runner of that script.
  tested: (t, f) =>
    testEvidence(
      t,
      runners(t).flatMap((r) => r.files),
      f.terms,
    ),
  // README.md names it.
  documented: (t, f) => (t.has('README.md') ? find(t, ['README.md'], f.terms) : null),
  // A project rule names it, a gate's command or summary names it, or a gate runs a test that does.
  enforced: (t, f) => {
    const rules = t.files.filter((x) => /^\.ai\/repo\/rules\/project\/.+\.v\d+\.md$/.test(x));
    const byRule = find(t, rules, f.terms);
    if (byRule) return byRule;
    const all = runners(t);
    for (const g of gates(t)) {
      if (f.terms.some((x) => g.text.toLowerCase().includes(x.toLowerCase())))
        return `${GATES}:${g.line}`;
      for (const r of all.filter((x) => x.when.test(g.text))) {
        const hit = testEvidence(t, r.of ? r.of(g) : r.files, f.terms);
        if (hit) return `${GATES}:${g.line} (gate ${g.id} runs ${hit})`;
      }
    }
    return null;
  },
  // The site's landing or its shell names it (every entity also has its own derived page).
  page: (t, f) => find(t, PAGES.filter((p) => t.has(p)), f.terms),
  // The Pages build (scripts/site.sh) publishes it and the production suite (e2e/, run by
  // verify.yml against the live site) checks it.
  deployed: (t, f) => {
    const built = t.has('scripts/site.sh') ? find(t, ['scripts/site.sh'], f.terms) : null;
    const checked =
      built &&
      find(
        t,
        t.files.filter((x) => /^e2e\/tests\/.+\.ts$/.test(x)),
        f.terms,
      );
    return built && checked ? `${built} + ${checked}` : null;
  },
  // An OpenAPI document of the tree names the feature or a term.
  api: (t, f) =>
    find(
      t,
      t.files.filter((x) => /(^|\/)openapi\.json$/.test(x)),
      [...f.terms, f.id],
    ),
  // An MCP server of the tree names the feature or a term: a source that answers tools/list (the
  // stdio server), or a WebMCP catalogue (a webmcp.json whose tools a page registers with the
  // browser's agent through document.modelContext).
  mcp: (t, f) =>
    find(
      t,
      t.files.filter(
        (x) =>
          (/^crates\/.+\.rs$/.test(x) && t.read(x).includes('"tools/list"')) ||
          /(^|\/)webmcp\.json$/.test(x),
      ),
      [...f.terms, f.id],
    ),
};

// --- the gate -----------------------------------------------------------------------------------

function readBaseline(text, where) {
  const data = JSON.parse(text);
  if (!Array.isArray(data.gaps)) throw new Error(`${where}: "gaps" is not a list`);
  return data.gaps;
}

const key = (g) => `${g.feature}/${g.column}`;

function baseBaseline(root) {
  let base = process.env.EXISTENCE_BASE;
  try {
    if (!base) base = git(root, ['merge-base', 'HEAD', 'origin/main']).trim();
    return {
      base,
      gaps: readBaseline(git(root, ['show', `${base}:${BASELINE}`]), `${base}:${BASELINE}`),
    };
  } catch {
    return { base: base || 'origin/main', gaps: null };
  }
}

export function evaluate(root) {
  const t = tree(root);
  const errors = [];
  const notes = [];
  const features = t.files
    .filter((f) => f.startsWith(`${FEATURES}/`) && f.endsWith('.md') && !f.endsWith('/README.md'))
    .filter((f) => !f.slice(FEATURES.length + 1).includes('/'))
    .map((f) => parseFeature(f, t.read(f)));
  if (!features.length) errors.push(`no feature record under ${FEATURES}/`);
  for (const f of features) errors.push(...f.errors);

  let baseline = [];
  if (t.has(BASELINE)) {
    try {
      baseline = readBaseline(t.read(BASELINE), BASELINE);
    } catch (e) {
      errors.push(`${BASELINE}: ${e.message}`);
    }
  } else errors.push(`${BASELINE} is missing`);
  const listed = new Map(baseline.map((g) => [key(g), g]));

  const rows = features.map((f) => {
    const cells = {};
    for (const c of COLUMNS) {
      const evidence = f.terms.length ? JUDGES[c](t, f) : null;
      const reason = f.reasons[c];
      const entry = listed.get(`${f.id}/${c}`);
      if (reason) {
        cells[c] = { state: 'n/a', reason };
        if (evidence)
          errors.push(
            `${f.id}/${c}: declared not applicable, but ${evidence} is evidence: drop the reason`,
          );
        if (entry)
          errors.push(
            `${f.id}/${c}: listed in the baseline and declared not applicable: drop the entry`,
          );
      } else if (evidence) {
        cells[c] = { state: 'ok', evidence };
        if (entry)
          errors.push(
            `${f.id}/${c}: the listed gap is paid (${evidence}): ` +
              'node scripts/gates/existence.mjs --shrink',
          );
      } else {
        cells[c] = { state: 'gap', issue: entry?.issue ?? null };
        if (!entry) errors.push(`${f.id}/${c}: a new gap, not in ${BASELINE}`);
      }
    }
    return { id: f.id, title: f.title, file: f.file, terms: f.terms, cells };
  });

  const ids = new Set(features.map((f) => f.id));
  for (const g of baseline) {
    if (!ids.has(g.feature)) errors.push(`${BASELINE}: "${g.feature}" is no feature`);
    else if (!COLUMNS.includes(g.column)) errors.push(`${BASELINE}: "${g.column}" is no column`);
  }
  const seen = new Set();
  for (const g of baseline) {
    if (seen.has(key(g))) errors.push(`${BASELINE}: ${key(g)} is listed twice`);
    seen.add(key(g));
  }

  const { base, gaps: before } = baseBaseline(root);
  if (before === null)
    notes.push(`no baseline at ${base} to compare with; the growth check is skipped`);
  else {
    const was = new Set(before.map(key));
    const grown = baseline.filter((g) => !was.has(key(g)));
    for (const g of grown)
      errors.push(
        `${BASELINE}: ${key(g)} was added; the baseline may only shrink ` +
          `(base ${base.slice(0, 12)})`,
      );
    if (!grown.length)
      notes.push(
        `baseline ${baseline.length} gap(s), ${before.length} at base ${base.slice(0, 12)}`,
      );
  }
  return { rows, errors, notes, baseline };
}

function render({ rows, errors, notes }) {
  const out = [];
  out.push(`feature              ${COLUMNS.map((c) => c.padEnd(10)).join(' ')}`);
  for (const r of rows) {
    const cell = (c) => {
      const x = r.cells[c];
      const s = x.state === 'gap' ? `gap${x.issue ? ` ${x.issue}` : ''}` : x.state;
      return s.padEnd(10);
    };
    out.push(`${r.id.padEnd(20)} ${COLUMNS.map(cell).join(' ')}`);
  }
  out.push('', 'evidence:');
  for (const r of rows)
    for (const c of COLUMNS) {
      const x = r.cells[c];
      if (x.state === 'ok') out.push(`  ${r.id}/${c}: ${x.evidence}`);
      if (x.state === 'n/a') out.push(`  ${r.id}/${c}: not applicable, ${x.reason}`);
    }
  for (const n of notes) out.push(`note: ${n}`);
  const gaps = rows.flatMap((r) => COLUMNS.filter((c) => r.cells[c].state === 'gap'));
  out.push(`${rows.length} feature(s), ${gaps.length} gap(s), ${errors.length} error(s)`);
  for (const e of errors) out.push(`ERROR ${e}`);
  return out.join('\n');
}

function shrink(root) {
  const { rows } = evaluate(root);
  const file = path.join(root, BASELINE);
  const data = JSON.parse(fs.readFileSync(file, 'utf8'));
  const open = new Set(
    rows.flatMap((r) =>
      COLUMNS.filter((c) => r.cells[c].state === 'gap').map((c) => `${r.id}/${c}`),
    ),
  );
  const kept = data.gaps.filter((g) => open.has(key(g)));
  fs.writeFileSync(file, `${JSON.stringify({ ...data, gaps: kept }, null, 2)}\n`);
  console.log(
    `existence: ${data.gaps.length - kept.length} paid gap(s) removed, ${kept.length} left`,
  );
}

// --- self-test ----------------------------------------------------------------------------------

function copyTree(from, to) {
  for (const f of listFiles(from)) {
    fs.mkdirSync(path.dirname(path.join(to, f)), { recursive: true });
    fs.copyFileSync(path.join(from, f), path.join(to, f));
  }
}

function selfTest(root) {
  const cases = [];
  const run = (name, prepare, expect) => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'sig-existence-'));
    try {
      copyTree(root, dir);
      const env = prepare(dir) ?? {};
      const saved = process.env.EXISTENCE_BASE;
      if (env.base) process.env.EXISTENCE_BASE = env.base;
      else delete process.env.EXISTENCE_BASE;
      const { errors } = evaluate(dir);
      if (saved === undefined) delete process.env.EXISTENCE_BASE;
      else process.env.EXISTENCE_BASE = saved;
      const ok = expect === null ? errors.length === 0 : errors.some((e) => e.includes(expect));
      cases.push({ name, ok, errors });
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  };
  const edit = (dir, f, fn) =>
    fs.writeFileSync(path.join(dir, f), fn(fs.readFileSync(path.join(dir, f), 'utf8')));
  const commit = (dir) => {
    const g = (...a) =>
      git(dir, [
        '-c',
        'core.hooksPath=/dev/null',
        '-c',
        'user.name=t',
        '-c',
        'user.email=t@example.invalid',
        ...a,
      ]);
    g('init', '-q');
    g('add', '-A');
    g('commit', '-q', '-m', 'base');
    return g('rev-parse', 'HEAD').trim();
  };
  // The planted term is built here, never written out: this file is a test of the self-test
  // runner, so a literal term would be its own evidence.
  const term = ['planted', 'term', 'nothing', 'names'].join('-');
  const planted = (dir) =>
    fs.writeFileSync(
      path.join(dir, FEATURES, 'planted.md'),
      `---\nschema: feature/v1\nid: planted\n---\n\n## Existence\n\n- Terms: \`${term}\`\n`,
    );
  const { rows } = evaluate(root);
  const documented = rows.find((r) => r.cells.documented.state === 'ok');

  run('the tree as it is passes', () => {}, null);
  run('a planted feature with no evidence is a new gap', planted, 'planted/tested: a new gap');
  run(
    'a feature that loses its evidence is a new gap',
    (dir) =>
      edit(dir, 'README.md', (s) =>
        documented.terms.reduce(
          (acc, term) =>
            acc.replace(new RegExp(term.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'gi'), 'xxxx'),
          s,
        ),
      ),
    `${documented.id}/documented: a new gap`,
  );
  run(
    'a baseline that grows is refused',
    (dir) => {
      const base = commit(dir);
      planted(dir);
      edit(dir, BASELINE, (s) => {
        const data = JSON.parse(s);
        data.gaps.push(...COLUMNS.map((column) => ({ feature: 'planted', column })));
        return JSON.stringify(data);
      });
      return { base };
    },
    'planted/tested was added; the baseline may only shrink',
  );
  run(
    'a listed gap that is paid is refused until the entry goes',
    (dir) =>
      edit(dir, BASELINE, (s) => {
        const data = JSON.parse(s);
        data.gaps.push({ feature: documented.id, column: 'documented' });
        return JSON.stringify(data);
      }),
    `${documented.id}/documented: the listed gap is paid`,
  );
  run(
    'a reason whose cell has evidence is refused',
    (dir) =>
      edit(dir, documented.file, (s) =>
        s.replace(/^- Terms:/m, '- documented: not applicable, planted\n- Terms:'),
      ),
    `${documented.id}/documented: declared not applicable, but`,
  );
  run(
    'a WebMCP catalogue that names a term is MCP evidence',
    (dir) => {
      fs.writeFileSync(
        path.join(dir, FEATURES, 'planted.md'),
        '---\nschema: feature/v1\nid: planted\n---\n\n## Existence\n\n' +
          `- Terms: \`${term}\`\n- mcp: not applicable, planted\n`,
      );
      fs.mkdirSync(path.join(dir, 'planted'), { recursive: true });
      fs.writeFileSync(
        path.join(dir, 'planted', 'webmcp.json'),
        `{"tools": [{"name": "planted", "description": "${term}"}]}\n`,
      );
    },
    'planted/mcp: declared not applicable, but planted/webmcp.json:1 is evidence',
  );
  run(
    'a record without terms is refused',
    (dir) => edit(dir, documented.file, (s) => s.replace(/^- Terms:.*$/m, '')),
    'names no term in backticks',
  );

  let failed = 0;
  for (const c of cases) {
    console.log(`${c.ok ? 'ok  ' : 'FAIL'} ${c.name}`);
    if (!c.ok) {
      failed += 1;
      for (const e of c.errors) console.log(`     ${e}`);
    }
  }
  console.log(`existence --self-test: ${cases.length - failed}/${cases.length} case(s) hold`);
  return failed ? 1 : 0;
}

// --- main ---------------------------------------------------------------------------------------

function main(argv) {
  const at = argv.indexOf('--root');
  const root = path.resolve(
    at >= 0 ? argv[at + 1] : path.join(path.dirname(fileURLToPath(import.meta.url)), '../..'),
  );
  if (argv.includes('--self-test')) return selfTest(root);
  if (argv.includes('--shrink')) {
    shrink(root);
    return 0;
  }
  const result = evaluate(root);
  if (argv.includes('--json'))
    console.log(JSON.stringify({ columns: COLUMNS, ...result }, null, 2));
  else console.log(render(result));
  return result.errors.length ? 1 : 0;
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  process.exitCode = main(process.argv.slice(2));
}
