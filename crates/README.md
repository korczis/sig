# crates

| Crate | What it is |
| --- | --- |
| `sig-core` | The pure core (no I/O): source-scoped policy, draft composition, redaction, plan verification, the `.envrc` reader. One entry point, `eval(json)`, also exported as the wasm32 C ABI (`sig_alloc`, `sig_eval`, `sig_free`, `sig_contract`). |
| `sig-cli` | The `sig` host: private configuration, sources, the Majordomus CLI, the AlgoGlyph MCP client over stdio, the Rhai engine, evidence, `sig dev`, the knowledge base (`sig know`) the answer bounded by its audience (`sig ask`), and the MCP server over stdio that serves them and reads the dev registry, evidence, intents and drafts back (`sig mcp`). |

The repository's [README](../README.md) says how a run works and how to set up, use and verify SIG.
