// The SIG page and its llms.txt, rendered at build time from the data the build already derived:
//   node scripts/page.mjs <template.html> <site dir> <commit>
// It reads <site dir>/api/{features,projects,webmcp,openapi,knowledge}.json and writes
// <site dir>/index.html (every {{placeholder}} of the template filled, Flowbite Pro markup for the
// features grid, the project cards and the tool and API tables) and <site dir>/llms.txt (what SIG
// is, the API files, the WebMCP tools, the features and the related projects). Static markup
// carries every fact; site/src/landing.js only filters it and mounts the heatmap from the same
// api/features.json. Every value is escaped, and a link is kept only when it is https. A
// placeholder the template names and this file does not fill, or the reverse, is refused.
// Node only, no dependency.
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const SOURCE = 'https://github.com/korczis/sig';

function refuse(reason) {
  throw new Error(`page: ${reason}`);
}

/** Text for HTML, attribute-safe. */
export function esc(value) {
  return String(value ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

/** An https address, or a refusal: no other scheme reaches the page. */
export function https(url) {
  if (!/^https:\/\/[^\s"'<>]+$/.test(url ?? '')) refuse(`'${url}' is not an https address`);
  return url;
}

/** An https address for an href, escaped. */
export function href(url) {
  return esc(https(url));
}

/** An element: its tag, its attributes (escaped; an absent one left out) and its inner HTML. */
export function el(tag, attrs, inner = '') {
  const list = Object.entries(attrs)
    .filter(([, v]) => v !== undefined)
    .map(([k, v]) => ` ${k}="${esc(v)}"`)
    .join('');
  return `<${tag}${list}>${inner}</${tag}>`;
}

const lower = (...parts) => parts.flat().join(' ').toLowerCase();

// Flowbite Pro classes: the marketing card, its badges, headings, muted text and inline links.
const CARD =
  'flex h-full flex-col rounded-lg border border-gray-200 bg-white p-6 shadow-sm ' +
  'dark:border-gray-700 dark:bg-gray-800';
const BADGE = 'rounded-sm px-2.5 py-0.5 text-xs font-medium';
const TONE = {
  ok: 'bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-300',
  'n/a': 'bg-gray-100 text-gray-800 dark:bg-gray-700 dark:text-gray-300',
  gap: 'bg-red-100 text-red-800 dark:bg-red-900 dark:text-red-300',
  primary: 'bg-primary-100 text-primary-800 dark:bg-primary-900 dark:text-primary-300',
};
const H3 = 'mb-2 break-words text-xl font-bold tracking-tight text-gray-900 dark:text-white';
const LINK = 'font-medium text-primary-700 hover:underline dark:text-primary-300';
const MUTED = 'text-gray-600 dark:text-gray-300';
const TARGET =
  'scroll-mt-24 rounded-lg target:ring-4 target:ring-primary-300 dark:target:ring-primary-800';
const ROW = 'border-b border-gray-200 dark:border-gray-700';
const CELL = 'px-4 py-3';

/** What a cell of the matrix says, in words. */
export function cellNote(cell) {
  if (cell.state === 'ok') return `evidence: ${cell.evidence}`;
  if (cell.state === 'n/a') return `not applicable: ${cell.reason}`;
  return cell.issue ? `owed by ${cell.issue}` : 'owed, no issue yet';
}

/** The tags a feature filter matches: gap, gap-<surface> and complete. */
export function featureTags(f, columns) {
  const gaps = columns.filter((c) => f.cells[c].state === 'gap');
  return gaps.length ? ['gap', ...gaps.map((c) => `gap-${c}`)] : ['complete'];
}

function badge(tone, text, title = undefined) {
  return el('span', { class: `${BADGE} ${tone}`, title }, esc(text));
}

function featureCard(f, columns, commit) {
  const id = `feature-${f.id}`;
  const cells = columns.map((c) => {
    const cell = f.cells[c];
    return el('li', {}, badge(TONE[cell.state], `${c}: ${cell.state}`, cellNote(cell)));
  });
  const tags = f.tags.map((t) => el('span', { class: `text-xs ${MUTED}` }, esc(`#${t}`)));
  const record = `${SOURCE}/blob/${commit}/${f.path}`;
  const article = [
    el('div', { class: 'mb-3 flex flex-wrap items-center gap-2' }, [
      badge(TONE.primary, f.status),
      ...tags,
    ].join(' ')),
    el('h3', { id: `${id}-title`, class: H3 }, esc(f.short_title)),
    el('p', { class: `mb-4 ${MUTED}` }, esc(f.headline)),
    el('ul', {
      class: 'mt-auto mb-4 flex flex-wrap gap-1.5',
      'aria-label': `${f.short_title} on every surface`,
    }, cells.join('')),
    el('a', { class: `break-all text-sm ${LINK}`, href: https(record) }, esc(f.path)),
  ];
  const item = {
    id,
    class: TARGET,
    'data-text': lower(f.id, f.title, f.short_title, f.headline, f.summary, f.tags),
    'data-tags': featureTags(f, columns).join(' '),
  };
  const body = el('article', { class: CARD, 'aria-labelledby': `${id}-title` }, article.join(''));
  return `\n            ${el('li', item, body)}`;
}

function projectCard(p) {
  const badges = [
    p.supervised ? badge(TONE.primary, 'Majordomus') : '',
    p.pages ? badge(TONE.ok, 'Pages') : '',
    p.language ? badge(TONE['n/a'], p.language) : '',
  ].join('');
  const topics = p.topics.map((t) => `#${t}`).join(' ');
  const link = (url, what, text) =>
    el('a', { class: LINK, href: https(url), 'aria-label': `${p.name} ${what}` }, text);
  const links = [
    link(p.url, 'repository', 'Repository'),
    p.pages ? link(p.pages, 'site', 'Site') : '',
  ];
  const article = [
    el('div', { class: 'mb-3 flex min-h-6 flex-wrap items-center gap-2' }, badges),
    el('h3', { id: `project-${p.name}`, class: H3 }, esc(p.name)),
    el('p', { class: `mb-4 ${MUTED}` }, esc(p.description || 'No description on GitHub.')),
    topics ? el('p', { class: `mb-4 text-xs ${MUTED}` }, esc(topics)) : '',
    el('div', { class: 'mt-auto flex flex-wrap gap-4 text-sm' }, links.join('')),
  ];
  const item = {
    'data-text': lower(p.name, p.description, p.topics, p.language ?? ''),
    'data-tags': [p.supervised ? 'supervised' : '', p.pages ? 'pages' : ''].join(' ').trim(),
  };
  const labelled = { class: CARD, 'aria-labelledby': `project-${p.name}` };
  const body = el('article', labelled, article.join(''));
  return `\n            ${el('li', item, body)}`;
}

const option = (value, label) => el('option', { value }, esc(label));

function toolRow(t) {
  const args = Object.keys(t.inputSchema.properties ?? {});
  const name = el('th', {
    scope: 'row',
    class: `${CELL} font-mono font-medium text-gray-900 dark:text-white`,
  }, esc(t.name));
  const cells = [
    name,
    el('td', { class: CELL }, esc(t.title)),
    el('td', { class: `${CELL} font-mono` }, esc(args.length ? args.join(', ') : 'none')),
  ];
  return `\n                ${el('tr', { class: ROW }, cells.join(''))}`;
}

function apiRow(file, op) {
  const link = el('a', { class: LINK, href: file }, esc(file));
  const cells = [
    el('th', { scope: 'row', class: `${CELL} font-mono font-medium` }, link),
    el('td', { class: CELL }, esc(op.summary)),
  ];
  return `\n                ${el('tr', { class: ROW }, cells.join(''))}`;
}

const read = (dir, file) => JSON.parse(fs.readFileSync(path.join(dir, 'api', file), 'utf8'));

/** The data of the page: every file the build derived. */
export function data(site) {
  return {
    features: read(site, 'features.json'),
    projects: read(site, 'projects.json'),
    webmcp: read(site, 'webmcp.json'),
    openapi: read(site, 'openapi.json'),
    knowledge: read(site, 'knowledge.json'),
  };
}

/** The value of every placeholder of the template. */
export function values(d, commit) {
  const { columns } = d.features;
  const files = Object.keys(d.openapi.paths).map((p) => [p.slice(1), d.openapi.paths[p].get]);
  return {
    commit,
    commit_short: commit.slice(0, 7),
    record_count: String(d.knowledge.records.length),
    feature_count: String(d.features.features.length),
    surface_count: String(columns.length),
    gap_count: String(d.features.gaps),
    features: d.features.features.map((f) => featureCard(f, columns, commit)).join(''),
    feature_options: [
      option('', 'Every feature'),
      option('gap', 'With a gap'),
      option('complete', 'Present on every surface'),
      ...columns.map((c) => option(`gap-${c}`, `A gap on ${c}`)),
    ].join(''),
    project_count: String(d.projects.projects.length),
    projects: d.projects.projects.map(projectCard).join(''),
    projects_fetched: esc(d.projects.fetched_at.slice(0, 10)),
    projects_source: href(d.projects.source),
    hub: href(d.projects.hub),
    tool_count: String(d.webmcp.tools.length),
    tools: d.webmcp.tools.map(toolRow).join(''),
    webmcp_api: href(d.webmcp.api),
    api_count: String(files.length),
    api_files: files.map(([file, op]) => apiRow(file, op)).join(''),
  };
}

/** The template with every placeholder filled; one left over or unknown is refused. */
export function fill(template, vals) {
  const named = new Set([...template.matchAll(/\{\{([a-z_]+)\}\}/g)].map((m) => m[1]));
  for (const name of named) if (!(name in vals)) refuse(`the template names {{${name}}}, unknown`);
  for (const name of Object.keys(vals)) if (!named.has(name)) refuse(`{{${name}}} is never used`);
  const html = template.replace(/\{\{([a-z_]+)\}\}/g, (_, name) => vals[name]);
  if (html.includes('{{')) refuse('the page keeps a placeholder');
  return html;
}

/** llms.txt: what SIG is and where its data and tools are, for a language model. */
export function llms(d, template, commit) {
  const about = /<meta\s+name="description"\s+content="([^"]+)"/.exec(template);
  if (!about) refuse('the template has no meta description to describe SIG with');
  const base = `${d.openapi.servers[0].url}/`;
  const lines = [
    '# SIG',
    '',
    `> ${about[1].replace(/\s+/g, ' ').trim()}`,
    '',
    `The page ${base} is built from commit ${commit} of ${SOURCE}. It is static: everything below`,
    'is a file of the page or runs in the browser, with no server of its own.',
    '',
    '## Static API',
    '',
    ...Object.entries(d.openapi.paths).map(
      ([p, item]) => `- [${p.slice(1)}](${base}${p.slice(1)}): ${item.get.summary}`,
    ),
    '',
    '## WebMCP tools',
    '',
    `The page registers these tools with the browser's agent through document.modelContext`,
    `(WebMCP, ${d.webmcp.api}) and publishes them on window.sigTools; their schemas are`,
    `in ${base}api/webmcp.json.`,
    '',
    ...d.webmcp.tools.map((t) => {
      const args = Object.keys(t.inputSchema.properties ?? {});
      return `- ${t.name}(${args.join(', ')}): ${t.title}. ${t.description}`;
    }),
    '',
    '## Features',
    '',
    ...d.features.features.map(
      (f) => `- [${f.short_title}](${base}#feature-${f.id}): ${f.headline}`,
    ),
    '',
    '## Related projects',
    '',
    `The owner's public projects (${d.projects.source}, read ${d.projects.fetched_at}):`,
    '',
    ...d.projects.projects.map(
      (p) => `- [${p.name}](${p.pages ?? p.url})${p.description ? `: ${p.description}` : ''}`,
    ),
    '',
    '## Optional',
    '',
    `- [The owner's hub](${d.projects.hub})`,
    `- [Source](${SOURCE})`,
    '',
  ];
  return lines.join('\n');
}

/** The command line; returns the exit code. */
export function main(argv, err = process.stderr) {
  if (argv.length !== 3) {
    err.write('usage: node scripts/page.mjs <template.html> <site dir> <commit>\n');
    return 2;
  }
  const [templateFile, site, commit] = argv;
  try {
    if (!/^[0-9a-f]{40}$/.test(commit)) refuse(`'${commit}' is not a 40-hex commit`);
    const template = fs.readFileSync(templateFile, 'utf8');
    const d = data(site);
    fs.writeFileSync(path.join(site, 'index.html'), fill(template, values(d, commit)));
    fs.writeFileSync(path.join(site, 'llms.txt'), llms(d, template, commit));
    err.write(`page: index.html and llms.txt from ${d.features.features.length} features, `);
    err.write(`${d.projects.projects.length} projects and ${d.webmcp.tools.length} tools\n`);
    return 0;
  } catch (e) {
    err.write(`${e.message}\n`);
    return 1;
  }
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = main(process.argv.slice(2));
}
