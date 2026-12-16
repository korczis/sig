---
schema: feature/v1
id: persona-and-delegation
kind: feature
title: Persona, Capability and Delegation are data that the core checks
short_title: Authority
headline: What SIG may read, draft or do for the owner is written down, checked, and never decided by SIG itself.
summary: "The authority block of the private configuration holds the Persona, the Capabilities with their effect (read, draft, act), the Delegations, the revocation list and the counterpart rules; sig check judges it through sig-core's authority.check (also wasm32), and every Rhai host function declares its effect, none of them act."
status: stable
weight: 26
docs: [README.md]
adrs: [adr-0009]
rules: [project.sig-private-by-default]
related: [wasm-core, slack-proposal-run, receptionist-answer]
tags: [authority, delegation, persona, privacy]
---

## What it does

`sig check` refuses, by name, a Delegation without an id or an expiry, one naming an unknown or
non-`act` capability, one whose domain its capability's facts may not reach, a malformed window
or limit, a Persona whose disclosure does not name SIG, and any use of the reserved `owner`
audience as a domain or destination. It reports the standing of every Delegation (`live`,
`revoked`, `expired`) and the effect of every host function (`HOST_FUNCTIONS`); a counterpart no
rule names is `public`.

## What it does not do

It judges no action: a Delegation's owner-presence signature and whether it covers one action
are `delegation.judge` (issue I050). It writes no Delegation, and no host function acts yet.

## Existence

- Terms: `authority.check`, `HOST_FUNCTIONS`
- deployed: not applicable, the authority set is the owner's private configuration under $SIG_HOME (rule project.sig-private-by-default) and is never served
- api: not applicable, a public static API would publish whom the owner delegated what to
- mcp: not applicable, no MCP session may read the owner's Delegations: an agent that knew their scopes could aim an injection at them
