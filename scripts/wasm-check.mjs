// Load dist/sig_core.wasm through its C ABI (sig_alloc, sig_eval, sig_free, sig_contract) and
// check that it decides as the native core does. Exit 1 on any mismatch.
import { readFileSync } from "node:fs";

const path = process.argv[2] ?? "dist/sig_core.wasm";
const { instance } = await WebAssembly.instantiate(readFileSync(path), {});
const x = instance.exports;

function evaluate(request) {
  const bytes = new TextEncoder().encode(JSON.stringify(request));
  const ptr = x.sig_alloc(bytes.length);
  new Uint8Array(x.memory.buffer, ptr, bytes.length).set(bytes);
  const out = x.sig_eval(ptr, bytes.length);
  const view = new DataView(x.memory.buffer);
  const status = view.getUint8(out);
  const len = view.getUint32(out + 1, true);
  const text = new TextDecoder().decode(new Uint8Array(x.memory.buffer, out + 5, len));
  x.sig_free(ptr, bytes.length);
  x.sig_free(out, 5 + len);
  if (status !== 0) throw new Error(text);
  return JSON.parse(text);
}

const domains = {
  public: { flows_to: ["public", "personal", "client"] },
  personal: { flows_to: ["personal"] },
  client: { flows_to: ["client"] },
};
const cases = [
  [{ op: "policy.flow", domains, fact_domains: ["client"], output: "personal" }, (r) => r.decision === "deny"],
  [{ op: "policy.flow", domains, fact_domains: ["public", "client"], output: "client" }, (r) => r.decision === "allow"],
  [{ op: "policy.read", domains, readable: ["public"], source: "s", domain: "personal" }, (r) => r.decision === "deny"],
  [{ op: "draft.compose", template: "Hi {{n}}", facts: [{ key: "n", value: "<!channel>Ann", source: "s", domain: "public", obtained: "asserted" }] },
    (r) => r.ok && r.text === "Hi Ann"],
  [{ op: "plan.verify", steps: [["a", []], ["b", ["a"]]], order: [1, 0] }, (r) => r.ok === false],
  [{ op: "dev.envrc", text: "export API_TOKEN=s3cr3t\neval \"$(curl x)\"\n", detectors: [], secret_vars: ["TOKEN"] },
    (r) => r.lines[0].statement.name === "API_TOKEN" && r.lines[0].statement.secret_like && !JSON.stringify(r).includes("s3cr3t")],
  // OSINT (contract 2): the embedded providers, an IČO's check digit, a request plan, a parse
  [{ op: "osint.providers", live: true }, (r) => r.count === 9 && r.providers.every((p) => p.live) && r.providers.some((p) => p.id === "ares")],
  [{ op: "osint.providers", live: false, country: "CZ" }, (r) => r.count > 9 && r.providers.every((p) => !p.live && p.operations.length === 0)],
  [{ op: "osint.normalize", query: " 00177041 " }, (r) => r.type === "ico" && r.ico_checksum === true],
  [{ op: "osint.normalize", query: "12345678" }, (r) => r.type === "ico" && r.ico_checksum === false],
  [{ op: "osint.plan", provider: "ares", query: "00177041" },
    (r) => r.step === "request" && r.method === "GET" && r.url.endsWith("/ekonomicke-subjekty/00177041")],
  [{ op: "osint.parse", provider: "ares", query: "00177041", status: 200,
     body: JSON.stringify({ ico: "00177041", obchodniJmeno: "Škoda Auto a.s.", sidlo: { textovaAdresa: "Mladá Boleslav" } }) },
    (r) => r.ok && r.results[0].name === "Škoda Auto a.s." && r.results[0].address === "Mladá Boleslav"],
  [{ op: "osint.plan", provider: "ares_business", operation: "documents", query: "00177041" },
    (r) => r.step === "done" && r.results[0].url.endsWith("?ico=00177041")],
  [{ op: "osint.plan", provider: "uk_companies_house", query: "Google UK" }, (r) => r.step === "error" && r.error === "api_key_missing"],
  [{ op: "osint.parse", provider: "cuzk", query: "kn", status: 200,
     body: "<WMS_Capabilities><Capability><Layer><Name>KN</Name><Layer><Name>DKM</Name></Layer></Layer></Capability></WMS_Capabilities>" },
    (r) => r.ok && r.results.length === 1 && r.results[0].id === "wms_layer_KN"],
  [{ op: "osint.merge", answers: [{ provider: "b", status: "ok", results: [{ id: "1" }] }, { provider: "a", status: "ok", results: [{ id: "1" }] }] },
    (r) => r.results.length === 1 && r.results[0].__provider__ === "a"],
  [{ op: "osint.plan", provider: "cuzk", query: "kn" }, (r) => r.step === "request" && r.retry.retries === 3],
  [{ op: "osint.select", search_type: "relationship" }, (r) => r.providers.length > 0 && !r.providers.includes("dph")],
  [{ op: "osint.input", input: { color: "blue" } }, (r) => !r.ok && /search field/.test(r.error)],
  [{ op: "osint.input", input: "someone@example.com" }, (r) => r.ok && r.query.type === "email" && r.search === "someone@example.com"],
  [{ op: "osint.validate", files: [{ stem: "x", value: { id: "x", name: "X", country: "CZ", primary: false, priority: 5, reliability: 0.5, features: [], live: true }, generated: false }] },
    (r) => !r.ok && r.report.errors.some(([, p]) => p === "live_without_search")],
];

