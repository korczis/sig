// Tests of scripts/ci.mjs (node --test; CI requires every line and branch of it to run): the CI
// model read from gates.yaml and the workflow files of the planted root (scripts/fixtures/site.mjs)
// and of this repository, and the refusal of a workflow it cannot read; and that every gate a
// pull request must pass runs in the job of ci.yml that gates.yaml names (I037).
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import { GATES, WORKFLOWS, readCi, readGates, readWorkflow, runner } from './ci.mjs';
import { CI_YML, GATES_YAML, PAGES_YML, ROOT, plant } from './fixtures/site.mjs';

test('gates.yaml: every gate, the comment above it, its line and the classes selecting it', () => {
  const { file, gates, classes } = readGates(GATES_YAML);
  assert.equal(file, GATES);
  assert.deepEqual(gates[0], {
    id: 'checks',
    job: 'build',
    runs: 'bash scripts/checks.sh',
    summary: 'everything planted holds',
    at_finish: false,
    network: false,
    note: 'Rule project.alpha: the checks hold, as the comment above the gate says.',
    line: 6,
    classes: ['everything'],
  });
  assert.equal(gates[2].note, '', 'a blank line ends a comment');
  assert.deepEqual(
    [gates[3].at_finish, gates[3].network, gates[3].classes],
    [true, true, []],
  );
  assert.deepEqual(classes[1], { id: 'bare', paths: [], gates: [] });
  // A gate with no job and no summary, in a file with no classes.
  const bare = readGates('gates:\n  - id: x\n    runs: true\n', 'g.yaml');
  assert.deepEqual(bare.classes, []);
  assert.deepEqual([bare.gates[0].job, bare.gates[0].summary], [null, '']);
  assert.deepEqual(readGates('version: 1\n').gates, []);
});

test('runs-on in words: the self-hosted runner, the labels it asks for, or GitHub-hosted', () => {
  assert.equal(runner(null), null);
  assert.deepEqual(runner('ubuntu-24.04'), {
    kind: 'hosted',
    labels: ['ubuntu-24.04'],
    text: 'GitHub-hosted ubuntu-24.04',
  });
  const self = runner("${{ vars.SIG_RUNNER || 'ubuntu-latest' }}");
  assert.deepEqual(self.labels, ['SIG_RUNNER']);
  assert.match(self.text, /^The self-hosted runner the repository variable SIG_RUNNER names/);
  assert.match(self.text, /runs on GitHub-hosted ubuntu-latest\.$/);
  const x64 = runner(
    "${{ vars.SIG_RUNNER && fromJSON(format('[\"{0}\",\"X64\"]', vars.SIG_RUNNER)) " +
      "|| 'ubuntu-latest' }}",
  );
  assert.deepEqual(x64.labels, ['SIG_RUNNER', 'X64']);
  assert.match(x64.text, /\(ADR 0007\), asking also for X64;/);
});

