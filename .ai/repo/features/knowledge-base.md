---
schema: feature/v1
id: knowledge-base
kind: feature
title: The knowledge base is read from the owner's .ai layers, each bounded by its domain
short_title: Knowledge base
headline: SIG knows what the owner's projects record about themselves, and never mixes a client's records with anyone else's.
summary: "sig know scan walks the configured roots for Majordomus .ai layers, parses every record with sig-core's know.parse, assigns each layer a domain (public, personal or a client) and keeps the index under $SIG_HOME; sig know layers lists them and sig know rollback restores the previous index."
status: stable
weight: 30
docs: [README.md]
adrs: [adr-0006]
rules: [project.sig-private-by-default, project.no-private-data-public]
related: [knowledge-search, receptionist-ask]
tags: [knowledge, majordomus, domains]
---

## What it does

`sig know scan` reads every supervised repository's `.ai/repo` under the configured roots, parses ADRs, rules, issues, milestones, features and knowledge with `know.parse`, and records the domain of each layer from the configuration. A client repository is refused unless it is mapped to its own client.

## What it does not do

It reads no `.ai/local` and no source code, and it writes nothing into the layers it reads.

## Existence

- Terms: `sig know`, `know.parse`, `know_layers`
- deployed: not applicable, the index of the owner's machine lives under the private $SIG_HOME (rule project.sig-private-by-default); only this repository's public layer is published, by feature static-api