// The Blackboard (bb.*): a live board in the module, the same answers as the native tests.
// Stateful and in order: later cases read what earlier ones wrote.
const policy = {
  default: "deny",
  rules: [
    { name: "owner-all", subjects: ["owner"], effect: "allow" },
    { name: "agents-own-ns", subjects: ["agent:*"], actions: ["put", "update"], ns: ["${subject}"], effect: "allow" },
    { name: "read-all", actions: ["get", "match", "subscribe"], effect: "allow" },
  ],
};
let wal = [];
const bb = [
  [{ op: "bb.contract" }, (r) => r.contract === "sig.blackboard/1" && r.ops.some((o) => o.op === "bb.replay")],
  [{ op: "bb.reset", board: "w", policy }, (r) => r.ok],
  [{ op: "bb.subscribe", board: "w", as: "owner", topic: "chat*" }, (r) => r.ok && r.sub === 1],
  [{ op: "bb.put", board: "w", as: "owner", now: 1000, doc: { id: "m1", bb_id: "chat", ns: "talk", value: { text: "hello agents" }, indexes: { author: "ann" } } },
    (r) => r.ok && r.doc.seq === 1 && r.wal_seq === 1 && r.doc.meta.rev === 0],
  [{ op: "bb.put", board: "w", as: "agent:w1", now: 1001, doc: { bb_id: "chat", ns: "talk", value: 1 } },
    (r) => !r.ok && r.error === "forbidden" && r.ctx.reason === "default"],
  [{ op: "bb.put", board: "w", as: "agent:w1", now: 1002, doc: { id: "s1", bb_id: "chat", ns: "agent:w1", value: { status: "idle" } } }, (r) => r.ok],
  [{ op: "bb.update", board: "w", as: "owner", id: "m1", precondition_rev: 0, patch: { value: { lang: "en" } } },
    (r) => r.ok && r.doc.meta.rev === 1 && r.doc.value.text === "hello agents" && r.doc.value.lang === "en"],
  [{ op: "bb.update", board: "w", as: "owner", id: "m1", precondition_rev: 0, patch: { value: {} } },
    (r) => !r.ok && r.error === "conflict" && r.ctx.expected === 1],
  [{ op: "bb.match", board: "w", filters: [{ index: ["author", "ann"] }] }, (r) => r.items.length === 1 && r.items[0].id === "m1"],
  [{ op: "bb.search", board: "w", query: "HELLO agents" }, (r) => r.items.length === 1],
  [{ op: "bb.list", board: "w", limit: 1 }, (r) => r.items.length === 1 && r.pagination.total_count === 2 && r.pagination.has_more],
  [{ op: "bb.drain", board: "w", sub: 1 }, (r) => r.events.map((e) => e.wal_seq).join() === "1,2,3"],
  [{ op: "bb.wal", board: "w" }, (r) => { wal = r.lines; return r.last_seq === 3 && wal.length === 3; }],
  [{ op: "bb.kv.write", board: "w", key: "k", value: { lab: 1 } }, (r) => r.ok],
  [{ op: "bb.kv.read", board: "w", key: "k" }, (r) => r.value.lab === 1],
  [{ op: "bb.project", board: "w", id: "m1", target: "kuzu" }, (r) => r.projection[2][0] === "edge_upsert"],
];
const bbLate = [
  [() => ({ op: "bb.replay", board: "w2", wal }), (r) => r.ok && r.replay.count === 3 && r.docs === 2],
  [{ op: "bb.get", board: "w2", id: "m1" }, (r) => r.doc.value.lang === "en" && r.doc.inserted_at === 1000],
  [() => ({ op: "bb.verify", wal: wal.map((l) => l.replace("hello", "HELLO")) }),
    (r) => !r.ok && r.integrity.errors[0].reason === "checksum_mismatch"],
];
cases.push(...bb, ...bbLate);

