import { expect, test, type Page } from '@playwright/test';
import { consoleErrors, coverage } from './coverage';

// WebMCP (site/src/webmcp.js, site/src/tools.js): the page registers the tools of api/webmcp.json
// with the browser's agent through document.modelContext.registerTool() (the explainer,
// https://github.com/webmachinelearning/webmcp), or navigator.modelContext in earlier drafts, and
// publishes them on window.sigTools in every browser. No shipped browser exposes WebMCP without a
// flag or an origin trial, so a fake modelContext, installed before the page's scripts run, plays
// the agent; the tools themselves are real: know_search ranks the public records with
// sig_core.wasm.

type Result = {
  content: { type: string; text: string }[];
  structuredContent?: any;
  isError?: boolean;
};

/** A fake WebMCP on document (the explainer) or navigator (an earlier draft); `refuse` names a
 * tool whose registration the browser refuses, as under the Permissions Policy `tools`. The
 * address can change both for one load: ?refuse=<tool>, and ?nowebmcp for a browser without. */
async function fakeWebmcp(page: Page, where: 'document' | 'navigator', refuse = '') {
  await page.addInitScript(
    ([at, given]) => {
      const params = new URLSearchParams(location.search);
      if (params.has('nowebmcp')) return;
      const refused = params.get('refuse') ?? given;
      const registered: any[] = [];
      (window as any).__registered = registered;
      const api = {
        async registerTool(tool: any, options: any) {
          if (tool.name === refused) {
            throw new DOMException('tools is not allowed here', 'NotAllowedError');
          }
          registered.push({ tool, options });
        },
      };
      Object.defineProperty(at === 'document' ? document : navigator, 'modelContext', {
        value: api,
        configurable: true,
      });
    },
    [where, refuse] as const,
  );
}

/** Calls a registered tool as the agent does: its execute(), with the arguments. */
function callRegistered(page: Page, name: string, args: object): Promise<Result> {
  return page.evaluate(
    ([n, a]) => {
      const found = (window as any).__registered.find((r: any) => r.tool.name === n);
      return found.tool.execute(a, {});
    },
    [name, args] as const,
  );
}

const callLocal = (page: Page, name: string, args?: object): Promise<Result> =>
  page.evaluate(([n, a]) => (window as any).sigTools.call(n, a), [name, args] as const);

const status = (page: Page) => page.locator('#webmcp-status');

test('the page registers every tool of api/webmcp.json with WebMCP', async ({ page }) => {
  const errors = consoleErrors(page);
  await fakeWebmcp(page, 'document');
  const catalogue = await (await page.request.get('api/webmcp.json')).json();
  const names = catalogue.tools.map((t: { name: string }) => t.name);
  await page.goto('./#api');
  await expect(status(page)).toHaveAttribute('data-state', 'registered');
  await expect(status(page)).toHaveText(
    `This browser has WebMCP: ${names.length} tools registered through document.modelContext ` +
      `(${names.join(', ')}).`,
  );
  const registered = await page.evaluate(() =>
    (window as any).__registered.map((r: any) => ({
      name: r.tool.name,
      title: r.tool.title,
      description: r.tool.description,
      inputSchema: r.tool.inputSchema,
      annotations: r.tool.annotations,
      execute: typeof r.tool.execute,
      signal: r.options && 'signal' in r.options,
    })),
  );
  expect(registered.map((r: { name: string }) => r.name)).toEqual(names);
  for (const [i, r] of registered.entries()) {
    const declared = catalogue.tools[i];
    expect(r).toMatchObject({
      title: declared.title,
      description: declared.description,
      inputSchema: declared.inputSchema,
      annotations: { readOnlyHint: true },
      execute: 'function',
      signal: true,
    });
  }
  // The tools table on the page lists the same tools.
  const rows = page.locator('#api table').nth(1).locator('tbody th');
  await expect(rows).toHaveText(names);
  expect(errors).toEqual([]);
});

