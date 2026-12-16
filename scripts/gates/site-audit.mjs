#!/usr/bin/env node
// The site gate (rule fleet.public-surfaces-stay-modern, issue I021): the owner's site-audit,
// vendored under scripts/vendor/site-audit/, judged against a baseline that only shrinks.
//   node scripts/gates/site-audit.mjs --build DIR   the built site, served under the production
//                                                    base path (/sig/) as GitHub Pages serves it
//   node scripts/gates/site-audit.mjs --url URL     a served site (production after a deploy)
//   node scripts/gates/site-audit.mjs --report FILE judge an audit's JSON report only
//   node scripts/gates/site-audit.mjs --self-test [--build DIR]
// Options: --site-url URL (production, default https://korczis.github.io/sig/), --node-modules
// DIR (playwright-core and axe-core, default e2e/node_modules), --baseline FILE (default
// scripts/gates/site-audit-baseline.json), --base REF (SITE_AUDIT_BASE, else the merge base with
// origin/main), --json FILE (keep the report).
// The audit runs in Chromium with axe-core and sig's in-page functions (--axe
// --require-functions all). A failing check (FAIL or ERROR) is refused unless the baseline lists
// its check id and every page it fails on (the path that starts each evidence line: the page, or
// for links.resolve the broken target); a listed check or
// page that passes must leave the baseline, and the baseline may not grow against the base
// (scripts/gates/baseline.mjs). An incomplete audit is refused. The vendored copy must match the
// sha256 that scripts/vendor/site-audit/VERSION records.
// --self-test judges planted reports (no browser); with --build it also audits the build, sees
// it pass with the baseline and fail without it (pass, when the baseline lists nothing), and
// audits a copy with a page that lost its canonical and a broken link under 44 px, which must be
// refused.
// Exit 0 holds, 1 refused, 2 usage or environment.
import { spawn } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { baseBaseline, judge, readBaseline } from './baseline.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '../..');
const BASELINE = 'scripts/gates/site-audit-baseline.json';
const SITE_URL = 'https://korczis.github.io/sig/';
const TYPES = {
  '.html': 'text/html; charset=utf-8', '.css': 'text/css', '.js': 'text/javascript',
  '.mjs': 'text/javascript', '.json': 'application/json', '.txt': 'text/plain; charset=utf-8',
  '.xml': 'application/xml', '.png': 'image/png', '.svg': 'image/svg+xml', '.ico': 'image/x-icon',
  '.woff2': 'font/woff2', '.wasm': 'application/wasm', '.webmanifest': 'application/manifest+json',
};

class Usage extends Error {}

function parseArgs(argv) {
  const o = {
    siteUrl: SITE_URL, nodeModules: path.join(ROOT, 'e2e/node_modules'),
    baseline: path.join(ROOT, BASELINE), base: process.env.SITE_AUDIT_BASE || null,
    vendor: path.join(ROOT, 'scripts/vendor/site-audit'), baseBaseline: null,
  };
  const val = (i, flag) => {
    if (argv[i] === undefined || argv[i].startsWith('--')) throw new Usage(`${flag} needs a value`);
    return argv[i];
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--build') o.build = path.resolve(val(++i, a));
    else if (a === '--url') o.url = val(++i, a);
    else if (a === '--report') o.report = val(++i, a);
    else if (a === '--site-url') o.siteUrl = val(++i, a);
    else if (a === '--node-modules') o.nodeModules = path.resolve(val(++i, a));
    else if (a === '--baseline') o.baseline = path.resolve(val(++i, a));
    else if (a === '--base') o.base = val(++i, a);
    else if (a === '--base-baseline') o.baseBaseline = path.resolve(val(++i, a));
    else if (a === '--vendor') o.vendor = path.resolve(val(++i, a));
    else if (a === '--json') o.json = path.resolve(val(++i, a));
    else if (a === '--self-test') o.selfTest = true;
    else throw new Usage(`unknown argument ${a}`);
  }
  if (!o.siteUrl.endsWith('/')) o.siteUrl += '/';
  const modes = ['build', 'url', 'report'].filter((k) => o[k]);
  if (!o.selfTest && modes.length !== 1) throw new Usage('give one of --build, --url, --report');
  return o;
}

