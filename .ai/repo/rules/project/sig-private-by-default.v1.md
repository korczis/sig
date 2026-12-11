---
id: project.sig-private-by-default
version: 1
kind: rule
title: Nothing private in the repository
description: Identity, client domains, channels, templates, ledger and evidence live under $SIG_HOME, never in this repository.
statement: The repository carries only placeholder configuration; every private value, client name, channel id, template, ledger and evidence file lives under $SIG_HOME.
status: active
class: blocking
depends_on: []
tags: [security, privacy]
---

# Rationale

SIG works across public, personal and client domains. A client domain's data may flow only to
that client's outputs, and a client is never named in this repository.

# Required behaviour

- `share/config.example.yaml` and tests use placeholder domains (`client`), names and ids.
- Evidence is redacted (token shapes, the home path) before it is written; command outputs are
  digested, not kept.
- SIG writes drafts only; sending needs the owner's explicit approval outside SIG.

# Failure behaviour

A reviewer refuses a change that commits a real identity, client name, channel id, token or
any file from `$SIG_HOME`.

# Verification

The end-to-end tests assert that a personal source is never read under a client grant, that
client facts cannot flow into a personal output, and that no evidence line carries the home
path.
