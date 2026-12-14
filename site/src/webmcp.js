// WebMCP for a static page, with no dependency and nothing specific to SIG: any static site can
// take this file as it is.
//
//   import { provideTools } from './webmcp.js';
//   const tools = await provideTools([{ name, title, description, inputSchema, execute }],
//     { win: window, name: 'siteTools' });
//
// provideTools() registers the tools with the browser's agent where the browser offers WebMCP, and
// always publishes the same tools on window[name] ({ list, call, where, registered, errors }), so
// a test, a script or a person at the console can list and call exactly what an agent sees.
//
// The API is the WebMCP explainer, https://github.com/webmachinelearning/webmcp (main at commit
// 1fb314b, section "Detailed Design"): document.modelContext.registerTool(tool, { signal }), each
// tool { name, title, description, inputSchema, outputSchema, annotations, execute }, execute
// answering { content: [{ type: 'text', text }] }. Earlier drafts and the first browser previews
// put the same object on navigator.modelContext, with provideContext({ tools }) in place of
// registerTool(); both are feature-detected, document first. With neither, nothing is registered
// and the page works as before. A refused registration (NotAllowedError under the Permissions
// Policy `tools`) is kept in `errors`, never thrown.
//
// Every call is checked against the tool's input schema before execute runs (types, required and
// unknown properties, enum, length and bounds; defaults filled in), and an invalid call or a
// failing execute answers { isError: true } with the reason, so an agent can correct itself. A
// schema that uses a keyword this check does not judge (pattern, items, oneOf, ...) is refused
// when the tools are provided, so no constraint an agent reads is silently left unchecked.

const NAME = /^[A-Za-z0-9_.-]{1,128}$/;
const TYPES = {
  string: (v) => typeof v === 'string',
  integer: (v) => Number.isInteger(v),
  number: (v) => typeof v === 'number' && Number.isFinite(v),
  boolean: (v) => typeof v === 'boolean',
  object: (v) => v !== null && typeof v === 'object' && !Array.isArray(v),
  array: (v) => Array.isArray(v),
  null: (v) => v === null,
};
// What a tool must have, each with what is said when it does not.
const RULES = [
  ['is not a tool name', (t) => NAME.test(String(t.name))],
  ['has no description', (t) => typeof t.description === 'string' && t.description.length > 0],
  ['has no object input schema', (t) => t.inputSchema?.type === 'object'],
  ['has no execute function', (t) => typeof t.execute === 'function'],
];
// The keywords a value is checked against beyond its type, each with what is said on failure.
const LIMITS = [
  ['enum', (v, s) => !s.enum.includes(v), (s) => `must be one of ${s.enum.join(', ')}`],
  ['minLength', (v, s) => v.length < s.minLength, (s) => `is shorter than ${s.minLength}`],
  ['maxLength', (v, s) => v.length > s.maxLength, (s) => `is longer than ${s.maxLength}`],
  ['minimum', (v, s) => v < s.minimum, (s) => `is below ${s.minimum}`],
  ['maximum', (v, s) => v > s.maximum, (s) => `is above ${s.maximum}`],
];

// The keywords invalid() judges, and those that only describe.
const KEYWORDS = new Set([
  'type', 'properties', 'required', 'additionalProperties',
  ...LIMITS.map(([key]) => key),
  'default', 'title', 'description', 'examples', '$comment',
]);

/** The keywords of `schema` (and of its properties) that invalid() would not judge. */
export function unchecked(schema, at = 'inputSchema') {
  const found = Object.keys(schema)
    .filter((k) => !KEYWORDS.has(k) || (k === 'additionalProperties' && schema[k] !== false))
    .map((k) => `${at}.${k}`);
  for (const [key, prop] of Object.entries({ ...schema.properties })) {
    found.push(...unchecked(prop, `${at}.properties.${key}`));
  }
  return found;
}

/** Refuses a tool list that a browser would refuse or that could not run. */
export function check(tools) {
  if (!Array.isArray(tools) || tools.length === 0) {
    throw new TypeError('webmcp: no tool to provide');
  }
  const seen = new Set();
  for (const tool of tools) {
    const broken = RULES.find(([, holds]) => !holds(tool));
    if (broken) throw new TypeError(`webmcp: the tool '${tool.name}' ${broken[0]}`);
    const loose = unchecked(tool.inputSchema);
    if (loose.length) {
      throw new TypeError(`webmcp: the tool '${tool.name}' uses ${loose.join(', ')}, not checked`);
    }
    if (seen.has(tool.name)) throw new TypeError(`webmcp: ${tool.name} is declared twice`);
    seen.add(tool.name);
  }
}

