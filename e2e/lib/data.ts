import { expect, type APIRequestContext } from '@playwright/test';
import { site } from './env';

const METHODS = ['get', 'put', 'post', 'delete', 'options', 'head', 'patch', 'trace'];

export interface Provider {
  id: string;
  name: string;
  live: boolean;
  country?: string | null;
}

/** api/providers.json as published: `{ revision, providers: [...] }`. */
export async function providers(
  request: APIRequestContext,
): Promise<{ revision: string; providers: Provider[] }> {
  const res = await request.get(site('api/providers.json'));
  expect(res.status(), 'api/providers.json answers').toBe(200);
  const json = await res.json();
  expect(Array.isArray(json.providers), 'providers.json holds a providers list').toBe(true);
  return json;
}

/** The operations api/openapi.json declares, as `METHOD path`. */
export async function operations(request: APIRequestContext): Promise<{
  spec: { info?: { title?: string } };
  operations: string[];
}> {
  const res = await request.get(site('api/openapi.json'));
  expect(res.status(), 'api/openapi.json answers').toBe(200);
  const spec = await res.json();
  expect(spec.openapi ?? spec.swagger, 'an OpenAPI document').toBeTruthy();
  const ops = Object.entries(spec.paths ?? {}).flatMap(([path, item]) =>
    Object.keys(item as object)
      .filter((m) => METHODS.includes(m))
      .map((m) => `${m.toUpperCase()} ${path}`),
  );
  return { spec, operations: ops };
}
