#!/usr/bin/env node
// The derived regions of the public Markdown (owner order 2026-12-15: every public document is
// modernized with every change, and nothing the data can give is typed by hand):
//   node scripts/readme.mjs [--check | --hook | --self-test | --sources] [--root DIR]
// A Markdown file opts in with a region
//   <!-- derived:begin <name> -->  ...  <!-- derived:end <name> -->
// and this script rewrites every region from the repository's data: the figures (Mermaid, which
// GitHub renders natively), the tables and the counts of REGIONS below, each from the files it
// names. No clock and no network take part, so one tree always gives the same bytes.
//   (none)       rewrite every stale region in place (`just readme`)
//   --check      write nothing; fail on a stale, unknown or unterminated region, and on a table
//                marked `<!-- derived:names <set> -->` whose first column does not name exactly
//                that set of NAMES below (`just readme-check`, the gate `readme`)
//   --hook       the pre-commit hook: the staged paths on stdin; only when one of them is
//                Markdown or data a region reads, check, and rewrite a stale region so that the
//                commit is refused until the rewritten file is staged
//   --self-test  plant each defect in a temporary copy of the tree and see it refused
//   --sources    print the paths the regions read, one per line
// Node only, no dependency.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const HERE = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const SKIP = new Set(['.git', 'node_modules', 'target', '_site', 'dist']);
const BEGIN = /^<!-- derived:begin ([a-z-]+) -->$/;
const END = /^<!-- derived:end ([a-z-]+) -->$/;
const NAMES_MARK = /^<!-- derived:names ([a-z-]+) -->$/;
const PAGE = 'https://korczis.github.io/sig/';

export const PATHS = {
  workspace: 'Cargo.toml',
  main: 'crates/sig-cli/src/main.rs',
  mcp: 'crates/sig-cli/src/mcp/mod.rs',
  core: 'crates/sig-core/src/lib.rs',
  intents: 'share/intents',
  webmcp: 'site/api/webmcp.json',
  openapi: 'site/api/openapi.json',
  features: '.ai/repo/features',
  adrs: '.ai/repo/adrs',
  gates: '.ai/repo/ci/gates.yaml',
  ci: '.github/workflows/ci.yml',
  pages: '.github/workflows/pages.yml',
  hooks: '.githooks',
  justfile: 'Justfile',
  milestones: '.ai/repo/project/milestones',
  issues: '.ai/repo/project/issues',
};

function refuse(reason) {
  throw new Error(`readme: ${reason}`);
}

// --- the tree -----------------------------------------------------------------------------------

function gitTop(root) {
  try {
    return fs.realpathSync(
      execFileSync('git', ['rev-parse', '--show-toplevel'], {
        cwd: root,
        encoding: 'utf8',
        stdio: ['ignore', 'pipe', 'ignore'],
      }).trim(),
    );
  } catch {
    return null;
  }
}

function walk(root, dir = '') {
  return fs
    .readdirSync(path.join(root, dir), { withFileTypes: true })
    .filter((e) => !SKIP.has(e.name) && !e.isSymbolicLink())
    .flatMap((e) => {
      const rel = dir ? `${dir}/${e.name}` : e.name;
      return e.isDirectory() ? walk(root, rel) : [rel];
    });
}

/** The repository at `root`: git's files (tracked and not ignored) in a work tree, else a walk. */
export function tree(root) {
  const real = fs.realpathSync(root);
  // A path is listed once: during a merge, git lists an unmerged path once per stage.
  const listed = (
    gitTop(real) === real
      ? execFileSync('git', ['ls-files', '--cached', '--others', '--exclude-standard'], {
          cwd: real,
          encoding: 'utf8',
        })
          .split('\n')
          .filter((f) => f && fs.existsSync(path.join(real, f)))
      : walk(real)
  ).sort();
  const set = new Set(listed);
  const files = [...set];
  return {
    root: real,
    files,
    has: (f) => set.has(f),
    read: (f) => {
      if (!set.has(f)) refuse(`${f} is missing`);
      return fs.readFileSync(path.join(real, f), 'utf8');
    },
    under: (dir, ext) =>
      files.filter((f) => path.posix.dirname(f) === dir && f.endsWith(ext) && !/README/.test(f)),
  };
}

// --- reading the data ---------------------------------------------------------------------------

/** One YAML scalar as the records write it: "double-quoted", [a, flow, list] or plain. */
export function scalar(raw) {
  const v = raw.trim();
  if (v.startsWith('"')) return JSON.parse(v);
  if (v.startsWith('[')) {
    const inner = v.slice(1, -1).trim();
    return inner ? inner.split(',').map(scalar) : [];
  }
  return v;
}