// --- the vendored audit -------------------------------------------------------------------------

/** The vendored site-audit.cjs, after its sha256 matched the one VERSION records. */
export function vendored(dir) {
  const file = path.join(dir, 'site-audit.cjs');
  const version = fs.readFileSync(path.join(dir, 'VERSION'), 'utf8');
  const want = version.match(/^sha256:\s*([0-9a-f]{64})\s+site-audit\.cjs$/m);
  if (!want) throw new Usage(`${dir}/VERSION records no sha256 for site-audit.cjs`);
  const got = crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
  if (got !== want[1]) {
    throw new Usage(`${file} is not the vendored copy (sha256 ${got}, VERSION records ` +
      `${want[1]}); refresh it as VERSION says, never edit it in place`);
  }
  return file;
}

/** Serve DIR under the site URL's path as GitHub Pages does; resolves { url, close }. */
export function serve(dir, siteUrl) {
  const prefix = new URL(siteUrl).pathname;
  const notFound = path.join(dir, '404.html');
  const server = http.createServer((req, res) => {
    const u = new URL(req.url, 'http://local');
    let rel = decodeURIComponent(u.pathname);
    const send404 = () => {
      res.writeHead(404, { 'content-type': TYPES['.html'] });
      res.end(rel.startsWith(prefix) && fs.existsSync(notFound) ? fs.readFileSync(notFound) : '');
    };
    if (!rel.startsWith(prefix) && `${rel}/` !== prefix) return send404();
    if (`${rel}/` === prefix) {
      res.writeHead(301, { location: prefix });
      return res.end();
    }
    rel = rel.slice(prefix.length);
    let file = path.join(dir, rel);
    if (!file.startsWith(dir)) return send404();
    if (fs.existsSync(file) && fs.statSync(file).isDirectory()) {
      if (!u.pathname.endsWith('/')) {
        res.writeHead(301, { location: `${u.pathname}/${u.search}` });
        return res.end();
      }
      file = path.join(file, 'index.html');
    }
    if (!fs.existsSync(file) || !fs.statSync(file).isFile()) return send404();
    res.writeHead(200, { 'content-type': TYPES[path.extname(file)] ?? 'application/octet-stream' });
    return res.end(fs.readFileSync(file));
  });
  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      resolve({
        url: `http://127.0.0.1:${server.address().port}${prefix}`,
        close: () => new Promise((r) => server.close(r)),
      });
    });
  });
}

/** Run the audit of url; resolves the parsed JSON report and the audit's exit code. */
function audit(o, url, jsonFile, extra = []) {
  const args = [vendored(o.vendor), url, '--site-url', o.siteUrl, '--axe', '--require-functions',
    'all', '--node-modules', o.nodeModules, '--json', jsonFile, '--quiet', ...extra];
  return new Promise((resolve, reject) => {
    const child = spawn(process.execPath, args, { stdio: ['ignore', 'inherit', 'inherit'] });
    child.on('error', reject);
    child.on('exit', (code) => {
      if (code === 2 || !fs.existsSync(jsonFile)) {
        reject(new Usage(`the audit could not run (exit ${code}); see its message above`));
      } else resolve({ report: JSON.parse(fs.readFileSync(jsonFile, 'utf8')), code });
    });
  });
}

// --- the judgement ------------------------------------------------------------------------------

/** A report's failing checks: Map<id, { locations, unlocated }>, and every check id. */
export function failuresOf(report) {
  const failures = new Map();
  for (const c of report.checks ?? []) {
    if (c.status !== 'FAIL' && c.status !== 'ERROR') continue;
    const evidence = c.evidence ?? [];
    const locations = [];
    let unlocated = evidence.length === 0 || (c.evidenceTotal ?? 0) > evidence.length;
    for (const line of evidence) {
      const m = String(line).match(/^(\/[^\s:]*):?\s/);
      if (!m) unlocated = true;
      else if (!locations.includes(m[1])) locations.push(m[1]);
    }
    failures.set(c.id, { locations, unlocated, status: c.status });
  }
  return { failures, known: new Set((report.checks ?? []).map((c) => c.id)) };
}