test('know_search answers with records ranked by the real wasm, each cited', async ({ page }) => {
  await fakeWebmcp(page, 'document');
  await page.goto('./');
  await expect(status(page)).toHaveAttribute('data-state', 'registered');
  const knowledge = await (await page.request.get('api/knowledge.json')).json();
  const found = await callRegistered(page, 'know_search', { query: 'receptionist', limit: 3 });
  expect(found.isError).toBeUndefined();
  expect(found.content[0].type).toBe('text');
  const result = JSON.parse(found.content[0].text);
  expect(result).toEqual(found.structuredContent);
  expect(result.query).toBe('receptionist');
  expect(result.commit).toBe(knowledge.commit);
  expect(result.records).toBe(knowledge.records.length);
  expect(result.hits.length).toBeGreaterThan(0);
  expect(result.hits.length).toBeLessThanOrEqual(3);
  const paths = new Set(knowledge.records.map((r: { path: string }) => r.path));
  for (const hit of result.hits) {
    expect(paths.has(hit.path), hit.path).toBe(true);
    expect(hit.url).toBe(`https://github.com/korczis/sig/blob/${knowledge.commit}/${hit.path}`);
    expect(hit.score).toBeGreaterThan(0);
    expect(hit.matched).toContain('receptionist');
  }
  // know_ask cites the same ranking: its answer is the best record's.
  const asked = (await callRegistered(page, 'know_ask', { question: 'receptionist' }))
    .structuredContent;
  expect(asked.citations[0].path).toBe(result.hits[0].path);
  expect(asked.answer).toBe(`${result.hits[0].summary || result.hits[0].title} [1]`);
  // An invalid call is answered as an error the agent can correct.
  const invalid = await callRegistered(page, 'know_search', { query: '', limit: 99 });
  expect(invalid.isError).toBe(true);
  expect(invalid.content[0].text).toBe(
    'know_search: input.query is shorter than 1; input.limit is above 50',
  );
});

test('the data tools serve the static API, filtered', async ({ page }) => {
  await page.goto('./');
  await expect(status(page)).toHaveAttribute('data-state', 'local');
  const get = async (f: string) => (await page.request.get(f)).json();
  const [health, features, projects] = await Promise.all(
    ['api/health.json', 'api/features.json', 'api/projects.json'].map(get),
  );
  expect((await callLocal(page, 'get_health', {})).structuredContent).toEqual(health);
  // the first surface with a gap, or the first surface when none is left (an empty answer)
  const column =
    features.columns.find((c: string) =>
      features.features.some((f: any) => f.cells[c].state === 'gap'),
    ) ?? features.columns[0];
  const gaps = (await callLocal(page, 'list_features', { gap: column })).structuredContent;
  expect(gaps.features.map((f: any) => f.id)).toEqual(
    features.features.filter((f: any) => f.cells[column].state === 'gap').map((f: any) => f.id),
  );
  expect(gaps.gaps).toBeGreaterThanOrEqual(gaps.features.length);
  const supervised = (await callLocal(page, 'list_projects', { supervised: true }))
    .structuredContent;
  expect(supervised.projects.length).toBe(
    projects.projects.filter((p: any) => p.supervised).length,
  );
  const named = (await callLocal(page, 'list_projects', { text: projects.projects[0].name }))
    .structuredContent;
  expect(named.projects.map((p: any) => p.name)).toContain(projects.projects[0].name);
});

test('without WebMCP the same tools are on window.sigTools', async ({ page }) => {
  const errors = consoleErrors(page);
  await page.goto('./#api');
  const catalogue = await (await page.request.get('api/webmcp.json')).json();
  const names = catalogue.tools.map((t: { name: string }) => t.name);
  await expect(status(page)).toHaveAttribute('data-state', 'local');
  await expect(status(page)).toHaveText(
    `This browser has no WebMCP; the same ${names.length} tools are on window.sigTools ` +
      `(${names.join(', ')}).`,
  );
  const listed = await page.evaluate(() => (window as any).sigTools.list());
  expect(listed.map((t: { name: string }) => t.name)).toEqual(names);
  const found = await callLocal(page, 'know_search', { query: 'wasm32' });
  expect(found.structuredContent.hits.length).toBeGreaterThan(0);
  expect(errors).toEqual([]);
});

