import { expect, type APIRequestContext } from '@playwright/test';
import { site } from './env';

const METHODS = ['get', 'put', 'post', 'delete', 'options', 'head', 'patch', 'trace'];

/** The parts of an OpenAPI document the suite reads. */
export interface OpenApi {
  openapi?: string;
  info?: { title?: string };
  servers?: { url: string }[];
  paths?: Record<
    string,
    Record<string, { parameters?: { name: string; schema?: { enum?: string[] } }[] }>
  >;
  'x-revision'?: string;
}

export interface Provider {
  id: string;
  name: string;
  live: boolean;
  country?: string | null;
}

/** api/osint/providers.json as published (`sig api build`): `{ providers, total_count, ... }`. */
export async function providers(request: APIRequestContext): Promise<{ providers: Provider[] }> {
  const res = await request.get(site('api/osint/providers.json'));
  expect(res.status(), 'api/osint/providers.json answers').toBe(200);
  const json = await res.json();
  expect(Array.isArray(json.providers), 'the API lists providers').toBe(true);
  expect(json.total_count, 'total_count counts the list').toBe(json.providers.length);
  return json;
}

/**
 * api/health.json as published: `{ status, service, commit }`, the commit the site was built
 * from. Fetched past the Pages CDN's cache (a fresh query string), as revision.txt is.
 */
export async function health(
  request: APIRequestContext,
): Promise<{ status: string; service: string; commit: string }> {
  const nonce = `${Date.now()}-${Math.random().toString(36).slice(2)}`;
  const res = await request.get(`${site('api/health.json')}?nocache=${nonce}`);
  expect(res.status(), 'api/health.json answers').toBe(200);
  return res.json();
}

/** The operations api/openapi.json declares, as `METHOD path`. */
export async function operations(request: APIRequestContext): Promise<{
  spec: OpenApi;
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
