// A planted SIG site for the builders' tests (scripts/routes.test.mjs, seo, components, page,
// links, mcp, ci): one record of every kind and every shape the route module branches on, the
// files whose front matter it reads, an intent, an MCP server's source, a CI model (gates.yaml
// and two workflows), and the real templates site/layout.html and site/landing.html.
// Invented data only; nothing here is a real record.
import { cpSync, mkdirSync, mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { readGates, readWorkflow } from '../ci.mjs';

export const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
export const COMMIT = 'c'.repeat(40);

const cells = (tested, mcp, api) => ({ tested, mcp, api });

export const FEATURES = {
  schema: 'sig/features/v1',
  repository: 'https://github.com/korczis/sig',
  commit: COMMIT,
  columns: ['tested', 'mcp', 'api'],
  gaps: 3,
  features: [
    {
      id: 'whole',
      path: '.ai/repo/features/whole.md',
      title: 'Whole, on every surface',
      short_title: 'Whole <b>',
      headline: 'On every surface, a headline long enough to describe it well.',
      summary: 'The summary of the whole feature.',
      status: 'stable',
      weight: 2,
      tags: ['one'],
      related: ['owed'],
      cells: cells(
        { state: 'ok', evidence: 'e2e/x.spec.ts:1' },
        { state: 'n/a', reason: 'no data' },
        { state: 'ok', evidence: 'site/api/openapi.json:2' },
      ),
    },
    {
      id: 'owed',
      path: '.ai/repo/features/owed.md',
      title: 'Owed',
      short_title: 'Owed',
      headline: 'Has gaps, owed as I001 decides (ADR 0001)',
      summary: 'S',
      status: 'planned',
      weight: 1,
      tags: [],
      related: [],
      cells: cells(
        { state: 'gap', issue: 'I001' },
        { state: 'gap', issue: null },
        { state: 'gap', issue: 'I999' },
      ),
    },
  ],
};

const MILESTONE_1 = `id: "M001"
title: "The first milestone"
order: 1
priority: "p1"
problem: "Nothing works before I001."
outcome: "Everything a reader needs is there, each part tested end to end and deployed."
acceptance_criteria:
  - "I001 is done: on main, deployed and verified"
validation:
  - "majordomus plan status --milestone M001"
depends_on: []
created_at: "2026-12-10"
`;
const MILESTONE_2 = `id: "M002"
title: "The second milestone, which states no outcome of its own at all"
order: 2
depends_on: ["M001"]
created_at: "2026-12-11"
`;
const ISSUE_1 = `id: "I001"
milestone: "M001"
title: "The first issue"
priority: "p1"
profile: "implementation"
objective: "Build what ADR 0001 decided for M001, and what ADR 0009 and I777 never said."
why: "Because M001 needs it."
scope:
  - "site"
depends_on: []
acceptance_criteria:
  - "It works"
validation:
  - "just site-check"
created_at: "2026-12-12"
started_at: 2026-12-13T10:00:00Z
completed_at: 2026-12-14T10:00:00Z
evidence:
  - covers: "acceptance"
    type: ci
    result: "the suite passed"
    artifact: "https://github.com/korczis/sig/actions/runs/1"
    commit: 789dff36882813a127eb4dd2f746751021f40471
`;
const ISSUE_2 = `id: "I002"
milestone: "M002"
title: "The second issue, which has a title long enough to be a description by itself"
profile: "implementation"
depends_on: ["I001"]
created_at: "2026-12-13"
started_at: 2026-12-14T09:00:00Z
evidence:
  - covers: "acceptance"
    result: "a local run"
`;

const record = (id, kind, path, title, summary, text) => ({ id, kind, title, summary, text, path });

export const KNOWLEDGE = {
  schema: 'sig/knowledge/v1',
  repository: 'https://github.com/korczis/sig',
  commit: COMMIT,
  domain: 'public',
  records: [
    record(
      'whole',
      'feature',
      '.ai/repo/features/whole.md',
      'Whole',
      'S',
      '## What it does\n\nAll of it.',
    ),
    record(
      'adr-0001',
      'adr',
      '.ai/repo/adrs/0001-a.md',
      'Decision one',
      '',
      '# 1. Decision one\n\n## Context\n\nIt was decided.',
    ),
    record(
      'adr-0002',
      'adr',
      '.ai/repo/adrs/0002-b.md',
      'Decision two',
      'A decision with its own summary, long enough to stand as the description.',
      'Body.',
    ),
    record(
      'M001',
      'milestone',
      '.ai/repo/project/milestones/M001.yaml',
      'The first milestone',
      '',
      MILESTONE_1,
    ),
    record('M002', 'milestone', '.ai/repo/project/milestones/M002.yaml', 'M2', '', MILESTONE_2),
    record('I001', 'issue', '.ai/repo/project/issues/I001.yaml', 'The first issue', '', ISSUE_1),
    record('I002', 'issue', '.ai/repo/project/issues/I002.yaml', 'I2', '', ISSUE_2),
    record(
      'project.alpha@1',
      'rule',
      '.ai/repo/rules/project/alpha.v1.md',
      'Alpha rule',
      '',
      '# Rationale\n\nBecause `project.alpha` and `project.beta` say so.',
    ),
    record(
      'project.beta',
      'rule',
      '.ai/repo/rules/project/beta.md',
      'Beta rule',
      'A rule with no version, a validator and a dependency on the alpha rule.',
      'The gate `checks` enforces it; `project.alpha` and `project.gone` are named here.',
    ),
    record('ai.repo.x', 'context', '.ai/repo/x/README.md', 'Use cases', 'Same words', 'Text of x.'),
    record('ai.repo.y', 'context', '.ai/repo/y/README.md', 'Use cases', 'Same words', 'Text of y.'),
    record(
      'ai.repo.workflows',
      'context',
      '.ai/repo/workflows/README.md',
      'Workflows',
      'Every workflow, with a link to each one and to the files they name.',
      [
        '- [`plan.md`](plan.md#start) and [policy](../policy.yaml#k)',
        '- [mail](mailto:someone) [out](../../../../outside) [web](https://example.com/) [here](#top)',
      ].join('\n'),
    ),
    record(
      '.ai/repo/workflows/plan.md',
      'document',
      '.ai/repo/workflows/plan.md',
      'Taking work from the plan',
      'Non-trivial work belongs to a milestone and to one issue of the plan.',
      '# Plan\n\n## Start\n\nGo.',
    ),
  ],
};

export const PROJECTS = {
  schema: 'sig/projects/v1',
  owner: 'korczis',
  hub: 'https://korczis.github.io/',
  source: 'https://api.github.com/users/korczis/repos',
  fetched_at: '2026-12-14T12:00:00Z',
  projects: [
    {
      name: 'full.site',
      description: 'A "quoted" <project> with a description long enough to keep.',
      url: 'https://github.com/korczis/full.site',
      pages: 'https://korczis.github.io/full.site/',
      homepage: null,
      topics: ['a', 'b'],
      language: 'Rust',
      supervised: true,
      pushed_at: '2026-12-13T10:00:00Z',
    },
    {
      name: 'bare',
      description: '',
      url: 'https://github.com/korczis/bare',
      pages: null,
      homepage: null,
      topics: [],
      language: null,
      supervised: false,
      pushed_at: '2026-12-12T10:00:00Z',
    },
  ],
};

export const WEBMCP = {
  schema: 'sig/webmcp/v1',
  api: 'https://github.com/webmachinelearning/webmcp',
  tools: [
    {
      name: 'find',
      title: 'Find',
      description: 'Finds',
      inputSchema: { type: 'object', properties: { q: {}, n: {} } },
    },
    { name: 'none', title: 'None', description: 'Takes nothing', inputSchema: { type: 'object' } },
  ],
};

// The planted MCP server's source, in the shape of crates/sig-cli/src/mcp/mod.rs, and the
// api/mcp.json scripts/mcp.mjs derives from it.
export const MCP_SOURCE = `//! A planted server.
const TOOLS: [(&str, &[&str]); 2] = [
    ("look_up", &["term", "audience"]),
    ("list_all", &[]),
];

fn tools() -> Value {
    json!([
        {"name": "look_up",
         "title": "Look a \\"term\\" up",
         "description": "Finds a \\\\term\\\\ in the \\
            planted records, with \`code\`.",
         "inputSchema": {"type": "object", "required": ["term"],
            "properties": {"term": {"type": "string"}, "audience": {}}}},
        {"name": "list_all",
         "title": "List all",
         "description": "Lists everything.",
         "inputSchema": {"type": "object"}},
    ])
}
`;

export const MCP = {
  schema: 'sig/mcp/v1',
  commit: COMMIT,
  server: 'sig mcp',
  transport: 'stdio',
  source: `https://github.com/korczis/sig/blob/${COMMIT}/crates/sig-cli/src/mcp/mod.rs`,
  tools: [
    {
      name: 'look_up',
      title: 'Look a "term" up',
      description: 'Finds a \\term\\ in the planted records, with `code`.',
      arguments: ['term', 'audience'],
      required: ['term'],
    },
    {
      name: 'list_all',
      title: 'List all',
      description: 'Lists everything.',
      arguments: [],
      required: [],
    },
  ],
};

export const OPENAPI = {
  servers: [{ url: 'https://korczis.github.io/sig' }],
  paths: {
    '/api/health.json': { get: { summary: 'The commit' } },
    '/api/features.json': { get: { summary: 'Every feature' } },
  },
};

export const INTENT = `# An intent
kind: alpha.beta
summary: Draft a planted reply from the public layer only, and never send it anywhere
read: [public]
output: reply
task: "alpha {run}"
scope: ["outbox/{run}"]
script: alpha.beta.rhai
steps:
  - { id: first }
  - { id: second, requires: [first] }
`;

// The CI model: gates.yaml and two workflows, in every shape scripts/ci.mjs reads.
export const GATES_YAML = `# The planted CI model.
version: 1
gates:
  # Rule project.alpha: the checks hold, as the
  # comment above the gate says.
  - id: checks
    job: build
    runs: bash scripts/checks.sh
    summary: everything planted holds
  - id: checks-self-test
    job: build
    runs: bash scripts/checks.sh --self-test
    summary: the checks refuse a planted defect

  - id: lonely
    job: nowhere
    runs: echo lonely
    summary: a gate whose job no workflow has, which names no rule (\`project.gone\`)
  - id: shipped
    job: build
    at-finish: true
    network: true
    runs: bash scripts/shipped.sh
    summary: the build is served, a lone \` aside
classes:
  - id: everything
    paths: ['**']
    gates: [checks, checks-self-test, lonely]
  - id: bare
`;

export const CI_YML = `name: CI

# The gate in front of a merge (ADR 0001).
on:
  pull_request:
  workflow_dispatch:

permissions:
  contents: read

# Every job runs where runs-on routes it (ADR 0001).
jobs:
  # The build, which runs the checks (project.alpha).
  build:
    name: Build
    # The self-hosted runner, asking for X64.
    runs-on: >-
      \${{ vars.SIG_RUNNER
      && fromJSON(format('["{0}","X64"]', vars.SIG_RUNNER)) || 'ubuntu-latest' }}
    # Long, for a slow host.
    timeout-minutes: 30
    env:
      A: b
    steps:
      - uses: actions/checkout@v7
      - uses: actions/setup-node@v7
        name: Node
        with:
          node-version: 26
      - name: Checks
        run: bash scripts/checks.sh
      - run: |
          echo one
          echo two
      - run: echo three
  hosted:
    runs-on: ubuntu-latest
    needs: build
    steps:
      - name: Plain
`;

export const PAGES_YML = `name: Pages

on:
  push:
    branches: [main]
  workflow_call:
    inputs:
      sha:
        type: string
      base_url:
        type: string

jobs:
  ci:
    name: CI
    uses: ./.github/workflows/ci.yml
  deploy:
    name: Deploy
    needs: [ci]
    runs-on: \${{ vars.SIG_RUNNER || 'ubuntu-latest' }}
    steps:
      - name: Deploy
  other:
    needs: [ci, deploy]
    uses: someone/else/.github/workflows/x.yml@v1
`;

/** The CI model as page.mjs data() reads it from the planted root. */
export function ciData() {
  const { gates, classes } = readGates(GATES_YAML);
  return {
    source: '.ai/repo/ci/gates.yaml',
    gates,
    classes,
    workflows: [
      readWorkflow('.github/workflows/ci.yml', CI_YML),
      readWorkflow('.github/workflows/pages.yml', PAGES_YML),
    ],
  };
}

const FRONTS = {
  '.ai/repo/adrs/0001-a.md':
    '---\nid: adr-0001\nstatus: accepted\ndate: 2026-12-10\n---\n\nBody.\n',
  '.ai/repo/features/whole.md':
    '---\nid: whole\nadrs: [adr-0001, adr-9999]\nrules: [project.alpha, project.missing]\n---\n\nBody.\n',
  '.ai/repo/rules/project/alpha.v1.md':
    '---\nid: project.alpha\nclass: blocking\nstatement: The planted rule says what it requires.\n---\n',
  '.ai/repo/rules/project/beta.md':
    '---\nid: project.beta\nstatus: active\ndepends_on: [project.alpha@1, fleet.other@2]\n' +
    'x-majordomus:\n  validator: beta.check\n---\n',
};

/** The data the route module takes, as page.mjs data() reads it from a planted site. */
export function siteData() {
  return {
    features: structuredClone(FEATURES),
    knowledge: structuredClone(KNOWLEDGE),
    projects: structuredClone(PROJECTS),
    webmcp: structuredClone(WEBMCP),
    mcp: structuredClone(MCP),
    openapi: structuredClone(OPENAPI),
    intents: [
      {
        file: 'share/intents/alpha.beta.yaml',
        data: {
          kind: 'alpha.beta',
          summary: 'Draft a planted reply from the public layer only, and never send it anywhere',
          read: ['public'],
          output: 'reply',
          task: 'alpha {run}',
          scope: ['outbox/{run}'],
          script: 'alpha.beta.rhai',
          steps: [{ id: 'first' }, { id: 'second', requires: ['first'] }],
        },
      },
    ],
    fronts: {
      '.ai/repo/adrs/0001-a.md': { id: 'adr-0001', status: 'accepted', date: '2026-12-10' },
      '.ai/repo/features/whole.md': {
        id: 'whole',
        adrs: ['adr-0001', 'adr-9999'],
        rules: ['project.alpha', 'project.missing'],
      },
      '.ai/repo/rules/project/alpha.v1.md': {
        id: 'project.alpha',
        class: 'blocking',
        statement: 'The planted rule says what it requires.',
      },
      '.ai/repo/rules/project/beta.md': {
        id: 'project.beta',
        status: 'active',
        depends_on: ['project.alpha@1', 'fleet.other@2'],
        'x-majordomus': { validator: 'beta.check' },
      },
    },
    ci: ciData(),
  };
}

/** A planted repository root (templates, intents, fronts) and a site dir with its api/ files. */
export function plant() {
  const root = mkdtempSync(join(tmpdir(), 'sig-root-'));
  mkdirSync(join(root, 'site'), { recursive: true });
  for (const f of ['layout.html', 'landing.html'])
    cpSync(join(ROOT, 'site', f), join(root, 'site', f));
  mkdirSync(join(root, 'share', 'intents'), { recursive: true });
  writeFileSync(join(root, 'share', 'intents', 'alpha.beta.yaml'), INTENT);
  writeFileSync(join(root, 'share', 'intents', 'alpha.beta.rhai'), '// not yaml\n');
  mkdirSync(join(root, 'crates', 'sig-cli', 'src', 'mcp'), { recursive: true });
  writeFileSync(join(root, 'crates', 'sig-cli', 'src', 'mcp', 'mod.rs'), MCP_SOURCE);
  const ci = {
    '.ai/repo/ci/gates.yaml': GATES_YAML,
    '.github/workflows/ci.yml': CI_YML,
    '.github/workflows/pages.yml': PAGES_YML,
    '.github/workflows/README.md': 'not a workflow\n',
  };
  for (const [p, text] of Object.entries({ ...FRONTS, ...ci })) {
    mkdirSync(dirname(join(root, p)), { recursive: true });
    writeFileSync(join(root, p), text);
  }
  const dir = join(mkdtempSync(join(tmpdir(), 'sig-site-')), '_site');
  mkdirSync(join(dir, 'api'), { recursive: true });
  const files = {
    'features.json': FEATURES,
    'projects.json': PROJECTS,
    'webmcp.json': WEBMCP,
    'mcp.json': MCP,
    'openapi.json': OPENAPI,
    'knowledge.json': KNOWLEDGE,
  };
  for (const [f, doc] of Object.entries(files))
    writeFileSync(join(dir, 'api', f), JSON.stringify(doc));
  return { root, dir };
}
