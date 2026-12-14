---
schema: feature/v1
id: static-api
kind: feature
title: The page serves a static JSON API with its OpenAPI document
short_title: Static API
headline: Anyone can read SIG's public records and health as JSON, each file described by OpenAPI.
summary: "scripts/site.sh writes api/knowledge.json from this repository's own public .ai layer at the built commit, api/health.json and api/openapi.json; scripts/api.mjs refuses any record from another layer, domain or path, and Playwright validates every file against the OpenAPI document in CI and on production."
status: stable
weight: 52
docs: [README.md]
adrs: [adr-0006, adr-0003]
rules: [project.no-private-data-public]
related: [sig-page, ask-sig-page, knowledge-base]
tags: [api, openapi, json]
---

## What it does

`api/knowledge.json` is built by `scripts/knowledge.sh` from `git archive <commit> .ai` alone, with a configuration that maps only this repository to public. `e2e/tests/api.spec.ts` checks each `api/` file against `api/openapi.json` with ajv.

## What it does not do

It publishes no record of any other repository, and nothing from $SIG_HOME.

## Existence

- Terms: `api/knowledge.json`, `api/openapi.json`
- mcp: not applicable, the same records are served to AI clients by `sig mcp` (feature sig-mcp) and the static files need no server
