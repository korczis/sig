// The static JSON API of the SIG page (api/ in the built site), with no dependency:
//   node scripts/api.mjs knowledge <index.json> <commit>   api/knowledge.json on stdout, from the
//                                                         index `sig know scan` wrote
//   node scripts/api.mjs check <site dir>                  every file under api/ is a path of
//                                                         api/openapi.json, and the reverse
//   node scripts/api.mjs webmcp <catalogue> <openapi>      api/webmcp.json on stdout: the WebMCP
//                                                         tools of site/api/webmcp.json, each with
//                                                         its schemas resolved from openapi.json
// knowledge refuses (exit 1) anything but one layer, this repository's (`sig`), in the public
// domain, with every record public and under .ai/repo/: a non-public record cannot reach the page.
// The schemas themselves are checked by the Playwright suite (e2e/tests/api.spec.ts), in CI and on
// production.
import { readdirSync, readFileSync } from 'node:fs';
import { join, relative, sep } from 'node:path';
import { pathToFileURL } from 'node:url';

export const SCHEMA = 'sig/knowledge/v1';
export const REPOSITORY = 'https://github.com/korczis/sig';
const RECORD_FIELDS = ['id', 'kind', 'title', 'summary', 'text', 'path'];

function refuse(reason) {
  throw new Error(`api: ${reason}`);
}

/** api/knowledge.json from a `sig know` index (sig/know-index/v1), or a refusal. */
export function knowledge(index, commit) {
  if (!/^[0-9a-f]{40}$/.test(commit)) refuse(`'${commit}' is not a 40-hex commit`);
  const body = index?.body;
  if (body?.schema !== 'sig/know-index/v1') refuse(`not a sig/know-index/v1 index`);
  const n = body.layers.length;
  if (n !== 1) refuse(`${n} layers, expected this repository's only`);
  const [layer] = body.layers;
  if (layer.repo !== 'sig') refuse(`layer of '${layer.repo}', expected this repository's ('sig')`);
  if (layer.domain !== 'public') refuse(`layer in domain '${layer.domain}', expected public`);
  if (layer.errors.length) refuse(`documents that do not parse: ${layer.errors.join('; ')}`);
  const records = layer.records.map((entry) => {
    if (entry.domain !== 'public') refuse(`${entry.path}: record in domain '${entry.domain}'`);
    if (!entry.path.startsWith('.ai/repo/')) refuse(`${entry.path}: not under .ai/repo/`);
    return Object.fromEntries(RECORD_FIELDS.map((f) => [f, entry[f]]));
  });
  return { schema: SCHEMA, repository: REPOSITORY, commit, domain: 'public', records };
}

function files(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((e) =>
    e.isDirectory() ? files(join(dir, e.name)) : [join(dir, e.name)],
  );
}

/** The paths of api/ in the site at `site`: exactly the paths of its openapi.json, each JSON. */
export function check(site) {
  const doc = JSON.parse(readFileSync(join(site, 'api', 'openapi.json'), 'utf8'));
  const declared = Object.keys(doc.paths).sort();
  const served = files(join(site, 'api'))
    .map((f) => `/${relative(site, f).split(sep).join('/')}`)
    .sort();
  for (const p of served) {
    if (!declared.includes(p)) refuse(`${p} is served but api/openapi.json does not describe it`);
    JSON.parse(readFileSync(join(site, p), 'utf8'));
  }
  for (const p of declared) {
    if (!served.includes(p)) refuse(`${p} is described by api/openapi.json but not served`);
    if (!doc.paths[p].get?.responses?.['200']?.content?.['application/json']?.schema) {
      refuse(`${p} has no application/json schema for its 200 response`);
    }
  }
  return declared;
}

export const WEBMCP_SCHEMA = 'sig/webmcp/v1';
const TOOL_NAME = /^[a-z][a-z0-9_]*$/;

