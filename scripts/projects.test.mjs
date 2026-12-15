// Tests of scripts/projects.mjs (node --test; CI requires every line of it to run). The network is
// a fake fetch that answers like the GitHub API, and scripts/fixtures/github.json is the recorded
// answer that SIG_PROJECTS_FIXTURE reads: nothing here reaches GitHub.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { listRepos, main, manifests, pagesUrl, projects, SCHEMA, select } from './projects.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const FIXTURE = join(ROOT, 'scripts', 'fixtures', 'github.json');
const fixture = JSON.parse(readFileSync(FIXTURE, 'utf8'));
const NOW = () => '2026-12-14T13:00:00.000Z';

function sink() {
  const s = { text: '', write: (t) => { s.text += t; } };
  return s;
}

const answer = (status, body) => ({
  ok: status >= 200 && status < 300,
  status,
  json: async () => body,
  text: async () => (typeof body === 'string' ? body : JSON.stringify(body)),
});

/** A fake GitHub: the fixture's repositories over pages of `page`, manifests by name. */
function github({ supervised = new Set(fixture.supervised), fail = null, page = 100 } = {}) {
  const calls = [];
  const fetch = async (url, init = {}) => {
    calls.push({ url, init });
    if (fail?.(url)) return fail(url);
    const u = new URL(url);
    if (u.pathname === '/users/korczis/repos') {
      const n = Number(u.searchParams.get('page'));
      const all = fixture.repos;
      // Two full pages of 100 and a short one: the listing pages until a short page.
      const full = [...all, ...Array(100 - all.length).fill(all[7])];
      if (page === 100 && n === 1) return answer(200, full);
      const extra = { ...all[7], name: 'example-plain-2' };
      extra.html_url = 'https://github.com/korczis/example-plain-2';
      if (page === 100 && n === 2) return answer(200, [extra]);
      return answer(200, []);
    }
    if (u.pathname === '/graphql') {
      const query = JSON.parse(init.body).query;
      const data = {};
      for (const m of query.matchAll(/(r\d+): repository\(owner: "korczis", name: "([^"]+)"\)/g)) {
        data[m[1]] = { name: m[2], manifest: supervised.has(m[2]) ? { __typename: 'Blob' } : null };
      }
      data.missing = null;
      return answer(200, { data });
    }
    if (u.hostname === 'raw.githubusercontent.com') {
      const name = u.pathname.split('/')[2];
      return answer(supervised.has(name) ? 200 : 404, '');
    }
    return answer(404, 'unexpected');
  };
  return { fetch, calls };
}

test('select keeps public non-fork non-archived projects that are supervised or have Pages', () => {
  const rules = { owner: 'korczis', exclude: 'sig' };
  const list = select(fixture.repos, new Set(fixture.supervised), rules);
  assert.deepEqual(
    list.map((p) => p.name),
    ['example-supervised-pages', 'example-supervised', 'korczis.github.io', 'example-pages'],
  );
  const [first, supervisedOnly, hub, pagesOnly] = list;
  assert.deepEqual(first, {
    name: 'example-supervised-pages',
    description: 'A supervised project with a site <b>and markup</b>',
    url: 'https://github.com/korczis/example-supervised-pages',
    pages: 'https://korczis.github.io/example-supervised-pages/',
    homepage: 'https://example.invalid/',
    topics: ['majordomus', 'site'],
    language: 'Rust',
    supervised: true,
    pushed_at: '2026-12-13T10:00:00Z',
  });
  assert.equal(supervisedOnly.pages, null);
  assert.equal(supervisedOnly.description, '', 'a null description is empty');
  assert.deepEqual(supervisedOnly.topics, [], 'missing topics are none');
  assert.equal(supervisedOnly.language, null);
  assert.equal(hub.pages, 'https://korczis.github.io/', "the owner's hub is the site's root");
  assert.equal(hub.homepage, null, 'a javascript: homepage never reaches the page');
  assert.equal(pagesOnly.supervised, false);
  assert.equal(pagesOnly.homepage, null, 'an empty homepage is none');
  const bad = [{ ...fixture.repos[0], html_url: 'https://evil.invalid/x' }];
  assert.throws(() => select(bad, new Set(), { owner: 'korczis', exclude: 'sig' }), /is not https/);
});

test('pagesUrl is the root for the hub and a path for every other repository', () => {
  assert.equal(pagesUrl('korczis', 'Korczis.GitHub.io'), 'https://korczis.github.io/');
  assert.equal(pagesUrl('korczis', 'algoglyph'), 'https://korczis.github.io/algoglyph/');
});

test('listRepos pages until a short page, with the token when there is one', async () => {
  const gh = github();
  const repos = await listRepos('korczis', { fetch: gh.fetch, token: 't0k' });
  assert.equal(repos.length, 101);
  assert.equal(gh.calls.length, 2);
  assert.equal(gh.calls[0].init.headers.authorization, 'Bearer t0k');
  const anon = github();
  await listRepos('korczis', { fetch: anon.fetch, token: null });
  assert.equal(anon.calls[0].init.headers.authorization, undefined);
});

