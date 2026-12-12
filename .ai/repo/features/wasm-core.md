---
schema: feature/v1
id: wasm-core
kind: feature
title: The same core decides natively and as a wasm32 module
short_title: wasm32 core
headline: SIG's policy decisions are one pure core that runs the same on the command line and in a browser.
summary: "sig-core has no I/O; its one entry point eval(json) is exported as the wasm32 C ABI (sig_alloc, sig_eval, sig_free, sig_contract), and scripts/wasm.sh proves sig_core.wasm in Node with the native decisions."
status: stable
weight: 40
docs: [README.md]
adrs: [adr-0001]
rules: [project.sig-stack]
related: [slack-proposal-run, dev-federation, sig-page]
tags: [wasm32, core, rust]
---

## What it does

Source-scoped policy, draft composition, redaction, plan verification and the `.envrc` reader
are pure functions behind `eval(json)`. The wasm32 build exports them through a C ABI, and
`scripts/wasm-check.mjs` runs the same cases against `sig_core.wasm` that the native tests run.

## What it does not do

It reads no file and opens no connection: the host (`sig`) does every I/O and hands the core
data.

## Existence

- Terms: `wasm32`, `sig_core.wasm`, `sig_core::`
