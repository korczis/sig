// api/features.json: every feature of .ai/repo/features/, with what its front matter says and
// where it stands on every surface, derived at build time and never typed twice:
//   node scripts/features.mjs <out.json> <commit> [--root DIR]
// The front matter gives the words (title, short_title, headline, summary, status, weight, tags,
// related); the existence matrix of scripts/gates/existence.mjs gives each cell (ok with its
// evidence, n/a with its reason, gap with the issue that owes it). The page renders its features
// grid and its existence heatmap from this file (scripts/page.mjs, site/src/landing.js), and the
// WebMCP tool list_features serves it (site/api/webmcp.json). Node only, no dependency.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { COLUMNS, evaluate } from './gates/existence.mjs';

export const SCHEMA = 'sig/features/v1';
export const REPOSITORY = 'https://github.com/korczis/sig';
const FIELDS = [
  'title', 'short_title', 'headline', 'summary', 'status', 'weight', 'tags', 'related',
];

function refuse(reason) {
  throw new Error(`features: ${reason}`);
}

/** One YAML scalar or flow list of a front-matter line, as the feature records write them. */
function scalar(raw) {
  const v = raw.trim();
  if (v.startsWith('"')) return JSON.parse(v);
  if (v.startsWith('[') && v.endsWith(']')) {
    const inner = v.slice(1, -1).trim();
    return inner ? inner.split(',').map((x) => scalar(x)) : [];
  }
  if (/^-?\d+(\.\d+)?$/.test(v)) return Number(v);
  return v;
}

/** The front matter of a Markdown record: one `key: value` per line, or a refusal. */
export function frontMatter(file, text) {
  const m = /^---\n([\s\S]*?)\n---\n/.exec(text);
  if (!m) refuse(`${file}: no front matter`);
  const out = {};
  m[1].split('\n').forEach((line, i) => {
    const kv = /^([a-z_]+):\s*(.*)$/.exec(line);
    if (!kv) refuse(`${file}:${i + 2}: not a "key: value" line: ${line}`);
    out[kv[1]] = scalar(kv[2]);
  });
  return out;
}

/** The document of api/features.json for the tree at `root`, built from `commit`. */
export function features(root, commit) {
  if (!/^[0-9a-f]{40}$/.test(commit)) refuse(`'${commit}' is not a 40-hex commit`);
  const { rows } = evaluate(root);
  const list = rows.map((row) => {
    const front = frontMatter(row.file, fs.readFileSync(path.join(root, row.file), 'utf8'));
    if (front.id !== row.id) refuse(`${row.file}: id '${front.id}' is not its file name`);
    const entry = { id: row.id, path: row.file };
    for (const f of FIELDS) {
      if (front[f] === undefined) refuse(`${row.file}: no ${f}`);
      entry[f] = front[f];
    }
    entry.cells = row.cells;
    return entry;
  });
  list.sort((a, b) => b.weight - a.weight || a.id.localeCompare(b.id));
  const gaps = list.reduce(
    (n, f) => n + COLUMNS.filter((c) => f.cells[c].state === 'gap').length,
    0,
  );
  return { schema: SCHEMA, repository: REPOSITORY, commit, columns: COLUMNS, gaps, features: list };
}

/** The command line; returns the exit code. */
export function main(argv, err = process.stderr) {
  const at = argv.indexOf('--root');
  const here = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
  const root = at >= 0 ? argv[at + 1] : here;
  const args = at >= 0 ? argv.filter((_, i) => i !== at && i !== at + 1) : argv;
  if (args.length !== 2) {
    err.write('usage: node scripts/features.mjs <out.json> <commit> [--root DIR]\n');
    return 2;
  }
  try {
    const doc = features(root, args[1]);
    fs.writeFileSync(args[0], `${JSON.stringify(doc, null, 2)}\n`);
    err.write(`features: ${doc.features.length} features, ${doc.gaps} gap(s) -> ${args[0]}\n`);
    return 0;
  } catch (e) {
    err.write(`${e.message}\n`);
    return 1;
  }
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = main(process.argv.slice(2));
}
