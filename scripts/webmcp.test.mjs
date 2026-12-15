// Tests of site/src/webmcp.js in Node (node --test; CI requires every line of it to run): a fake
// window stands for each browser the module meets, with WebMCP on document.modelContext (the
// explainer), on navigator.modelContext with registerTool or only provideContext (earlier drafts),
// refusing a registration (the Permissions Policy), or absent. e2e/tests/webmcp.spec.ts proves the
// same module in a real browser with the page's real tools.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  check,
  failure,
  invalid,
  modelContext,
  provideTools,
  result,
} from '../site/src/webmcp.js';

const SCHEMA = {
  type: 'object',
  properties: {
    query: { type: 'string', minLength: 1, maxLength: 5 },
    limit: { type: 'integer', minimum: 1, maximum: 3, default: 2 },
    kind: { enum: ['a', 'b'] },
    flag: { type: ['boolean', 'null'] },
  },
  required: ['query'],
  additionalProperties: false,
};

function tools() {
  return [
    {
      name: 'echo',
      title: 'Echo',
      description: 'Answers its arguments',
      inputSchema: SCHEMA,
      execute: async (args, options) => ({ args, options }),
    },
    {
      name: 'boom',
      description: 'Always fails',
      inputSchema: { type: 'object' },
      execute: () => {
        throw new Error('it failed');
      },
    },
  ];
}

/** A window whose document and navigator carry what a test gives them. */
const win = ({ doc, nav } = {}) => ({
  document: { modelContext: doc },
  navigator: { modelContext: nav },
});

test('check refuses a tool list a browser would refuse', () => {
  assert.doesNotThrow(() => check(tools()));
  const [tool] = tools();
  const refusals = [
    [[], /no tool to provide/],
    [null, /no tool to provide/],
    [[{ ...tool, name: 'has space' }], /'has space' is not a tool name/],
    [[{ ...tool, description: '' }], /'echo' has no description/],
    [[{ ...tool, inputSchema: { type: 'string' } }], /'echo' has no object input schema/],
    [[{ ...tool, inputSchema: undefined }], /'echo' has no object input schema/],
    [[{ ...tool, execute: 'no' }], /'echo' has no execute function/],
    [[tool, tool], /echo is declared twice/],
    [
      [{ ...tool, inputSchema: { type: 'object', oneOf: [] } }],
      /'echo' uses inputSchema\.oneOf, not checked/,
    ],
    [
      [{ ...tool, inputSchema: { type: 'object', properties: { q: { pattern: 'x' } } } }],
      /'echo' uses inputSchema\.properties\.q\.pattern, not checked/,
    ],
    [
      [{ ...tool, inputSchema: { type: 'object', additionalProperties: { type: 'string' } } }],
      /'echo' uses inputSchema\.additionalProperties, not checked/,
    ],
  ];
  for (const [list, reason] of refusals) assert.throws(() => check(list), reason);
});

test('invalid says every way a value fails its schema', () => {
  assert.deepEqual(invalid({ query: 'abc', limit: 2, kind: 'a', flag: null }, SCHEMA), []);
  assert.deepEqual(invalid({}, {}), [], 'no type, no constraint');
  assert.deepEqual(invalid('x', SCHEMA), ['input must be object']);
  assert.deepEqual(invalid([], { type: 'array' }), []);
  assert.deepEqual(invalid(1.5, { type: 'number' }), []);
  assert.deepEqual(invalid(Infinity, { type: 'number' }), ['input must be number']);
  assert.deepEqual(invalid({ query: 'abcdef', limit: 0, kind: 'c', flag: 1, other: 1 }, SCHEMA), [
    'input.query is longer than 5',
    'input.limit is below 1',
    'input.kind must be one of a, b',
    'input.flag must be boolean or null',
    'input.other is unknown',
  ]);
  assert.deepEqual(invalid({ query: '', limit: 9 }, SCHEMA), [
    'input.query is shorter than 1',
    'input.limit is above 3',
  ]);
  assert.deepEqual(invalid({ limit: 1.5 }, SCHEMA), [
    'input.query is required',
    'input.limit must be integer',
  ]);
  assert.deepEqual(invalid({ x: 1 }, { type: 'object' }), [], 'open objects take any key');
});