test('manifests asks GraphQL with a token and raw.githubusercontent.com without', async () => {
  const names = Array.from({ length: 150 }, (_, i) => `repo-${i}`).concat(['example-supervised']);
  const supervised = new Set(['repo-3', 'repo-120', 'example-supervised']);
  const gql = github({ supervised });
  assert.deepEqual(
    [...(await manifests('korczis', names, { fetch: gql.fetch, token: 't' }))].sort(),
    ['example-supervised', 'repo-120', 'repo-3'],
  );
  assert.equal(gql.calls.length, 2, 'one GraphQL query per 100 repositories');
  assert.equal(gql.calls[0].init.method, 'POST');
  const raw = github({ supervised });
  assert.deepEqual(
    [...(await manifests('korczis', names, { fetch: raw.fetch, token: null }))].sort(),
    ['example-supervised', 'repo-120', 'repo-3'],
  );
  assert.equal(raw.calls.length, names.length, 'one HEAD request per repository');
  assert.ok(raw.calls.every((c) => c.init.method === 'HEAD'));
});

test('every failure of the API refuses, with the reason', async () => {
  const io = (fail) => ({ fetch: github({ fail }).fetch, token: 't', now: NOW });
  const listing = (status, body) => (url) =>
    url.includes('/repos?') ? answer(status, body) : null;
  await assert.rejects(
    projects(io(listing(403, 'API rate limit exceeded'))),
    /HTTP 403 \(a rate limit or a bad token: set GITHUB_TOKEN to a valid token\): API rate/,
  );
  await assert.rejects(projects(io(listing(500, 'boom'))), /answered HTTP 500: boom/);
  await assert.rejects(projects(io(listing(200, { message: 'x' }))), /did not answer a list/);
  const gql = (body) => (url) => (url.endsWith('/graphql') ? answer(200, body) : null);
  await assert.rejects(projects(io(gql({ errors: [{ message: 'bad query' }] }))), /bad query/);
  const unsupervised = await projects(io(gql({})));
  assert.ok(unsupervised.projects.every((p) => !p.supervised), 'no data, no manifest');
  const raw = (url) => (url.includes('raw.githubusercontent') ? answer(503, '') : null);
  await assert.rejects(
    projects({ fetch: github({ fail: raw }).fetch, token: null, now: NOW }),
    /raw\.githubusercontent\.com\/korczis\/.+ answered HTTP 503/,
  );
  await assert.rejects(
    projects({ fixture: { ...fixture, repos: [] } }),
    /no public project of korczis is supervised or has Pages/,
  );
});

test('projects derives the document from the API or the fixture', async () => {
  const live = await projects({ ...github(), token: 't', now: NOW });
  assert.equal(live.schema, SCHEMA);
  assert.equal(live.owner, 'korczis');
  assert.equal(live.hub, 'https://korczis.github.io/');
  assert.equal(live.source, 'https://api.github.com/users/korczis/repos');
  assert.equal(live.fetched_at, NOW());
  assert.ok(live.projects.some((p) => p.name === 'example-supervised'));
  const recorded = await projects({ fixture });
  assert.equal(recorded.fetched_at, fixture.fetched_at);
  assert.equal(recorded.projects.length, 4);
  const other = await projects({ fixture, owner: 'korczis', exclude: 'example-pages' });
  const names = other.projects.map((p) => p.name);
  assert.ok(names.includes('sig') && !names.includes('example-pages'), 'the excluded one only');
});

test('the command line writes api/projects.json, refuses bad use, reports a failure', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'sig-projects-'));
  const out = join(dir, 'projects.json');
  let err = sink();
  assert.equal(await main([out], { SIG_PROJECTS_FIXTURE: FIXTURE }, { err }), 0);
  assert.equal(JSON.parse(readFileSync(out, 'utf8')).projects.length, 4);
  assert.match(err.text, /4 projects from the fixture/);
  err = sink();
  const gh = github();
  const argv = [out, '--exclude', 'example-pages'];
  const code = await main(argv, { GITHUB_TOKEN: 't' }, { err, fetch: gh.fetch });
  assert.equal(code, 0);
  assert.match(err.text, /from https:\/\/api\.github\.com\/users\/korczis\/repos/);
  const written = JSON.parse(readFileSync(out, 'utf8')).projects;
  assert.ok(written.every((p) => p.name !== 'example-pages'));
  err = sink();
  const failing = github({ fail: () => answer(401, 'Bad credentials') });
  assert.equal(await main([out], { GITHUB_TOKEN: 'bad' }, { err, fetch: failing.fetch }), 1);
  assert.match(err.text, /HTTP 401/);
  err = sink();
  assert.equal(await main([], {}, { err }), 2);
  assert.match(err.text, /^usage:/);
  // The module runs as a command too, reading its environment and writing to stderr.
  const script = join(ROOT, 'scripts', 'projects.mjs');
  const r = spawnSync(process.execPath, [script, out, '--owner', 'korczis'], {
    encoding: 'utf8',
    env: { ...process.env, SIG_PROJECTS_FIXTURE: FIXTURE },
  });
  assert.equal(r.status, 0, r.stderr);
  const usage = spawnSync(process.execPath, [script], { encoding: 'utf8' });
  assert.equal(usage.status, 2);
});
