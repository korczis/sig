// The SIG site, rendered at build time from the data the build already derived:
//   node scripts/page.mjs <site dir> <commit> [--root DIR]
// It reads <site dir>/api/{features,projects,webmcp,mcp,openapi,knowledge}.json, the intents of
// share/intents and the front matter of the records' files under --root (the repository), and
// writes every page scripts/routes.mjs derives: the landing (site/landing.html), a catalogue per
// kind and a page per entity, each inside the one shell site/layout.html (the Pro marketing
// navbar and footer) with its head from scripts/seo.mjs, plus 404.html, og/<name>.png for every
// page (scripts/og.mjs), sitemap.xml, robots.txt, llms.txt, api/search.json and api/ci.json (the
// CI model of scripts/ci.mjs: gates, project rules, workflows and jobs), all from the same
// routes. Static markup carries every fact; site/src/*.js only adds behaviour. Every value is
// escaped, and a link is kept only when it is https. A placeholder a template names and this file
// does not fill, or the reverse, is refused. Node only, no dependency.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import {
  C,
  HEADING_LINK,
  STATE_TONE,
  badge,
  cataloguePage,
  el,
  entityPage,
  footerLinks,
  icon,
  navLinks,
  notFoundPage,
  rich,
} from './components.mjs';
import { esc, inline } from './markdown.mjs';
import { readCi } from './ci.mjs';
import { writeCards } from './og.mjs';
import {
  KINDS,
  SITE,
  SOURCE,
  ciIndex,
  fileOf,
  mentions,
  relative,
  robots,
  searchIndex,
  site,
  sitemap,
} from './routes.mjs';
import { head } from './seo.mjs';
import { frontMatter, parse } from './yaml.mjs';

const HERE = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

function refuse(reason) {
  throw new Error(`page: ${reason}`);
}

