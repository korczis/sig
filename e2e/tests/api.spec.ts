import { expect, test } from '@playwright/test';
import { Ajv2020 } from 'ajv/dist/2020';

// The static API (api/): every path of api/openapi.json is served and valid against the schema of
// its 200 response, read as a client reads it. scripts/api.mjs already refused a build where the
// files under api/ and the document's paths differ; this judges the content, in CI and on
// production (verify.yml).
const expected = process.env.EXPECTED_SHA;

type Media = { schema: object };
type Doc = {
  openapi: string;
  paths: Record<string, { get: { responses: { 200: { content: Record<string, Media> } } } }>;
};

test('every file of api/ matches its schema in api/openapi.json', async ({ request }) => {
  const response = await request.get('api/openapi.json');
  expect(response.ok(), 'api/openapi.json answers').toBe(true);
  expect(response.headers()['content-type']).toContain('application/json');
  const doc = (await response.json()) as Doc;
  expect(doc.openapi).toMatch(/^3\.1\./);
  expect(Object.keys(doc.paths).sort()).toEqual([
    '/api/ci.json',
    '/api/features.json',
    '/api/health.json',
    '/api/knowledge.json',
    '/api/mcp.json',
    '/api/openapi.json',
    '/api/projects.json',
    '/api/search.json',
    '/api/webmcp.json',
  ]);

  // OpenAPI 3.1 schemas are JSON Schema 2020-12; the document is the base of its own $refs.
  const ajv = new Ajv2020({ strict: false, allErrors: true });
  ajv.addSchema(doc, 'openapi.json');
  for (const [path, item] of Object.entries(doc.paths)) {
    const schema = item.get.responses[200].content['application/json'].schema;
    const media = 'get/responses/200/content/application~1json/schema';
    const pointer = `/paths/${path.replaceAll('/', '~1')}/${media}`;
    const validate = ajv.compile({ $ref: `openapi.json#${pointer}` });
    const file = await request.get(path.slice(1));
    expect(file.ok(), `${path} answers`).toBe(true);
    expect(file.headers()['content-type'], path).toContain('application/json');
    const body = await file.json();
    const errors = validate(body) ? [] : validate.errors;
    expect(errors, `${path} against ${JSON.stringify(schema)}`).toEqual([]);
  }
});

test('api/knowledge.json is this repository\'s public layer at the commit', async ({ request }) => {
  const health = await (await request.get('api/health.json')).json();
  if (expected) expect(health.commit, 'the API is built from the commit under test').toBe(expected);
  const knowledge = await (await request.get('api/knowledge.json')).json();
  expect(knowledge.commit, 'the knowledge is from the build\'s commit').toBe(health.commit);
  expect(knowledge.domain).toBe('public');
  const paths: string[] = knowledge.records.map((r: { path: string }) => r.path);
  expect(paths.length).toBeGreaterThan(10);
  for (const p of paths) {
    expect(p.startsWith('.ai/repo/') && !p.startsWith('.ai/repo/rules/vendor/'), p).toBe(true);
  }
  expect(paths.some((p) => p.startsWith('.ai/repo/adrs/0006-'))).toBe(true);
  // Never the scan's temporary root nor the build's checkout.
  const text = JSON.stringify(knowledge);
  for (const leak of ['/var/folders/', '/private/var/', '/home/runner/work/']) {
    expect(text.includes(leak), leak).toBe(false);
  }
});

test('the derived files agree with the build and with each other', async ({ request }) => {
  const get = async (file: string) => (await request.get(file)).json();
  const health = await get('api/health.json');
  const features = await get('api/features.json');
  expect(features.commit, 'the features are from the build\'s commit').toBe(health.commit);
  for (const f of features.features) {
    expect(Object.keys(f.cells).sort()).toEqual([...features.columns].sort());
  }
  const gaps = features.features.flatMap((f: { cells: Record<string, { state: string }> }) =>
    Object.values(f.cells).filter((c) => c.state === 'gap'),
  );
  expect(features.gaps).toBe(gaps.length);
  // Related projects: the owner's public repositories only, never this one.
  const projects = await get('api/projects.json');
  expect(projects.projects.length).toBeGreaterThan(0);
  for (const p of projects.projects) {
    expect(p.url).toBe(`https://github.com/korczis/${p.name}`);
    expect(p.name).not.toBe('sig');
    expect(p.supervised || p.pages !== null, p.name).toBe(true);
  }
  // The WebMCP tools: every schema resolved, every tool read-only.
  const webmcp = await get('api/webmcp.json');
  expect(webmcp.api).toBe('https://github.com/webmachinelearning/webmcp');
  for (const tool of webmcp.tools) {
    expect(JSON.stringify(tool)).not.toContain('$ref');
    expect(tool.inputSchema.type).toBe('object');
    expect(tool.annotations).toEqual({ readOnlyHint: true });
  }
  // The local MCP server's tools, read from its source at the build's commit.
  const mcp = await get('api/mcp.json');
  expect(mcp.commit, 'the MCP tools are from the build\'s commit').toBe(health.commit);
  expect(mcp.source).toBe(
    `https://github.com/korczis/sig/blob/${health.commit}/crates/sig-cli/src/mcp/mod.rs`,
  );
  const names = mcp.tools.map((t: { name: string }) => t.name);
  expect(new Set(names).size, 'every tool once').toBe(names.length);
  for (const tool of mcp.tools) {
    for (const r of tool.required) expect(tool.arguments, `${tool.name}: ${r}`).toContain(r);
  }
});
