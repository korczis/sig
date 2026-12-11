// Runs every function of assets/js/site/sig-core.mjs against a built site's sig_core.wasm
// and federation.json (crates/sig-site/tests/build.rs and pages.yml pass their paths). The
// module must declare the contract crates/sig-core declares (`pub const CONTRACT`), read from
// its source here rather than pinned. Exit 1 on any failure.
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import {
  SAMPLE_ENVRC, SAMPLE_ORDER, SAMPLE_STEPS, analyzeEnvrc, createCore, decodeState,
  defaultState, describeStatement, encodeState, envrcRows, parseSteps, verifyPlan,
} from '../../../assets/js/site/sig-core.mjs';

const [wasmPath, federationPath] = process.argv.slice(2);
const core = await createCore(readFileSync(wasmPath));
const federation = JSON.parse(readFileSync(federationPath, 'utf8'));
const declared = readFileSync(new URL('../../sig-core/src/lib.rs', import.meta.url), 'utf8')
  .match(/pub const CONTRACT: u32 = (\d+);/);
assert.ok(declared, 'crates/sig-core/src/lib.rs declares pub const CONTRACT');
assert.equal(core.contract, Number(declared[1]), 'the contract crates/sig-core declares');

// the sample: names and kinds, never the fake values
const result = analyzeEnvrc(core, SAMPLE_ENVRC, federation);
assert.ok(result.statements > 5);
assert.ok(result.secretLike >= 2, 'DEMO_API_TOKEN and DATABASE_URL look secret');
assert.ok(result.opaque >= 1, 'eval "$(curl ...)" stays opaque');
assert.equal(result.reviewRequired, true);
assert.ok(!JSON.stringify(result.answer).includes('fake-xxxxxxxxxxxx'));
const rows = envrcRows(result.answer);
assert.ok(rows.some((r) => r.detail.startsWith('DEMO_API_TOKEN') && r.secretLike));
assert.ok(rows.some((r) => r.providers.includes('keychain:example.demo.key')));
assert.ok(rows.some((r) => r.conditional));
assert.ok(rows.some((r) => r.kind === 'path_add' && r.detail === 'PATH += bin'));

// every statement kind has a description
const kinds = [
  [{ kind: 'export', name: 'A', value: 'literal' }, 'A = <literal>'],
  [{ kind: 'path_add', var: 'PATH', path: 'bin' }, 'PATH += bin'],
  [{ kind: 'layout', arg: 'python' }, 'python'],
  [{ kind: 'use', arg: 'asdf' }, 'asdf'],
  [{ kind: 'source', directive: 'source_up', path: null }, 'source_up'],
  [{ kind: 'source', directive: 'dotenv', path: '.env' }, 'dotenv .env'],
  [{ kind: 'watch_file', paths: ['a', 'b'] }, 'a b'],
  [{ kind: 'load_prefix', path: 'p' }, 'p'],
  [{ kind: 'command', providers: [{ provider: 'op' }] }, 'op'],
  [{ kind: 'command', providers: [] }, 'command'],
  [{ kind: 'opaque', reason: 'dynamic' }, 'dynamic'],
];
for (const [statement, text] of kinds) assert.equal(describeStatement(statement), text);

// plan.verify: the sample order holds, a backward edge and an unknown name do not
assert.deepEqual(parseSteps(SAMPLE_STEPS)[3], ['report', ['parse', 'score']]);
assert.equal(verifyPlan(core, SAMPLE_STEPS, SAMPLE_ORDER).ok, true);
const backward = verifyPlan(core, SAMPLE_STEPS, 'parse, fetch, score, report');
assert.equal(backward.ok, false);
assert.match(backward.error, /^edge_points_backward/);
assert.equal(verifyPlan(core, SAMPLE_STEPS, 'fetch, nope').error, 'order_names_an_unknown_step');
assert.throws(() => core.evaluate({ op: 'nope' }), /bad_request/);

// the URL-hash state round-trips, including non-ASCII text; junk decodes to nothing
const state = { ...defaultState(), envrc: 'export JMÉNO=ž', max: true };
assert.deepEqual(decodeState(`#${encodeState(state)}`), state);
assert.equal(decodeState('#'), null);
assert.equal(decodeState('#%%%'), null);

console.log('sig-core.mjs: ok');
