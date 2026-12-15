// The tools of the local MCP server (`sig mcp`), read from its source and never typed twice:
//   node scripts/mcp.mjs build <out.json> <commit> [--root DIR]   api/mcp.json
//   node scripts/mcp.mjs check <site dir> [--root DIR]             the built site names them all
// The source is crates/sig-cli/src/mcp/mod.rs: the names are the `{"name": "..."` lines of its
// tools() (the reading scripts/readme.mjs does), each with its title, description and required
// arguments from the same JSON block, and its arguments from the TOOLS table the server refuses
// anything else by. build refuses a source whose tools() and TOOLS disagree. check refuses a site
// whose api/mcp.json, landing (index.html, the rows marked data-mcp-tool) or llms.txt lists a
// different set of tools than the source serves, naming each tool missing or extra: a tool added
// to the server reaches every surface in the same change, or the build fails. Node only.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

export const SCHEMA = 'sig/mcp/v1';
export const SOURCE = 'crates/sig-cli/src/mcp/mod.rs';
export const REPOSITORY = 'https://github.com/korczis/sig';
/** A tool's first line in tools(), as scripts/readme.mjs reads it. */
export const NAME = /^\s*\{"name": "([a-z_]+)",\s*$/gm;
const HERE = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

function refuse(reason) {
  throw new Error(`mcp: ${reason}`);
}

/** The value of a Rust string literal's body: a `\` newline continuation, `\"` and `\\`. */
export function unescape(body) {
  return body.replace(/\\(\n\s*|[\s\S])/g, (_, c) => (c[0] === '\n' ? '' : c));
}

/** The string literal of `key` in a tools() block, or a refusal. */
function field(block, name, key) {
  const m = new RegExp(`"${key}": "((?:[^"\\\\]|\\\\[\\s\\S])*)"`).exec(block);
  if (!m) refuse(`${SOURCE}: tool ${name} has no ${key}`);
  return unescape(m[1]);
}

const quoted = (list) => [...list.matchAll(/"([a-z_]+)"/g)].map((m) => m[1]);

/** The tools of the source text: name, title, description, arguments and required ones. */
export function tools(source) {
  const body = /\nfn tools\(\) -> Value \{\n([\s\S]*?)\n\}\n/.exec(source);
  if (!body) refuse(`${SOURCE} has no fn tools()`);
  const starts = [...body[1].matchAll(NAME)];
  if (!starts.length) refuse(`${SOURCE}: tools() names no tool`);
  const table = /\nconst TOOLS: [^=]+= \[\n([\s\S]*?)\n\];/.exec(source);
  if (!table) refuse(`${SOURCE} has no TOOLS table`);
  const args = new Map(
    [...table[1].matchAll(/\("([a-z_]+)", &\[([^\]]*)\]\)/g)].map((m) => [m[1], quoted(m[2])]),
  );
  const list = starts.map((m, i) => {
    const name = m[1];
    const block = body[1].slice(m.index, starts[i + 1]?.index);
    if (!args.has(name)) refuse(`${SOURCE}: tool ${name} of tools() is not in TOOLS`);
    const required = quoted(/"required": \[([^\]]*)\]/.exec(block)?.[1] ?? '');
    const title = field(block, name, 'title');
    const description = field(block, name, 'description');
    return { name, title, description, arguments: args.get(name), required };
  });
  const names = list.map((t) => t.name);
  for (const n of args.keys()) {
    if (!names.includes(n)) refuse(`${SOURCE}: tool ${n} of TOOLS is not in tools()`);
  }
  return list;
}

/** The document of api/mcp.json for the tree at `root`, built from `commit`. */
export function document(root, commit) {
  if (!/^[0-9a-f]{40}$/.test(commit)) refuse(`'${commit}' is not a 40-hex commit`);
  return {
    schema: SCHEMA,
    commit,
    server: 'sig mcp',
    transport: 'stdio',
    source: `${REPOSITORY}/blob/${commit}/${SOURCE}`,
    tools: tools(fs.readFileSync(path.join(root, SOURCE), 'utf8')),
  };
}

/** `listed` is exactly `served`, or a refusal naming what `where` misses or adds. */
export function same(where, listed, served) {
  for (const n of served) {
    if (!listed.includes(n)) refuse(`${n} is served by ${SOURCE} but ${where} does not list it`);
  }
  for (const n of listed) {
    if (!served.includes(n)) refuse(`${n} is listed by ${where} but ${SOURCE} does not serve it`);
  }
}

/** The site at `siteDir` names every tool of the source under `root`; returns their names. */
export function check(siteDir, root) {
  const served = tools(fs.readFileSync(path.join(root, SOURCE), 'utf8')).map((t) => t.name);
  const read = (f) => fs.readFileSync(path.join(siteDir, f), 'utf8');
  const api = JSON.parse(read('api/mcp.json')).tools.map((t) => t.name);
  same('api/mcp.json', api, served);
  const page = [...read('index.html').matchAll(/ data-mcp-tool="([a-z_]+)"/g)].map((m) => m[1]);
  same('index.html', page, served);
  const llms = read('llms.txt').split('\n## ');
  const section = llms.find((s) => s.startsWith('MCP tools')) ?? '';
  same('llms.txt', [...section.matchAll(/^- ([a-z_]+)\(/gm)].map((m) => m[1]), served);
  return served;
}

/** The command line; returns the exit code. */
export function main(argv, err = process.stderr) {
  const at = argv.indexOf('--root');
  const root = at >= 0 ? argv[at + 1] : HERE;
  const [cmd, ...args] = at >= 0 ? argv.filter((_, i) => i !== at && i !== at + 1) : argv;
  try {
    if (cmd === 'build' && args.length === 2) {
      const doc = document(root, args[1]);
      fs.writeFileSync(args[0], `${JSON.stringify(doc, null, 2)}\n`);
      err.write(`mcp: ${doc.tools.length} tools of sig mcp -> ${args[0]}\n`);
      return 0;
    }
    if (cmd === 'check' && args.length === 1) {
      const names = check(args[0], root);
      err.write(`mcp: api/mcp.json, the landing and llms.txt name all ${names.length} tools\n`);
      return 0;
    }
    err.write(
      'usage: node scripts/mcp.mjs build <out.json> <commit> | check <site dir> [--root DIR]\n',
    );
    return 2;
  } catch (e) {
    err.write(`${e.message}\n`);
    return 1;
  }
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = main(process.argv.slice(2));
}
