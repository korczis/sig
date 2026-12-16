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

function record(path, id, title, summary, text) {
  return { id, kind: "context", title, summary, text, path };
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
  [{ op: "know.parse", path: ".ai/repo/adrs/0006-x.md", text: "---\nschema: adr/v1\nid: adr-0006\nkind: adr\ntitle: SIG is the receptionist\n---\n\n# 6. SIG\n\nIt answers from the layers.\n" },
    (r) => r.ok && r.record.id === "adr-0006" && r.record.kind === "adr" && r.record.summary === "It answers from the layers."],
  [{ op: "know.parse", path: ".ai/repo/rules/project/x.v1.md", text: "---\nid: [unclosed\n---\n" },
    (r) => r.ok === false && r.error.startsWith("malformed_front_matter: .ai/repo/rules/project/x.v1.md:")],
  // the fixture of the native test know_search_through_eval (crates/sig-core/src/lib.rs):
  // the same hits, score for score
  [{ op: "know.search", query: "Receptionist rozhodnutí", limit: 5, records: [
      record("adrs/0006.md", "adr-0006", "SIG is the receptionist", "It answers from the layers.",
        "The receptionist answers from the layers."),
      record("issues/I007.yaml", "I007", "Deterministic retrieval", "", "Czech rozhodnuti is folded."),
      record("knowledge/disk.md", "disk", "Disk space", "du misleads.", ""),
    ] },
    (r) => JSON.stringify(r.hits.map((h) => [h.path, h.id, h.kind, h.title, h.summary, h.score, h.matched])) ===
      '[["adrs/0006.md","adr-0006","context","SIG is the receptionist","It answers from the layers.",1.5993,["receptionist"]],' +
      '["issues/I007.yaml","I007","context","Deterministic retrieval","",1.0478,["rozhodnuti"]]]'],
  [{ op: "know.search", query: "the and", limit: 5, records: [record("a.md", "a", "The", "", "and")] },
    (r) => Array.isArray(r.hits) && r.hits.length === 0],
  // The case crates/sig-core/src/lib.rs (authority_check_through_eval) answers natively.
  [{ op: "authority.check", domains, destinations: ["owner"], today: "2026-12-16",
     authority: {
       persona: { represents: "O", disclosure: "I am SIG, the assistant of O." },
       capabilities: [{ id: "p", channel: "slack", operation: "post", domain: "client", effect: "act" }],
       delegations: [{ id: "d1", capability: "p", domain: "personal", expires: "2027-01-31" }] } },
    (r) => r.ok === false && r.refused[0].reason.startsWith("owner_not_a_destination") &&
      r.refused[1].reason.startsWith("flow_widened") && r.delegations[0].state === "refused"],
];

let failed = 0;
for (const [request, expect] of cases) {
  const answer = evaluate(request);
  const ok = expect(answer);
  if (!ok) failed++;
  console.log(`${ok ? "ok  " : "FAIL"} ${request.op} ${JSON.stringify(answer)}`);
}
console.log(`sig_core.wasm contract ${x.sig_contract()}: ${cases.length - failed}/${cases.length} cases`);
process.exit(failed ? 1 : 0);