/** The top-level `key: value` lines of a YAML document; a block below a key reads as null. */
export function topLevel(text) {
  const out = {};
  for (const line of text.split('\n')) {
    const kv = /^([A-Za-z_][\w-]*):(?:\s+(.*))?$/.exec(line);
    if (kv) out[kv[1]] = kv[2] === undefined ? null : scalar(kv[2]);
  }
  return out;
}

function frontMatter(file, text) {
  const m = /^---\n([\s\S]*?)\n---\n/.exec(text);
  if (!m) refuse(`${file}: no front matter`);
  return topLevel(m[1]);
}

/** The workspace's crates, each with the name and description of its Cargo.toml. */
export function crates(t) {
  const members = /members\s*=\s*(\[[^\]]*\])/.exec(t.read(PATHS.workspace));
  if (!members) refuse(`${PATHS.workspace}: no workspace members`);
  return JSON.parse(members[1]).map((dir) => {
    const toml = t.read(`${dir}/Cargo.toml`);
    const field = (k) => {
      const m = new RegExp(`^${k} = (".*")$`, 'm').exec(toml);
      if (!m) refuse(`${dir}/Cargo.toml: no ${k}`);
      return JSON.parse(m[1]);
    };
    return { dir, name: field('name'), description: field('description') };
  });
}

