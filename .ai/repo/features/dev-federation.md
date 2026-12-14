---
schema: feature/v1
id: dev-federation
kind: feature
title: One read-only view of every repository under the development root
short_title: Dev Federation
headline: SIG knows every repository, toolchain and credential reference on the machine without ever reading a secret.
summary: "`sig dev` scans the development root into a versioned capability registry (scan, list, inspect, doctor, diff, capabilities, verify, rollback) and activates one repository's environment for one child process without credentials crossing between repositories."
status: stable
weight: 30
docs: [README.md]
adrs: [adr-0002]
rules: [project.sig-private-by-default]
related: [wasm-core]
tags: [federation, registry, environment, security]
---

## What it does

It reads every repository's files, toolchains, `.envrc` statements (as text, never executed),
credential-provider references and MCP servers into a deterministic registry with its SHA-256,
keeps the previous registry for `sig dev rollback`, and verifies capabilities in AlgoGlyph's
topological order. `sig dev activate` layers safe defaults, toolchain shims, an allowed
`.envrc`, the tenant and execution grants for one child process.

## What it does not do

It never sources an `.envrc`, runs a repository script, opens a secret file, follows a symbolic
link, writes under the root or prints a value.

## Existence

- Terms: `sig dev`, `Dev Federation`, `dev.envrc`
- deployed: not applicable, the registry is an inventory of the owner's machine under the private $SIG_HOME (rule project.sig-private-by-default) and is never served
- api: not applicable, a public static API would publish the private inventory of the owner's machine
