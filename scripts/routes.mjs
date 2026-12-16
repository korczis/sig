// Every public entity of SIG gets one route, one page and one link, all derived here and nowhere
// else (rule project.every-entity-has-a-page, fleet.every-entity-has-a-page, issue I017). The
// build (scripts/page.mjs) gives this module the data it already derived: api/features.json,
// api/knowledge.json (this repository's public .ai layer at the commit), api/projects.json, the
// intents of share/intents, the front matter of the records' files and the CI model
// (scripts/ci.mjs: the gates of .ai/repo/ci/gates.yaml and the workflows of .github/workflows,
// each with its jobs; issues I032-I034). It yields the landing, a
// catalogue per kind, a page per entity, and for each page its route, breadcrumbs, previous and
// next, its sections as data-driven component specs (scripts/components.mjs renders them), its
// search entry and its schema.org type (scripts/seo.mjs). A record of the knowledge layer that is
// also a feature, a decision, a milestone, an issue or a project rule is that entity's page,
// never a second one.
//
// One link function, link(from, to), writes every internal address: `to` is an entity key
// (`issue:I017`), a route (`features/`, `` for the landing, with an optional #fragment) or an
// https URL, and an unknown key or route is refused, so a stale mention fails the build instead
// of reaching a reader. Routes are directories (`issues/I017/` is issues/I017/index.html) and every
// address is relative, so the same build serves https://korczis.github.io/sig/ and a local copy.
//
// Inline content inside a spec is never HTML: a string, or an array of
//   { text }  { key, text? }  { url, text }  { code }  { badge, tone }
// Only public records reach here (scripts/api.mjs refused any other domain); nothing private or
// any client's ever gets a route (rule project.sig-private-by-default).
import { anchor } from './markdown.mjs';
import { parse } from './yaml.mjs';

export const SITE = 'https://korczis.github.io/sig/';
export const SOURCE = 'https://github.com/korczis/sig';

/**
 * A label inside a sentence: each word in lower case but an acronym (two or more capitals and no
 * lower case letter: CI, MCP, API), so "CI gates" reads "22 CI gates", never "22 ci gates".
 */
export function inSentence(label) {
  return String(label).replace(/\S+/g, (word) =>
    /^[A-Z][A-Z0-9]+$/.test(word.replace(/[^A-Za-z0-9]/g, '')) ? word : word.toLowerCase(),
  );
}

// The kinds, in the order the navigation and the catalogues list them. `dir` is the route of the
// catalogue, `schema` the schema.org type of an entity page, `icon` the path of its 24x24 icon.
export const KINDS = [
  {
    kind: 'feature',
    dir: 'features',
    label: 'Feature',
    plural: 'Features',
    schema: 'TechArticle',
    lead:
      'What SIG does, each judged on every surface: tested, documented, enforced, on the ' +
      'page, deployed, and served by an API and an MCP tool.',
    icon:
      'M9 12l2 2 4-4m5.618-4.016A11.955 11.955 0 0112 2.944a11.955 11.955 0 01-8.618 ' +
      '3.04A12.02 12.02 0 003 9c0 5.591 3.824 10.29 9 11.622 5.176-1.332 9-6.03 9-11.622 ' +
      '0-1.042-.133-2.052-.382-3.016z',
  },
  {
    kind: 'intent',
    dir: 'intents',
    label: 'Intent',
    plural: 'Intents',
    schema: 'HowTo',
    lead:
      'A kind of request as data: what it may read, what it produces, and its steps, which ' +
      'AlgoGlyph orders and SIG verifies before it runs them.',
    icon: 'M13 10V3L4 14h7v7l9-11h-7z',
  },
  {
    kind: 'adr',
    dir: 'decisions',
    label: 'Decision',
    plural: 'Decisions',
    schema: 'TechArticle',
    lead:
      'The architecture decision records: why SIG is what it is, each with its context and ' +
      'its consequences.',
    icon:
      'M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 ' +
      '2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2m-6 9l2 2 4-4',
  },
  {
    kind: 'milestone',
    dir: 'milestones',
    label: 'Milestone',
    plural: 'Milestones',
    schema: 'CreativeWork',
    lead:
      'The plan in outcomes: each milestone is the problem it solves, the outcome it owes ' +
      'and the issues that deliver it.',
    icon: 'M3 21v-4m0 0V5a2 2 0 012-2h6.5l1 1H21l-3 6 3 6h-8.5l-1-1H5a2 2 0 00-2 2zm9-13.5V9',
  },
  {
    kind: 'issue',
    dir: 'issues',
    label: 'Issue',
    plural: 'Issues',
    schema: 'CreativeWork',
    lead:
      'The plan in work: each issue is an objective with its scope, its dependencies and ' +
      'the acceptance criteria that close it.',
    icon:
      'M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 ' +
      '2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2',
  },
  {
    kind: 'rule',
    dir: 'rules',
    label: 'Rule',
    plural: 'Rules',
    schema: 'TechArticle',
    lead:
      'The rules this repository writes for itself: what each requires, how severe a breach ' +
      'is, what it depends on, and the gates that enforce it.',
    icon: 'M12 4v16m-7 0h14M5 8h14M7 8l-3 7h6L7 8zm10 0-3 7h6l-3-7z',
  },
  {
    kind: 'gate',
    dir: 'gates',
    label: 'Gate',
    plural: 'CI gates',
    schema: 'TechArticle',
    lead:
      'The checks a change must pass: what each refuses, the command that runs it, the job ' +
      'that runs it and the rules it enforces, read from .ai/repo/ci/gates.yaml.',
    icon: 'M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z',
  },
  {
    kind: 'workflow',
    dir: 'workflows',
    label: 'Workflow',
    plural: 'CI workflows',
    schema: 'TechArticle',
    lead:
      'The GitHub Actions workflows that test, build, deploy and verify SIG: what starts each ' +
      'one and its jobs in the order they run.',
    icon: 'M5 5h4v4H5zm10 0h4v4h-4zm-5 10h4v4h-4zM9 7h6M7 9v4h10V9m-5 4v2',
  },
  {
    kind: 'job',
    dir: 'jobs',
    label: 'Job',
    plural: 'CI jobs',
    schema: 'TechArticle',
    lead:
      'Every job of every workflow: what it needs, where runs-on routes it (the self-hosted ' +
      'runner or GitHub-hosted), its timeout, its steps and the gates it runs.',
    icon: 'M6 4l14 8-14 8V4z',
  },
  {
    kind: 'record',
    dir: 'records',
    label: 'Record',
    plural: 'Knowledge records',
    schema: 'TechArticle',
    lead:
      'The rest of the public knowledge layer that Ask SIG answers from: context documents, ' +
      'rules, workflows and notes, each rendered from its file at the commit.',
    icon:
      'M12 6.253v13m0-13C10.832 5.477 9.246 5 7.5 5S4.168 5.477 3 6.253v13C4.168 18.477 ' +
      '5.754 18 7.5 18s3.332.477 4.5 1.253m0-13C13.168 5.477 14.754 5 16.5 5c1.747 0 3.332.477 ' +
      '4.5 1.253v13C19.832 18.477 18.247 18 16.5 18c-1.746 0-3.332.477-4.5 1.253',
  },
  {
    kind: 'project',
    dir: 'projects',
    label: 'Project',
    plural: 'Related projects',
    schema: 'SoftwareSourceCode',
    lead:
      "The owner's public repositories that Majordomus supervises or that publish a " +
      'GitHub Pages site, read from the GitHub API when the page was built.',
    icon: 'M10 20l4-16m4 4l4 4-4 4M6 16l-4-4 4-4',
  },
];
export const KIND = Object.fromEntries(KINDS.map((k) => [k.kind, k]));

