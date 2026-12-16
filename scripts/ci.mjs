// The CI model of SIG as data, read from the files that define it and never typed twice (issues
// I032, I034): the gates of .ai/repo/ci/gates.yaml, each with the comment written above it, and
// the workflows of .github/workflows/*.yml, each with its triggers and its jobs (what each needs,
// where `runs-on` routes it, its timeout, the workflow it calls, its steps, and the comments
// written above its keys). scripts/page.mjs reads it into the data scripts/routes.mjs derives a
// page per gate, workflow and job from, and api/ci.json serves it.
//
// A workflow is read line by line, as the workflows of this repository are written: two-space
// indentation, a job's keys four spaces in, its steps `      - name:` or `      - uses:`, and a
// folded `runs-on: >-` continued by deeper lines. Node only, no dependency.
import fs from 'node:fs';
import path from 'node:path';
import { parse, value } from './yaml.mjs';

export const GATES = '.ai/repo/ci/gates.yaml';
export const WORKFLOWS = '.github/workflows';

function refuse(reason) {
  throw new Error(`ci: ${reason}`);
}

const comment = (line) => /^\s*#\s?(.*)$/.exec(line)?.[1];
const indentOf = (line) => line.length - line.trimStart().length;

/** The gates of gates.yaml, each with its line and the comment written above it. */
export function readGates(text, file = GATES) {
  const doc = parse(text, file);
  const above = new Map();
  let notes = [];
  text.split('\n').forEach((line, i) => {
    const c = /^ {2}#/.test(line) ? comment(line) : undefined;
    const id = /^ {2}- id:\s*(\S+)/.exec(line);
    if (c !== undefined) notes.push(c);
    else if (id) {
      above.set(id[1], { line: i + 1, note: notes.join(' ') });
      notes = [];
    } else notes = [];
  });
  const classes = (doc.classes ?? []).map((c) => ({
    id: c.id,
    paths: c.paths ?? [],
    gates: c.gates ?? [],
  }));
  const gates = (doc.gates ?? []).map((g) => ({
    id: g.id,
    job: g.job ?? null,
    runs: g.runs,
    summary: g.summary ?? '',
    at_finish: g['at-finish'] === true,
    network: g.network === true,
    note: above.get(g.id).note,
    line: above.get(g.id).line,
    classes: classes.filter((c) => c.gates.includes(g.id)).map((c) => c.id),
  }));
  return { file, gates, classes };
}

/** Where a `runs-on` expression routes a job, in words, with the labels it asks for. */
export function runner(expr) {
  if (!expr) return null;
  const fallback = /\|\|\s*'([^']+)'\s*\}\}\s*$/.exec(expr)?.[1];
  if (!/vars\.SIG_RUNNER/.test(expr)) {
    return { kind: 'hosted', labels: [expr], text: `GitHub-hosted ${expr}` };
  }
  const extra = (/format\('\[([^\]]*)\]'/.exec(expr)?.[1] ?? '')
    .split(',')
    .map((x) => x.trim().replace(/^"|"$/g, ''))
    .filter((x) => x && x !== '{0}');
  const labels = ['SIG_RUNNER', ...extra];
  const also = extra.length ? `, asking also for ${extra.join(' and ')}` : '';
  return {
    kind: 'self-hosted',
    labels,
    text:
      `The self-hosted runner the repository variable SIG_RUNNER names (ADR 0007)${also}; ` +
      `a pull request from a fork, or every job while SIG_RUNNER is unset, runs on ` +
      `GitHub-hosted ${fallback}.`,
  };
}

