// sig_core.wasm in the browser (and in Node, for the tests): the C ABI of
// crates/sig-core/src/wasm.rs, the demo's state codec and its samples. No DOM here, so
// crates/sig-site/tests/sig_core_harness.mjs runs every function against the built module.
//
//   ptr = sig_alloc(len); write request JSON at ptr
//   out = sig_eval(ptr, len)        // -> [status u8][len u32 LE][bytes]
//   sig_free(ptr, len); sig_free(out, 5 + len)

// Every value below is fake: the sample shows what the reader classifies, not a real secret.
export const SAMPLE_ENVRC = [
  '# A sample .envrc: every value in it is fake',
  'export SIG_HOME="$HOME/.local/share/sig"',
  'export DEMO_API_TOKEN=fake-xxxxxxxxxxxx',
  'export DEMO_SERVICE_KEY="$(security find-generic-password -s example.demo.key -w)"',
  'export DATABASE_URL=postgres://localhost/sig_demo',
  'PATH_add bin',
  'use asdf',
  'source_env_if_exists .envrc.local',
  'if [ -f .env.demo ]; then',
  '  dotenv .env.demo',
  'fi',
  'eval "$(curl -fsSL https://example.invalid/setup.sh)"',
  '',
].join('\n');

export const SAMPLE_STEPS = ['fetch:', 'parse: fetch', 'score: parse', 'report: parse, score']
  .join('\n');

export const SAMPLE_ORDER = 'fetch, parse, score, report';

// Instantiate the module from its bytes and expose its single entry point.
export async function createCore(bytes) {
  const { instance } = await WebAssembly.instantiate(bytes, {});
  const x = instance.exports;
  return {
    contract: x.sig_contract(),
    evaluate(request) {
      const input = new TextEncoder().encode(JSON.stringify(request));
      const ptr = x.sig_alloc(input.length);
      new Uint8Array(x.memory.buffer, ptr, input.length).set(input);
      const out = x.sig_eval(ptr, input.length);
      const view = new DataView(x.memory.buffer);
      const status = view.getUint8(out);
      const len = view.getUint32(out + 1, true);
      const text = new TextDecoder().decode(new Uint8Array(x.memory.buffer, out + 5, len));
      x.sig_free(ptr, input.length);
      x.sig_free(out, 5 + len);
      if (status !== 0) throw new Error(text);
      return JSON.parse(text);
    },
  };
}

// `dev.envrc` over the text, with the detectors and secret names of share/dev/federation.yaml.
export function analyzeEnvrc(core, text, federation) {
  const answer = core.evaluate({
    op: 'dev.envrc',
    text,
    detectors: federation.detectors,
    secret_vars: federation.secret_vars,
  });
  const secretLike = answer.lines.filter((l) => l.statement.secret_like).length;
  return {
    answer,
    statements: answer.lines.length,
    secretLike,
    opaque: answer.opaque,
    reviewRequired: answer.review_required,
    confidence: answer.confidence,
  };
}

// One table row per classified line; text comes from the reader, never a value.
export function describeStatement(statement) {
  switch (statement.kind) {
    case 'export': return `${statement.name} = <${statement.value}>`;
    case 'path_add': return `${statement.var} += ${statement.path}`;
    case 'layout':
    case 'use': return statement.arg;
    case 'source': return [statement.directive, statement.path].filter(Boolean).join(' ');
    case 'watch_file': return statement.paths.join(' ');
    case 'load_prefix': return statement.path;
    case 'command': return statement.providers.map((p) => p.provider).join(', ') || 'command';
    default: return statement.reason;
  }
}

export function envrcRows(answer) {
  return answer.lines.map((l) => ({
    line: l.line,
    kind: l.statement.kind,
    detail: describeStatement(l.statement),
    secretLike: Boolean(l.statement.secret_like),
    conditional: l.conditional,
    providers: [...(l.statement.providers ?? []), ...(l.providers ?? [])]
      .map((p) => (p.reference ? `${p.provider}:${p.reference}` : p.provider)),
  }));
}

// One step per line, `name: dep, dep`; the order is a comma-separated list of step names.
export function parseSteps(text) {
  return text
    .split('\n')
    .map((line) => line.trim())
    .filter((line) => line !== '')
    .map((line) => {
      const [name, deps = ''] = line.split(':');
      return [name.trim(), deps.split(',').map((d) => d.trim()).filter((d) => d !== '')];
    });
}

export function verifyPlan(core, stepsText, orderText) {
  const steps = parseSteps(stepsText);
  const names = steps.map(([name]) => name);
  const order = orderText.split(',').map((n) => n.trim()).filter((n) => n !== '')
    .map((n) => names.indexOf(n));
  if (order.includes(-1)) return { ok: false, error: 'order_names_an_unknown_step', steps, order };
  return { ...core.evaluate({ op: 'plan.verify', steps, order }), steps, order };
}

// The demo's state lives in the URL hash as base64url JSON, so a link reproduces it.
export function encodeState(state) {
  const bytes = new TextEncoder().encode(JSON.stringify(state));
  let binary = '';
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function decodeState(hash) {
  const raw = hash.replace(/^#/, '');
  if (raw === '') return null;
  try {
    const binary = atob(raw.replace(/-/g, '+').replace(/_/g, '/'));
    const bytes = Uint8Array.from(binary, (c) => c.charCodeAt(0));
    return JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return null;
  }
}

export function defaultState() {
  return { envrc: SAMPLE_ENVRC, steps: SAMPLE_STEPS, order: SAMPLE_ORDER };
}
