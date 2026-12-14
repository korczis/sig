---
schema: feature/v1
id: ask-sig-page
kind: feature
title: Ask SIG answers a typed question in the browser with sig_core.wasm
short_title: Ask SIG
headline: A visitor types a question on the page and gets cited public records, with no server and no language model.
summary: "The page loads sig_core.wasm and api/knowledge.json, ranks the records with know.search in the browser and shows an answer with cards citing each file at the built commit; the question lives in ?q= so an answer can be shared."
status: stable
weight: 54
docs: [README.md]
adrs: [adr-0006]
rules: [project.no-private-data-public]
related: [static-api, knowledge-search, sig-page]
tags: [wasm32, site, playwright]
---

## What it does

`site/src/ask.js` drives the Flowbite form and cards; `e2e/tests/ask.spec.ts` types a question at 1280 and 390 px and in dark, checks the cited links, axe AA and no console error, and runs every line of the script.

## What it does not do

The question never leaves the page, and it reads only the public records.

## Existence

- Terms: `Ask SIG`, `ask.js`
- mcp: not applicable, the browser demo is the public face of `sig ask`, which AI clients reach through `sig mcp` (feature sig-mcp)
