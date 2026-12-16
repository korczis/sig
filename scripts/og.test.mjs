// Tests of scripts/og.mjs (node --test; CI requires every line and branch of it to run): the
// Open Graph card of every page, drawn as SVG and rendered to a 1200x630 PNG by rsvg-convert.
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { COMMIT, siteData } from './fixtures/site.mjs';
import { HEIGHT, WIDTH, card, label, pngSize, wrap, writeCards } from './og.mjs';
import { site } from './routes.mjs';

const s = site(siteData());
const page = (route) => s.pages.find((p) => p.route === route);

test('wrap cuts between words, shortens a word too long, and ends a cut text in …', () => {
  assert.deepEqual(wrap('one two three', 20, 2), ['one two three']);
  assert.deepEqual(wrap('one two three four', 9, 3), ['one two', 'three', 'four']);
  assert.deepEqual(wrap('one two three four five', 9, 2), ['one two', 'three…']);
  assert.deepEqual(wrap('abcdefghijkl', 5, 2), ['abcd…']);
  assert.deepEqual(wrap('a, b, c, d', 4, 1), ['a…']);
});

test('the card says the kind of page, its title, its description and its address', () => {
  assert.deepEqual(
    ['', 'issues/', 'issues/i001/', '404.html'].map((r) => label(page(r))),
    ['Private receptionist', 'Catalogue', 'Issue', 'Not found'],
  );
  const svg = card(page('issues/i001/'), COMMIT);
  assert.match(
    svg,
    new RegExp(`^<svg xmlns="http://www.w3.org/2000/svg" width="${WIDTH}" height="${HEIGHT}"`),
  );
  assert.match(svg, />The first issue<\/tspan>/);
  assert.match(svg, />korczis.github.io\/sig\/issues\/i001\/</);
  assert.match(svg, />commit ccccccc</);
  assert.match(card(page(''), COMMIT), />A private receptionist that</);
  const long = { ...page('issues/i002/'), title: 'word '.repeat(40) };
  assert.equal(
    (card(long, COMMIT).match(/<tspan/g) ?? []).length,
    3 + 2,
    'three title lines, two of text',
  );
  assert.match(card({ ...page('projects/full-site/'), title: '<b>' }, COMMIT), />&lt;b&gt;</);
});

test("pngSize reads a PNG's header and refuses anything else", () => {
  const png = Buffer.alloc(24);
  Buffer.from('89504e470d0a1a0a', 'hex').copy(png);
  png.writeUInt32BE(1200, 16);
  png.writeUInt32BE(630, 20);
  assert.deepEqual(pngSize(png), { width: 1200, height: 630 });
  assert.equal(pngSize(Buffer.from('not a png at all, really')), null);
  assert.equal(pngSize(Buffer.alloc(4)), null);
});

test('writeCards renders a 1200x630 PNG per page, and names a missing or failing renderer', () => {
  const dir = mkdtempSync(join(tmpdir(), 'sig-og-'));
  const pages = [page(''), page('issues/i001/')];
  assert.deepEqual(writeCards(pages, COMMIT, dir), ['index', 'issues-i001']);
  assert.deepEqual(pngSize(readFileSync(join(dir, 'issues-i001.png'))), {
    width: 1200,
    height: 630,
  });
  assert.throws(
    () => writeCards(pages, COMMIT, dir, 'no-such-renderer-sig'),
    /og: no-such-renderer-sig could not run \(ENOENT\): install librsvg/,
  );
  assert.throws(() => writeCards(pages, COMMIT, dir, 'false'), /og: false refused the card of ''/);
});

test('a renderer that exits before reading its input is judged by its exit status (I030)', () => {
  const dir = mkdtempSync(join(tmpdir(), 'sig-og-'));
  const pages = [page('issues/i001/')];
  const seen = [];
  // spawnSync's answer when the child exits before the card is written to it: EPIPE, a status.
  const early = (status) => (bin, args, options) => {
    seen.push({ bin, args, input: options.input });
    const error = Object.assign(new Error('write EPIPE'), { code: 'EPIPE' });
    return { error, status, stderr: Buffer.from(status ? 'bad card' : '') };
  };
  assert.deepEqual(writeCards(pages, COMMIT, dir, 'rsvg-convert', early(0)), ['issues-i001']);
  const file = join(dir, 'issues-i001.png');
  assert.deepEqual(seen[0].args, ['-w', '1200', '-h', '630', '-f', 'png', '-o', file]);
  assert.match(String(seen[0].input), /^<svg /);
  assert.throws(
    () => writeCards(pages, COMMIT, dir, 'rsvg-convert', early(1)),
    /og: rsvg-convert refused the card of 'issues\/i001\/': bad card/,
  );
});
