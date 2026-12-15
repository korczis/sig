// api/projects.json: the owner's public projects related to SIG, derived at build time from the
// GitHub API and never typed:
//   node scripts/projects.mjs <out.json> [--owner korczis] [--exclude sig]
// A project is a public repository of the owner that is neither a fork nor archived, and that is
// supervised by Majordomus (it holds .ai/manifest.yaml) or publishes GitHub Pages. Its description,
// topics and language are the repository's own, as GitHub gives them.
//   - The repositories come from GET /users/<owner>/repos (public ones only, by that endpoint).
//   - .ai/manifest.yaml is asked of the GraphQL API (one query per 100 repositories) when
//     GITHUB_TOKEN is set, else of raw.githubusercontent.com, one HEAD request per repository.
//   - SIG_PROJECTS_FIXTURE names a recorded answer ({fetched_at, repos, supervised}) that replaces
//     the network: the tests' fixture (scripts/fixtures/github.json) or an offline build.
// Any failure of the API refuses the build with the reason (exit 1): the page never shows a list
// it could not derive. Node only, no dependency.
import fs from 'node:fs';
import { pathToFileURL } from 'node:url';

export const SCHEMA = 'sig/projects/v1';
export const OWNER = 'korczis';
export const EXCLUDE = 'sig';
const API = 'https://api.github.com';
const RAW = 'https://raw.githubusercontent.com';
const MANIFEST = '.ai/manifest.yaml';
const PAGE = 100;
const PARALLEL = 8;

function refuse(reason) {
  throw new Error(`projects: ${reason}`);
}

function headers(token, extra = {}) {
  const h = { accept: 'application/vnd.github+json', 'user-agent': 'sig-site-build', ...extra };
  if (token) h.authorization = `Bearer ${token}`;
  return h;
}

async function answered(response, what) {
  if (response.ok) return response;
  const body = (await response.text()).slice(0, 200);
  const hint = response.status === 401 || response.status === 403
    ? ' (a rate limit or a bad token: set GITHUB_TOKEN to a valid token)'
    : '';
  return refuse(`${what} answered HTTP ${response.status}${hint}: ${body}`);
}

/** Every repository GET /users/<owner>/repos lists, page by page. */
export async function listRepos(owner, { fetch, token }) {
  const repos = [];
  let batch = [];
  let page = 0;
  do {
    page += 1;
    const url = `${API}/users/${owner}/repos?type=owner&per_page=${PAGE}&page=${page}`;
    const response = await answered(await fetch(url, { headers: headers(token) }), url);
    batch = await response.json();
    if (!Array.isArray(batch)) refuse(`${url} did not answer a list`);
    repos.push(...batch);
  } while (batch.length === PAGE);
  return repos;
}

/** The names among `names` whose default branch holds .ai/manifest.yaml, by GraphQL. */
async function manifestsByGraphql(owner, names, { fetch, token }) {
  const found = new Set();
  for (let i = 0; i < names.length; i += PAGE) {
    const batch = names.slice(i, i + PAGE);
    const fields = batch.map(
      (name, j) =>
        `r${j}: repository(owner: ${JSON.stringify(owner)}, name: ${JSON.stringify(name)}) ` +
        `{ name manifest: object(expression: "HEAD:${MANIFEST}") { __typename } }`,
    );
    const url = `${API}/graphql`;
    const response = await fetch(url, {
      method: 'POST',
      headers: headers(token, { 'content-type': 'application/json' }),
      body: JSON.stringify({ query: `query { ${fields.join(' ')} }` }),
    });
    const answer = await (await answered(response, url)).json();
    if (answer.errors?.length) refuse(`${url}: ${answer.errors.map((e) => e.message).join('; ')}`);
    for (const repo of Object.values(answer.data ?? {})) if (repo?.manifest) found.add(repo.name);
  }
  return found;
}

/** The same, one HEAD request per repository to raw.githubusercontent.com (no token needed). */
async function manifestsByRaw(owner, names, { fetch }) {
  const found = new Set();
  const queue = [...names];
  async function worker() {
    for (let name = queue.shift(); name !== undefined; name = queue.shift()) {
      const url = `${RAW}/${owner}/${name}/HEAD/${MANIFEST}`;
      const response = await fetch(url, { method: 'HEAD' });
      if (response.status === 200) found.add(name);
      else if (response.status !== 404) refuse(`${url} answered HTTP ${response.status}`);
    }
  }
  await Promise.all(Array.from({ length: PARALLEL }, worker));
  return found;
}