// LLM access (llm.*): request building, response parsing, breakers, retry and the test
// backend, the same answers as crates/sig-llm/tests/parity.rs. No network, no key.
const llm = [
  [{ op: "llm.contract" }, (r) => r.contract === "sig.llm/1" && r.ops.some((o) => o.op === "llm.breaker")],
  [{ op: "llm.backends" }, (r) => ["anthropic", "openai", "ollama", "lm_studio", "test"].every((n) => r.backends.some((b) => b.name === n))
    && r.backends.find((b) => b.name === "anthropic").key_env === "ANTHROPIC_API_KEY"],
  [{ op: "llm.request", backend: "anthropic", prompt: [{ role: "system", content: "Be terse." }, "Hi"], context: { temperature: 0.2, max_tokens: 50 } },
    (r) => r.ok && r.request.url === "https://api.anthropic.com/v1/messages" && r.request.body.system === "Be terse."
      && r.request.body.max_tokens === 50 && !("temperature" in r.request.body)
      && r.request.headers.some((h) => h.value.secret && h.value.secret.env === "ANTHROPIC_API_KEY")],
  [{ op: "llm.parse", backend: "anthropic", model: "claude-sonnet-5-5", status: 200,
     body: { content: [{ type: "text", text: "Paris." }], stop_reason: "end_turn", usage: { input_tokens: 1000, output_tokens: 500 } } },
    (r) => r.ok && r.response.content === "Paris." && r.response.metadata.estimated_cost_usd === 0.007],
  [{ op: "llm.parse", backend: "anthropic", status: 402, body: { error: { type: "billing_error", message: "pay" } } },
    (r) => !r.ok && r.error.code === "insufficient_quota" && r.classified.code === "quota_exceeded" && r.classified.http_status === 429],
  [{ op: "llm.complete", prompt: "Who are you?" }, (r) => r.ok && r.response.content.startsWith("I am a test LLM backend")],
  [{ op: "llm.complete", prompt: "hello", options: { error_rate: 1.0 }, roll: 0.0 }, (r) => !r.ok && r.error.code === "timeout"],
  [{ op: "llm.classify", error: { code: "circuit_breaker_open" } }, (r) => r.code === "unavailable" && r.fallback],
  [{ op: "llm.breaker", config: { failure_threshold: 2, recovery_timeout_ms: 100 },
     events: [{ at: 0, kind: "call_err" }, { at: 1, kind: "call_err" }, { at: 2, kind: "admit" }, { at: 150, kind: "call_ok" }] },
    (r) => r.steps[1].state === "open" && r.steps[2].answer === "reject" && r.steps[3].answer === "test" && r.breaker.state === "closed"],
  [{ op: "llm.retry", policy: "default", attempt: 2, error: { code: "api_error", status: 503 }, jitter: 0.5 },
    (r) => r.decision.decision === "retry" && r.decision.delay_ms === 2000],
  [{ op: "llm.cost", backend: "anthropic", prompt: "abcd".repeat(1000), context: { model: "claude-sonnet-5-5", max_tokens: 500 } },
    (r) => r.estimated_cost_usd === 0.007 && r.confidence === "high"],
];
cases.push(...llm);

let failed = 0;
for (const [make, expect] of cases) {
  const request = typeof make === "function" ? make() : make;
  const answer = evaluate(request);
  const ok = expect(answer);
  if (!ok) failed++;
  const text = JSON.stringify(answer);
  console.log(`${ok ? "ok  " : "FAIL"} ${request.op} ${text.length > 240 ? text.slice(0, 240) + "..." : text}`);
}
console.log(`sig_core.wasm contract ${x.sig_contract()}: ${cases.length - failed}/${cases.length} cases`);
process.exit(failed ? 1 : 0);
