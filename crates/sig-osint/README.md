# sig-osint

SIG's OSINT core: providers as data, query normalisation, request plans, response parsing and
result merging. No I/O; it builds natively and for `wasm32-unknown-unknown`, where `sig-core`'s
`eval` reaches it as the `osint.*` operations.

## The pieces

| Module | What it does |
| --- | --- |
| `model` | A provider (`share/osint/providers/<id>.yaml`): metadata, and for a live provider its `search`: environment variables, headers, error rules, routes. |
| `query` | Classifies a query (IČO with its mod-11 check digit, DIČ, e-mail, URL, phone, address, name). |
| `search` | `plan(provider, query, options)` gives the request to make (or an answer that needs none); `parse(provider, query, options, status, body)` gives the normalised entities. |
| `expr` | The mapping language a response is read with (paths, templates, literals, operations). |
| `markup` | A lenient HTML/XML reader into a JSON tree, and a CSS selector subset over it. |
| `merge` | What the Elixir `Coordinator` did with the answers: cap, tag with `__provider__`, deduplicate by `id`, else `ico`, else the whole result, count. |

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

A route is chosen by the first `match` (a regex over the trimmed query; named groups become
`$capture.<name>`) that fits. Error rules map a status (and optionally a condition on the
decoded body) to `empty` or an error text; a route's rules come before the provider's.

## The mapping language

- a string is a path (`sidlo.textovaAdresa`; `ico|icoId` takes the first non-null); roots:
  `$`, `$query`, `$max_results`, `$provider`, `$body`, `$capture.<group>`, `$env.<NAME>`,
  `@<field>` (another field of the same entity);
- a string with `{...}` is a template whose placeholders are paths;
- `=text` is a literal string; numbers, booleans and null are literals;
- operations: `const`, `concat`, `join` (`sep`, `keep_empty`), `coalesce`, `if`/`then`/`else`,
  `eq`, `present`, `not`, `and`, `or`, `starts_with`, `contains`, `matches`, `capture`,
  `lower`, `upper`, `trim`, `squish`, `strip`, `normalize`, `string`, `date`, `datetime`,
  `pad` (`width`, `fill`), `replace`, `object`, `each`/`map`, `find`/`where`/`then`, `at`,
  `min`, `values`, and over markup `select`, `text`, `texts`, `attrs`.

An expression never fails: a missing value is `null`.

## Verify

`cargo test -p sig-osint` runs the unit tests and `tests/parity.rs`, which feeds each live
provider the response bodies the Elixir tests stubbed and asserts the Elixir provider's
normalised output. The network is never touched. `scripts/wasm.sh` proves the `osint.*`
operations in the wasm32 module.
