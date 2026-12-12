---
schema: feature/v1
id: evidence-and-record
kind: feature
title: Every decision of a run is a redacted evidence line
short_title: Evidence
headline: Every step SIG takes, and every step the owner takes after it, leaves a line that can be read back.
summary: "Each run appends its invocations and decisions to $SIG_HOME/evidence/<run>.jsonl with command outputs digested; `sig evidence <run>` reads it back and `sig record <run> <step> <outcome>` adds the owner's own step."
status: stable
weight: 20
docs: [README.md]
adrs: [adr-0001]
rules: [project.sig-private-by-default]
related: [slack-proposal-run]
tags: [evidence, audit, privacy]
---

## What it does

Every invocation and decision of a run, a denied read and a refused flow included, is one
redacted JSON line. Command outputs are digested, not kept. The owner's steps outside SIG (the
draft saved into Slack) are recorded with `sig record`, so the trail covers the whole request.

## What it does not do

It keeps no value that the redaction removes, and it never leaves $SIG_HOME.

## Existence

- Terms: `sig evidence`, `sig record`, `evidence line`
- deployed: not applicable, evidence lives only under the private $SIG_HOME (rule project.sig-private-by-default) and is never served
- api: not applicable, a public static API would publish private evidence; the local MCP server is the programmatic surface