/** The reasons `value` fails the (resolved) JSON schema `schema`; empty when it holds. */
export function invalid(value, schema, at = 'input') {
  const types = [schema.type ?? []].flat();
  if (types.length > 0 && !types.some((t) => TYPES[t](value))) {
    return [`${at} must be ${types.join(' or ')}`];
  }
  const errors = [];
  for (const [key, fails, says] of LIMITS) {
    if (key in schema && fails(value, schema)) errors.push(`${at} ${says(schema)}`);
  }
  if (TYPES.object(value)) {
    const props = { ...schema.properties };
    for (const key of schema.required ?? []) {
      if (!(key in value)) errors.push(`${at}.${key} is required`);
    }
    for (const [key, v] of Object.entries(value)) {
      if (key in props) errors.push(...invalid(v, props[key], `${at}.${key}`));
      else if (schema.additionalProperties === false) errors.push(`${at}.${key} is unknown`);
    }
  }
  return errors;
}

/** The arguments with the defaults of the schema's properties filled in. */
function withDefaults(args, schema) {
  const out = { ...args };
  for (const [key, prop] of Object.entries({ ...schema.properties })) {
    if (out[key] === undefined && 'default' in prop) out[key] = prop.default;
  }
  return out;
}

/** The MCP result of a value a tool returned. */
export function result(value) {
  return { content: [{ type: 'text', text: JSON.stringify(value) }], structuredContent: value };
}

/** The MCP result of a refused or failed call. */
export function failure(error) {
  const text = error instanceof Error ? error.message : String(error);
  return { content: [{ type: 'text', text }], isError: true };
}

/** The browser's WebMCP object and where it was found, or null where the browser has none. */
export function modelContext(win) {
  const doc = win.document?.modelContext;
  if (doc && typeof doc.registerTool === 'function') {
    return { where: 'document.modelContext', api: doc };
  }
  const nav = win.navigator?.modelContext;
  if (nav && (typeof nav.registerTool === 'function' || typeof nav.provideContext === 'function')) {
    return { where: 'navigator.modelContext', api: nav };
  }
  return null;
}

/** The tool as a browser takes it: the same definition, its execute checked and wrapped. */
function wrap(tool) {
  const { execute, ...definition } = tool;
  return {
    ...definition,
    async execute(args, options) {
      const given = args ?? {};
      const errors = invalid(given, tool.inputSchema);
      if (errors.length > 0) return failure(`${tool.name}: ${errors.join('; ')}`);
      try {
        return result(await execute(withDefaults(given, tool.inputSchema), options));
      } catch (e) {
        return failure(e);
      }
    },
  };
}

/** Registers `tools` with WebMCP where the browser has it, and publishes them on window[name]. */
export async function provideTools(tools, { win = globalThis, name = 'webmcpTools', signal } = {}) {
  check(tools);
  const wrapped = tools.map(wrap);
  const local = {
    list: () => wrapped.map(({ execute, ...definition }) => definition),
    call(tool, args) {
      const found = wrapped.find((t) => t.name === tool);
      return found ? found.execute(args) : Promise.resolve(failure(`no tool named ${tool}`));
    },
    where: null,
    registered: [],
    errors: [],
  };
  win[name] = local;
  const context = modelContext(win);
  if (context === null) return local;
  local.where = context.where;
  if (typeof context.api.registerTool !== 'function') {
    try {
      await context.api.provideContext({ tools: wrapped });
      local.registered = wrapped.map((t) => t.name);
    } catch (e) {
      local.errors.push(`provideContext: ${failure(e).content[0].text}`);
    }
    return local;
  }
  for (const tool of wrapped) {
    try {
      await context.api.registerTool(tool, { signal });
      local.registered.push(tool.name);
    } catch (e) {
      local.errors.push(`${tool.name}: ${failure(e).content[0].text}`);
    }
  }
  return local;
}
