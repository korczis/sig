---
schema: feature/v1
id: sig-mcp
kind: feature
title: sig mcp serves the knowledge tools over stdio, bounded by the audience
short_title: MCP server
headline: An AI client asks SIG over MCP and gets only what its declared audience may see.
summary: "sig mcp is a stdio JSON-RPC 2.0 MCP server with the knowledge tools know_search, know_ask and know_layers and the read-only record tools dev_registry, evidence_read, intent_steps and intent_drafts; the session is bounded by the audience given at start (default public), and a call naming another audience is refused."
status: stable
weight: 38
docs: [README.md]
adrs: [adr-0006]
rules: [project.sig-private-by-default]
related: [receptionist-ask, knowledge-search]
tags: [mcp, json-rpc]
---

## What it does

`sig mcp` answers initialize, ping, tools/list and tools/call. Every call is recorded as evidence; an undeclared audience or a missing configuration stops the server before it serves.

## What it does not do

It never widens its session's audience, and it serves no tool that writes.

## Existence

- Terms: `sig mcp`, `know_layers`
- deployed: not applicable, it is a local stdio server over the private index under $SIG_HOME; nothing is hosted
- api: not applicable, the MCP server is itself the programmatic surface; the public records have their static API in feature static-api