/** One workflow file: its name, what it says, its triggers and its jobs. */
export function readWorkflow(file, text) {
  const lines = text.split('\n');
  const wf = {
    id: path.posix.basename(file).replace(/\.ya?ml$/, ''),
    file,
    name: null,
    about: '',
    jobs_note: '',
    triggers: [],
    jobs: [],
  };
  let section = null;
  let notes = [];
  let job = null;
  let key = null; // the key of the job whose deeper lines are being read
  let trigger = null;
  let step = null;
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const indent = indentOf(line);
    const c = comment(line);
    if (!line.trim()) {
      notes = [];
      continue;
    }
    if (c !== undefined) {
      notes.push(c);
      continue;
    }
    if (indent === 0) {
      const m = /^([\w-]+):\s*(.*)$/.exec(line);
      if (!m) refuse(`${file}:${i + 1}: not a top-level key: ${line}`);
      section = m[1];
      if (section === 'name') wf.name = value(m[2]);
      if (section === 'on') wf.about = notes.join(' ');
      if (section === 'jobs') wf.jobs_note = notes.join(' ');
      notes = [];
      continue;
    }
    if (section === 'on') {
      const m = /^([\w-]+):\s*(.*)$/.exec(line.trim());
      // An event, its settings (`branches: [main]`), and the names of a block (`inputs:`).
      if (indent === 2) wf.triggers.push((trigger = { event: m[1], detail: [] }));
      else if (indent === 4) trigger.detail.push({ key: m[1], value: m[2], names: [] });
      else if (indent === 6) trigger.detail.at(-1).names.push(m[1]);
      notes = [];
      continue;
    }
    if (section !== 'jobs') continue;
    if (indent === 2) {
      const id = /^([\w-]+):\s*$/.exec(line.trim())[1];
      job = {
        id,
        line: i + 1,
        name: id,
        about: notes.join(' '),
        needs: [],
        runs_on: null,
        timeout_minutes: null,
        uses: null,
        steps: [],
        notes: {},
      };
      wf.jobs.push(job);
      notes = [];
      key = null;
      continue;
    }
    if (indent === 4) {
      const m = /^([\w-]+):\s*(.*)$/.exec(line.trim());
      key = m[1];
      if (notes.length) job.notes[key] = notes.join(' ');
      notes = [];
      const v = m[2];
      if (key === 'name') job.name = value(v);
      else if (key === 'needs') job.needs = [value(v)].flat();
      else if (key === 'timeout-minutes') job.timeout_minutes = value(v);
      else if (key === 'uses') job.uses = value(v);
      else if (key === 'runs-on') job.runs_on = /^>-?$/.test(v) ? '' : value(v);
      continue;
    }
    notes = [];
    if (key === 'runs-on') job.runs_on = `${job.runs_on} ${line.trim()}`.trim();
    else if (key === 'steps') {
      const start = /^- (name|uses|run):\s*(.*)$/.exec(line.trim());
      const named = /^name:\s*(.*)$/.exec(line.trim());
      if (indent === 6 && start) {
        step = { name: start[1] === 'name' ? value(start[2]) : null, uses: null };
        if (start[1] === 'uses') step.uses = value(start[2]);
        // A nameless script is named by its first line (a block's first line follows it).
        const first = /^[|>]-?$/.test(start[2]) ? lines[i + 1].trim() : start[2];
        if (start[1] === 'run') step.name = `run: ${first}`;
        job.steps.push(step);
      } else if (indent === 8 && named && !step.name) step.name = value(named[1]);
    }
  }
  if (!wf.name) refuse(`${file}: no name`);
  for (const t of wf.triggers) {
    t.detail = t.detail.map((d) => `${d.key}: ${d.value || d.names.join(', ')}`);
  }
  for (const j of wf.jobs) {
    j.runner = runner(j.runs_on);
    j.steps = j.steps.map((s) => s.name ?? s.uses);
  }
  return wf;
}

/** The CI model of the repository at `root`: its gates, classes and workflows. */
export function readCi(root) {
  const { gates, classes } = readGates(fs.readFileSync(path.join(root, GATES), 'utf8'));
  const dir = path.join(root, WORKFLOWS);
  const workflows = fs
    .readdirSync(dir)
    .filter((f) => /\.ya?ml$/.test(f))
    .sort()
    .map((f) =>
      readWorkflow(`${WORKFLOWS}/${f}`, fs.readFileSync(path.join(dir, f), 'utf8')),
    );
  return { source: GATES, gates, classes, workflows };
}
