import { expect, test, type APIRequestContext } from '@playwright/test';
import { health, operations, providers, type OpenApi } from '../lib/data';
import { baseUrl, expectedSha, site } from '../lib/env';

// The static JSON API (`sig api build`, published by `sig site build` under api/) as a client
// sees it: health names the commit production serves, and the OpenAPI document describes only
// files that exist. A templated path is expanded over its enum, so every provider file is asked.

test('api/health.json names the commit production serves', async ({ request }) => {
  const served = await health(request);
  expect(served).toEqual({ status: 'ok', service: 'sig', commit: expectedSha() });
});

/** Every file an OpenAPI document's paths name, a templated path once per enum value. */
function files(spec: OpenApi): string[] {
  return Object.entries(spec.paths ?? {}).flatMap(([path, item]) => {
    const param = Object.values(item).flatMap((op) => op.parameters ?? [])[0];
    if (!path.includes('{')) return [path];
    const values = param?.schema?.enum ?? [];
    expect(values.length, `${path} enumerates its ${param?.name}`).toBeGreaterThan(0);
    return values.map((v) => path.replace(`{${param!.name}}`, v));
  });
}

async function getJson(request: APIRequestContext, path: string): Promise<unknown> {
  const url = site(path);
  for (let attempt = 1; ; attempt++) {
    const res = await request.get(url);
    // a CDN edge that answers 5xx once is not a missing file; a 4xx is never retried
    if (res.status() >= 500 && attempt < 3) {
      await new Promise((r) => setTimeout(r, attempt * 1000));
      continue;
    }
    expect(res.status(), `${path} answers`).toBe(200);
    expect(res.headers()['content-type'] ?? '', `${path} is JSON`).toContain('json');
    return res.json();
  }
}

test('every OpenAPI path resolves to a served JSON file', async ({ request }) => {
  test.setTimeout(240_000);
  const { spec } = await operations(request);
  expect(spec.openapi, 'OpenAPI 3.1').toMatch(/^3\.1\./);
  expect(spec['x-revision'], 'the document names the served commit').toBe(expectedSha());
  expect(spec.servers?.[0]?.url, 'its server is the base path').toBe(new URL(baseUrl()).pathname);

  const paths = files(spec).map((p) => p.replace(/^\//, ''));
  const list = (await providers(request)).providers;
  expect(
    paths.filter((p) => p.startsWith('api/osint/providers/')).length,
    'one file per provider',
  ).toBe(list.length);

  const index = (await getJson(request, 'api/index.json')) as { revision: string; files: string[] };
  expect(index.revision).toBe(expectedSha());
  expect([...index.files].sort(), 'index.json lists exactly the described files').toEqual(
    [...paths].sort(),
  );

  const failures: string[] = [];
  const queue = [...paths];
  const workers = Array.from({ length: 12 }, async () => {
    for (let path = queue.shift(); path; path = queue.shift()) {
      try {
        const body = await getJson(request, path);
        expect(body, `${path} holds a JSON value`).not.toBeNull();
      } catch (e) {
        failures.push(`${path}: ${(e as Error).message.split('\n')[0]}`);
      }
    }
  });
  await Promise.all(workers);
  expect(failures, `${failures.length} of ${paths.length} described files failed`).toEqual([]);
});
