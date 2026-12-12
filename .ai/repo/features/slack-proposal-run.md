---
schema: feature/v1
id: slack-proposal-run
kind: feature
title: An intent runs end to end and leaves a draft for the owner
short_title: Intent run
headline: SIG turns a request into a draft the owner approves, reading only what the owner granted.
summary: "`sig run slack.proposal --text ...` checks the owner's grant, has AlgoGlyph order the intent's steps, runs them as Rhai under a Majordomus task and writes an unapproved draft to the ledger outbox."
status: stable
weight: 10
docs: [README.md]
adrs: [adr-0001, adr-0006]
rules: [project.sig-private-by-default, project.sig-stack]
related: [evidence-and-record, wasm-core]
tags: [intent, rhai, majordomus, algoglyph]
---

## What it does

An intent is data (`share/intents/slack.proposal.yaml`) plus its steps as Rhai functions. The
run is refused without the owner's grant; the readable domains are what the intent requests and
the owner grants. AlgoGlyph's `algoglyph_topological-sort` orders the steps over MCP and SIG
checks the order itself before it runs anything. The run is a Majordomus task, finished with
`shasum -a 256 -c` over the draft.

## What it does not do

It never sends: saving the draft into Slack is the owner's step, recorded afterwards with
`sig record`. It never lets a client domain's facts flow into another domain's output.

## Existence

- Terms: `slack.proposal`, `Slack proposal`, `sig run`
- deployed: not applicable, the run reads the private configuration, grants and ledger under $SIG_HOME (rule project.sig-private-by-default), so it runs on the owner's machine and is never served; the page that explains it is deployed (feature sig-page)
- api: not applicable, a run writes a private draft under $SIG_HOME and a static public API cannot run one without publishing private data