/** Judge a report against the baseline; prints the verdict and returns the exit code. */
export function verdict(report, o) {
  let baseline;
  try {
    baseline = readBaseline(o.baseline);
  } catch (e) {
    throw new Usage(`cannot read the baseline: ${e.message}`);
  }
  const base = o.baseBaseline
    ? JSON.parse(fs.readFileSync(o.baseBaseline, 'utf8'))
    : baseBaseline(ROOT, BASELINE, o.base);
  const { failures, known } = failuresOf(report);
  const { refusals, covered } = judge({ failures, known, baseline, key: 'pages', base });
  if (report.summary?.incomplete) {
    refusals.push(`the audit is incomplete (${JSON.stringify(report.summary.budgetCut ?? [])})`);
  }
  const s = report.summary ?? {};
  console.log(`site-audit ${report.version ?? '?'} of ${report.base ?? '?'}: ${s.PASS ?? 0} pass, ` +
    `${s.FAIL ?? 0} fail, ${s.ERROR ?? 0} error, ${s.SKIP ?? 0} skip, ${(report.pages ?? []).length} ` +
    'page(s)');
  for (const c of covered) console.log(`listed  ${c}`);
  if (refusals.length) {
    for (const r of refusals) console.error(`site-audit: refused: ${r}`);
    for (const c of report.checks ?? []) {
      if (failures.has(c.id)) {
        console.error(`  ${c.status} ${c.id}: ${c.summary}`);
        for (const e of (c.evidence ?? []).slice(0, 6)) console.error(`      ${e}`);
      }
    }
    console.error(`site-audit: ${refusals.length} refusal(s) (baseline ` +
      `${path.relative(ROOT, o.baseline)})`);
    return 1;
  }
  console.log(`site-audit: every failing check is in the baseline (${baseline.entries.length} ` +
    `entr${baseline.entries.length === 1 ? 'y' : 'ies'}), none of it passes, none of it is new`);
  return 0;
}

