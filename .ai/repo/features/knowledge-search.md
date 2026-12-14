---
schema: feature/v1
id: knowledge-search
kind: feature
title: Records are ranked for a question by one deterministic BM25 core
short_title: Search
headline: A question finds the records that answer it, the same way on the command line, over MCP and in the browser.
summary: "sig-core's know.search op ranks records with BM25 (k1 1.2, b 0.75; title x3, summary x2), folds diacritics, drops stopwords and breaks ties by path then id, so native and wasm32 give identical results."
status: stable
weight: 32
docs: [README.md]
adrs: [adr-0006, adr-0001]
rules: [project.sig-stack]
related: [knowledge-base, receptionist-ask, ask-sig-page]
tags: [search, bm25, wasm32]
---

## What it does

`know.search` is an op of sig-core's `eval(json)`: it scores every record for the query and returns the top ones with their score and the terms they matched. `scripts/wasm-check.mjs` proves the wasm32 module returns what the native core returns.

## What it does not do

It uses no language model and no index service; ranking is a pure function of the records and the query.

## Existence

- Terms: `know.search`, `BM25`, `sig_core.wasm`
