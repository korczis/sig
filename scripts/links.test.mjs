// Tests of scripts/links.mjs (node --test; CI requires every line and branch of it to run): the
// gate passes the planted site page.mjs builds, and refuses each defect planted into a copy of it:
// a missing page, a page in no route, an orphan, a broken link or fragment, a sitemap that is not
// the routes, a wrong canonical, a missing card and JSON-LD that does not parse.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { COMMIT, ROOT, plant } from './fixtures/site.mjs';
import { check, main, routeOf } from './links.mjs';
import { build } from './page.mjs';

/** The planted site, built, with the static files site.sh copies beside the pages. */
function built() {
  const { root, dir } = plant();
  build(dir, COMMIT, root);
  mkdirSync(join(dir, 'assets'), { recursive: true });
  for (const f of [
    'favicon.svg',
    'inter.woff2',
    'site.css',
    'flowbite.min.js',
    'echarts.min.js',
    'ask.js',
    'landing.js',
    'tools.js',
    'app.js',
  ])
    writeFileSync(join(dir, 'assets', f), '');
  writeFileSync(join(dir, 'api', 'health.json'), '{}');
  return dir;
}

const BUILT = built();
/** A copy of the built site, changed by `plant`. */
function defect(plant) {
  const dir = join(mkdtempSync(join(tmpdir(), 'sig-links-')), '_site');
  cpSync(BUILT, dir, { recursive: true });
  plant(dir);
  return check(dir).findings;
}
const edit = (dir, file, change) =>
  writeFileSync(join(dir, file), change(readFileSync(join(dir, file), 'utf8')));
const addLink = (href) => (html) => html.replace('</main>', `<a href="${href}">planted</a></main>`);

test('the built site passes: one page per route, every internal link resolves', () => {
  assert.deepEqual(check(BUILT), { pages: 25, findings: [] });
  assert.equal(routeOf('issues/i001/index.html'), 'issues/i001/');
  assert.equal(routeOf('index.html'), '');
  assert.equal(routeOf('404.html'), '404.html');
});

test("links that are not the site's, and tags without an address, are not judged", () => {
  const findings = defect((dir) =>
    edit(dir, 'issues/i001/index.html', (html) =>
      html.replace(
        '</main>',
        '<a href="https://example.com/">a</a><a href="mailto:x">b</a><a href="data:,x">c</a>' +
          '<a href="javascript:void(0)">d</a><a name="anchor">e</a><script>1</script>' +
          '<a href="#top">top</a><a href="./?q=a&amp;b#ask">same</a></main>',
      ),
    ),
  );
  assert.deepEqual(findings, ['issues/i001/index.html: ./?q=a&amp;b#ask names no #ask there']);
});

test('a missing page, a page in no route, and an orphan are refused', () => {
  const missing = defect((dir) => rmSync(join(dir, 'issues', 'i002'), { recursive: true }));
  assert.ok(missing.includes('api/search.json: issues/i002/ has no page'), missing.join('\n'));
  assert.ok(
    missing.some(
      (f) => f.endsWith('../i002/ names nothing') || f.includes('issues/i002/ names nothing'),
    ),
  );
  const landing = defect((dir) => rmSync(join(dir, 'index.html')));
  assert.ok(landing.includes('api/search.json: (the landing) has no page'));
  const stray = defect((dir) => {
    mkdirSync(join(dir, 'stray'));
    cpSync(join(dir, 'issues', 'i001', 'index.html'), join(dir, 'stray', 'index.html'));
  });
  assert.ok(stray.includes('stray/index.html: a page in no route of api/search.json'));
  assert.ok(stray.includes('stray/index.html: no other page links to it'));
});