export function manifests(owner, names, io) {
  return io.token ? manifestsByGraphql(owner, names, io) : manifestsByRaw(owner, names, io);
}

const candidate = (r) => !r.fork && !r.archived && r.visibility === 'public';

function httpUrl(value) {
  return typeof value === 'string' && /^https?:\/\/[^\s"'<>]+$/.test(value) ? value : null;
}

/** The Pages address GitHub serves a repository's site at. */
export function pagesUrl(owner, name) {
  const hub = `${owner}.github.io`.toLowerCase();
  return name.toLowerCase() === hub ? `https://${hub}/` : `https://${hub}/${name}/`;
}

/** The projects among `repos`: candidates that are supervised or have Pages, newest push first. */
export function select(repos, supervised, { owner, exclude }) {
  return repos
    .filter((r) => candidate(r) && r.name !== exclude && (r.has_pages || supervised.has(r.name)))
    .map((r) => {
      const url = `https://github.com/${owner}/${r.name}`;
      if (r.html_url !== url) refuse(`${r.name}: html_url ${r.html_url} is not ${url}`);
      return {
        name: r.name,
        description: r.description ?? '',
        url,
        pages: r.has_pages ? pagesUrl(owner, r.name) : null,
        homepage: httpUrl(r.homepage),
        topics: Array.isArray(r.topics) ? r.topics : [],
        language: r.language ?? null,
        supervised: supervised.has(r.name),
        pushed_at: r.pushed_at,
      };
    })
    .sort((a, b) => b.pushed_at.localeCompare(a.pushed_at) || a.name.localeCompare(b.name));
}

/** The document of api/projects.json. */
export async function projects({ owner = OWNER, exclude = EXCLUDE, fixture, fetch, token, now }) {
  let repos;
  let supervised;
  let fetchedAt;
  if (fixture) {
    ({ repos, fetched_at: fetchedAt } = fixture);
    supervised = new Set(fixture.supervised);
  } else {
    repos = await listRepos(owner, { fetch, token });
    const names = repos.filter(candidate).map((r) => r.name);
    supervised = await manifests(owner, names, { fetch, token });
    fetchedAt = now();
  }
  const list = select(repos, supervised, { owner, exclude });
  if (!list.length) refuse(`no public project of ${owner} is supervised or has Pages`);
  return {
    schema: SCHEMA,
    owner,
    hub: pagesUrl(owner, `${owner}.github.io`),
    source: `${API}/users/${owner}/repos`,
    fetched_at: fetchedAt,
    projects: list,
  };
}

function option(argv, name, fallback) {
  const at = argv.indexOf(name);
  return at >= 0 ? argv[at + 1] : fallback;
}

/** The command line; returns the exit code. */
export async function main(argv, env = process.env, io = {}) {
  const err = io.err ?? process.stderr;
  const args = argv.filter((a, i) => !a.startsWith('--') && !argv[i - 1]?.startsWith('--'));
  if (args.length !== 1) {
    err.write('usage: node scripts/projects.mjs <out.json> [--owner NAME] [--exclude REPO]\n');
    return 2;
  }
  try {
    const fixture = env.SIG_PROJECTS_FIXTURE
      ? JSON.parse(fs.readFileSync(env.SIG_PROJECTS_FIXTURE, 'utf8'))
      : null;
    const doc = await projects({
      owner: option(argv, '--owner', OWNER),
      exclude: option(argv, '--exclude', EXCLUDE),
      fixture,
      fetch: io.fetch ?? globalThis.fetch,
      token: env.GITHUB_TOKEN || null,
      now: () => new Date().toISOString(),
    });
    fs.writeFileSync(args[0], `${JSON.stringify(doc, null, 2)}\n`);
    const from = fixture ? `the fixture ${env.SIG_PROJECTS_FIXTURE}` : doc.source;
    err.write(`projects: ${doc.projects.length} projects from ${from} -> ${args[0]}\n`);
    return 0;
  } catch (e) {
    err.write(`${e.message}\n`);
    return 1;
  }
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = await main(process.argv.slice(2));
}