/** `node` with every $ref resolved against the OpenAPI document `doc`; a cycle is refused. */
export function resolve(node, doc, seen = []) {
  if (Array.isArray(node)) return node.map((x) => resolve(x, doc, seen));
  if (node === null || typeof node !== 'object') return node;
  const { $ref: ref, ...rest } = node;
  const out = {};
  if (ref !== undefined) {
    const m = /^(?:openapi\.json)?#(\/.*)$/.exec(ref);
    if (!m) refuse(`$ref '${ref}' is not a pointer into openapi.json`);
    if (seen.includes(ref)) refuse(`$ref '${ref}' refers to itself`);
    let target = doc;
    for (const part of m[1].slice(1).split('/')) {
      target = target?.[part.replaceAll('~1', '/').replaceAll('~0', '~')];
    }
    if (target === undefined) refuse(`$ref '${ref}' names nothing in openapi.json`);
    Object.assign(out, resolve(target, doc, [...seen, ref]));
  }
  for (const [k, v] of Object.entries(rest)) out[k] = resolve(v, doc, seen);
  return out;
}

/** api/webmcp.json: the tools of site/api/webmcp.json, each derived from openapi.json. */
export function webmcp(catalogue, doc) {
  const names = new Set();
  const tools = catalogue.tools.map((entry) => {
    const { name, title, path } = entry;
    if (!TOOL_NAME.test(name ?? '')) refuse(`tool name '${name}' is not ${TOOL_NAME}`);
    if (names.has(name)) refuse(`tool ${name} is declared twice`);
    names.add(name);
    let { description, outputSchema } = entry;
    if (path !== undefined) {
      const op = doc.paths[path]?.get;
      if (!op) refuse(`tool ${name}: ${path} is no path of openapi.json`);
      description ??= [op.summary, op.description].filter(Boolean).join('. ');
      outputSchema ??= op.responses['200'].content['application/json'].schema;
    }
    if (!title || !description) refuse(`tool ${name} has no title or description`);
    const inputSchema = resolve(entry.inputSchema, doc);
    if (inputSchema?.type !== 'object') refuse(`tool ${name}: the input schema is not an object`);
    const tool = { name, title, description, inputSchema };
    if (outputSchema) tool.outputSchema = resolve(outputSchema, doc);
    tool.annotations = { readOnlyHint: true };
    return tool;
  });
  if (!tools.length) refuse('site/api/webmcp.json declares no tool');
  return { schema: WEBMCP_SCHEMA, api: catalogue.api, tools };
}

/** The command line; returns the exit code. */
export function main(argv, out = process.stdout, err = process.stderr) {
  const [cmd, ...args] = argv;
  try {
    if (cmd === 'knowledge' && args.length === 2) {
      const index = JSON.parse(readFileSync(args[0], 'utf8'));
      out.write(`${JSON.stringify(knowledge(index, args[1]), null, 2)}\n`);
      return 0;
    }
    if (cmd === 'webmcp' && args.length === 2) {
      const catalogue = JSON.parse(readFileSync(args[0], 'utf8'));
      const doc = JSON.parse(readFileSync(args[1], 'utf8'));
      out.write(`${JSON.stringify(webmcp(catalogue, doc), null, 2)}\n`);
      return 0;
    }
    if (cmd === 'check' && args.length === 1) {
      const paths = check(args[0]);
      const list = paths.join(', ');
      err.write(`api: ${paths.length} files, each described by api/openapi.json: ${list}\n`);
      return 0;
    }
    err.write(
      'usage: node scripts/api.mjs knowledge <index.json> <commit> | check <site dir>' +
        ' | webmcp <catalogue.json> <openapi.json>\n',
    );
    return 2;
  } catch (e) {
    err.write(`${e.message}\n`);
    return 1;
  }
}

const command = pathToFileURL(process.argv[1]).href;
if (import.meta.url === command) process.exitCode = main(process.argv.slice(2));