test('result and failure are MCP tool results', () => {
  assert.deepEqual(result({ a: 1 }), {
    content: [{ type: 'text', text: '{"a":1}' }],
    structuredContent: { a: 1 },
  });
  const no = { content: [{ type: 'text', text: 'no' }], isError: true };
  assert.deepEqual(failure(new Error('no')), no);
  assert.deepEqual(failure('plain'), { content: [{ type: 'text', text: 'plain' }], isError: true });
});

test('modelContext prefers document.modelContext, then navigator, else none', () => {
  const doc = { registerTool() {} };
  const nav = { registerTool() {} };
  const old = { provideContext() {} };
  assert.deepEqual(modelContext(win({ doc, nav })), { where: 'document.modelContext', api: doc });
  assert.deepEqual(modelContext(win({ nav })), { where: 'navigator.modelContext', api: nav });
  assert.deepEqual(modelContext(win({ nav: old })), { where: 'navigator.modelContext', api: old });
  assert.equal(modelContext(win({ doc: {}, nav: {} })), null, 'an object without the API is none');
  assert.equal(modelContext(win()), null);
});

test('without WebMCP the tools are only on window[name], checked and wrapped', async () => {
  const w = win();
  const local = await provideTools(tools(), { win: w, name: 'siteTools' });
  assert.equal(w.siteTools, local);
  assert.equal(local.where, null);
  assert.deepEqual(local.registered, []);
  assert.deepEqual(
    local.list().map((t) => [t.name, 'execute' in t]),
    [['echo', false], ['boom', false]],
  );
  const ok = await local.call('echo', { query: 'hi' });
  assert.deepEqual(ok.structuredContent.args, { query: 'hi', limit: 2 }, 'the default is filled');
  assert.equal(ok.isError, undefined);
  const bad = await local.call('echo', { query: 'hi', limit: 7 });
  assert.deepEqual(bad, failure('echo: input.limit is above 3'));
  assert.deepEqual(await local.call('echo'), failure('echo: input.query is required'));
  assert.deepEqual(await local.call('boom', {}), failure('it failed'));
  assert.deepEqual(await local.call('nothing', {}), failure('no tool named nothing'));
});

test('provideTools registers each tool on document.modelContext with the signal', async () => {
  const seen = [];
  const doc = { registerTool: async (tool, options) => seen.push([tool, options]) };
  const w = win({ doc });
  const signal = new AbortController().signal;
  const local = await provideTools(tools(), { win: w, signal });
  assert.equal(w.webmcpTools, local, 'the default name');
  assert.equal(local.where, 'document.modelContext');
  assert.deepEqual(local.registered, ['echo', 'boom']);
  assert.deepEqual(local.errors, []);
  const [[echo, options]] = seen;
  assert.equal(options.signal, signal);
  assert.equal(echo.title, 'Echo');
  assert.equal(echo.inputSchema, SCHEMA);
  const answered = await echo.execute({ query: 'x' }, { client: 'agent' });
  assert.deepEqual(answered.structuredContent, {
    args: { query: 'x', limit: 2 },
    options: { client: 'agent' },
  });
});

test('a refused registration is kept in errors, and the other tools still register', async () => {
  const doc = {
    registerTool: async (tool) => {
      if (tool.name === 'boom') throw new DOMException('tools is not allowed', 'NotAllowedError');
    },
  };
  const local = await provideTools(tools(), { win: win({ doc }) });
  assert.deepEqual(local.registered, ['echo']);
  assert.deepEqual(local.errors, ['boom: tools is not allowed']);
});

test('an earlier draft takes every tool at once through navigator.modelContext', async () => {
  let given = null;
  const nav = { provideContext: async (context) => { given = context; } };
  const local = await provideTools(tools(), { win: win({ nav }) });
  assert.equal(local.where, 'navigator.modelContext');
  assert.deepEqual(given.tools.map((t) => t.name), ['echo', 'boom']);
  assert.deepEqual(local.registered, ['echo', 'boom']);
  const refusing = { provideContext: async () => { throw new Error('denied'); } };
  const refused = await provideTools(tools(), { win: win({ nav: refusing }) });
  assert.deepEqual(refused.registered, []);
  assert.deepEqual(refused.errors, ['provideContext: denied']);
});

test('provideTools runs on globalThis by default, refuses a bad list before anything', async () => {
  const local = await provideTools(tools());
  assert.equal(globalThis.webmcpTools, local);
  delete globalThis.webmcpTools;
  const w = win();
  await assert.rejects(provideTools([], { win: w }), /no tool to provide/);
  assert.equal(w.webmcpTools, undefined, 'nothing is published for a refused list');
});