async function run(o) {
  if (o.report) return verdict(JSON.parse(fs.readFileSync(o.report, 'utf8')), o);
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'sig-site-audit-'));
  const json = o.json ?? path.join(tmp, 'report.json');
  let server = null;
  try {
    let url = o.url;
    if (o.build) {
      if (!fs.existsSync(path.join(o.build, 'index.html'))) {
        throw new Usage(`${o.build} holds no built site (no index.html)`);
      }
      server = await serve(o.build, o.siteUrl);
      url = server.url;
    }
    const { report } = await audit(o, url, json);
    return verdict(report, o);
  } finally {
    if (server) await server.close();
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

// --- the self-test ------------------------------------------------------------------------------

const check = (id, status, evidence = [], extra = {}) => ({ id, status, summary: `${id} ${status}`,
  evidence, evidenceTotal: evidence.length, ...extra });

function fakeReport(over = {}) {
  const checks = [
    check('seo.canonical', 'PASS'),
    check('links.resolve', 'PASS'),
    check('responsive.tap-targets', 'FAIL',
      ['/records/adrs-readme/: a "0001" 33x17', '/records/adrs-readme/: a "0002" 36x17']),
    check('runtime.lcp', 'INFO'),
  ];
  for (const [id, c] of Object.entries(over)) {
    const at = checks.findIndex((x) => x.id === id);
    if (c === null) checks.splice(at, 1);
    else if (at >= 0) checks[at] = { ...checks[at], ...c };
    else checks.push({ id, ...c });
  }
  return { version: 'fake', base: 'fake', summary: { incomplete: false }, pages: [], checks };
}

async function selfTest(o) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'sig-site-audit-test-'));
  let failures = 0;
  const seeded = { version: 1, entries: [
    { check: 'responsive.tap-targets', pages: ['/records/adrs-readme/'], issue: 'I028' }] };
  const write = (name, data) => {
    const f = path.join(tmp, name);
    fs.writeFileSync(f, JSON.stringify(data));
    return f;
  };
  // expect: the verdict's exit code and a text its output must hold.
  const expect = async (want, says, name, fn) => {
    const lines = [];
    const log = console.log;
    const err = console.error;
    console.log = (...a) => lines.push(a.join(' '));
    console.error = (...a) => lines.push(a.join(' '));
    let got;
    try {
      got = await fn();
    } catch (e) {
      got = e instanceof Usage ? 2 : 'crash';
      lines.push(e.message);
    } finally {
      console.log = log;
      console.error = err;
    }
    const out = lines.join('\n');
    if (got === want && out.includes(says)) console.log(`ok   ${name} (exit ${got})`);
    else {
      console.log(`FAIL ${name}: exit ${got}, expected ${want} saying '${says}'`);
      console.log(out.replace(/^/gm, '     '));
      failures++;
    }
  };
  const judgeWith = (report, baseline, base = seeded) => verdict(report, {
    ...o, baseline: write('baseline.json', baseline), baseBaseline: write('base.json', base) });
  try {
    await expect(0, 'every failing check is in the baseline', 'the listed failure passes',
      () => judgeWith(fakeReport(), seeded));
    await expect(1, 'responsive.tap-targets: fails at /records/adrs-readme/',
      'without its baseline entry the failure is refused',
      () => judgeWith(fakeReport(), { version: 1, entries: [] }));
    await expect(1, 'seo.canonical: fails at /features/', 'a page without a canonical is refused',
      () => judgeWith(fakeReport({ 'seo.canonical': { status: 'FAIL',
        evidence: ['/features/: no rel=canonical'], evidenceTotal: 1 } }), seeded));
    await expect(1, 'responsive.tap-targets: fails at /, which', 'a tap target under 44 px elsewhere',
      () => judgeWith(fakeReport({ 'responsive.tap-targets': { evidence: [
        '/records/adrs-readme/: a "0001" 33x17', '/: a "x" 24x24'], evidenceTotal: 2 } }), seeded));
    await expect(1, 'links.resolve: fails at /no-such-page/', 'a broken link is refused',
      () => judgeWith(fakeReport({ 'links.resolve': { status: 'FAIL',
        evidence: ['/no-such-page/ HTTP 404 (from /)'], evidenceTotal: 1 } }), seeded));
    await expect(1, 'passes now; remove its baseline entry', 'a listed check that passes must go',
      () => judgeWith(fakeReport({ 'responsive.tap-targets': { status: 'PASS', evidence: [],
        evidenceTotal: 0 } }), seeded));
    await expect(1, 'baseline grew against the base commit', 'a grown baseline is refused',
      () => judgeWith(fakeReport(), seeded, { version: 1, entries: [] }));
    await expect(1, 'cannot see', 'evidence cut short is refused unless listed with *',
      () => judgeWith(fakeReport({ 'responsive.tap-targets': { evidenceTotal: 40 } }), seeded));
    await expect(1, 'runtime.console: fails', 'an ERROR counts as a failure',
      () => judgeWith(fakeReport({ 'runtime.console': { status: 'ERROR', summary: 'broke',
        evidence: [], evidenceTotal: 0 } }), seeded));
    await expect(1, 'the audit is incomplete', 'an incomplete audit is refused',
      () => judgeWith({ ...fakeReport(), summary: { incomplete: true, budgetCut: ['axe'] } },
        seeded));
    await expect(1, 'no check seo.nope is reported', 'an unknown check id is refused',
      () => judgeWith(fakeReport(), { version: 1, entries: [...seeded.entries,
        { check: 'seo.nope', pages: ['/'], issue: 'I021' }] }));
    {
      const vendor = path.join(tmp, 'vendor');
      fs.cpSync(o.vendor, vendor, { recursive: true });
      fs.appendFileSync(path.join(vendor, 'site-audit.cjs'), '\n// planted\n');
      await expect(2, 'is not the vendored copy', 'an edited vendored audit is refused',
        () => vendored(vendor));
    }
    await expect(0, '', 'the vendored audit matches its VERSION', () => (vendored(o.vendor), 0));
    if (o.build) await browserCases(o, tmp, expect, seeded, write);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
  if (failures) {
    console.error(`site-audit --self-test: ${failures} case(s) failed`);
    return 1;
  }
  console.log('site-audit --self-test: every case holds');
  return 0;
}