function refuse(reason) {
  throw new Error(`routes: ${reason}`);
}

/** A description fit for a meta tag: whitespace collapsed, cut at a word, at most `max`. */
export function clip(text, max = 158) {
  const flat = String(text ?? '')
    .replace(/\s+/g, ' ')
    .trim();
  if (flat.length <= max) return flat;
  const cut = flat.slice(0, max - 1);
  return `${cut.slice(0, Math.max(cut.lastIndexOf(' '), 1)).replace(/[\s,.;:]+$/, '')}…`;
}

const OF_SIG = "of SIG, the owner's private receptionist.";

/** A page's meta description: 50 to 170 characters, a short one completed by `what` it is. */
export function describe(text, what) {
  const d = clip(text, 165);
  if (d.length >= 50) return d;
  return clip(`${d ? `${d.replace(/[.\s]*$/, '')}. ` : ''}${what}`, 170);
}

/** The path of a record's file under .ai/repo as a slug: `ci/README.md` is `ci-readme`. */
export const recordSlug = (path) =>
  anchor(path.replace(/^\.ai\/repo\//, '').replace(/\.(md|ya?ml)$/, ''));

/** Where a route's page is written: a directory route's index.html, else the file itself. */
export const fileOf = (route) =>
  route === '' || route.endsWith('/') ? `${route}index.html` : route;

/** The name of a route's Open Graph card: og/<name>.png. */
export const ogName = (route) =>
  route
    .replace(/\/$/, '')
    .replace(/\.html$/, '')
    .replace(/\//g, '-') || 'index';

/** A relative address from the page at route `from` to the route `to` (with its #fragment). */
export function relative(from, to) {
  const depth = (from.match(/\//g) ?? []).length;
  const up = '../'.repeat(depth);
  const [route, hash] = to.split('#');
  const target = up + route || './';
  return hash === undefined ? target : `${target}#${hash}`;
}

/** Plain text with the plan's ids (I017, M004, ADR 0006) and rule ids as entity mentions. */
export function mentions(text, has) {
  const nodes = [];
  const re = /\b(I\d{3}|M\d{3}|ADR (\d{4})|(project\.[a-z0-9]+(?:-[a-z0-9]+)*))\b/g;
  let at = 0;
  const kindOf = { I: 'issue', M: 'milestone' };
  for (const m of String(text).matchAll(re)) {
    const key = m[2]
      ? `adr:adr-${m[2]}`
      : m[3]
        ? `rule:${m[3]}`
        : `${kindOf[m[1][0]]}:${m[1]}`;
    if (!has(key)) continue;
    if (m.index > at) nodes.push({ text: text.slice(at, m.index) });
    nodes.push({ key, text: m[0] });
    at = m.index + m[0].length;
  }
  if (at < text.length) nodes.push({ text: text.slice(at) });
  return nodes;
}

const list = (v) => (Array.isArray(v) ? v : v === null || v === undefined ? [] : [v]);
const code = (items) => list(items).map((c) => ({ code: String(c) }));
const or = (nodes) => (nodes.length ? nodes : [{ text: 'none' }]);
const stated = (value, node) => (value === undefined ? [{ text: 'not stated' }] : [node]);

/** Where a plan record stands, as the plan records it: done, started, or open. */
export function progress(m) {
  if (m.completed_at)
    return { badge: `done ${String(m.completed_at).slice(0, 10)}`, tone: 'success' };
  if (m.started_at) return { badge: 'started', tone: 'warning' };
  return { badge: 'open', tone: 'gray' };
}

/** The evidence a plan record holds: what it covers, what it showed, its run and its commit. */
export function evidence(m) {
  return list(m.evidence).map((ev) => [
    { text: `${ev.covers}: ${ev.result}` },
    ...(/^https:\/\//.test(ev.artifact ?? '')
      ? [{ text: ' (' }, { url: ev.artifact, text: 'the run' }, { text: ')' }]
      : []),
    ...(ev.commit ? [{ text: ' at ' }, { code: String(ev.commit).slice(0, 7) }] : []),
  ]);
}
const sourceUrl = (path, commit) => `${SOURCE}/blob/${commit}/${path}`;

/** Whether `text` names the id `id` as a whole word (`project.a` is not `project.ab`). */
export function names(text, id) {
  const quoted = id.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  return new RegExp(`(^|[^\\w.-])${quoted}(?![\\w-])`).test(String(text));
}

const capital = (text) => text.charAt(0).toUpperCase() + text.slice(1);

/** The pages of the site, the entity index and the one link function. */
export function site(data) {
  const { features, knowledge, projects, intents = [], fronts = {} } = data;
  const ci = data.ci ?? { source: '', gates: [], classes: [], workflows: [] };
  const commit = knowledge.commit;
  const entities = new Map();
  const add = (e) => {
    const key = `${e.kind}:${e.id}`;
    if (entities.has(key)) refuse(`${key} is derived twice`);
    entities.set(key, {
      ...e,
      key,
      route: `${KIND[e.kind].dir}/${anchor(e.id)}/`,
      facts: [],
      sections: e.sections ?? [],
    });
  };
  const has = (key) => entities.has(key);
  const records = knowledge.records;
  const byPath = new Map(records.map((r) => [r.path, r]));
  const yamlOf = (r) => parse(r.text, r.path);

  // Decisions, milestones and issues: the records of the public layer, read as they are written.
  for (const r of records.filter((x) => x.kind === 'adr')) {
    const front = fronts[r.path] ?? {};
    add({
      kind: 'adr',
      id: r.id,
      title: r.title,
      short: r.id.toUpperCase().replace('-', ' '),
      description: describe(r.summary || r.title, `An architecture decision record ${OF_SIG}`),
      source: r.path,
      date: front.date,
      text: `${r.title} ${r.summary}`,
      badges: front.status ? [{ badge: front.status, tone: 'brand' }] : [],
      sections: [{ component: 'prose', markdown: r.text, base: r.path }],
    });
  }
  const milestones = records.filter((x) => x.kind === 'milestone').map((r) => [r, yamlOf(r)]);
  const issues = records.filter((x) => x.kind === 'issue').map((r) => [r, yamlOf(r)]);
  for (const [r, m] of milestones) {
    add({
      kind: 'milestone',
      id: r.id,
      title: m.title,
      short: r.id,
      source: r.path,
      description: describe(m.outcome ?? m.title, `A milestone of the plan ${OF_SIG}`),
      date: m.created_at,
      order: m.order,
      text: `${m.title} ${m.problem ?? ''} ${m.outcome ?? ''}`,
      badges: [progress(m), ...(m.priority ? [{ badge: m.priority, tone: 'gray' }] : [])],
      plan: m,
    });
  }
  for (const [r, m] of issues) {
    add({
      kind: 'issue',
      id: r.id,
      title: m.title,
      short: r.id,
      source: r.path,
      description: describe(m.objective ?? m.title, `An issue of the plan ${OF_SIG}`),
      date: m.created_at,
      text: `${m.title} ${m.objective ?? ''}`,
      badges: [progress(m), ...(m.priority ? [{ badge: m.priority, tone: 'gray' }] : [])],
      plan: m,
    });
  }

  // Features: api/features.json, with what each record's front matter cites.
  for (const f of features.features) {
    const front = fronts[f.path] ?? {};
    const body = byPath.get(f.path);
    const ok = features.columns.filter((c) => f.cells[c].state === 'ok').length;
    add({
      kind: 'feature',
      id: f.id,
      title: f.title,
      short: f.short_title,
      source: f.path,
      description: describe(f.headline, `A feature ${OF_SIG}`),
      text: `${f.short_title} ${f.title} ${f.headline} ${f.tags.join(' ')}`,
      badges: [
        { badge: f.status, tone: 'brand' },
        ...f.tags.map((t) => ({ badge: `#${t}`, tone: 'gray' })),
      ],
      feature: f,
      front,
      body,
      surfaces: `${ok} of ${features.columns.length}`,
    });
  }

  // Intents: share/intents/<kind>.yaml, a kind of request as data.
  for (const { file, data: i } of intents) {
    add({
      kind: 'intent',
      id: i.kind,
      title: `The ${i.kind} intent`,
      short: i.kind,
      source: file,
      description: describe(i.summary, `An intent ${OF_SIG}`),
      text: `${i.kind} ${i.summary}`,
      badges: [{ badge: `output: ${i.output}`, tone: 'brand' }],
      intent: i,
    });
  }

  // Project rules: the rule records of the public layer, each keyed by its id without version.
  for (const r of records.filter((x) => x.kind === 'rule')) {
    const [id, version] = r.id.split('@');
    const front = fronts[r.path] ?? {};
    add({
      kind: 'rule',
      id,
      title: r.title,
      short: id,
      source: r.path,
      description: describe(r.summary || r.title, `A project rule ${OF_SIG}`),
      text: `${id} ${r.title} ${front.statement ?? ''}`,
      badges: [
        ...(front.class ? [{ badge: front.class, tone: 'brand' }] : []),
        ...(front.status ? [{ badge: front.status, tone: 'gray' }] : []),
      ],
      rule: { id, version: version ?? null },
      record: r,
      front,
    });
  }

  // The CI model: a page per gate, per workflow and per job of each workflow.
  for (const g of ci.gates) {
    add({
      kind: 'gate',
      id: g.id,
      title: `The ${g.id} gate`,
      short: g.id,
      source: `${ci.source}#L${g.line}`,
      description: describe(capital(g.summary), `A CI gate ${OF_SIG}`),
      text: `${g.id} ${g.runs} ${g.summary} ${g.note}`,
      badges: [
        { badge: g.at_finish ? 'at finish' : `job: ${g.job}`, tone: 'brand' },
        ...(g.network ? [{ badge: 'network', tone: 'gray' }] : []),
      ],
      gate: g,
    });
  }
  for (const wf of ci.workflows) {
    const file = wf.file.split('/').at(-1);
    add({
      kind: 'workflow',
      id: wf.id,
      title: `The ${wf.name} workflow`,
      short: file,
      source: wf.file,
      description: describe(wf.about, `The ${wf.name} workflow (${file}) ${OF_SIG}`),
      text: `${file} ${wf.name} ${wf.about} ${wf.triggers.map((t) => t.event).join(' ')}`,
      badges: wf.triggers.map((t) => ({ badge: t.event, tone: 'gray' })),
      workflow: wf,
    });
    for (const j of wf.jobs) {
      add({
        kind: 'job',
        id: `${wf.id}.${j.id}`,
        title: `${j.name}: the ${j.id} job of ${file}`,
        short: j.id,
        source: `${wf.file}#L${j.line}`,
        description: describe(j.about, `The ${j.id} job (${j.name}) of ${file} ${OF_SIG}`),
        text: `${j.id} ${j.name} ${j.about} ${j.steps.join(' ')}`,
        badges: [
          ...(j.runner ? [{ badge: j.runner.kind, tone: 'brand' }] : []),
          ...(j.uses ? [{ badge: 'calls a workflow', tone: 'brand' }] : []),
          ...(j.timeout_minutes ? [{ badge: `${j.timeout_minutes} min`, tone: 'gray' }] : []),
        ],
        job: j,
        workflow: wf,
      });
    }
  }

  // Every other record of the public layer: its own page.
  for (const r of records) {
    if ([...entities.values()].some((e) => e.source === r.path)) continue;
    const front = fronts[r.path] ?? {};
    add({
      kind: 'record',
      id: recordSlug(r.path),
      title: r.title,
      short: r.title,
      source: r.path,
      description: describe(
        r.summary || r.title,
        `A ${r.kind} record of the public knowledge layer ${OF_SIG}`,
      ),
      text: `${r.title} ${r.summary}`,
      badges: [
        { badge: r.kind, tone: 'brand' },
        ...(front.class ? [{ badge: front.class, tone: 'gray' }] : []),
      ],
      record: r,
      front,
    });
  }

  // Related projects: api/projects.json.
  for (const p of projects.projects) {
    add({
      kind: 'project',
      id: p.name,
      title: p.name,
      short: p.name,
      source: p.url,
      description: describe(
        p.description,
        `${p.name}: a public repository of SIG's owner, related to SIG.`,
      ),
      text: `${p.name} ${p.description} ${p.topics.join(' ')}`,
      badges: [
        ...(p.supervised ? [{ badge: 'Majordomus', tone: 'brand' }] : []),
        ...(p.pages ? [{ badge: 'Pages', tone: 'success' }] : []),
        ...(p.language ? [{ badge: p.language, tone: 'gray' }] : []),
      ],
      project: p,
    });
  }

  // What each kind's page says, now that every entity exists and can be linked.
  const all = [...entities.values()];
  const ofKind = (kind) => all.filter((e) => e.kind === kind);
  // A CI file's prose marks code with backticks: each span is code, the rest is mentions.
  const spans = (text) => {
    const parts = text.split('`');
    if (parts.length % 2 === 0) return mentions(text, has);
    return parts.flatMap((p, i) => (i % 2 ? [{ code: p }] : mentions(p, has)));
  };
  const lead = (text) => ({ component: 'lead', text, nodes: spans(text) });
  const ruleKey = (name) => (has(`rule:${name}`) ? { key: `rule:${name}` } : { code: name });
  // The workflow whose jobs gates.yaml names: the one a pull request starts.
  const ciFlow = ci.workflows.find((w) => w.triggers.some((t) => t.event === 'pull_request'));
  const jobOf = (g) => (ciFlow && g.job ? `job:${ciFlow.id}.${g.job}` : null);
  // A gate enforces a rule that its summary or the comment above it names, or that names it.
  const enforces = (g, rule) =>
    names(`${g.summary} ${g.note}`, rule.id) || rule.record.text.includes(`gate \`${g.id}\``);
  const workflowOf = (uses) =>
    ci.workflows.find((w) => uses && uses.replace(/^\.\//, '') === w.file) ?? null;
  const refs = (kind, ids) =>
    list(ids).map((id) => (has(`${kind}:${id}`) ? { key: `${kind}:${id}` } : { code: id }));
  const entityList = (title, keys) => ({ component: 'entities', title, keys });
  for (const e of all) {
    if (e.kind === 'feature') {
      const { feature: f, front, body } = e;
      e.facts = [
        { label: 'Status', value: [{ badge: f.status, tone: 'brand' }] },
        { label: 'Surfaces', value: [{ text: `${e.surfaces} hold` }] },
        { label: 'Record', value: [{ url: sourceUrl(f.path, commit), text: f.path }] },
      ];
      e.sections = [
        { component: 'lead', text: f.summary },
        { component: 'surfaces', columns: features.columns, cells: f.cells },
        ...(body ? [{ component: 'prose', markdown: body.text, base: f.path }] : []),
        entityList(
          'Related features',
          f.related.map((id) => {
            if (!has(`feature:${id}`)) refuse(`${f.path}: related '${id}' is no feature`);
            return `feature:${id}`;
          }),
        ),
        {
          component: 'list',
          title: 'Decisions and rules it rests on',
          items: [...refs('adr', front.adrs), ...list(front.rules).map(ruleKey)],
        },
      ];
    } else if (e.kind === 'intent') {
      const i = e.intent;
      e.facts = [
        { label: 'Reads', value: or(code(i.read)) },
        { label: 'Output', value: [{ code: i.output }] },
        { label: 'Task', value: [{ code: i.task }] },
        { label: 'Scope', value: or(code(i.scope)) },
        {
          label: 'Script',
          value: [{ url: sourceUrl(`share/intents/${i.script}`, commit), text: i.script }],
        },
      ];
      e.sections = [
        { component: 'lead', text: i.summary },
        {
          component: 'steps',
          steps: list(i.steps).map((s) => ({ id: s.id, requires: list(s.requires) })),
        },
      ];
    } else if (e.kind === 'milestone') {
      const m = e.plan;
      e.facts = [
        { label: 'Status', value: [progress(m)] },
        { label: 'Order', value: [{ text: String(m.order) }] },
        { label: 'Priority', value: stated(m.priority, { badge: m.priority, tone: 'gray' }) },
        { label: 'Depends on', value: or(refs('milestone', m.depends_on)) },
        { label: 'Created', value: stated(m.created_at, { text: m.created_at }) },
      ];
      e.sections = [
        ...(m.outcome ? [{ component: 'lead', text: m.outcome }] : []),
        { component: 'list', title: 'The problem', items: [mentions(m.problem ?? '', has)] },
        {
          component: 'list',
          title: 'Acceptance criteria',
          items: list(m.acceptance_criteria).map((t) => mentions(t, has)),
        },
        {
          component: 'list',
          title: 'Validation',
          items: list(m.validation).map((t) => [{ code: t }]),
        },
        { component: 'list', title: 'Evidence', items: evidence(m) },
        entityList(
          'Issues of this milestone',
          all.filter((x) => x.kind === 'issue' && x.plan.milestone === e.id).map((x) => x.key),
        ),
      ];
    } else if (e.kind === 'issue') {
      const m = e.plan;
      e.facts = [
        { label: 'Status', value: [progress(m)] },
        { label: 'Milestone', value: refs('milestone', m.milestone) },
        { label: 'Priority', value: stated(m.priority, { badge: m.priority, tone: 'gray' }) },
        { label: 'Profile', value: stated(m.profile, { code: m.profile }) },
        { label: 'Depends on', value: or(refs('issue', m.depends_on)) },
        { label: 'Scope', value: or(code(m.scope)) },
        { label: 'Created', value: stated(m.created_at, { text: m.created_at }) },
      ];
      e.sections = [
        ...(m.objective ? [{ component: 'lead', text: m.objective }] : []),
        { component: 'list', title: 'Why', items: [mentions(m.why ?? '', has)] },
        {
          component: 'list',
          title: 'Acceptance criteria',
          items: list(m.acceptance_criteria).map((t) => mentions(t, has)),
        },
        {
          component: 'list',
          title: 'Validation',
          items: list(m.validation).map((t) => [{ code: t }]),
        },
        { component: 'list', title: 'Evidence', items: evidence(m) },
        entityList(
          'Issues that depend on it',
          all
            .filter((x) => x.kind === 'issue' && list(x.plan.depends_on).includes(e.id))
            .map((x) => x.key),
        ),
      ];
    } else if (e.kind === 'adr') {
      e.facts = [
        { label: 'Status', value: e.badges.length ? e.badges : [{ text: 'not stated' }] },
        { label: 'Date', value: [{ text: e.date ?? 'not stated' }] },
        { label: 'Record', value: [{ url: sourceUrl(e.source, commit), text: e.source }] },
      ];
      e.sections.push(
        entityList(
          'Features that rest on it',
          ofKind('feature')
            .filter((f) => list(f.front.adrs).includes(e.id))
            .map((f) => f.key),
        ),
      );
    } else if (e.kind === 'rule') {
      const { rule, front, record: r } = e;
      const xm = front['x-majordomus'];
      const deps = list(front.depends_on).map((d) => ruleKey(String(d).split('@')[0]));
      e.facts = [
        { label: 'Id', value: [{ code: rule.version ? `${rule.id}@${rule.version}` : rule.id }] },
        { label: 'Class', value: stated(front.class, { badge: front.class, tone: 'brand' }) },
        { label: 'Status', value: stated(front.status, { badge: front.status, tone: 'gray' }) },
        {
          label: 'Validator',
          value: xm
            ? [{ code: String(xm.validator ?? 'x-majordomus') }]
            : [{ text: 'none: its gates and its reviewers enforce it' }],
        },
        { label: 'Depends on', value: or(deps) },
        { label: 'Record', value: [{ url: sourceUrl(r.path, commit), text: r.path }] },
      ];
      e.sections = [
        ...(front.statement ? [{ component: 'lead', text: front.statement }] : []),
        entityList(
          'Gates that enforce it',
          ofKind('gate')
            .filter((g) => enforces(g.gate, e))
            .map((g) => g.key),
        ),
        entityList(
          'Rules that depend on it',
          ofKind('rule')
            .filter((x) => list(x.front.depends_on).some((d) => String(d).split('@')[0] === e.id))
            .map((x) => x.key),
        ),
        entityList(
          'Features that rest on it',
          ofKind('feature')
            .filter((f) => list(f.front.rules).includes(e.id))
            .map((f) => f.key),
        ),
        { component: 'prose', markdown: r.text, base: r.path },
      ];
    } else if (e.kind === 'gate') {
      const g = e.gate;
      const job = jobOf(g);
      const tested = g.id.replace(/-self-test$/, '');
      const tests = tested === g.id ? null : `gate:${tested}`;
      const selfTest = `gate:${g.id}-self-test`;
      e.facts = [
        {
          label: 'Runs in',
          value: g.at_finish
            ? [{ code: 'majordomus finish --outcome completed' }]
            : job && has(job)
              ? [{ key: job }]
              : [{ code: String(g.job) }],
        },
        { label: 'Command', value: [{ code: g.runs }] },
        ...(tests && has(tests) ? [{ label: 'Tests the gate', value: [{ key: tests }] }] : []),
        ...(has(selfTest) ? [{ label: 'Its self-test', value: [{ key: selfTest }] }] : []),
        { label: 'Selected by', value: or(code(g.classes)) },
        ...(g.network ? [{ label: 'Network', value: [{ text: 'reads production' }] }] : []),
        {
          label: 'Record',
          value: [{ url: sourceUrl(e.source, commit), text: `${ci.source}, line ${g.line}` }],
        },
      ];
      e.sections = [
        lead(`What must hold: ${g.summary}`),
        ...(g.note ? [{ component: 'list', title: 'Why', items: [spans(g.note)] }] : []),
        entityList(
          'Rules it enforces',
          ofKind('rule')
            .filter((r) => enforces(g, r))
            .map((r) => r.key),
        ),
        entityList(
          'Features it holds on every surface',
          ofKind('feature')
            .filter((f) =>
              Object.values(f.feature.cells).some((c) =>
                String(c.evidence ?? '').startsWith(`${ci.source}:${g.line}`),
              ),
            )
            .map((f) => f.key),
        ),
      ];
    } else if (e.kind === 'workflow') {
      const wf = e.workflow;
      const jobKey = (id) => `job:${wf.id}.${id}`;
      const callers = ofKind('job').filter((j) => workflowOf(j.job.uses) === wf);
      e.facts = [
        { label: 'File', value: [{ url: sourceUrl(wf.file, commit), text: wf.file }] },
        { label: 'Started by', value: or(code(wf.triggers.map((t) => t.event))) },
        { label: 'Jobs', value: [{ text: String(wf.jobs.length) }] },
        { label: 'Called by', value: or(callers.map((j) => ({ key: j.key }))) },
      ];
      e.sections = [
        ...(wf.about ? [lead(wf.about)] : []),
        {
          component: 'list',
          title: 'What starts it',
          items: wf.triggers.map((t) => [
            { code: t.event },
            ...(t.detail.length ? [{ text: ': ' }, ...code(t.detail)] : []),
          ]),
        },
        {
          component: 'list',
          title: 'Its jobs, in the order their needs give',
          items: wf.jobs.map((j) => [
            { key: jobKey(j.id), text: j.name },
            ...(j.needs.length
              ? [
                  { text: ' runs after ' },
                  ...j.needs.flatMap((n, i) => [
                    ...(i ? [{ text: ' and ' }] : []),
                    { key: jobKey(n), text: wf.jobs.find((x) => x.id === n).name },
                  ]),
                ]
              : [{ text: ' runs first' }]),
          ]),
        },
        ...(wf.jobs_note
          ? [
              {
                component: 'list',
                title: 'Where its jobs run',
                items: [spans(wf.jobs_note)],
              },
            ]
          : []),
        entityList(
          'Its jobs',
          wf.jobs.map((j) => jobKey(j.id)),
        ),
      ];
    } else if (e.kind === 'job') {
      const { job: j, workflow: wf } = e;
      const calls = workflowOf(j.uses);
      const minutes = j.timeout_minutes;
      e.facts = [
        { label: 'Workflow', value: [{ key: `workflow:${wf.id}` }] },
        { label: 'Needs', value: or(j.needs.map((n) => ({ key: `job:${wf.id}.${n}` }))) },
        {
          label: 'Runs on',
          value: j.runner
            ? [{ badge: j.runner.kind, tone: 'brand' }, ...code(j.runner.labels)]
            : [{ text: 'where the jobs of the workflow it calls run' }],
        },
        {
          label: 'Timeout',
          value: [{ text: minutes ? `${minutes} minutes` : "GitHub's default, 360 minutes" }],
        },
        ...(j.uses
          ? [
              {
                label: 'Calls',
                value: [calls ? { key: `workflow:${calls.id}` } : { code: j.uses }],
              },
            ]
          : []),
        { label: 'Steps', value: [{ text: String(j.steps.length) }] },
      ];
      const why = (key, title) =>
        j.notes[key] ? [{ component: 'list', title, items: [spans(j.notes[key])] }] : [];
      e.sections = [
        ...(j.about ? [lead(j.about)] : []),
        ...(j.runner
          ? [
              {
                component: 'list',
                title: 'Where it runs',
                items: [mentions(j.runner.text, has), [{ code: j.runs_on }]],
              },
            ]
          : []),
        ...why('runs-on', 'Why it runs there'),
        ...why('timeout-minutes', 'Why its timeout'),
        entityList(
          'Gates it runs',
          ciFlow === wf
            ? ofKind('gate')
                .filter((g) => !g.gate.at_finish && g.gate.job === j.id)
                .map((g) => g.key)
            : [],
        ),
        entityList(
          'Jobs that need it',
          wf.jobs.filter((x) => x.needs.includes(j.id)).map((x) => `job:${wf.id}.${x.id}`),
        ),
        // A job that calls a workflow has no steps of its own: the called workflow's jobs run.
        calls
          ? entityList(
              'The jobs it runs',
              calls.jobs.map((x) => `job:${calls.id}.${x.id}`),
            )
          : j.uses
            ? { component: 'list', title: 'The workflow it calls', items: [[{ code: j.uses }]] }
            : { component: 'list', title: 'Its steps', items: j.steps.map((st) => [{ text: st }]) },
      ];
    } else if (e.kind === 'record') {
      const { record: r, front } = e;
      e.facts = [
        { label: 'Kind', value: [{ badge: r.kind, tone: 'brand' }] },
        ...(front.class ? [{ label: 'Class', value: [{ badge: front.class, tone: 'gray' }] }] : []),
        { label: 'Record', value: [{ url: sourceUrl(r.path, commit), text: r.path }] },
      ];
      e.sections = [
        ...(front.statement ? [{ component: 'lead', text: front.statement }] : []),
        { component: 'prose', markdown: r.text, base: r.path },
      ];
    } else {
      const p = e.project;
      e.facts = [
        { label: 'Repository', value: [{ url: p.url, text: p.url.replace('https://', '') }] },
        {
          label: 'Site',
          value: p.pages
            ? [{ url: p.pages, text: p.pages.replace('https://', '') }]
            : [{ text: 'none' }],
        },
        { label: 'Language', value: [{ text: p.language ?? 'not stated' }] },
        { label: 'Topics', value: or(code(p.topics.map((t) => `#${t}`))) },
        { label: 'Last push', value: [{ text: p.pushed_at.slice(0, 10) }] },
      ];
      e.sections = [{ component: 'lead', text: p.description || 'No description on GitHub.' }];
    }
  }

  // Each kind's order: features by weight (api/features.json), milestones by their order, the
  // rest by id; previous and next follow it.
  const order = {
    milestone: (a, b) => a.order - b.order,
    feature: () => 0,
    project: () => 0,
    gate: () => 0,
    job: () => 0,
  };
  const pages = [];
  const landing = {
    route: '',
    kind: 'landing',
    title: 'SIG: a private receptionist answering from documented knowledge',
    short: 'Home',
    description: clip(
      "SIG is the owner's private receptionist. It answers questions " +
        'about the owner and their projects from the documented knowledge of their repositories, ' +
        'keeps public, personal and client domains apart, and drafts replies the owner approves.',
    ),
  };
  pages.push(landing);
  for (const k of KINDS) {
    const members = ofKind(k.kind).sort(order[k.kind] ?? ((a, b) => a.id.localeCompare(b.id)));
    const catalogue = {
      route: `${k.dir}/`,
      kind: 'catalogue',
      of: k.kind,
      title: k.plural,
      short: k.plural,
      description: describe(
        `${members.length} ${inSentence(k.plural)} of SIG. ${k.lead}`,
        k.lead,
      ),
      members: members.map((m) => m.key),
      crumbs: [['', 'Home']],
    };
    pages.push(catalogue);
    members.forEach((m, n) => {
      m.crumbs = [
        ['', 'Home'],
        [catalogue.route, k.plural],
      ];
      m.prev = members[n - 1]?.key ?? null;
      m.next = members[n + 1]?.key ?? null;
      pages.push(m);
    });
  }
  const notFound = {
    route: '404.html',
    kind: 'notfound',
    title: 'Page not found',
    short: 'Not found',
    description:
      'This address is no page of SIG. Every page SIG has is in its sitemap and its search.',
  };
  pages.push(notFound);

  // Every page's title and description are its own: a repeated one names where each comes from.
  const where = (p) => p.source.replace(/^\.ai\/repo\//, '');
  for (const field of ['title', 'description']) {
    const groups = Map.groupBy(pages, (p) => p[field]);
    for (const group of groups.values()) {
      if (group.length < 2) continue;
      for (const p of group) {
        const suffix = `(${where(p)})`;
        p[field] =
          field === 'title'
            ? `${p.title} ${suffix}`
            : `${clip(p.description, 169 - suffix.length)} ${suffix}`;
      }
    }
  }
  const routes = new Set(pages.map((p) => p.route));
  if (routes.size !== pages.length) {
    const seen = new Set();
    const twice = pages.find((p) => seen.size === seen.add(p.route).size);
    refuse(`two pages share the route ${twice.route}`);
  }
  /** The one link function: an entity key, a route (with #fragment) or an https URL. */
  const link = (from, to) => {
    if (/^https:\/\//.test(to)) return to;
    if (/^[a-z]+:/.test(to) && !/^[a-z]+:\/\//.test(to)) {
      const e = entities.get(to);
      if (!e) refuse(`no entity ${to}`);
      return relative(from, e.route);
    }
    if (!routes.has(to.split('#')[0])) refuse(`no route '${to}'`);
    return relative(from, to);
  };
  /** The page of a repository file, if one renders it. */
  const pageOfSource = (path) => all.find((e) => e.source === path) ?? null;
  return { commit, pages, entities, link, pageOfSource, landing, notFound };
}

/** The search index: every page but the not-found one, as the client search reads it. */
export function searchIndex(s) {
  return s.pages
    .filter((p) => p.kind !== 'notfound')
    .map((p) => ({
      path: p.route,
      kind: p.kind === 'catalogue' || p.kind === 'landing' ? 'Page' : KIND[p.kind].label,
      title: p.title,
      description: p.description,
      text: clip(`${p.short} ${p.text ?? p.description}`, 300),
      ...(p.source && !/^https:/.test(p.source) ? { source: p.source } : {}),
    }));
}

/** sitemap.xml: the absolute address of every indexable page. */
export function sitemap(s) {
  const urls = s.pages
    .filter((p) => p.kind !== 'notfound')
    .map((p) => {
      const lastmod = /^\d{4}-\d{2}-\d{2}$/.test(String(p.date))
        ? `<lastmod>${p.date}</lastmod>`
        : '';
      return `  <url><loc>${SITE}${p.route}</loc>${lastmod}</url>`;
    });
  return [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">',
    ...urls,
    '</urlset>',
    '',
  ].join('\n');
}

/** robots.txt: everything may be crawled; the sitemap says what there is. */
export function robots() {
  return `User-agent: *\nAllow: /\n\nSitemap: ${SITE}sitemap.xml\n`;
}

/**
 * api/ci.json: the CI model as the pages show it (issues I032-I034): every gate, project rule,
 * workflow and job, each with the address of its page and the relations the pages derive.
 */
export function ciIndex(s) {
  const of = (kind) => [...s.entities.values()].filter((e) => e.kind === kind);
  const page = (e) => `${SITE}${e.route}`;
  const ids = (e, title) =>
    e.sections.find((x) => x.title === title).keys.map((k) => s.entities.get(k).id);
  return {
    schema: 'sig/ci/v1',
    commit: s.commit,
    gates: of('gate').map((e) => {
      const { line, ...g } = e.gate;
      return { ...g, rules: ids(e, 'Rules it enforces'), page: page(e) };
    }),
    rules: of('rule').map((e) => ({
      id: e.id,
      version: e.rule.version,
      title: e.title,
      class: e.front.class ?? null,
      statement: e.front.statement ?? null,
      depends_on: (e.front.depends_on ?? []).map(String),
      gates: ids(e, 'Gates that enforce it'),
      page: page(e),
    })),
    workflows: of('workflow').map((e) => {
      const { jobs_note: note, jobs, ...wf } = e.workflow;
      return {
        ...wf,
        runs_on: note,
        page: page(e),
        jobs: jobs.map(({ line, notes, ...j }) => ({
          ...j,
          page: page(s.entities.get(`job:${wf.id}.${j.id}`)),
        })),
      };
    }),
  };
}
