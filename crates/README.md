# crates

The workspace's crates, each with the description of its `Cargo.toml`:

<!-- derived:begin crates -->
<!-- Derived by scripts/readme.mjs from Cargo.toml, crates; edit the data, then run `just readme`. -->
| Crate | What it is |
| --- | --- |
| [`sig-core`](sig-core) | SIG's portable core: source-scoped policy, draft composition, redaction, plan verification, the .envrc reader, knowledge records and their BM25 ranking, one eval(json) entry point identical natively and in wasm32. |
| [`sig-cli`](sig-cli) | The SIG host (sig): private configuration, source retrieval, Majordomus governance, AlgoGlyph over MCP, intents as data plus Rhai, the Dev Federation, the knowledge base, answers bounded by their audience, and an MCP server over stdio. |
<!-- derived:end crates -->

`sig-core` is pure (no I/O) and has one entry point, `eval(json)`, also exported as the wasm32 C
ABI (`sig_alloc`, `sig_eval`, `sig_free`, `sig_contract`) that `scripts/wasm.sh` builds and
`scripts/wasm-check.mjs` proves in Node. `sig-cli` is the `sig` binary: `sig dev` (the Dev
Federation), `sig know` (the knowledge base), `sig ask` (the answer, bounded by its audience),
`sig mcp` (the MCP server over stdio), `sig run` (an intent of `share/intents/`), and
`sig evidence` and `sig record`.

The repository's [README](../README.md) says how a run works and how to set up, use and verify
SIG; its section Architecture draws how the crates fit together.