test('an earlier draft on navigator.modelContext and a refused tool are reported', async ({
  page,
}) => {
  await fakeWebmcp(page, 'navigator', 'get_health');
  await page.goto('./#api');
  await expect(status(page)).toHaveAttribute('data-state', 'registered');
  await expect(status(page)).toContainText('tools registered through navigator.modelContext');
  await expect(status(page)).toContainText('Refused: get_health: tools is not allowed here.');
  const names = await page.evaluate(() =>
    (window as any).__registered.map((r: any) => r.tool.name),
  );
  expect(names).not.toContain('get_health');
});

test('every line of assets/tools.js and assets/webmcp.js runs', async ({ page }, testInfo) => {
  test.skip(testInfo.project.name !== 'desktop', 'one browser run measures the scripts');
  const { measured, check } = coverage(page, ['tools.js', 'webmcp.js']);
  const catalogue = await (await page.request.get('api/webmcp.json')).json();

  // WebMCP on document, one tool refused; every tool called, valid and not.
  await fakeWebmcp(page, 'document');
  await measured(async () => {
    await page.goto('./?refuse=get_health');
    await expect(status(page)).toContainText('Refused: get_health');
    const calls: [string, object | undefined][] = [
      ['know_search', { query: 'receptionist' }],
      ['know_ask', { question: 'receptionist', limit: 2 }],
      ['list_features', {}],
      ['list_features', { text: 'wasm32 core', gap: 'mcp' }],
      ['list_projects', {}],
      ['list_projects', { text: 'zzqxv', supervised: true, pages: false }],
      ['list_projects', { supervised: false, pages: true }],
      ['get_health', undefined],
      ['get_ci', {}],
      ['search_site', { query: 'issue', kind: 'Issue', limit: 2 }],
      ['search_site', { query: 'zzqxv' }],
      ['search_site', { query: '' }],
      ['know_search', { query: 'x'.repeat(201), limit: 0 }],
      ['know_search', { query: '', limit: 51 }],
      ['know_search', { limit: 'a', other: 1 }],
      ['list_features', { gap: 'bogus' }],
      ['nothing', {}],
    ];
    const results = await page.evaluate(
      (list) => Promise.all(list.map(([n, a]) => (window as any).sigTools.call(n, a))),
      calls,
    );
    expect(results.map((r: Result) => Boolean(r.isError))).toEqual([
      ...Array(11).fill(false),
      ...Array(6).fill(true),
    ]);
    // get_ci serves api/ci.json: the gates, rules, workflows and jobs with their pages.
    const ci = results[8].structuredContent;
    expect(ci.schema).toBe('sig/ci/v1');
    expect(ci.gates.map((g: { id: string }) => g.id)).toContain('runner-self-test');
    const found = results[9].structuredContent;
    expect(found.pages.length).toBe(2);
    for (const p of found.pages) {
      expect(p.kind).toBe('Issue');
      expect(p.url).toBe(new URL(p.path, page.url()).href);
    }
    expect(results[10].structuredContent.pages).toEqual([]);
    const listed = await page.evaluate(() => (window as any).sigTools.list());
    expect(listed.map((t: { name: string }) => t.name)).toEqual(
      catalogue.tools.map((t: { name: string }) => t.name),
    );
    // The generic module, with what the page's own tools never send: every JSON type, a
    // refused list, a failure that is not an Error, and each WebMCP of an earlier draft.
    const probe = await page.evaluate(async () => {
      const m = await import(new URL('assets/webmcp.js', document.baseURI).href);
      const schema = {
        type: 'object',
        properties: { n: { type: 'number' }, list: { type: 'array' }, none: { type: 'null' } },
      };
      const thrown = (f: () => unknown) => {
        try {
          f();
          return 'accepted';
        } catch (e) {
          return (e as Error).message;
        }
      };
      const tool = {
        name: 'probe',
        description: 'Probes',
        inputSchema: schema,
        execute: () => {
          throw 'a plain string';
        },
      };
      const none = await m.provideTools([tool], { win: { document: {}, navigator: {} } });
      const draft = await m.provideTools([tool], {
        win: { document: {}, navigator: { modelContext: { provideContext: async () => {} } } },
      });
      const refusing = await m.provideTools([tool], {
        win: {
          navigator: {
            modelContext: {
              provideContext: async () => {
                throw new Error('denied');
              },
            },
          },
        },
      });
      const navRegister = await m.provideTools([tool], {
        win: { navigator: { modelContext: { registerTool: async () => {} } } },
      });
      return {
        valid: await none.call('probe', { n: 1.5, list: [], none: null }),
        invalid: await none.call('probe', { n: 'x', list: {}, none: 0 }),
        where: [none.where, draft.where, navRegister.where],
        registered: [draft.registered, navRegister.registered],
        errors: refusing.errors,
        refusals: [
          thrown(() => m.check([])),
          thrown(() => m.check([{ ...tool, name: 'bad name' }])),
          thrown(() => m.check([{ ...tool, description: '' }])),
          thrown(() => m.check([{ ...tool, inputSchema: { type: 'string' } }])),
          thrown(() => m.check([{ ...tool, execute: null }])),
          thrown(() => m.check([tool, tool])),
          thrown(() => m.check([{ ...tool, inputSchema: { type: 'object', oneOf: [] } }])),
        ],
      };
    });
    expect(probe.valid).toEqual({
      content: [{ type: 'text', text: 'a plain string' }],
      isError: true,
    });
    expect(probe.invalid.content[0].text).toBe(
      'probe: input.n must be number; input.list must be array; input.none must be null',
    );
    expect(probe.where).toEqual([null, 'navigator.modelContext', 'navigator.modelContext']);
    expect(probe.registered).toEqual([['probe'], ['probe']]);
    expect(probe.errors).toEqual(['provideContext: denied']);
    expect(probe.refusals).toEqual([
      'webmcp: no tool to provide',
      "webmcp: the tool 'bad name' is not a tool name",
      "webmcp: the tool 'probe' has no description",
      "webmcp: the tool 'probe' has no object input schema",
      "webmcp: the tool 'probe' has no execute function",
      'webmcp: probe is declared twice',
      "webmcp: the tool 'probe' uses inputSchema.oneOf, not checked",
    ]);
  });

  // WebMCP on document, nothing refused; and a browser without WebMCP.
  await measured(async () => {
    await page.goto('./');
    await expect(status(page)).toHaveAttribute('data-state', 'registered');
    await expect(status(page)).not.toContainText('Refused');
  });
  await measured(async () => {
    await page.goto('./?nowebmcp');
    await expect(status(page)).toHaveAttribute('data-state', 'local');
  });
  // A page below the landing has no status line, and registers the same tools.
  await measured(async () => {
    await page.goto('./features/');
    await expect
      .poll(() => page.evaluate(() => (window as any).__registered?.length ?? 0))
      .toBe(catalogue.tools.length);
  });

  // A catalogue that the page's tools do not match, and none at all: the page says so.
  const others = { ...catalogue, tools: catalogue.tools.slice(1) };
  await page.route('**/api/webmcp.json', (route) => route.fulfill({ json: others }));
  await measured(async () => {
    await page.goto('./');
    await expect(status(page)).toHaveText(
      'The WebMCP tools could not start: api/webmcp.json does not declare ' +
        catalogue.tools[0].name,
    );
    await expect(status(page)).toHaveAttribute('data-state', 'failed');
  });
  await page.unroute('**/api/webmcp.json');
  await page.route('**/api/webmcp.json', (route) => route.fulfill({ status: 404, body: 'gone' }));
  await measured(async () => {
    await page.goto('./');
    await expect(status(page)).toHaveText(
      'The WebMCP tools could not start: api/webmcp.json answered HTTP 404',
    );
  });
  check(6);
});
