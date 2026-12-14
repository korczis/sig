---
schema: feature/v1
id: webmcp-tools
kind: feature
title: The page registers read-only WebMCP tools with the agent in the visitor's browser
short_title: WebMCP tools
headline: An AI agent in the visitor's browser can search SIG's public knowledge, ask it, and read its features, projects and build, through tools the page itself provides.
summary: "site/src/webmcp.js, a generic module with no dependency, registers the tools of api/webmcp.json through document.modelContext.registerTool() where the browser offers WebMCP (navigator.modelContext as a fallback for earlier drafts), validates every call against its input schema, and publishes the same tools on window.sigTools in every browser; the Ask SIG form is also a declarative WebMCP tool."
status: stable
weight: 56
docs: [README.md]
adrs: [adr-0006]
rules: [project.no-private-data-public]
related: [ask-sig-page, static-api, sig-mcp, knowledge-search]
tags: [webmcp, mcp, site, wasm32]
---

## What it does

`site/api/webmcp.json` states each tool once; `scripts/api.mjs webmcp` derives its description and
output schema from the OpenAPI path it reads, resolves every `$ref` of `site/api/openapi.json`,
and writes `api/webmcp.json`. `site/src/tools.js` implements exactly those names and refuses any
drift: `know_search` and `know_ask` rank the public records with `sig_core.wasm` (the core
`sig mcp` runs), `list_features`, `list_projects` and `get_health` read the static API. The Ask
SIG form carries the declarative attributes (`toolname`, `tooldescription`, `toolautosubmit`,
`toolparamdescription`) and answers an agent's submit through `SubmitEvent.respondWith()`.
`e2e/tests/webmcp.spec.ts` installs a fake `document.modelContext` and `navigator.modelContext`,
sees every tool registered, calls the search tool against the real wasm and requires every line of
`webmcp.js` and `tools.js` to run; `scripts/webmcp.test.mjs` proves the module in Node.

## What it does not do

No tool writes, sends or reads anything private: every one reads what the page already serves.
Where the browser has no WebMCP nothing is registered and the page works as before.

## Existence

- Terms: `webmcp.js`, `WebMCP`, `api/webmcp.json`