/** The build as it is, then a copy with planted defects, each audited in Chromium. */
async function browserCases(o, tmp, expect, seeded, write) {
  const opts = { ...o, baseBaseline: write('base.json', seeded) };
  const auditOf = async (dir, name, extra) => {
    const server = await serve(dir, o.siteUrl);
    try {
      return (await audit(o, server.url, path.join(tmp, `${name}.json`), extra)).report;
    } finally {
      await server.close();
    }
  };
  const asBuilt = await auditOf(o.build, 'as-built');
  await expect(0, 'every failing check is in the baseline', 'the build passes with its baseline',
    () => verdict(asBuilt, opts));
  // Without its baseline the build fails only while the baseline lists something; an empty one
  // (the trunk since I028) has no entry to remove, so the build must pass without it too, and the
  // planted copy below proves the refusal.
  const empty = { ...opts, baseline: write('empty.json', { version: 1, entries: [] }),
    baseBaseline: write('empty-base.json', { version: 1, entries: [] }) };
  if (readBaseline(o.baseline).entries.length) {
    await expect(1, 'which the baseline does not list',
      'the build without its baseline is refused (removing an entry fails the gate)',
      () => verdict(asBuilt, empty));
  } else {
    await expect(0, 'every failing check is in the baseline',
      'the build passes with an empty baseline (it lists nothing to remove)',
      () => verdict(asBuilt, empty));
  }
  const planted = path.join(tmp, 'planted');
  fs.cpSync(o.build, planted, { recursive: true });
  const edit = (rel, fn) => {
    const f = path.join(planted, rel);
    const before = fs.readFileSync(f, 'utf8');
    const after = fn(before);
    if (after === before) throw new Error(`could not plant into ${rel}`);
    fs.writeFileSync(f, after);
  };
  edit('features/index.html', (s) => s.replace(/<link rel="canonical"[^>]*>/, ''));
  edit('index.html', (s) => s.replace(/(<main\b[^>]*>)/,
    '$1<p><a href="./no-such-page/" style="display:inline-block;width:24px;height:24px">x</a></p>'));
  // A lighter sample (the landing and each page type, two at a time): the defects are on the
  // landing and /features/, and a loaded host keeps its browser.
  const report = await auditOf(planted, 'planted',
    ['--type-sample', '8', '--layout-sample', '8', '--concurrency', '2']);
  for (const [says, name] of [
    ['seo.canonical: fails at /features/', 'a planted page without a canonical is refused'],
    ['responsive.tap-targets: fails at /, which', 'a planted tap target under 44 px is refused'],
    ['links.resolve: fails at /no-such-page/', 'a planted broken relative link is refused'],
  ]) {
    await expect(1, says, name, () => verdict(report, opts));
  }
}

const main = async () => {
  let o;
  try {
    o = parseArgs(process.argv.slice(2));
    return o.selfTest ? await selfTest(o) : await run(o);
  } catch (e) {
    if (!(e instanceof Usage)) throw e;
    console.error(`site-audit: ${e.message}`);
    if (!o) {
      console.error('usage: node scripts/gates/site-audit.mjs (--build DIR | --url URL | ' +
        '--report FILE | --self-test [--build DIR]) [--site-url URL] [--node-modules DIR] ' +
        '[--baseline FILE] [--base REF] [--json FILE]');
    }
    return 2;
  }
};

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  process.exitCode = await main();
}