/** An https address, or a refusal: no other scheme reaches the page. */
export function https(url) {
  if (!/^https:\/\/[^\s"'<>]+$/.test(url ?? '')) refuse(`'${url}' is not an https address`);
  return url;
}

/** An https address for an href, escaped. */
export const href = (url) => esc(https(url));

const lower = (...parts) => parts.flat().join(' ').toLowerCase();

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

/** The questions of the landing, answered from what the records say; JSON-LD reads them too. */
export function faq(d) {
  const tools = d.webmcp.tools.map((t) => `\`${t.name}\``);
  const served = d.mcp.tools.map((t) => `\`${t.name}\``);
  return [
    {
      q: 'Who does SIG answer, and from what?',
      a:
        "SIG answers the people who ask about its owner and the owner's projects: visitors, " +
        "enquiries and calls. It answers from what the owner's repositories document about " +
        'themselves in their Majordomus `.ai` layers, and cites the file of every fact.',
    },
    {
      q: 'Does my question leave this page?',
      a:
        "No. Ask SIG ranks this repository's public records in your browser with " +
        "`sig_core.wasm`, SIG's own Rust core compiled to WebAssembly. No server and no language " +
        'model take part.',
    },
    {
      q: 'Does SIG send replies on its own?',
      a:
        'No. SIG drafts; the owner sends. A draft is written with `approved: false`, and ' +
        "sending is the owner's step, recorded with `sig record`.",
    },
    {
      q: 'What stays private?',
      a:
        "Everything but this repository's public layer. Identity, client domains, channels, " +
        "templates, the ledger and the evidence live under the owner's private SIG home, never " +
        "in the repository, and a client's records reach only that client.",
    },
    {
      q: 'Can my AI agent use SIG?',
      a:
        `Yes. Every page registers ${tools.length} read-only WebMCP tools (${tools.join(', ')}) ` +
        'with the agent of a browser that supports WebMCP, and the same tools are on ' +
        "`window.sigTools` in every browser. On the owner's machine, `sig mcp` serves " +
        `${served.length} tools over stdio (${served.join(', ')}), listed in \`api/mcp.json\`.`,
    },
    {
      q: 'How do I know which build I am reading?',
      a:
        'Every page names the commit it was built from in its footer, in `revision.txt` and in ' +
        '`api/health.json`, and a real browser checks production at that commit after every ' +
        'deploy.',
    },
  ];
}

const plain = (text) => text.replaceAll('`', '');

function faqItems(questions) {
  return questions
    .map((q, i) => {
      const open = i === 0;
      const chevron = icon('m5 15 7-7 7 7', `h-5 w-5 shrink-0 ${open ? '' : 'rotate-180'}`).replace(
        '<svg ',
        '<svg data-accordion-icon ',
      );
      const button = el(
        'button',
        {
          type: 'button',
          class:
            'flex min-h-11 w-full items-center justify-between gap-3 border-b border-default ' +
            'p-5 text-start text-base font-medium text-body hover:bg-neutral-secondary-medium ' +
            'hover:text-heading',
          'data-accordion-target': `#faq-body-${i}`,
          'aria-expanded': String(open),
          'aria-controls': `faq-body-${i}`,
        },
        el('span', {}, esc(q.q)) + chevron,
      );
      return (
        el('h3', { id: `faq-heading-${i}` }, button) +
        el(
          'div',
          {
            id: `faq-body-${i}`,
            class: open ? '' : 'hidden',
            'aria-labelledby': `faq-heading-${i}`,
          },
          el(
            'div',
            { class: 'border-b border-default p-5' },
            el('p', { class: C.body }, inline(q.a)),
          ),
        )
      );
    })
    .join('\n      ');
}

function featureCard(ctx, f, columns) {
  const id = `feature-${f.id}`;
  const cells = columns.map((c) => {
    const cell = f.cells[c];
    // Only a gap carries its note on the card: the heatmap's tooltip and the feature's page give
    // the evidence, which would weigh on the landing's first load (e2e/tests/landing.spec.ts).
    const note = cell.state === 'gap' ? cellNote(cell) : undefined;
    return el('li', {}, badge(`${c}: ${cell.state}`, STATE_TONE[cell.state], note));
  });
  const tags = f.tags.map((t) => el('span', { class: C.muted }, esc(`#${t}`)));
  const has = (key) => ctx.site.entities.has(key);
  const article = [
    el(
      'div',
      { class: 'mb-3 flex flex-wrap items-center gap-2' },
      [badge(f.status, 'brand'), ...tags].join(' '),
    ),
    el(
      'h3',
      { id: `${id}-title`, class: C.h3 },
      el('a', { class: HEADING_LINK, href: ctx.link(`feature:${f.id}`) }, esc(f.short_title)),
    ),
    // A decision, issue or rule its headline names links to its page.
    el('p', { class: `mb-4 ${C.body}` }, rich(mentions(f.headline, has), ctx)),
    el(
      'ul',
      {
        class: 'mt-auto flex flex-wrap gap-1.5',
        'aria-label': `${f.short_title} on every surface`,
      },
      cells.join(''),
    ),
    // Its record is linked from its page ("Read the source"), not from the landing's card.
  ];
  const item = {
    id,
    class: 'scroll-mt-24 rounded-base target:ring-4 target:ring-brand-medium',
    // The filter reads the card's own text too (site/src/app.js): only what it does not show.
    'data-text': lower(f.id, f.title, f.summary),
    'data-tags': featureTags(f, columns).join(' '),
  };
  const body = el(
    'article',
    { class: `${C.card} flex h-full flex-col`, 'aria-labelledby': `${id}-title` },
    article.join(''),
  );
  return `\n      ${el('li', item, body)}`;
}

function projectCard(ctx, p) {
  const badges = [
    p.supervised ? badge('Majordomus', 'brand') : '',
    p.pages ? badge('Pages', 'success') : '',
    p.language ? badge(p.language, 'gray') : '',
  ].join('');
  const topics = p.topics.map((t) => `#${t}`).join(' ');
  const link = (url, what, text) =>
    el(
      'a',
      {
        class: `inline-flex min-h-11 min-w-11 items-center ${C.link}`,
        href: https(url),
        'aria-label': `${p.name} ${what}`,
      },
      text,
    );
  const links = [
    link(p.url, 'repository', 'Repository'),
    p.pages ? link(p.pages, 'site', 'Site') : '',
  ];
  const article = [
    el('div', { class: 'mb-3 flex min-h-6 flex-wrap items-center gap-2' }, badges),
    el(
      'h3',
      { id: `project-${p.name}`, class: `${C.h3} break-words` },
      el('a', { class: HEADING_LINK, href: ctx.link(`project:${p.name}`) }, esc(p.name)),
    ),
    el('p', { class: `mb-4 ${C.body}` }, esc(p.description || 'No description on GitHub.')),
    topics ? el('p', { class: `mb-4 ${C.muted}` }, esc(topics)) : '',
    el('div', { class: 'mt-auto flex flex-wrap gap-x-6' }, links.join('')),
  ];
  // A project card shows every word the filter matches (site/src/app.js reads its text).
  const item = {
    'data-tags': [p.supervised ? 'supervised' : '', p.pages ? 'pages' : ''].join(' ').trim(),
  };
  const body = el(
    'article',
    { class: `${C.card} flex h-full flex-col`, 'aria-labelledby': `project-${p.name}` },
    article.join(''),
  );
  return `\n      ${el('li', item, body)}`;
}

const option = (value, label) => el('option', { value }, esc(label));

const code = (text) => el('code', { class: 'font-mono text-heading' }, esc(text));

/** Words for a list: `a`, `a and b`, `a, b and c`. */
export function words(items) {
  return items.length < 2 ? items.join('') : `${items.slice(0, -1).join(', ')} and ${items.at(-1)}`;
}

/** A row of the MCP view: the tool, what it does and its arguments, the required ones marked. */
function mcpRow(t) {
  const args = t.arguments.map((a) => (t.required.includes(a) ? `${a} (required)` : a));
  const cells = [
    el(
      'th',
      { scope: 'row', class: 'px-4 py-3 text-start font-mono font-medium text-heading' },
      esc(t.name),
    ),
    el(
      'td',
      { class: 'px-4 py-3' },
      el('span', { class: 'block font-medium text-heading' }, esc(t.title)) +
        el('span', { class: 'block text-sm' }, inline(t.description)),
    ),
    el('td', { class: 'px-4 py-3 font-mono' }, esc(args.length ? args.join(', ') : 'none')),
  ];
  const row = el(
    'tr',
    { class: 'border-b border-default last:border-0', 'data-mcp-tool': t.name },
    cells.join(''),
  );
  return `\n              ${row}`;
}

function toolRow(t) {
  const args = Object.keys(t.inputSchema.properties ?? {});
  const cells = [
    el(
      'th',
      { scope: 'row', class: 'px-4 py-3 text-start font-mono font-medium text-heading' },
      esc(t.name),
    ),
    el('td', { class: 'px-4 py-3' }, esc(t.title)),
    el('td', { class: 'px-4 py-3 font-mono' }, esc(args.length ? args.join(', ') : 'none')),
  ];
  const row = el('tr', { class: 'border-b border-default last:border-0' }, cells.join(''));
  return `\n              ${row}`;
}

function apiRow(file, op) {
  const cells = [
    el(
      'th',
      { scope: 'row', class: 'px-4 py-3 text-start font-mono font-medium' },
      el('a', { class: `inline-flex min-h-11 items-center ${C.link}`, href: file }, esc(file)),
    ),
    el('td', { class: 'px-4 py-3' }, esc(op.summary)),
  ];
  const row = el('tr', { class: 'border-b border-default last:border-0' }, cells.join(''));
  return `\n              ${row}`;
}

function kindCard(ctx, k) {
  return `\n      ${el(
    'li',
    {},
    el(
      'a',
      {
        class:
          `${C.card} group flex h-full flex-col gap-3 hover:border-brand focus:outline-none ` +
          'focus-visible:ring-4 focus-visible:ring-brand-medium',
        href: ctx.link(`${k.dir}/`),
      },
      [
        el(
          'span',
          {
            class:
              'flex h-12 w-12 items-center justify-center rounded-base bg-brand-softer ' +
              'text-fg-brand',
          },
          icon(k.icon),
        ),
        el(
          'span',
          { class: 'flex items-baseline justify-between gap-3' },
          el(
            'span',
            { class: 'text-xl font-bold text-heading group-hover:text-fg-brand' },
            esc(k.plural),
          ) +
            el(
              'span',
              { class: 'text-2xl font-extrabold text-heading' },
              String(ctx.counts[k.kind]),
            ),
        ),
        el('span', { class: C.body }, esc(k.lead)),
      ].join(''),
    ),
  )}`;
}

function surfaceBar(column, ok, total) {
  const pct = Math.round((ok / total) * 100);
  return `\n          ${el(
    'li',
    {},
    [
      el(
        'div',
        { class: 'mb-1 flex justify-between text-base' },
        el('span', { class: 'font-medium text-heading' }, esc(column)) +
          el('span', { class: 'text-body' }, `${ok} of ${total}`),
      ),
      el(
        'div',
        { class: 'h-2.5 w-full rounded-full bg-neutral-tertiary-medium', role: 'presentation' },
        el('div', { class: 'h-2.5 rounded-full bg-brand', style: `width: ${pct}%` }),
      ),
    ].join(''),
  )}`;
}

/**
 * How the related projects reached a build that GitHub refused (api/projects.json `fallback`):
 * nothing when this build read them itself.
 */
export function projectsCarried(fallback) {
  if (!fallback) return '';
  const link = 'font-medium text-fg-brand underline-offset-2 hover:underline';
  return (
    ` (carried on ${esc(fallback.at.slice(0, 10))} from ` +
    `<a class="${link}" href="${href(fallback.from)}">the deployed page</a>, ` +
    'because the GitHub API refused that build)'
  );
}

const read = (dir, file) => JSON.parse(fs.readFileSync(path.join(dir, 'api', file), 'utf8'));

/** The data of the site: every file the build derived, the intents and the records' fronts. */
export function data(siteDir, root = HERE) {
  const d = {
    features: read(siteDir, 'features.json'),
    projects: read(siteDir, 'projects.json'),
    webmcp: read(siteDir, 'webmcp.json'),
    mcp: read(siteDir, 'mcp.json'),
    openapi: read(siteDir, 'openapi.json'),
    knowledge: read(siteDir, 'knowledge.json'),
  };
  const dir = path.join(root, 'share', 'intents');
  d.intents = fs
    .readdirSync(dir)
    .filter((f) => f.endsWith('.yaml'))
    .sort()
    .map((f) => ({
      file: `share/intents/${f}`,
      data: parse(fs.readFileSync(path.join(dir, f), 'utf8'), `share/intents/${f}`),
    }));
  d.ci = readCi(root);
  d.fronts = {};
  const paths = [
    ...d.knowledge.records.map((r) => r.path),
    ...d.features.features.map((f) => f.path),
  ];
  for (const p of paths.filter((x) => x.endsWith('.md'))) {
    const file = path.join(root, p);
    if (fs.existsSync(file)) d.fronts[p] = frontMatter(fs.readFileSync(file, 'utf8'), p);
  }
  return d;
}

/** The context a page's components render with: its link function, resolver and counts. */
export function context(s, page, d) {
  const from = page.route;
  const counts = Object.fromEntries(KINDS.map((k) => [k.kind, 0]));
  for (const e of s.entities.values()) counts[e.kind]++;
  return {
    site: s,
    from,
    counts,
    hub: https(d.projects.hub),
    root: relative(from, '').replace(/^\.\/$/, ''),
    link: (to) => s.link(from, to),
    /** A Markdown link of the file `base`: its entity page, the file on GitHub, or nothing. */
    resolve(target, base) {
      if (target.startsWith('#') || /^https:\/\//.test(target)) return target;
      if (/^[a-z][a-z0-9+.-]*:/i.test(target)) return null;
      const [file, hash] = target.split('#');
      const repoPath = path.posix.normalize(path.posix.join(path.posix.dirname(base), file));
      if (repoPath.startsWith('..')) return null;
      const fragment = hash ? `#${hash}` : '';
      const e = s.pageOfSource(repoPath);
      return e
        ? s.link(from, e.key) + fragment
        : `${SOURCE}/blob/${s.commit}/${repoPath}${fragment}`;
    },
  };
}

/** The value of every placeholder of the landing. */
export function landingValues(d, s, ctx) {
  const { columns } = d.features;
  const files = Object.keys(d.openapi.paths).map((p) => [p.slice(1), d.openapi.paths[p].get]);
  const total = d.features.features.length;
  const holds = (c) => d.features.features.filter((f) => f.cells[c].state === 'ok').length;
  return {
    commit_short: s.commit.slice(0, 7),
    record_count: String(d.knowledge.records.length),
    feature_count: String(total),
    page_count: String(s.pages.length - 1),
    surface_count: String(columns.length),
    gap_count: String(d.features.gaps),
    surface_bars: columns.map((c) => surfaceBar(c, holds(c), total)).join(''),
    // The heatmap's own height (landing.js draws 32 px a row and 110 px of axes), so the box keeps
    // its place before ECharts loads.
    matrix_height: String(Math.max(total, 1) * 32 + 110),
    features: d.features.features.map((f) => featureCard(ctx, f, columns)).join(''),
    feature_options: [
      option('', 'Every feature'),
      option('gap', 'With a gap'),
      option('complete', 'Present on every surface'),
      ...columns.map((c) => option(`gap-${c}`, `A gap on ${c}`)),
    ].join(''),
    features_page: ctx.link('features/'),
    decisions_page: ctx.link('decisions/'),
    kinds: KINDS.map((k) => kindCard(ctx, k)).join(''),
    projects: d.projects.projects.map((p) => projectCard(ctx, p)).join(''),
    projects_fetched: esc(d.projects.fetched_at.slice(0, 10)),
    projects_carried: projectsCarried(d.projects.fallback),
    projects_source: href(d.projects.source),
    hub: href(d.projects.hub),
    tool_count: String(d.webmcp.tools.length),
    tools: d.webmcp.tools.map(toolRow).join(''),
    webmcp_api: href(d.webmcp.api),
    mcp_count: String(d.mcp.tools.length),
    mcp_list: words(d.mcp.tools.map((t) => code(t.name))),
    mcp_tools: d.mcp.tools.map(mcpRow).join(''),
    mcp_source: href(d.mcp.source),
    api_count: String(files.length),
    api_files: files.map(([file, op]) => apiRow(file, op)).join(''),
    faq: faqItems(faq(d)),
  };
}

/** The template with every placeholder filled; one left over or unknown is refused. */
export function fill(template, vals, name = 'template') {
  const named = new Set([...template.matchAll(/\{\{([a-z_]+)\}\}/g)].map((m) => m[1]));
  for (const n of named) if (!(n in vals)) refuse(`${name} names {{${n}}}, unknown`);
  for (const n of Object.keys(vals)) if (!named.has(n)) refuse(`${name}: {{${n}}} is never used`);
  // One pass: a value that itself holds `{{...}}` (a record quoting a template) is left as it is.
  return template.replace(/\{\{([a-z_]+)\}\}/g, (_, n) => vals[n]);
}

// The 404 page is served at any address GitHub Pages does not know, at any depth: its relative
// addresses resolve against the site's root, which this sets before anything loads.
const BASE =
  "<script>(function () { var b = document.createElement('base'); " +
  "b.href = location.pathname.indexOf('/sig/') === 0 ? '/sig/' : '/'; " +
  'document.head.appendChild(b); })();</script>';

/** The HTML of one page. */
export function render(page, s, d, templates) {
  const ctx = context(s, page, d);
  let main;
  let scripts = '';
  if (page.kind === 'landing') {
    main = fill(templates.landing, landingValues(d, s, ctx), 'site/landing.html');
    scripts = [
      `<script type="module" src="${ctx.root}assets/ask.js"></script>`,
      `<script type="module" src="${ctx.root}assets/landing.js"></script>`,
    ].join('\n    ');
  } else if (page.kind === 'catalogue') main = cataloguePage(ctx, page);
  else if (page.kind === 'notfound') main = notFoundPage(ctx);
  else main = entityPage(ctx, page);
  const questions = page.kind === 'landing' ? faq(d).map((q) => ({ q: q.q, a: plain(q.a) })) : [];
  return fill(
    templates.layout,
    {
      base: page.kind === 'notfound' ? BASE : '',
      head: head(page, s, questions),
      commit: s.commit,
      commit_short: s.commit.slice(0, 7),
      root: ctx.root,
      home: ctx.link(''),
      nav: navLinks(ctx, page),
      main,
      footer: footerLinks(ctx),
      scripts,
    },
    'site/layout.html',
  );
}

/** llms.txt: what SIG is, its API, its tools and every page, for a language model. */
export function llms(d, s) {
  const lines = [
    '# SIG',
    '',
    `> ${s.landing.description}`,
    '',
    `The site ${SITE} is built from commit ${s.commit} of ${SOURCE}. It is static: everything`,
    'below is a file of the site or runs in the browser, with no server of its own.',
    '',
    '## Static API',
    '',
    ...Object.entries(d.openapi.paths).map(
      ([p, item]) => `- [${p.slice(1)}](${SITE}${p.slice(1)}): ${item.get.summary}`,
    ),
    '',
    '## WebMCP tools',
    '',
    "Every page registers these tools with the browser's agent through document.modelContext",
    `(WebMCP, ${d.webmcp.api}) and publishes them on window.sigTools; their schemas are`,
    `in ${SITE}api/webmcp.json.`,
    '',
    ...d.webmcp.tools.map((t) => {
      const args = Object.keys(t.inputSchema.properties ?? {});
      return `- ${t.name}(${args.join(', ')}): ${t.title}. ${t.description}`;
    }),
    '',
    `## MCP tools of ${d.mcp.server}`,
    '',
    `On the owner's machine, \`${d.mcp.server}\` serves these tools over ${d.mcp.transport} to an`,
    `MCP client, bounded by the audience the client declares; read from ${d.mcp.source}`,
    `and published in ${SITE}api/mcp.json.`,
    '',
    ...d.mcp.tools.map(
      (t) => `- ${t.name}(${t.arguments.join(', ')}): ${t.title}. ${t.description}`,
    ),
  ];
  for (const k of KINDS) {
    const members = s.pages.filter((p) => p.kind === k.kind);
    lines.push('', `## ${k.plural}`, '', k.lead, '');
    lines.push(...members.map((p) => `- [${p.title}](${SITE}${p.route}): ${p.description}`));
  }
  lines.push(
    '',
    '## Optional',
    '',
    `- [Sitemap](${SITE}sitemap.xml)`,
    `- [The owner's hub](${d.projects.hub})`,
    `- [Source](${SOURCE})`,
    '',
  );
  return lines.join('\n');
}

/** Builds every page and file of the site into `siteDir`; returns the site. */
export function build(siteDir, commit, root = HERE, renderer = 'rsvg-convert') {
  if (!/^[0-9a-f]{40}$/.test(commit)) refuse(`'${commit}' is not a 40-hex commit`);
  const d = data(siteDir, root);
  if (d.knowledge.commit !== commit) {
    refuse(`api/knowledge.json is from ${d.knowledge.commit}, not ${commit}`);
  }
  const s = site(d);
  const templates = {
    layout: fs.readFileSync(path.join(root, 'site', 'layout.html'), 'utf8'),
    landing: fs.readFileSync(path.join(root, 'site', 'landing.html'), 'utf8'),
  };
  for (const page of s.pages) {
    const file = path.join(siteDir, fileOf(page.route));
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, render(page, s, d, templates));
  }
  fs.mkdirSync(path.join(siteDir, 'og'), { recursive: true });
  writeCards(s.pages, commit, path.join(siteDir, 'og'), renderer);
  fs.writeFileSync(path.join(siteDir, 'sitemap.xml'), sitemap(s));
  fs.writeFileSync(path.join(siteDir, 'robots.txt'), robots());
  fs.writeFileSync(path.join(siteDir, 'llms.txt'), llms(d, s));
  const index = { schema: 'sig/search/v1', commit, pages: searchIndex(s) };
  fs.writeFileSync(path.join(siteDir, 'api', 'search.json'), `${JSON.stringify(index, null, 2)}\n`);
  const ci = `${JSON.stringify(ciIndex(s), null, 2)}\n`;
  fs.writeFileSync(path.join(siteDir, 'api', 'ci.json'), ci);
  return s;
}

/** The command line; returns the exit code. */
export function main(argv, err = process.stderr, renderer = undefined) {
  const at = argv.indexOf('--root');
  const root = at >= 0 ? argv[at + 1] : HERE;
  const args = at >= 0 ? argv.filter((_, i) => i !== at && i !== at + 1) : argv;
  if (args.length !== 2) {
    err.write('usage: node scripts/page.mjs <site dir> <commit> [--root DIR]\n');
    return 2;
  }
  try {
    const s = build(args[0], args[1], root, renderer);
    err.write(
      `page: ${s.pages.length} pages (${s.entities.size} entities), their cards, ` +
        'sitemap.xml, robots.txt, llms.txt, api/search.json and api/ci.json\n',
    );
    return 0;
  } catch (e) {
    err.write(`${e.message}\n`);
    return 1;
  }
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = main(process.argv.slice(2));
}
