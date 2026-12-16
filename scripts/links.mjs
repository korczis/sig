// The built site's own gate (rule project.every-entity-has-a-page, issue I017), run by
// scripts/site.sh after every build and by the tests in scripts/links.test.mjs:
//   node scripts/links.mjs <site dir>
// It refuses (exit 1, every finding listed) a site where
//   - a route of api/search.json or a <loc> of sitemap.xml has no page, or the two differ;
//   - a page (but 404.html) is in neither, or no other page links to it (an orphan);
//   - an internal href or src of any page names a file that does not exist, or a #fragment
//     (but #top) that the target page has no id for;
//   - a page has no canonical address, or not its own, or its og:image is not a 1200x630 PNG of
//     the site, or its JSON-LD does not parse;
//   - a gate, project rule, workflow or job of api/ci.json, or a rule record of
//     api/knowledge.json, has no page (issues I032-I034).
// Node only, no dependency.
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { anchor } from './markdown.mjs';
import { pngSize } from './og.mjs';
import { SITE } from './routes.mjs';

const pagesOf = (dir, rel = '') =>
  fs.readdirSync(path.join(dir, rel), { withFileTypes: true }).flatMap((e) => {
    const r = rel ? `${rel}/${e.name}` : e.name;
    if (e.isDirectory()) return pagesOf(dir, r);
    return e.name.endsWith('.html') ? [r] : [];
  });

/** The route a page file serves: `issues/I017/index.html` is `issues/I017/`. */
export const routeOf = (file) =>
  file.endsWith('index.html') ? file.slice(0, -'index.html'.length) : file;

const attr = (tag, name) => (new RegExp(`\\s${name}="([^"]*)"`).exec(tag) ?? [])[1];
const decode = (s) => s.replaceAll('&amp;', '&').replaceAll('&quot;', '"').replaceAll('&#39;', "'");

/** Every finding of the site at `dir`; none is a pass. */
export function check(dir) {
  const findings = [];
  const files = pagesOf(dir).sort();
  const html = new Map(files.map((f) => [f, fs.readFileSync(path.join(dir, f), 'utf8')]));
  const ids = (f) => new Set([...html.get(f).matchAll(/\sid="([^"]+)"/g)].map((m) => m[1]));
  const index = JSON.parse(fs.readFileSync(path.join(dir, 'api', 'search.json'), 'utf8'));
  const searched = new Set(index.pages.map((p) => p.path));
  const sitemap = fs.readFileSync(path.join(dir, 'sitemap.xml'), 'utf8');
  const mapped = new Set(
    [...sitemap.matchAll(/<loc>([^<]+)<\/loc>/g)].map((m) => m[1].slice(SITE.length)),
  );
  const pageOf = (route) => (route === '' || route.endsWith('/') ? `${route}index.html` : route);

  for (const route of searched)
    if (!html.has(pageOf(route)))
      findings.push(`api/search.json: ${route || '(the landing)'} has no page`);
  for (const route of mapped)
    if (!searched.has(route)) findings.push(`sitemap.xml: ${route} is not in api/search.json`);
  for (const route of searched)
    if (!mapped.has(route)) findings.push(`api/search.json: ${route} is not in sitemap.xml`);

  const linked = new Set();
  for (const [file, text] of html) {
    const route = routeOf(file);
    const indexable = file !== '404.html';
    if (indexable && !searched.has(route))
      findings.push(`${file}: a page in no route of api/search.json`);
    // 404.html resolves against the site's root (its <base>), every other page against itself.
    const from = indexable ? path.posix.dirname(file) : '.';
    for (const m of text.matchAll(/<(a|link|script|img)\b[^>]*>/g)) {
      const tag = m[0];
      const ref = attr(tag, m[1] === 'a' || m[1] === 'link' ? 'href' : 'src');
      if (ref === undefined || /^(https?:|mailto:|data:|javascript:)/.test(ref)) continue;
      const [address, hash] = decode(ref).split('#');
      const target = address.split('?')[0];
      // A directory route (`../`, `features/`) is its index.html; '' is this page.
      const joined = target === '' ? file : path.posix.join(from, target);
      const page = /^\.\/?$/.test(joined) ? 'index.html' : pageOf(joined);
      if (page.startsWith('..') || !fs.existsSync(path.join(dir, page))) {
        findings.push(`${file}: ${ref} names nothing`);
        continue;
      }
      if (html.has(page) && page !== file) linked.add(page);
      // #top is the top of any page.
      if (hash && hash !== 'top' && html.has(page) && !ids(page).has(hash))
        findings.push(`${file}: ${ref} names no #${hash} there`);
    }
    if (!indexable) continue;
    const canonical = /<link rel="canonical" href="([^"]+)"/.exec(text);
    if (!canonical || canonical[1] !== `${SITE}${route}`)
      findings.push(`${file}: no canonical ${SITE}${route}`);
    const image = /<meta property="og:image" content="([^"]+)"/.exec(text);
    const png =
      image && image[1].startsWith(SITE) ? path.join(dir, image[1].slice(SITE.length)) : null;
    const size = png && fs.existsSync(png) ? pngSize(fs.readFileSync(png)) : null;
    if (!size || size.width !== 1200 || size.height !== 630)
      findings.push(`${file}: og:image is no 1200x630 PNG of the site`);
    for (const ld of text.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)) {
      try {
        JSON.parse(ld[1]);
      } catch {
        findings.push(`${file}: JSON-LD that does not parse`);
      }
    }
  }
  for (const file of html.keys()) {
    if (file !== 'index.html' && file !== '404.html' && !linked.has(file))
      findings.push(`${file}: no other page links to it`);
  }

  // Every entity of the CI model, and every rule of the knowledge layer, has its page.
  const read = (f) => JSON.parse(fs.readFileSync(path.join(dir, 'api', f), 'utf8'));
  const ci = read('ci.json');
  const entries = [
    ...ci.gates.map((g) => ['gate', g]),
    ...ci.rules.map((r) => ['rule', r]),
    ...ci.workflows.flatMap((w) => [['workflow', w], ...w.jobs.map((j) => ['job', j])]),
  ];
  for (const [kind, e] of entries) {
    const route = e.page.startsWith(SITE) ? e.page.slice(SITE.length) : null;
    if (route === null || !html.has(pageOf(route)))
      findings.push(`api/ci.json: the ${kind} ${e.id} has no page`);
  }
  for (const r of read('knowledge.json').records.filter((x) => x.kind === 'rule')) {
    const route = `rules/${anchor(r.id.split('@')[0])}/`;
    if (!html.has(pageOf(route))) findings.push(`api/knowledge.json: the rule ${r.id} has no page`);
  }
  return { pages: files.length, findings };
}

/** The command line; returns the exit code. */
export function main(argv, out = process.stdout, err = process.stderr) {
  if (argv.length !== 1) {
    err.write('usage: node scripts/links.mjs <site dir>\n');
    return 2;
  }
  const { pages, findings } = check(argv[0]);
  if (findings.length) {
    err.write(`links: ${findings.length} finding(s) over ${pages} pages:\n`);
    for (const f of findings) err.write(`  ${f}\n`);
    return 1;
  }
  out.write(`links: ${pages} pages, one per route, every internal link resolves\n`);
  return 0;
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = main(process.argv.slice(2));
}
