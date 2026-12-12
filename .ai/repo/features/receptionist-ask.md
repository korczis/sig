---
schema: feature/v1
id: receptionist-ask
kind: feature
title: sig ask answers with the file of every fact, bounded by the audience
short_title: Ask
headline: Whoever asks gets facts they may see, each with the file it comes from, and is told what was withheld.
summary: "sig ask <question> --audience <domain> reads only layers whose domain flows to the audience, ranks them with know.search and returns each fact with its path; every refused domain is reported with its reason, and a client is named only to itself."
status: stable
weight: 34
docs: [README.md]
adrs: [adr-0006]
rules: [project.sig-private-by-default]
related: [knowledge-base, knowledge-search, receptionist-answer, sig-mcp]
tags: [ask, audience, citations]
---

## What it does

`sig ask` returns the top facts with `path`, `repo`, `domain`, `kind`, `score` and `matched`, and a `refused` list naming each domain it did not read (`flow_denied`, `domain_undeclared`, `read_denied`). Every answer writes an evidence line that keeps the question only as its SHA-256.

## What it does not do

It never reads a domain that does not flow to the audience, and it never answers from a refused layer.

## Existence

- Terms: `sig ask`, `know_ask`
- deployed: not applicable, it answers from the private index under $SIG_HOME; its public counterpart in the browser is feature ask-sig-page
- api: not applicable, a static public API cannot run a question against the private index; the public records are served by feature static-api