/** The `sig` subcommands as the usage text of main.rs states them: name, synopsis, choices. */
export function commands(t) {
  const usage = /const USAGE: &str = "([\s\S]*?)";/.exec(t.read(PATHS.main));
  if (!usage) refuse(`${PATHS.main}: no USAGE constant`);
  return usage[1]
    .split('\n')
    .map((l) => l.trim().replace(/\\"/g, '"'))
    .filter((l) => l.startsWith('sig '))
    .map((synopsis) => {
      const choices = /<([a-z-]+(?:\|[a-z-]+)+)>/.exec(synopsis);
      return {
        name: synopsis.split(' ')[1],
        synopsis,
        subcommands: choices ? choices[1].split('|') : [],
      };
    });
}

/** The operations of `sig_core::eval` (and of sig_core.wasm): the renames of `enum Request`. */
export function coreOps(t) {
  const body = /enum Request \{([\s\S]*?)\n\}/.exec(t.read(PATHS.core));
  if (!body) refuse(`${PATHS.core}: no enum Request`);
  return [...body[1].matchAll(/#\[serde\(rename = "([a-z.]+)"\)\]/g)].map((m) => m[1]);
}

/** The tools `sig mcp` answers to tools/list. */
export function mcpTools(t) {
  return [...t.read(PATHS.mcp).matchAll(/^\s*\{"name": "([a-z_]+)",\s*$/gm)].map((m) => m[1]);
}

/** The page's WebMCP tools, stated once in site/api/webmcp.json. */
export function webmcpTools(t) {
  return JSON.parse(t.read(PATHS.webmcp)).tools.map((x) => x.name);
}

/** The files of the page's static API: the paths of its OpenAPI document. */
export function apiFiles(t) {
  return Object.keys(JSON.parse(t.read(PATHS.openapi)).paths).map((p) => p.replace(/^\//, ''));
}

/** Every intent under share/intents: kind, summary, its steps and the file it is. */
export function intents(t) {
  return t.under(PATHS.intents, '.yaml').map((file) => {
    const text = t.read(file);
    const top = topLevel(text);
    return {
      file,
      kind: top.kind,
      summary: top.summary,
      steps: [...text.matchAll(/^\s+- \{ id: ([a-z.]+)/gm)].map((m) => m[1]),
    };
  });
}

/** Every feature record, heaviest first (the order its `weight` gives the page). */
export function features(t) {
  return t
    .under(PATHS.features, '.md')
    .map((file) => ({ file, ...frontMatter(file, t.read(file)) }))
    .sort((a, b) => Number(b.weight) - Number(a.weight));
}

/** Every ADR: its number, title, status and date. */
export function adrs(t) {
  return t.under(PATHS.adrs, '.md').map((file) => ({
    file,
    number: path.posix.basename(file).slice(0, 4),
    ...frontMatter(file, t.read(file)),
  }));
}

/** The gates of .ai/repo/ci/gates.yaml with every scalar key each states. */
export function gates(t) {
  const out = [];
  let inGates = false;
  let cur = null;
  for (const line of t.read(PATHS.gates).split('\n')) {
    if (/^\S/.test(line)) {
      inGates = line.startsWith('gates:');
      cur = null;
      continue;
    }
    const item = /^ {2}- id:\s*(\S+)/.exec(line);
    if (inGates && item) {
      out.push((cur = { id: item[1] }));
      continue;
    }
    const kv = /^ {4}([a-z-]+):\s*(.*)$/.exec(line);
    if (cur && kv) cur[kv[1]] = scalar(kv[2]);
  }
  return out;
}

/** The jobs of a workflow: id, name and the jobs each needs. */
export function jobs(t, file) {
  const out = [];
  let on = false;
  let cur = null;
  for (const line of t.read(file).split('\n')) {
    if (/^\S/.test(line)) {
      on = line === 'jobs:';
      continue;
    }
    const job = /^ {2}([\w-]+):\s*$/.exec(line);
    if (on && job) {
      out.push((cur = { id: job[1], name: job[1], needs: [] }));
      continue;
    }
    const kv = /^ {4}(name|needs):\s*(.*)$/.exec(line);
    if (cur && kv) cur[kv[1]] = kv[1] === 'needs' ? [scalar(kv[2])].flat() : scalar(kv[2]);
  }
  return out;
}

/** The Justfile's recipes that carry a comment: the header as written and the comment. */
export function recipes(t) {
  const out = [];
  let doc = [];
  for (const line of t.read(PATHS.justfile).split('\n')) {
    const comment = /^# ?(.*)$/.exec(line);
    const head = /^([a-z][\w-]*)([^:]*):(?!=)/.exec(line);
    if (head && doc.length)
      out.push({ name: head[1], usage: `${head[1]}${head[2]}`, doc: doc.join(' ') });
    doc = comment ? [...doc, comment[1]] : [];
  }
  return out;
}

/** Every git hook of .githooks/ and the commands it runs (majordomus and scripts/). */
export function hooks(t) {
  return t.under(PATHS.hooks, '').map((file) => ({
    name: path.posix.basename(file),
    runs: t
      .read(file)
      .split('\n')
      .filter((l) => !/^\s*#/.test(l) && !/\becho\b/.test(l))
      .flatMap((l) => [
        ...l.matchAll(/majordomus [a-z]+(?: --[a-z-]+)*|scripts\/[\w./-]+"?(?: --[a-z-]+)*/g),
      ])
      .map((m) => m[0].replace('"', '')),
  }));
}

/**
 * The plan: milestones in their order, issues by id, each issue's status derived as `majordomus
 * plan` derives it (no status is stored): done once completed, active once started, ready when
 * every dependency is done, else blocked. A milestone is done when all its issues are, active
 * when one has started, else planned.
 */
export function plan(t) {
  const read = (dir) => t.under(dir, '.yaml').map((file) => ({ file, ...topLevel(t.read(file)) }));
  const issues = read(PATHS.issues);
  const known = new Map(issues.map((i) => [i.id, i]));
  for (const i of issues) {
    i.depends_on = i.depends_on || [];
    const unknown = i.depends_on.filter((d) => !known.has(d));
    if (unknown.length) refuse(`${i.file}: depends on ${unknown.join(', ')}, which no issue is`);
  }
  for (const i of issues) {
    if (i.completed_at) i.status = 'done';
    else if (i.started_at) i.status = 'active';
    else i.status = i.depends_on.every((d) => known.get(d).completed_at) ? 'ready' : 'blocked';
  }
  const milestones = read(PATHS.milestones)
    .sort((a, b) => Number(a.order) - Number(b.order))
    .map((m) => {
      const mine = issues.filter((i) => i.milestone === m.id);
      const done = mine.filter((i) => i.status === 'done').length;
      const started = mine.some((i) => i.status === 'done' || i.status === 'active');
      const status = mine.length && done === mine.length ? 'done' : started ? 'active' : 'planned';
      return { ...m, issues: mine, done, status };
    });
  const orphans = issues.filter((i) => !milestones.some((m) => m.id === i.milestone));
  if (orphans.length) refuse(`${orphans[0].file}: milestone ${orphans[0].milestone} is missing`);
  return { milestones, issues };
}

// --- writing ------------------------------------------------------------------------------------

/** A link from the Markdown file `from` to the repository path `to`. */
function link(from, to) {
  return path.posix.relative(path.posix.dirname(from), to);
}

/** `n` and the noun, plural unless n is 1. */
const count = (n, noun) => `${n} ${noun}${n === 1 ? '' : 's'}`;
const code = (s) => `\`${s}\``;
const cell = (s) => String(s).replace(/\|/g, '\\|').replace(/\n/g, ' ');

function list(items) {
  return items.map(code).join(', ');
}

/** Words wrapped at `width`, every line after the first indented by `indent`. */
export function wrap(text, width = 100, indent = '') {
  const lines = [];
  let line = '';
  // A code span or a link is one word: a line never breaks inside it.
  const glued = text.replace(/`[^`]*`|\[[^\]]*\]\([^)]*\)/g, (m) => m.replace(/ /g, '\u0000'));
  for (const word of glued.split(/\s+/).filter(Boolean)) {
    const next = line ? `${line} ${word}` : word;
    if (next.length > width && line) {
      lines.push(line);
      line = `${indent}${word}`;
    } else line = next;
  }
  lines.push(line);
  return lines.join('\n').replace(/\u0000/g, ' ');
}

const MERMAID_ENTITY = {
  '`': '',
  '#': '#35;',
  '"': '#quot;',
  ';': '#59;',
  '<': '#lt;',
  '>': '#gt;',
};

/** Text safe inside a quoted Mermaid label, broken into lines of about `width` characters. */
export function label(text, width = 34) {
  const safe = String(text).replace(/[`#";<>]/g, (c) => MERMAID_ENTITY[c]);
  return wrap(safe, width).split('\n').join('<br/>');
}

/** Lines of a Mermaid label, one item each. */
function lines(items) {
  return items.map((x) => label(x, 40)).join('<br/>');
}

const nodeId = (s) => s.replace(/[^A-Za-z0-9]/g, '_');

function mermaid(body) {
  return ['```mermaid', ...body, '```'].join('\n');
}

function table(head, rows) {
  return [
    `| ${head.join(' | ')} |`,
    `| ${head.map(() => '---').join(' | ')} |`,
    ...rows.map((r) => `| ${r.map(cell).join(' | ')} |`),
  ].join('\n');
}

// What $SIG_HOME holds (README.md, Layout); private, so the figure names its parts only.
const HOME = ['config.yaml, templates,', 'ledger/outbox, evidence,', 'know/ index, dev/ registry'];

const STATUS_STYLE = [
  'classDef done fill:#dcfce7,stroke:#15803d,color:#14532d',
  'classDef active fill:#fef9c3,stroke:#a16207,color:#713f12',
  'classDef ready fill:#dbeafe,stroke:#1d4ed8,color:#1e3a8a',
  'classDef blocked fill:#f3f4f6,stroke:#6b7280,color:#374151,stroke-dasharray:4 3',
  'classDef planned fill:#f3f4f6,stroke:#6b7280,color:#374151',
];

function bar(done, total) {
  const full = total ? Math.round((10 * done) / total) : 0;
  return `${'█'.repeat(full)}${'░'.repeat(10 - full)}`;
}

/**
 * Each region: the paths it reads (for --sources and the hook) and how it renders for the
 * Markdown file `file`. A region's text never names the file it is in by a link to itself.
 */
export const REGIONS = {
  glance: {
    reads: [
      PATHS.main,
      PATHS.core,
      PATHS.intents,
      PATHS.mcp,
      PATHS.webmcp,
      PATHS.openapi,
      PATHS.features,
      PATHS.gates,
      PATHS.milestones,
      PATHS.issues,
    ],
    render(t, file) {
      const cmds = commands(t);
      const ops = coreOps(t);
      const its = intents(t);
      const feats = features(t);
      const gs = gates(t);
      const { milestones, issues } = plan(t);
      const done = issues.filter((i) => i.status === 'done').length;
      const intent = (i) =>
        `[\`${i.kind}\`](${link(file, i.file)}) (${count(i.steps.length, 'step')}: ${i.summary})`;
      const item = (head, body) => wrap(`- **${head}** ${body}`, 100, '  ');
      return [
        item(
          `${cmds.length} commands`,
          `of the \`sig\` host ([main.rs](${link(file, PATHS.main)})): ` +
            `${list(cmds.map((c) => `sig ${c.name}`))}.`,
        ),
        item(
          `${ops.length} core operations`,
          `of \`sig_core::eval\`, the same natively and in \`sig_core.wasm\` ` +
            `([lib.rs](${link(file, PATHS.core)})): ${list(ops)}.`,
        ),
        item(
          count(its.length, 'intent'),
          `as data plus Rhai under [share/intents](${link(file, PATHS.intents)}): ` +
            `${its.map(intent).join('; ')}.`,
        ),
        item(
          count(mcpTools(t).length, 'MCP tool'),
          `of \`sig mcp\` ([mcp/mod.rs](${link(file, PATHS.mcp)})): ${list(mcpTools(t))}.`,
        ),
        item(
          count(webmcpTools(t).length, 'WebMCP tool'),
          `of [the page](${PAGE}) ([webmcp.json](${link(file, PATHS.webmcp)})): ` +
            `${list(webmcpTools(t))}.`,
        ),
        item(
          count(apiFiles(t).length, 'static API file'),
          `([openapi.json](${link(file, PATHS.openapi)})): ${list(apiFiles(t))}.`,
        ),
        item(
          count(feats.length, 'feature'),
          `([.ai/repo/features](${link(file, PATHS.features)})): ` +
            `${feats.map((f) => `[${f.short_title}](${link(file, f.file)})`).join(', ')}.`,
        ),
        item(
          `${gs.length} gates`,
          `([gates.yaml](${link(file, PATHS.gates)})), and the plan: ${done} of ` +
            `${issues.length} issues done over ${milestones.length} milestones.`,
        ),
      ].join('\n');
    },
  },

  architecture: {
    reads: [
      PATHS.workspace,
      PATHS.main,
      PATHS.core,
      PATHS.intents,
      PATHS.mcp,
      PATHS.webmcp,
      PATHS.openapi,
    ],
    render(t) {
      const [core, cli] = ['sig-core', 'sig-cli'].map((n) => {
        const c = crates(t).find((x) => x.name === n);
        if (!c) refuse(`no crate ${n} in ${PATHS.workspace}`);
        return c;
      });
      const cmd = (c) =>
        `    cmd_${nodeId(c.name)}["${label(
          c.subcommands.length ? `sig ${c.name}: ${c.subcommands.join(' ')}` : c.synopsis,
          30,
        )}"]`;
      return mermaid([
        'flowchart TB',
        '  people(["a visitor, an enquiry, the owner"])',
        `  subgraph share["share/: behaviour as data plus Rhai"]`,
        ...intents(t).map(
          (i) =>
            `    intent_${nodeId(i.kind)}["${label(`intent ${i.kind}: ${i.steps.length} steps`)}"]`,
        ),
        '  end',
        `  subgraph host["${label(`${cli.name}: the sig host`)}"]`,
        ...commands(t).map(cmd),
        '  end',
        `  subgraph pure["${label(`${core.name}: eval(json), no I/O`)}"]`,
        `    ops["${label(coreOps(t).join(' '), 30)}"]`,
        '  end',
        '  subgraph private["$SIG_HOME: private, never in this repository"]',
        `    home["${lines(HOME)}"]`,
        '  end',
        '  layers[(".ai/repo layers of the<br/>owner\'s repositories")]',
        '  majordomus["Majordomus: task, scope,<br/>finish contract"]',
        '  algoglyph["AlgoGlyph MCP:<br/>algoglyph_topological-sort"]',
        `  mcp["${label(`MCP tools over stdio: ${mcpTools(t).join(' ')}`, 30)}"]`,
        '  subgraph page["korczis.github.io/sig: static, public records only"]',
        '    wasm["sig_core.wasm"]',
        `    api["${label(`static API: ${apiFiles(t).join(' ')}`, 30)}"]`,
        `    webmcp["${label(`WebMCP tools: ${webmcpTools(t).join(' ')}`, 30)}"]`,
        '  end',
        '  people --> host',
        '  people --> page',
        '  share --> host',
        '  layers -- "sig know scan, read only" --> host',
        '  host --> pure',
        '  host <--> majordomus',
        '  host <--> algoglyph',
        '  host --> home',
        '  host --> mcp',
        '  pure -- "wasm32 build" --> wasm',
        '  webmcp --> wasm',
        '  webmcp --> api',
      ]);
    },
  },

  gates: {
    reads: [PATHS.gates, PATHS.ci, PATHS.pages, PATHS.hooks],
    render(t, file) {
      const gs = gates(t);
      const hs = hooks(t);
      const ci = jobs(t, PATHS.ci);
      const pages = jobs(t, PATHS.pages);
      const finish = gs.filter((g) => g['at-finish'] === 'true');
      const id = (g) => g.id;
      const inCi = gs.filter((g) => !finish.includes(g));
      const script = (g) => /scripts\/[\w./-]+/.exec(g.runs)?.[0];
      // A hook runs a gate when it runs the gate's script in a mode of its own (a self-test is
      // never a hook's): `pre-push` runs privacy.sh --pre-push, `pre-commit` readme.mjs --hook.
      const hooked = (g) =>
        g.runs.includes('--self-test')
          ? []
          : hs.flatMap((h) =>
              h.runs
                .filter((r) => script(g) && r.startsWith(script(g)))
                .map((r) => `\`${h.name}\` hook (\`${r.slice(script(g).length).trim()}\`)`),
            );
      const figure = mermaid([
        'flowchart LR',
        '  change(["a commit, a push"])',
        '  subgraph hooks[".githooks/"]',
        ...hs.map((h) => `    hook_${nodeId(h.name)}["${lines([`${h.name}:`, ...h.runs])}"]`),
        '  end',
        `  subgraph ci["${label(`${path.posix.basename(PATHS.ci)}: every pull request`, 40)}"]`,
        ...ci.map((j) => {
          const ids = inCi.filter((g) => g.job === j.id).map((g) => g.id);
          const body = lines([`job ${j.id}:`, ...(ids.length ? ids : ['no gate'])]);
          return `    job_${nodeId(j.id)}["${body}"]`;
        }),
        '  end',
        `  subgraph pages["${label(`${path.posix.basename(PATHS.pages)}: a push to main`, 40)}"]`,
        ...pages.map((j) => `    pages_${nodeId(j.id)}["${label(j.name, 24)}"]`),
        ...pages.flatMap((j) =>
          j.needs.map((n) => `    pages_${nodeId(n)} --> pages_${nodeId(j.id)}`),
        ),
        '  end',
        `  finish["${lines(['majordomus finish', '--outcome completed:', ...finish.map(id)])}"]`,
        '  change --> hooks',
        '  hooks --> ci',
        '  ci --> pages',
        '  pages --> finish',
      ]);
      const where = (g) =>
        [finish.includes(g) ? '`majordomus finish`' : `CI job \`${g.job}\``, ...hooked(g)].join(
          ', ',
        );
      const name = (g) =>
        script(g) && t.has(script(g)) ? `[\`${g.id}\`](${link(file, script(g))})` : code(g.id);
      const rows = gs.map((g) => [name(g), where(g), code(g.runs), g.summary]);
      return `${figure}\n\n${table(['Gate', 'Runs in', 'Command', 'What must hold'], rows)}`;
    },
  },

  plan: {
    reads: [PATHS.milestones, PATHS.issues],
    render(t, file) {
      const { milestones, issues } = plan(t);
      const count = (s) => issues.filter((i) => i.status === s).length;
      const next = issues.find((i) => i.status === 'ready');
      const summary = wrap(
        `${issues.length} issues over ${milestones.length} milestones: ${count('done')} done, ` +
          `${count('active')} active, ${count('ready')} ready, ${count('blocked')} blocked` +
          `${next ? `; the next ready issue is ${next.id}, ${next.title}` : ''}.`,
      );
      const rows = milestones.map((m) => [
        `[${m.id}](${link(file, m.file)})`,
        m.title,
        `\`${bar(m.done, m.issues.length)}\` ${m.done}/${m.issues.length}`,
        m.status,
      ]);
      const issueRows = issues.map((i) => [
        `[${i.id}](${link(file, i.file)})`,
        i.milestone,
        i.title,
        i.status,
        i.depends_on.join(', ') || 'none',
      ]);
      const figure = mermaid([
        'flowchart TB',
        ...milestones.flatMap((m) => [
          `  subgraph ${m.id}["${label(`${m.id} ${m.title}`, 40)}"]`,
          ...m.issues.map((i) => `    ${i.id}["${label(`${i.id} ${i.title}`, 28)}"]`),
          '  end',
        ]),
        ...issues.flatMap((i) => i.depends_on.map((d) => `  ${d} --> ${i.id}`)),
        ...STATUS_STYLE.map((s) => `  ${s}`),
        ...['done', 'active', 'ready', 'blocked']
          .map((s) => [s, issues.filter((i) => i.status === s).map((i) => i.id)])
          .filter(([, ids]) => ids.length)
          .map(([s, ids]) => `  class ${ids.join(',')} ${s}`),
      ]);
      return [
        summary,
        '',
        table(['Milestone', 'Outcome', 'Progress', 'Status'], rows),
        '',
        figure,
        '',
        '<details><summary>Every issue, its status and what it waits for</summary>',
        '',
        table(['Issue', 'Milestone', 'Title', 'Status', 'Depends on'], issueRows),
        '',
        '</details>',
      ].join('\n');
    },
  },

  recipes: {
    reads: [PATHS.justfile],
    render(t) {
      return table(
        ['Recipe', 'What it does'],
        recipes(t).map((r) => [code(`just ${r.usage.trim()}`), r.doc]),
      );
    },
  },

  crates: {
    reads: [PATHS.workspace, 'crates'],
    render(t, file) {
      return table(
        ['Crate', 'What it is'],
        crates(t).map((c) => [`[\`${c.name}\`](${link(file, c.dir)})`, c.description]),
      );
    },
  },

  adrs: {
    reads: [PATHS.adrs],
    render(t, file) {
      return table(
        ['ADR', 'Decision', 'Status', 'Date'],
        adrs(t).map((a) => [`[${a.number}](${link(file, a.file)})`, a.title, a.status, a.date]),
      );
    },
  },

  features: {
    reads: [PATHS.features],
    render(t, file) {
      return table(
        ['Feature', 'Status', 'What it does for a person'],
        features(t).map((f) => [`[${f.short_title}](${link(file, f.file)})`, f.status, f.headline]),
      );
    },
  },
};

/** The sets a hand-written table may be held to: `<!-- derived:names <set> -->` above it. */
export const NAMES = {
  'mcp-tools': { reads: [PATHS.mcp], of: mcpTools },
  'webmcp-tools': { reads: [PATHS.webmcp], of: webmcpTools },
  'api-files': { reads: [PATHS.openapi], of: apiFiles },
};

/** Every path a region or a names check reads. */
export function sources() {
  return [...new Set([...Object.values(REGIONS), ...Object.values(NAMES)].flatMap((r) => r.reads))]
    .concat('scripts/readme.mjs')
    .sort();
}

// --- the regions of one file --------------------------------------------------------------------

/** One Markdown file with every region rendered: `{ text, stale, errors }`. */
export function render(t, file) {
  const lines = t.read(file).split('\n');
  const out = [];
  const stale = [];
  const errors = [];
  for (let i = 0; i < lines.length; i++) {
    out.push(lines[i]);
    const names = NAMES_MARK.exec(lines[i]);
    if (names) errors.push(...checkNames(t, file, lines, i, names[1]));
    const begin = BEGIN.exec(lines[i]);
    if (!begin) continue;
    const name = begin[1];
    const end = lines.findIndex((l, j) => j > i && END.test(l));
    if (end < 0 || END.exec(lines[end])[1] !== name) {
      errors.push(`${file}:${i + 1}: the region ${name} has no end marker of its own`);
      continue;
    }
    if (!REGIONS[name]) {
      errors.push(
        `${file}:${i + 1}: no region is called ${name} (${Object.keys(REGIONS).join(', ')})`,
      );
      continue;
    }
    const body = [
      `<!-- Derived by scripts/readme.mjs from ${REGIONS[name].reads.join(', ')}; ` +
        'edit the data, then run `just readme`. -->',
      REGIONS[name].render(t, file),
    ];
    if (lines.slice(i + 1, end).join('\n') !== body.join('\n'))
      stale.push(`${file}:${i + 1}: ${name}`);
    out.push(...body, lines[end]);
    i = end;
  }
  return { text: out.join('\n'), stale, errors };
}

function checkNames(t, file, lines, at, set) {
  if (!NAMES[set]) return [`${file}:${at + 1}: no set of names is called ${set}`];
  const rows = [];
  for (let j = at + 1; j < lines.length && lines[j].startsWith('|'); j++) rows.push(lines[j]);
  const named = rows
    .slice(2)
    .map((r) => /^\| *`([^`]+)`/.exec(r)?.[1])
    .filter(Boolean);
  const want = NAMES[set].of(t);
  const missing = want.filter((n) => !named.includes(n));
  const extra = named.filter((n) => !want.includes(n));
  return [
    ...missing.map((n) => `${file}:${at + 1}: the ${set} table does not name ${n}`),
    ...extra.map((n) => `${file}:${at + 1}: the ${set} table names ${n}, which is not one`),
    ...(rows.length < 3 ? [`${file}:${at + 1}: no table with rows follows the ${set} mark`] : []),
  ];
}

/** Every Markdown file that holds a region or a names mark, rendered. */
export function renderAll(t) {
  return t.files
    .filter((f) => f.endsWith('.md') && t.read(f).includes('<!-- derived:'))
    .map((file) => ({ file, ...render(t, file) }));
}

// --- the command line ---------------------------------------------------------------------------

/** Check (write = false) or rewrite the tree at `root`; returns the exit code. */
export function run(root, { write, log }) {
  let results;
  try {
    results = renderAll(tree(root));
  } catch (e) {
    log(e.message);
    return 1;
  }
  const errors = results.flatMap((r) => r.errors);
  const stale = results.flatMap((r) => r.stale);
  errors.forEach((e) => log(`ERROR ${e}`));
  if (errors.length) return 1;
  if (write) {
    for (const r of results.filter((x) => x.stale.length)) {
      fs.writeFileSync(path.join(root, r.file), r.text);
      log(`readme: rewrote ${r.stale.join(', ')}`);
    }
    log(`readme: ${results.length} file(s) with derived regions, ${stale.length} rewritten`);
    return 0;
  }
  stale.forEach((s) => log(`STALE ${s} (run \`just readme\`)`));
  if (stale.length) return 1;
  log(`readme: every derived region of ${results.length} file(s) is current`);
  return 0;
}

/** The pre-commit hook: `staged` is git's list of staged paths. */
export function hook(root, staged, log) {
  const reads = sources();
  const relevant = staged
    .split('\n')
    .filter(Boolean)
    .filter((f) => f.endsWith('.md') || reads.some((s) => f === s || f.startsWith(`${s}/`)));
  if (!relevant.length) {
    log('readme: nothing staged that a derived region reads');
    return 0;
  }
  if (run(root, { write: false, log }) === 0) return 0;
  run(root, { write: true, log });
  log('readme: the derived regions above were stale and are rewritten; review and stage them');
  return 1;
}

function copyTree(from, to) {
  for (const f of tree(from).files) {
    fs.mkdirSync(path.dirname(path.join(to, f)), { recursive: true });
    fs.copyFileSync(path.join(from, f), path.join(to, f));
  }
}

/** Plant each defect in a temporary copy of `root` and see it refused; returns the exit code. */
export function selfTest(root, log) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'sig-readme-test-'));
  const quiet = [];
  const check = () => run(tmp, { write: false, log: (l) => quiet.push(l) });
  const edit = (f, fn) =>
    fs.writeFileSync(path.join(tmp, f), fn(fs.readFileSync(path.join(tmp, f), 'utf8')));
  const stale = () =>
    edit('README.md', (s) =>
      s.replace(/(<!-- derived:begin [a-z-]+ -->\n<!--[^\n]*\n)/, '$1planted\n'),
    );
  // A stale region is what `just readme` repairs: rewritten, the tree passes the check again.
  const healed = () => Math.max(run(tmp, { write: true, log: (l) => quiet.push(l) }), check());
  const cases = [
    ['the tree as it is passes', 0, () => {}],
    ['a hand edit inside a region is refused', 1, stale],
    ['rewriting a stale region makes the tree current', 0, stale, healed],
    [
      'an unknown region is refused',
      1,
      () =>
        edit(
          'README.md',
          (s) => `${s}\n<!-- derived:begin planted -->\n<!-- derived:end planted -->\n`,
        ),
    ],
    [
      'a region without its end is refused',
      1,
      () => edit('README.md', (s) => `${s}\n<!-- derived:begin plan -->\n`),
    ],
    [
      'a new plan issue not yet derived is refused',
      1,
      () => {
        const issue = fs
          .readdirSync(path.join(tmp, PATHS.issues))
          .filter((f) => f.endsWith('.yaml'))[0];
        const text = fs.readFileSync(path.join(tmp, PATHS.issues, issue), 'utf8');
        fs.writeFileSync(
          path.join(tmp, PATHS.issues, 'I999.yaml'),
          text.replace(/^id: .*$/m, 'id: "I999"').replace(/^(started_at|completed_at):.*$/gm, ''),
        );
      },
    ],
    [
      'a table that misses an MCP tool is refused',
      1,
      () =>
        edit('README.md', (s) =>
          s.replace(/(<!-- derived:names mcp-tools -->\n(?:\|[^\n]*\n){2})\|[^\n]*\n/, '$1'),
        ),
    ],
  ];
  let failures = 0;
  try {
    for (const [name, want, plant, judge = check] of cases) {
      fs.rmSync(tmp, { recursive: true, force: true });
      copyTree(root, tmp);
      plant();
      const got = judge();
      const ok = got === want;
      log(`${ok ? 'ok  ' : 'FAIL'} ${name} (exit ${got})`);
      if (!ok) failures++;
    }
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
  log(
    failures
      ? `readme --self-test: ${failures} case(s) failed`
      : 'readme --self-test: every case holds',
  );
  return failures ? 1 : 0;
}

/** The command line; returns the exit code. */
export function main(argv, { log = console.log, stdin = () => fs.readFileSync(0, 'utf8') } = {}) {
  const at = argv.indexOf('--root');
  const root = at >= 0 ? path.resolve(argv[at + 1]) : HERE;
  const args = at >= 0 ? argv.filter((_, i) => i !== at && i !== at + 1) : argv;
  const mode = args.length === 1 ? args[0] : args.length ? 'usage' : 'write';
  switch (mode) {
    case 'write':
      return run(root, { write: true, log });
    case '--check':
      return run(root, { write: false, log });
    case '--hook':
      return hook(root, stdin(), log);
    case '--self-test':
      return selfTest(root, log);
    case '--sources':
      sources().forEach((s) => log(s));
      return 0;
    default:
      log(
        'usage: node scripts/readme.mjs [--check | --hook | --self-test | --sources] [--root DIR]',
      );
      return 2;
  }
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = main(process.argv.slice(2));
}
