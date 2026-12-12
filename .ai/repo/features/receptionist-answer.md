---
schema: feature/v1
id: receptionist-answer
kind: feature
title: The receptionist.answer intent drafts a reply from cited facts and never sends it
short_title: Draft reply
headline: A question to the owner gets a draft reply built from cited facts, waiting for the owner's approval.
summary: "The receptionist.answer intent (YAML and Rhai) asks the knowledge base, composes a draft from the numbered facts with their files, checks the flow again and writes it to the outbox with approved: false under a Majordomus task with evidence."
status: stable
weight: 36
docs: [README.md]
adrs: [adr-0006]
rules: [project.sig-private-by-default]
related: [receptionist-ask, slack-proposal-run]
tags: [intent, rhai, draft]
---

## What it does

`sig run receptionist.answer` runs majordomus.start, know.ask, draft.compose, draft.write, majordomus.finish and ledger.commit. If no readable layer answers, it fails rather than answer from a refused layer.

## What it does not do

It never sends the reply; a person approves and sends it.

## Existence

- Terms: `receptionist.answer`
- deployed: not applicable, the run writes a private draft under $SIG_HOME (rule project.sig-private-by-default) and runs on the owner's machine
- api: not applicable, a static public API cannot run an intent without publishing private data
- mcp: not applicable, `sig mcp` serves no tool that writes, and a run writes a draft; the facts a reply cites are served by its `know_ask` tool (feature sig-mcp)
