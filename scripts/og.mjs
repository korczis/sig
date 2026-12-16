// The Open Graph card of every page, og/<name>.png (1200x630), drawn here as SVG from the page's
// route, title, kind and description (scripts/routes.mjs) and rendered to PNG by rsvg-convert
// (librsvg: `brew install librsvg`, `apt-get install librsvg2-bin`), the renderer
// korczis.github.io's cards use. Text is wrapped by an estimate of its width and cut only between
// words; nothing on a card is typed per page. scripts/page.mjs writes every card at build time and
// scripts/links.mjs refuses a page whose og:image is missing or is not a 1200x630 PNG.
import { spawnSync } from 'node:child_process';
import { join } from 'node:path';
import { esc } from './markdown.mjs';
import { KIND, ogName } from './routes.mjs';

export const WIDTH = 1200;
export const HEIGHT = 630;
const FONT = "Inter, 'DejaVu Sans', Helvetica, Arial, sans-serif";

/** Words wrapped into at most `lines` lines of about `chars` characters; a cut ends in …. */
export function wrap(text, chars, lines) {
  const out = [];
  let line = '';
  const words = String(text).replace(/\s+/g, ' ').trim().split(' ');
  for (let i = 0; i < words.length; i++) {
    const w = words[i].length > chars ? `${words[i].slice(0, chars - 1)}…` : words[i];
    const next = line ? `${line} ${w}` : w;
    if (next.length <= chars) {
      line = next;
      continue;
    }
    out.push(line);
    line = w;
    if (out.length === lines) {
      out[lines - 1] = `${out[lines - 1].replace(/[\s,.;:]+$/, '')}…`;
      return out;
    }
  }
  out.push(line);
  return out;
}

/** What the pill of a card says: the kind of page. */
export function label(p) {
  if (p.kind === 'landing') return 'Private receptionist';
  if (p.kind === 'catalogue') return 'Catalogue';
  if (p.kind === 'notfound') return 'Not found';
  return KIND[p.kind].label;
}

const tspans = (lines, x, y, step) =>
  lines.map((l, i) => `<tspan x="${x}" y="${y + i * step}">${esc(l)}</tspan>`).join('');

/** The SVG of a page's card. */
export function card(p, commit) {
  const title = wrap(
    p.kind === 'landing'
      ? 'A private receptionist that answers from documented knowledge'
      : p.title,
    30,
    3,
  );
  const top = 250 - (title.length - 1) * 34;
  const desc = wrap(p.description, 62, title.length > 2 ? 2 : 3);
  const pill = label(p);
  const pillWidth = 36 + pill.length * 14;
  // A text element in the card's font; its content is markup already escaped.
  const text = (attrs, inner) => {
    const list = Object.entries(attrs).map(([k, v]) => ` ${k}="${v}"`).join('');
    return `<text font-family="${FONT}"${list}>${inner}</text>`;
  };
  const size = `width="${WIDTH}" height="${HEIGHT}"`;
  return [
    `<svg xmlns="http://www.w3.org/2000/svg" ${size} viewBox="0 0 ${WIDTH} ${HEIGHT}">`,
    '<defs><linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">',
    '<stop offset="0" stop-color="#0b1a3a"/>',
    '<stop offset="1" stop-color="#030712"/></linearGradient>',
    '<radialGradient id="glow" cx="1" cy="0" r="0.9">',
    '<stop offset="0" stop-color="#1d4ed8" stop-opacity="0.55"/>',
    '<stop offset="1" stop-color="#1d4ed8" stop-opacity="0"/></radialGradient></defs>',
    `<rect ${size} fill="url(#bg)"/>`,
    `<rect ${size} fill="url(#glow)"/>`,
    `<rect x="0" y="${HEIGHT - 10}" width="${WIDTH}" height="10" fill="#1d4ed8"/>`,
    '<rect x="72" y="64" width="64" height="64" rx="16" fill="#1d4ed8"/>',
    text({ x: 104, y: 109, 'text-anchor': 'middle', 'font-size': 36, 'font-weight': 800,
      fill: '#ffffff' }, 'S'),
    text({ x: 156, y: 108, 'font-size': 34, 'font-weight': 700, fill: '#ffffff' }, 'SIG'),
    `<rect x="244" y="74" width="${pillWidth}" height="44" rx="22" fill="#1e3a8a"/>`,
    text({ x: 244 + pillWidth / 2, y: 104, 'text-anchor': 'middle', 'font-size': 22,
      'font-weight': 600, fill: '#bfdbfe' }, esc(pill)),
    text({ 'font-size': 60, 'font-weight': 800, fill: '#ffffff' }, tspans(title, 72, top, 70)),
    text({ 'font-size': 28, fill: '#cbd5e1' }, tspans(desc, 72, top + title.length * 70 + 10, 40)),
    text({ x: 72, y: 574, 'font-size': 26, 'font-weight': 600, fill: '#93c5fd' },
      esc(`korczis.github.io/sig/${p.route}`)),
    text({ x: 1128, y: 574, 'text-anchor': 'end', 'font-size': 24, fill: '#94a3b8' },
      esc(`commit ${commit.slice(0, 7)}`)),
    '</svg>',
  ].join('\n');
}

/** The width and height of a PNG, or null when the bytes are no PNG. */
export function pngSize(bytes) {
  const signature = '89504e470d0a1a0a';
  if (bytes.length < 24 || bytes.subarray(0, 8).toString('hex') !== signature) return null;
  return { width: bytes.readUInt32BE(16), height: bytes.readUInt32BE(20) };
}

/**
 * Writes og/<name>.png for every page into `dir`, rendering with `bin`; returns the names.
 * `spawn` runs the renderer (node:child_process spawnSync's contract), so a test can stand in a
 * renderer that exits before it reads its input, which a real one does too rarely to test.
 */
export function writeCards(pages, commit, dir, bin = 'rsvg-convert', spawn = spawnSync) {
  return pages.map((p) => {
    const name = ogName(p.route);
    const file = join(dir, `${name}.png`);
    const r = spawn(bin, ['-w', String(WIDTH), '-h', String(HEIGHT), '-f', 'png', '-o', file], {
      input: card(p, commit),
    });
    // A renderer that never started has no status; one that exited before reading its input
    // (EPIPE) did run, and its exit status says whether it refused the card.
    if (r.error && r.status === null) {
      throw new Error(
        `og: ${bin} could not run (${r.error.code}): install librsvg ` +
          '(brew install librsvg, apt-get install librsvg2-bin)',
      );
    }
    if (r.status !== 0) throw new Error(`og: ${bin} refused the card of '${p.route}': ${r.stderr}`);
    return name;
  });
}
