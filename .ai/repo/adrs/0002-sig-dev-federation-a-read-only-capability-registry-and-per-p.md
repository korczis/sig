---
schema: adr/v1
id: adr-0002
kind: adr
title: SIG Dev Federation: a read-only capability registry and per-process activation, credentials never consolidated
status: proposed
date: 2026-12-10
tags:
  - sig
  - security
  - environment
provenance:
  origin: authored
---

# 2. SIG Dev Federation: a read-only capability registry and per-process activation, credentials never consolidated

## Context

The owner's development root (`~/dev`) holds more than fifty repositories: personal ones,
client ones, worktrees, nested clones. Each grew its own `.envrc`, tool pins, task runners,
MCP manifests and credential-provider calls. The owner asked (2026-12-10, mission "SIG
Development Environment Federation") for one coherent, discoverable view and project-scoped
activation, explicitly **not** a merge of every variable, credential and permission into one
global environment: "Federate capabilities. Isolate credentials. Derive configuration. Enforce
scope. Verify outcomes."

What already exists was surveyed first. Majordomus's environment surface
(`majordomus_environment`, `majordomus env export|enter`) describes one supervised repository
at a time and refuses one without `.ai/manifest.yaml`. Its `scope` classifies tracked secrets
by a name list (`scope.yaml` `secret.names`). It has no cross-repository inventory, no
credential-provider detection and no capability registry for projects. AlgoGlyph offers a
validated topological sort over MCP. direnv already holds the owner's allow decisions per
`.envrc` hash, and asdf the toolchains.

## Decision

`sig dev` (crate `sig-cli`, module `dev`; pure parsing in `sig-core::dev`, also the wasm32
operation `dev.envrc`) is the federation. Its behaviour is data in `share/dev/federation.yaml`,
overlaid by the private `$SIG_HOME/dev/federation.yaml`, which holds the tenants and grants.

1. **Discovery is read-only and inert.** It walks one root with bounded depth and entry
   count. It never follows a symbolic link, never opens a secret file (secret files are found by
   name, Majordomus's `scope.yaml` list first), and never executes what it reads. An `.envrc` is
   parsed as text into statement kinds, variable names, value classes and provider references;
   values are dropped where they are read, and dynamic shell stays opaque. Ignore semantics
   come from `git check-ignore --no-index`, tracked secrets from `git ls-files`.
2. **The registry is derived, deterministic and private.** It is a JSON body with no clock,
   sorted, digested over its canonical form, with the previous version kept for rollback. A
   Markdown report is generated from it. It lives under `$SIG_HOME/dev/`, never in a
   repository. A scan is a Majordomus task in the SIG ledger, finished with `shasum -a 256 -c`
   over the body.
3. **Capability states never inflate.** The states are discovered, available, configured,
   verified, unavailable, conflict and requires-approval. VERIFIED comes only from
   `sig dev verify`, whose order AlgoGlyph's topological sort computes over the capability
   dependency graph, re-checked by `sig_core::plan::verify`.
4. **Activation is per child process, in five layers:** safe defaults (a whitelist), toolchain
   shims, `direnv exec` only when the owner has allowed the `.envrc`, tenant, then execution
   grants. A grant names one repository, one tenant, one variable and one provider reference,
   optionally with an expiry. It resolves at execution into that child only. A grant for
   another repository or tenant, an expired one, or an unresolvable one is refused, and
   nothing runs when a grant fails. SIG never approves a direnv file and never writes a grant.

## Alternatives rejected

- **One merged environment or global `.envrc`:** it would put every project's credentials in
  every process and erase tenant boundaries; the owner ruled it out.
- **Extending Majordomus's environment surface now:** it is per supervised repository by
  design, and the federation must cover unsupervised and client repositories. SIG calls
  Majordomus (governance, secret names) rather than changing its internals. A future
  Majordomus cross-repository view can consume this registry's schema
  (`sig/dev-registry/v1`).
- **Sourcing `.envrc` in a sandbox to learn its effect:** that still executes untrusted code.
  Text parsing with opaque fallback gives less information and none of the risk.
- **A custom dependency solver:** AlgoGlyph's validated topological sort exists, and SIG only
  verifies its answer.

## Consequences

- Inventory is safe to run repeatedly. A test proves that it writes nothing under the root
  and never runs a malicious `.envrc`.
- The registry contains repository names and variable names, including client ones. It is
  metadata that stays in the private SIG home and is never committed or sent.
- What text parsing cannot see (opaque lines, conditionals) is reported as low confidence and
  as needing review, rather than guessed.
- Activation of a repository whose `.envrc` the owner has not allowed runs without that layer
  until the owner allows it.
- A grant is the owner's act in the private overlay. No grant exists until the owner writes
  one.
