# sig-osint

SIG's OSINT core: providers as data, query normalisation, request plans, response parsing,
search strategies and merging, the unified report, the registry's health and statistics, and
the state machines of retries, rate limits and the response cache. No I/O; it builds natively and for `wasm32-unknown-unknown`, where `sig-core`'s
`eval` reaches it as the `osint.*` operations.

## The pieces

| Module | What it does |
| --- | --- |
| `model` | A provider (`share/osint/providers/<id>.yaml`): metadata, and for a live provider its operations (`search`, `entity`, `relationships`, `documents`), each with environment variables, headers, error rules and routes. |
| `query` | Classifies a query (IČO with its mod-11 check digit, DIČ, e-mail, URL, phone, address, name). |
| `search` | `plan(provider, operation, query, options)` gives the request to make (or an answer that needs none); `parse(provider, operation, query, options, status, body)` gives the normalised entities; `single` takes an `entity` operation's first entity or `not_found`. |
| `expr` | The mapping language a response is read with (paths, templates, literals, operations). |
| `markup` | A lenient HTML/XML reader into a JSON tree, and a CSS selector subset over it. |
| `merge` | The answers of a plain fan-out merged by `coordinator::assemble`. |
| `coordinator` | `Sig.OSINT.Coordinator`: provider selection by search type, the strategies `all`, `any`, `primary_first` and `prioritized` as phases the host runs, per-provider and global timeouts, crash and timeout results, and the assembly (cap, tag with `__provider__`, deduplicate by `id`, else `ico`, else the whole tagged result, basic or full metadata). |
| `registry` | `Sig.OSINT.ProviderRegistry` and `ProviderAdapter`: provider info, region and category lookups, search and lookup statistics, health from a probe search (stubs report `stub` without one), registry statistics, and the activities the application broadcast on PubSub (drained by the host's `--events`). |
| `unified` | `Sig.OSINT.UnifiedSearch` beyond input detection: provider choice by query type and region, entity extraction and deduplication, relationship enrichment, the intelligence report (summary, key findings, visualization graph). |
| `http` | `Sig.OSINT.HTTPClient`'s decisions: the retry policy (3 retries, 1 s linear backoff on transport failures, 408, 429 and 5xx), URL building, body decoding. A provider operation opts in with `retries:`. |
| `rate` | `HTTPClient.RateLimiter`: a per-domain token bucket with a daily count, slowed down for `retry_after` when a server answers 429. |
| `cache` | `HTTPClient.Cache`: GET responses keyed by method, URL and hashes of body and headers, with TTLs, LRU eviction and statistics. |
| `stub` | `ProviderGenerator`: a new stub provider from its info (required fields, `live: false`). |
| `validate` | The provider contract `sig osint validate` checks (ids, required keys, the definition, live providers with a search, stub shape, duplicate ids). |

The clock is the caller's (`now` in milliseconds), so every state machine runs the same in
wasm32 and in tests. `sig osint` (in `sig-cli`) owns the threads, the sockets and the sleeps.

### Judged, not ported

`share/port/map.yaml` records why the rest of `lib/sig/osint/` has no Rust counterpart:
`Sig.OSINT.Storage`, `Storage.Postgres`, `Storage.Schema.*` and `Event.*` were an
Ecto/Postgres system of record with PubSub sync (SIG keeps no OSINT database);
`Storage.KuzuDB` was a mock; `Storage.MeiliSearch` indexed private results into a hosted
server with fake embeddings; `HelperServicesRegistry` named modules that never existed.
`AgentIntegration` moves with the agents (`sig-agents`). The `Coordinator`'s
`enhanced_search` (semantic and hybrid search over that index) and its `:telemetry` events
went with them.

`build.rs` embeds every provider file as one JSON registry (`Registry::embedded()`), so the
wasm32 module lists providers without reading a file. The host (`sig osint`) reads the same
files at run time, so a new provider is a YAML file and needs no Rust change.

## A search, in two halves

```text
plan(provider, query)  -> {step: request, method, url, headers, body, timeout_ms}
                        | {step: done, results} | {step: error, error}
host: one HTTP exchange (status 0 = transport failure)
parse(provider, query, status, body) -> entities | error
```

An operation a provider does not define answers as a stub does: no results, and `not_found`
for an entity. A required environment variable that is unset fails the operation before the
query is looked at; an empty query fails next.

A route is chosen by the first `match` (a regex over the trimmed query; named groups become
`$capture.<name>`; `upper: true` matches the upper-cased query) that fits. `let` computes
more `$capture` values from the query. A route answers at once with `result: empty`, an
`error` (a template), or a `response` without a `request` (one entity from the query alone).
Error rules map a status (absent: any non-2xx and transport failures, status 0), optionally
with a condition on the decoded body, to `empty` or an error template (`$status`); a route's
rules come before the operation's.

A response reads `items` from the decoded body (JSON, or `format: html | xml` as a node
tree), keeps the records `filter` holds for, puts those `first` holds for first, cuts to
`max_results` with `take`, builds each entity from `fields`, and keeps the entities `where`
holds for.

## The mapping language

- a string is a path (`sidlo.textovaAdresa`; `ico|icoId` takes the first non-null, and
  `name|=Unknown` falls back to a literal); roots: `$`, `$query`, `$max_results`,
  `$provider`, `$body`, `$status`, `$capture.<group>`, `$env.<NAME>`, `@<field>` (another
  field of the same entity, in any order);
- a string with `{...}` is a template whose placeholders are paths;
- `=text` is a literal string; numbers, booleans and null are literals;
- operations: `const`, `concat`, `join` (`sep`, `keep_empty`), `coalesce`, `if`/`then`/`else`,
  `eq`, `present`, `not`, `and`, `or`, `starts_with`, `contains`, `matches`, `capture`,
  `lower`, `upper`, `trim`, `squish`, `strip`, `normalize`, `string`, `date`, `datetime`,
  `pad` (`width`, `fill`), `replace`, `object`, `each`/`map`, `find`/`where`/`then`, `at`,
  `len`, `flatten`, `filter`/`where`, `with`/`do`, `zip`, `min`, `values`, and over markup
  `select`, `text` (`.` for the node's own text), `texts`, `attrs`.

An expression never fails: a missing value is `null`.

## Verify

`cargo test -p sig-osint` runs the unit tests and `tests/parity.rs`, which feeds each live
provider the response bodies the Elixir tests stubbed and asserts the Elixir provider's
normalised output. The network is never touched. `scripts/wasm.sh` proves the `osint.*`
operations in the wasm32 module.
