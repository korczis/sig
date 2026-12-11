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

export interface Counts {
  modules: number;
  lines: number;
  done_percent: number;
  ported_percent: number;
  dropped_percent: number;
}

export interface Ledger {
  schema: string;
  totals: Counts;
  waves: { wave: number; title: string; areas: string[]; counts: Counts }[];
  areas: { id: string; wave: number; status: string; counts: Counts }[];
  modules: { module: string; area: string | null }[];
}

/** api/port.json as published: the port ledger, `sig.port.ledger/v1`. */
export async function ledger(request: APIRequestContext): Promise<Ledger> {
  const res = await request.get(site('api/port.json'));
  expect(res.status(), 'api/port.json answers').toBe(200);
  const json = await res.json();
  expect(json.schema, 'a port ledger').toBe('sig.port.ledger/v1');
  return json;
}