test('a broken link, a missing fragment, or one out of the site is refused', () => {
  const findings = defect((dir) =>
    edit(dir, 'issues/i001/index.html', (html) =>
      addLink('../../nowhere/')(
        addLink('../../issues/i002/#nope')(addLink('../../../../etc/x')(html)),
      ),
    ),
  );
  assert.deepEqual(findings.sort(), [
    'issues/i001/index.html: ../../../../etc/x names nothing',
    'issues/i001/index.html: ../../issues/i002/#nope names no #nope there',
    'issues/i001/index.html: ../../nowhere/ names nothing',
  ]);
  const fromMissing = defect((dir) => edit(dir, '404.html', addLink('nowhere.html')));
  assert.deepEqual(
    fromMissing,
    ['404.html: nowhere.html names nothing'],
    'the 404 page resolves from the root',
  );
});

test('a sitemap that is not the routes is refused', () => {
  const findings = defect((dir) =>
    edit(dir, 'sitemap.xml', (xml) =>
      xml
        .replace(/  <url><loc>[^<]*issues\/i002\/<\/loc>[^\n]*\n/, '')
        .replace(
          '</urlset>',
          '  <url><loc>https://korczis.github.io/sig/extra/</loc></url>\n</urlset>',
        ),
    ),
  );
  assert.deepEqual(findings.sort(), [
    'api/search.json: issues/i002/ is not in sitemap.xml',
    'sitemap.xml: extra/ is not in api/search.json',
  ]);
});

test('a wrong canonical, a missing or foreign card, and broken JSON-LD are refused', () => {
  const findings = defect((dir) => {
    edit(dir, 'issues/i001/index.html', (html) =>
      html.replace(
        /rel="canonical" href="[^"]+"/,
        'rel="canonical" href="https://korczis.github.io/sig/"',
      ),
    );
    rmSync(join(dir, 'og', 'issues-i002.png'));
    edit(dir, 'issues/index.html', (html) =>
      html.replace(
        /property="og:image" content="[^"]+"/,
        'property="og:image" content="https://example.com/x.png"',
      ),
    );
    edit(dir, 'features/index.html', (html) =>
      html.replace(
        /<script type="application\/ld\+json">[^<]*<\/script>/,
        '<script type="application/ld+json">{</script>',
      ),
    );
    edit(dir, 'intents/index.html', (html) => html.replace(/<link rel="canonical"[^>]*>/, ''));
  });
  assert.deepEqual(findings.sort(), [
    'features/index.html: JSON-LD that does not parse',
    'intents/index.html: no canonical https://korczis.github.io/sig/intents/',
    'issues/i001/index.html: no canonical https://korczis.github.io/sig/issues/i001/',
    'issues/i002/index.html: og:image is no 1200x630 PNG of the site',
    'issues/index.html: og:image is no 1200x630 PNG of the site',
  ]);
  const small = defect((dir) =>
    cpSync(join(ROOT, 'site', 'favicon.svg'), join(dir, 'og', 'features.png')),
  );
  assert.deepEqual(small, ['features/index.html: og:image is no 1200x630 PNG of the site']);
});

function sink() {
  const out = {
    text: '',
    write: (t) => {
      out.text += t;
    },
  };
  return out;
}

test('the command line passes, lists every finding, or says how to use it', () => {
  let out = sink();
  let err = sink();
  assert.equal(main([BUILT], out, err), 0);
  assert.equal(out.text, 'links: 25 pages, one per route, every internal link resolves\n');
  const dir = join(mkdtempSync(join(tmpdir(), 'sig-links-')), '_site');
  cpSync(BUILT, dir, { recursive: true });
  rmSync(join(dir, 'assets', 'app.js'));
  err = sink();
  assert.equal(main([dir], sink(), err), 1);
  assert.match(
    err.text,
    /^links: 25 finding\(s\) over 25 pages:\n  404.html: assets\/app.js names nothing\n/,
  );
  err = sink();
  assert.equal(main([], sink(), err), 2);
  assert.match(err.text, /^usage:/);
  const r = spawnSync(process.execPath, [join(ROOT, 'scripts', 'links.mjs')], { encoding: 'utf8' });
  assert.equal(r.status, 2);
});