test('a workflow: its name, what it says, its triggers, and every job with its keys', () => {
  const ci = readWorkflow('.github/workflows/ci.yml', CI_YML);
  assert.deepEqual(
    [ci.id, ci.name, ci.about, ci.jobs_note],
    [
      'ci',
      'CI',
      'The gate in front of a merge (ADR 0001).',
      'Every job runs where runs-on routes it (ADR 0001).',
    ],
  );
  assert.deepEqual(ci.triggers, [
    { event: 'pull_request', detail: [] },
    { event: 'workflow_dispatch', detail: [] },
  ]);
  const [build, hosted] = ci.jobs;
  assert.equal(build.about, 'The build, which runs the checks (project.alpha).');
  assert.equal(build.line, 14);
  assert.equal(build.timeout_minutes, 30);
  assert.match(build.runs_on, /^\$\{\{ vars.SIG_RUNNER && fromJSON/);
  assert.deepEqual(build.notes, {
    'runs-on': 'The self-hosted runner, asking for X64.',
    'timeout-minutes': 'Long, for a slow host.',
  });
  assert.deepEqual(build.steps, [
    'actions/checkout@v7',
    'Node',
    'Checks',
    'run: echo one',
    'run: echo three',
  ]);
  assert.deepEqual(
    [hosted.name, hosted.needs, hosted.runner.kind],
    ['hosted', ['build'], 'hosted'],
  );
  const pages = readWorkflow('.github/workflows/pages.yml', PAGES_YML);
  assert.deepEqual(pages.triggers, [
    { event: 'push', detail: ['branches: [main]'] },
    { event: 'workflow_call', detail: ['inputs: sha, base_url'] },
  ]);
  assert.deepEqual(
    pages.jobs.map((j) => [j.id, j.uses, j.needs, j.runner?.kind ?? null]),
    [
      ['ci', './.github/workflows/ci.yml', [], null],
      ['deploy', null, ['ci'], 'self-hosted'],
      ['other', 'someone/else/.github/workflows/x.yml@v1', ['ci', 'deploy'], null],
    ],
  );
  assert.throws(() => readWorkflow('w.yml', 'on:\n  push:\n'), /ci: w.yml: no name/);
  assert.throws(() => readWorkflow('w.yml', 'name: W\n- x\n'), /ci: w.yml:2: not a top-level key/);
});

test("the CI model of a root, and this repository's own", () => {
  const { root } = plant();
  const planted = readCi(root);
  assert.equal(planted.source, GATES);
  assert.deepEqual(
    planted.workflows.map((w) => w.file),
    [`${WORKFLOWS}/ci.yml`, `${WORKFLOWS}/pages.yml`],
  );
  const own = readCi(ROOT);
  assert.ok(own.gates.some((g) => g.id === 'runner-self-test'));
  const flows = Object.fromEntries(own.workflows.map((w) => [w.id, w]));
  assert.ok(flows.ci.triggers.some((t) => t.event === 'pull_request'));
  assert.ok(flows.pages.jobs.some((j) => j.uses === './.github/workflows/ci.yml'));
  // Every job of this repository's workflows runs where runs-on routes it, or calls a workflow.
  for (const w of own.workflows)
    for (const j of w.jobs) assert.ok(j.runner || j.uses, `${w.file}: ${j.id}`);
});

// I037: the surface gates ran only before a deploy and in the hooks, so a green pull request could
// still be refused at deploy. Every gate that needs no network and is not asked at finish names a
// job of the workflow a pull request starts, and that job runs its command as gates.yaml writes it
// (a `just` recipe in it is spelled out by the job's steps); every gate script the deploy runs
// before it publishes, a pull request runs too.
test('every gate a pull request must pass runs in its job of ci.yml, as the deploy runs it', () => {
  const own = readCi(ROOT);
  // A job's lines without comments, whitespace folded: a folded `run: >-` reads as one line.
  const body = (flow, job) => {
    const lines = fs.readFileSync(path.join(ROOT, flow.file), 'utf8').split('\n');
    const next = flow.jobs[flow.jobs.indexOf(job) + 1];
    return lines
      .slice(job.line - 1, next ? next.line - 1 : lines.length)
      .filter((l) => !/^\s*#/.test(l))
      .join(' ')
      .replace(/\s+/g, ' ');
  };
  // Does the text run the command itself, not only a longer one (`x.mjs --self-test`)?
  const runs = (text, c) =>
    new RegExp(`${c.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(?! --)`).test(text);
  const flow = own.workflows.find((w) => w.triggers.some((t) => t.event === 'pull_request'));
  assert.equal(flow.file, `${WORKFLOWS}/ci.yml`);
  const ci = flow.jobs.map((j) => body(flow, j)).join(' ');
  const judged = own.gates.filter((g) => !g.at_finish && !g.network);
  for (const id of ['markdown', 'markdown-self-test', 'surfaces-self-test', 'site-audit',
    'site-audit-self-test']) {
    assert.ok(judged.some((g) => g.id === id), `gate ${id} is judged in pull-request CI`);
  }
  for (const g of judged) {
    const job = flow.jobs.find((j) => j.id === g.job);
    assert.ok(job, `gate ${g.id}: job ${g.job} is no job of ${flow.file}`);
    const commands = g.runs
      .split('&&')
      .map((c) => c.trim())
      .filter((c) => !c.startsWith('just '));
    for (const c of commands) {
      assert.ok(runs(body(flow, job), c), `gate ${g.id}: job ${g.job} does not run \`${c}\``);
    }
  }
  const pages = own.workflows.find((w) => w.id === 'pages');
  const deploy = pages.jobs.find((j) => j.id === 'deploy');
  assert.ok(deploy.needs.includes('surfaces'), 'the deploy needs the surface gates');
  const before = pages.jobs.filter((j) => deploy.needs.includes(j.id));
  // A gate script with its options, as a step runs it (`node scripts/gates/x.mjs --build _site`).
  const command = /(?:node|bash) scripts\/gates\/\S+(?: --[\w-]+(?: _site)?)*/g;
  const scripts = before.flatMap((j) => [...body(pages, j).matchAll(command)].map((m) => m[0]));
  assert.ok(scripts.length >= 5, `the deploy's gates: ${scripts.join(', ')}`);
  for (const c of scripts) assert.ok(runs(ci, c), `the deploy runs \`${c}\`, ci.yml does not`);
});
