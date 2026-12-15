// The YAML that SIG's public records write, read without a dependency: the plan's issues and
// milestones (.ai/repo/project), the intents (share/intents/*.yaml) and the scalar keys of a
// Markdown record's front matter. It reads exactly the subset those files use and refuses the
// rest, so a construct it does not know is an error naming the line, never a silent misread:
//   key: scalar                     "double quoted" (JSON escapes), 'single quoted', or bare
//   key: [a, "b"]                   a flow list of scalars
//   key: { id: x, requires: [a] }   a flow map of scalars and flow lists
//   key:                            then, indented, `- item` lines (a block list of scalars, flow
//                                   maps, or maps whose `- k: v` line deeper `k: v` lines continue)
//                                   or `k: v` lines (a map of scalars, one level)
// Comments are whole lines starting with `#`, or ` # ...` after an unquoted value.
// Node and the browser; scripts/routes.mjs reads the records with it.

function refuse(where, reason) {
  throw new Error(`yaml: ${where}: ${reason}`);
}

/** Splits flow content on top-level commas (outside quotes, brackets and braces). */
function split(text) {
  const parts = [];
  let depth = 0;
  let quote = null;
  let start = 0;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (quote) {
      if (c === '\\' && quote === '"') i++;
      else if (c === quote) quote = null;
    } else if (c === '"' || c === "'") quote = c;
    else if (c === '[' || c === '{') depth++;
    else if (c === ']' || c === '}') depth--;
    else if (c === ',' && depth === 0) {
      parts.push(text.slice(start, i));
      start = i + 1;
    }
  }
  parts.push(text.slice(start));
  return parts.map((p) => p.trim()).filter((p) => p !== '');
}

/** One value: a quoted or bare scalar, a flow list or a flow map. */
export function value(raw, where = 'value') {
  const v = raw.trim();
  if (v.startsWith('"')) {
    if (!v.endsWith('"') || v.length < 2) refuse(where, `unterminated string ${v}`);
    return JSON.parse(v);
  }
  if (v.startsWith("'")) {
    if (!v.endsWith("'") || v.length < 2) refuse(where, `unterminated string ${v}`);
    return v.slice(1, -1).replaceAll("''", "'");
  }
  if (v.startsWith('[')) {
    if (!v.endsWith(']')) refuse(where, `unterminated list ${v}`);
    return split(v.slice(1, -1)).map((x) => value(x, where));
  }
  if (v.startsWith('{')) {
    if (!v.endsWith('}')) refuse(where, `unterminated map ${v}`);
    return Object.fromEntries(split(v.slice(1, -1)).map((pair) => entry(pair, where)));
  }
  const bare = v.replace(/\s+#.*$/, '');
  if (/^-?\d+(\.\d+)?$/.test(bare)) return Number(bare);
  if (bare === 'true' || bare === 'false') return bare === 'true';
  if (bare === 'null' || bare === '~' || bare === '') return null;
  return bare;
}

/** `key: value` as [key, value]. */
function entry(text, where) {
  const m = /^([A-Za-z_][\w.-]*)\s*:(?:\s+(.*))?$/.exec(text.trim());
  if (!m) refuse(where, `not a "key: value": ${text.trim()}`);
  return [m[1], value(m[2] ?? '', where)];
}

/** A YAML document of the subset above, as an object. */
export function parse(text, file = 'yaml') {
  const out = {};
  let open = null; // the key whose block is being read
  text.split('\n').forEach((line, i) => {
    const where = `${file}:${i + 1}`;
    if (!line.trim() || /^\s*#/.test(line)) return;
    const indent = line.length - line.trimStart().length;
    if (indent === 0) {
      const [key, v] = entry(line, where);
      out[key] = v;
      open = v === null ? key : null;
      return;
    }
    if (!open) refuse(where, `an indented line under no key: ${line.trim()}`);
    const item = /^-\s+(.*)$/.exec(line.trim());
    if (item) {
      if (out[open] === null) out[open] = [];
      if (!Array.isArray(out[open])) refuse(where, `a list item in the map ${open}`);
      // `- key: value` opens a map, which the deeper `key: value` lines below it continue.
      const pair = /^[A-Za-z_][\w.-]*\s*:(\s|$)/.test(item[1]);
      out[open].push(pair ? Object.fromEntries([entry(item[1], where)]) : value(item[1], where));
      return;
    }
    if (out[open] === null) out[open] = {};
    const target = Array.isArray(out[open]) ? out[open].at(-1) : out[open];
    if (target === null || typeof target !== 'object' || Array.isArray(target)) {
      refuse(where, `a map entry in the list ${open}`);
    }
    const [key, v] = entry(line, where);
    target[key] = v;
  });
  return out;
}

/** The front matter of a Markdown record (between the first two `---` lines), or {}. */
export function frontMatter(text, file = 'markdown') {
  const m = /^---\n([\s\S]*?)\n---\n/.exec(text);
  return m ? parse(m[1], file) : {};
}
