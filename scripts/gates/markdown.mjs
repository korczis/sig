#!/usr/bin/env node
// The Markdown gate (rule fleet.public-surfaces-stay-modern, issue I021):
//   node scripts/gates/markdown.mjs [--root DIR] [--baseline FILE] [--base REF] [--staged]
//                                   [--self-test]
// Judges every tracked Markdown file outside .ai/repo/rules/vendor/ (README.md and the rest of
// the public layer, which the site renders as its record pages) with these checks:
//   markdown.link           a relative link or image (`[t](path)`, `[ref]: path`, outside code)
//                           names a path that does not exist
//   markdown.anchor         a fragment (`#part`, `file.md#part`) names no heading of its Markdown
//                           target (GitHub's slug or the site's, scripts/markdown.mjs) and no id
//   markdown.heading-skip   a heading more than one level below the heading before it, or a
//                           first heading below h2
//   markdown.derived        a derived region (figures, tables, counts) is stale against its data
//                           (scripts/readme.mjs --check)
// A failure is refused unless scripts/gates/markdown-baseline.json lists its check and file, and
// that baseline may only shrink (scripts/gates/baseline.mjs: a listed check that passes must
// leave it; the base is --base, MARKDOWN_BASE, else the merge base with origin/main).
// --staged reads paths on stdin (the pre-commit hook) and judges only those Markdown files, for
// links, anchors and headings; what is staged must not add a failure the baseline does not list.
// --self-test plants each defect in a temporary copy of the tree and must see it refused.
// Exit 0 holds, 1 refused, 2 usage. Node only, no dependency.
import { execFileSync, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { baseBaseline, judge, readBaseline } from './baseline.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const BASELINE = 'scripts/gates/markdown-baseline.json';
const EXCLUDE = [/^\.ai\/repo\/rules\/vendor\//, /^\.ai\/local\//, /(^|\/)node_modules\//];
const SKIP = new Set(['.git', 'node_modules', 'target', '_site', 'dist']);
export const CHECKS = ['markdown.link', 'markdown.anchor', 'markdown.heading-skip',
  'markdown.derived'];

function usage(msg) {
  process.stderr.write(`markdown: ${msg}\nusage: node scripts/gates/markdown.mjs [--root DIR] ` +
    '[--baseline FILE] [--base REF] [--staged] [--self-test]\n');
  process.exit(2);
}

// --- the tree -----------------------------------------------------------------------------------

/** Tracked files when the root is a git work tree's top, else every file of a walk. */
export function listFiles(root) {
  try {
    const top = execFileSync('git', ['rev-parse', '--show-toplevel'],
      { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
    if (fs.realpathSync(top) === fs.realpathSync(root)) {
      return execFileSync('git', ['ls-files', '-z'], { cwd: root, encoding: 'utf8' })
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

export const published = (f) => f.endsWith('.md') && !EXCLUDE.some((re) => re.test(f));

// --- one file -----------------------------------------------------------------------------------

/** GitHub's heading slug: lower case, punctuation dropped, spaces as dashes. */
export function githubSlug(text) {
  return text.toLowerCase().replace(/[^\p{L}\p{N}\s_-]/gu, '').replace(/\s/g, '-');
}

/** The site's heading id (scripts/markdown.mjs anchor). */
export function siteSlug(text) {
  return String(text).toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
}

/** A heading's text as rendered: links, code marks and emphasis reduced to their text. */
function plain(text) {
  return text
    .replace(/!?\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/[`*_~]/g, '')
    .replace(/<[^>]+>/g, '')
    .trim();
}

/**
 * Parse one Markdown text: its headings (level, text, line), the ids a fragment may name, and
 * its links (target, line), outside front matter, fences, inline code and HTML comments.
 */
export function parse(text) {
  const lines = text.split('\n');
  const headings = [];
  const links = [];
  const ids = new Set();
  const seen = new Map();
  let fence = null;
  let i = 0;
  if (lines[0] === '---') {
    const end = lines.indexOf('---', 1);
    if (end > 0) i = end + 1;
  }
  let comment = false;
  for (; i < lines.length; i++) {
    const raw = lines[i];
    const f = raw.match(/^\s{0,3}(`{3,}|~{3,})/);
    if (fence) {
      if (f && f[1][0] === fence[0] && f[1].length >= fence.length) fence = null;
      continue;
    }
    if (f) {
      fence = f[1];
      continue;
    }
    let line = raw;
    if (comment) {
      const end = line.indexOf('-->');
      if (end < 0) continue;
      line = line.slice(end + 3);
      comment = false;
    }
    line = line.replace(/<!--[\s\S]*?-->/g, '');
    const open = line.indexOf('<!--');
    if (open >= 0) {
      line = line.slice(0, open);
      comment = true;
    }
    line = line.replace(/(`+)[\s\S]*?\1/g, '');
    for (const m of line.matchAll(/\b(?:id|name)=["']([^"']+)["']/g)) ids.add(m[1]);
    const h = line.match(/^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$/);
    if (h) {
      const t = plain(h[2]);
      headings.push({ level: h[1].length, text: t, line: i + 1 });
      const g = githubSlug(t);
      const n = seen.get(g) ?? 0;
      seen.set(g, n + 1);
      ids.add(n ? `${g}-${n}` : g);
      ids.add(siteSlug(t));
    }
    const def = line.match(/^\s{0,3}\[[^\]]+\]:\s*(<[^>]*>|\S+)/);
    if (def) links.push({ target: def[1].replace(/^<|>$/g, ''), line: i + 1 });
    for (const m of line.matchAll(/!?\[(?:[^\]\\]|\\.)*\]\(\s*(<[^>]*>|[^\s)]+)(?:\s+"[^"]*")?\s*\)/g)) {
      links.push({ target: m[1].replace(/^<|>$/g, ''), line: i + 1 });
    }
  }
  return { headings, links, ids };
}

/** Every finding of one file: { check, file, line, message }. */
export function checkFile(root, file, cache) {
  const parsed = (rel) => {
    if (!cache.has(rel)) cache.set(rel, parse(fs.readFileSync(path.join(root, rel), 'utf8')));
    return cache.get(rel);
  };
  const out = [];
  const { headings, links } = parsed(file);
  let prev = 0;
  for (const h of headings) {
    const limit = prev === 0 ? 2 : prev + 1;
    if (h.level > limit) {
      out.push({ check: 'markdown.heading-skip', file, line: h.line,
        message: `h${h.level} "${h.text}" follows ${prev ? `h${prev}` : 'no heading'}` });
    }
    prev = h.level;
  }
  for (const { target, line } of links) {
    if (/^[a-z][a-z0-9+.-]*:/i.test(target) || target.startsWith('//')) continue;
    const hashAt = target.indexOf('#');
    const rawPath = hashAt < 0 ? target : target.slice(0, hashAt);
    const frag = hashAt < 0 ? null : target.slice(hashAt + 1);
    let rel = file;
    if (rawPath) {
      let p;
      try {
        p = decodeURIComponent(rawPath.split('?')[0]);
      } catch {
        p = rawPath;
      }
      rel = p.startsWith('/') ? p.slice(1) : path.posix.join(path.posix.dirname(file), p);
      rel = path.posix.normalize(rel).replace(/\/$/, '');
      if (rel.startsWith('..') || !fs.existsSync(path.join(root, rel))) {
        out.push({ check: 'markdown.link', file, line, message: `${target}: no such path` });
        continue;
      }
    }
    if (frag && rel.endsWith('.md') && fs.statSync(path.join(root, rel)).isFile()) {
      let id = frag;
      try {
        id = decodeURIComponent(frag);
      } catch {
        // keep it as written
      }
      if (!parsed(rel).ids.has(id) && !parsed(rel).ids.has(id.toLowerCase())) {
        out.push({ check: 'markdown.anchor', file, line,
          message: `${target}: ${rel} has no heading or id "${id}"` });
      }
    }
  }
  return out;
}

// --- the gate -----------------------------------------------------------------------------------

/** Run the checks; returns { findings, files, derived } (derived: the readme check's output). */
export function scan(root, { only = null, derived = true } = {}) {
  const files = listFiles(root).filter(published).filter((f) => !only || only.has(f));
  const cache = new Map();
  const findings = files.flatMap((f) => checkFile(root, f, cache));
  let derivedOut = '';
  if (derived) {
    const readme = path.join(root, 'scripts/readme.mjs');
    if (fs.existsSync(readme)) {
      // By its real path: readme.mjs runs only when argv[1] is its own URL (/var is a link).
      const real = fs.realpathSync(readme);
      const r = spawnSync(process.execPath, [real, '--check', '--root', fs.realpathSync(root)],
        { encoding: 'utf8' });
      if (r.status !== 0 || !/^readme: /m.test(r.stdout)) {
        derivedOut = `${r.stdout}${r.stderr}`.trim();
        findings.push({ check: 'markdown.derived', file: null, line: 0,
          message: `scripts/readme.mjs --check failed (just readme rewrites it):\n${derivedOut}` });
      }
    }
  }
  return { findings, files };
}

function run(argv) {
  let root = path.resolve(HERE, '../..');
  let baselineFile = null;
  let base = process.env.MARKDOWN_BASE || null;
  let baseFile = null;
  let staged = false;
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--root') root = path.resolve(argv[++i] ?? usage('--root needs a directory'));
    else if (a === '--baseline') baselineFile = argv[++i] ?? usage('--baseline needs a file');
    else if (a === '--base') base = argv[++i] ?? usage('--base needs a ref');
    else if (a === '--base-baseline') baseFile = argv[++i] ?? usage('--base-baseline needs a file');
    else if (a === '--staged') staged = true;
    else usage(`unknown argument ${a}`);
  }
  baselineFile ??= path.join(root, BASELINE);
  const only = staged
    ? new Set(fs.readFileSync(0, 'utf8').split('\n').map((s) => s.trim()).filter(published))
    : null;
  if (only && only.size === 0) {
    console.log('markdown: no published Markdown staged');
    return 0;
  }
  const { findings, files } = scan(root, { only, derived: !staged });
  let baseline;
  try {
    baseline = readBaseline(baselineFile);
  } catch (e) {
    usage(`cannot read the baseline: ${e.message}`);
  }
  const failures = new Map();
  for (const f of findings) {
    const e = failures.get(f.check) ?? { locations: [], unlocated: false };
    if (f.file) {
      if (!e.locations.includes(f.file)) e.locations.push(f.file);
    } else e.unlocated = true;
    failures.set(f.check, e);
  }
  const baseData = baseFile ? JSON.parse(fs.readFileSync(baseFile, 'utf8'))
    : baseBaseline(root, BASELINE, base);
  let { refusals, covered } = judge({ failures, known: new Set(CHECKS), baseline,
    key: 'files', base: baseData });
  if (staged) {
    // Only part of the tree was judged: what the baseline lists elsewhere is not stale.
    refusals = refusals.filter((r) => /which the baseline does not list|cannot see/.test(r));
  }
  for (const f of findings) {
    const at = f.file ? `${f.file}:${f.line}` : '(tree)';
    const listed = covered.some((c) => c.startsWith(`${f.check} ${f.file} `));
    console.log(`${listed ? 'listed' : 'FAIL  '} ${f.check} ${at}: ${f.message}`);
  }
  if (refusals.length) {
    for (const r of refusals) console.error(`markdown: refused: ${r}`);
    console.error(`markdown: ${refusals.length} refusal(s) over ${files.length} file(s) ` +
      `(baseline ${path.relative(root, baselineFile)})`);
    return 1;
  }
  console.log(`markdown: ${files.length} file(s): every link, anchor, heading level and derived ` +
    `region holds, ${covered.length} listed failure(s) in the baseline ` +
    `(${baseline.entries.length} entr${baseline.entries.length === 1 ? 'y' : 'ies'})`);
  return 0;
}

// --- the self-test ------------------------------------------------------------------------------

function selfTest() {
  const root = path.resolve(HERE, '../..');
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'sig-markdown-test-'));
  const tree = path.join(tmp, 'tree');
  let failures = 0;
  const copy = () => {
    fs.rmSync(tree, { recursive: true, force: true });
    const own = ['scripts/gates/markdown.mjs', 'scripts/gates/baseline.mjs', BASELINE];
    for (const f of new Set([...listFiles(root), ...own])) {
      fs.mkdirSync(path.join(tree, path.dirname(f)), { recursive: true });
      fs.copyFileSync(path.join(root, f), path.join(tree, f));
    }
  };
  const append = (rel, text) => fs.appendFileSync(path.join(tree, rel), text);
  const baselineOf = (entries) => {
    const f = path.join(tmp, 'baseline.json');
    fs.writeFileSync(f, JSON.stringify({ version: 1, entries }));
    return f;
  };
  const expect = (want, says, name, args = [], input = '') => {
    const r = spawnSync(process.execPath, [fileURLToPath(import.meta.url), '--root', tree,
      '--base-baseline', path.join(tmp, 'base.json'), ...args], { encoding: 'utf8', input });
    const out = `${r.stdout}${r.stderr}`;
    if (r.status === want && out.includes(says)) console.log(`ok   ${name} (exit ${r.status})`);
    else {
      console.log(`FAIL ${name}: exit ${r.status}, expected ${want} saying '${says}'`);
      console.log(out.replace(/^/gm, '     '));
      failures++;
    }
  };
  try {
    // The base commit's baseline: the tree's own, so the unchanged copy has not grown.
    fs.copyFileSync(path.join(root, BASELINE), path.join(tmp, 'base.json'));
    copy();
    expect(0, 'markdown: ', 'the tree as it is passes with its baseline');
    copy();
    append('README.md', '\nSee [the planted page](docs/no-such-page.md).\n');
    expect(1, 'markdown.link: fails at README.md', 'a broken relative link is refused');
    copy();
    append('README.md', '\nSee [the planted part](#no-such-heading).\n');
    expect(1, 'markdown.anchor: fails at README.md', 'a broken anchor is refused');
    copy();
    append('README.md', '\nSee [the license](LICENSE.md#no-such-heading).\n');
    expect(1, 'markdown.anchor: fails at README.md', 'a broken anchor into another file is refused');
    copy();
    append('README.md', '\n## Planted\n\n#### Too deep\n');
    expect(1, 'markdown.heading-skip: fails at README.md', 'a skipped heading level is refused');
    copy();
    append('README.md', '\n```\n[inside a fence](no/such/file.md)\n#### not a heading\n```\n' +
      '`[inline](no/such/file.md)`\n<!-- [a comment](no/such/file.md) -->\n' +
      '[outside](https://example.org/#x) and [self](#planted-part)\n\n## Planted part\n');
    expect(0, 'markdown: ', 'code, comments, external links and a real anchor are not findings');
    copy();
    {
      // As scripts/readme.mjs plants it: a line inside a region, after its generated comment.
      const readme = path.join(tree, 'README.md');
      const text = fs.readFileSync(readme, 'utf8');
      const planted = text.replace(/(<!-- derived:begin [a-z-]+ -->\n<!--[^\n]*\n)/, '$1planted\n');
      if (planted === text) throw new Error('README.md has no derived region to plant in');
      fs.writeFileSync(readme, planted);
    }
    expect(1, 'markdown.derived: fails', 'a stale derived region is refused');
    copy();
    expect(1, 'markdown.link: passes now', 'a listed check that passes must leave the baseline',
      ['--baseline', baselineOf([{ check: 'markdown.link', files: ['README.md'], issue: 'I021' }])]);
    copy();
    append('README.md', '\nSee [the planted page](docs/no-such-page.md).\n');
    fs.writeFileSync(path.join(tmp, 'base.json'), JSON.stringify({ version: 1, entries: [] }));
    expect(1, 'the baseline grew against the base commit', 'a grown baseline is refused',
      ['--baseline', baselineOf([{ check: 'markdown.link', files: ['README.md'], issue: 'I021' }])]);
    fs.copyFileSync(path.join(root, BASELINE), path.join(tmp, 'base.json'));
    expect(1, 'needs "issue"', 'an entry without its issue is refused',
      ['--baseline', baselineOf([{ check: 'markdown.link', files: ['README.md'] }])]);
    copy();
    append('crates/README.md', '\nSee [the planted page](no-such-page.md).\n');
    append('README.md', '\nSee [the planted page](docs/no-such-page.md).\n');
    expect(1, 'markdown.link: fails at crates/README.md',
      'the hook judges a staged file', ['--staged'], 'crates/README.md\nCargo.toml\n');
    expect(0, 'markdown: ', 'the hook ignores what is not staged', ['--staged'], 'Cargo.toml\n');
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
  if (failures) {
    console.error(`markdown --self-test: ${failures} case(s) failed`);
    return 1;
  }
  console.log('markdown --self-test: every case holds');
  return 0;
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const argv = process.argv.slice(2);
  process.exit(argv.includes('--self-test') ? selfTest() : run(argv));
}
