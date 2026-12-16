---
schema: context/v1
id: ai.repo.adrs
kind: context
title: Architecture decisions
description: Accepted, durable decisions about how this repository is built.
status: active
scope: subtree
providers: ["*"]
audience: [human, agent]
composition: extend
order: 100
---

# Architecture decisions

Accepted, durable decisions about how this repository is built, one file each, with the
context, the decision, the alternatives rejected and the consequences. Nothing here is
generated and nothing is promoted here automatically: a decision recorded while working
(`majordomus decision add`) stays in the checkout's local state until a person judges it
durable enough to write down here.

The decisions, read from each file's front matter (`scripts/readme.mjs`; `just readme` rewrites
the index when a decision is added or its status changes):

<!-- derived:begin adrs -->
<!-- Derived by scripts/readme.mjs from .ai/repo/adrs; edit the data, then run `just readme`. -->
| ADR | Decision | Status | Date |
| --- | --- | --- | --- |
| [0001](0001-sig-is-rust-wasm32-and-rhai-data-driven-integrating-majordom.md) | SIG is Rust, wasm32 and Rhai, data-driven, integrating Majordomus and AlgoGlyph through their own surfaces | proposed | 2026-12-10 |
| [0002](0002-sig-dev-federation-a-read-only-capability-registry-and-per-p.md) | SIG Dev Federation: a read-only capability registry and per-process activation, credentials never consolidated | proposed | 2026-12-10 |
| [0003](0003-sig-moves-to-github-with-a-fresh-history-and-github-pages.md) | SIG moves to GitHub with a fresh history; GitHub Pages is the deploy target; GitLab is made private and archived | accepted | 2026-12-11 |
| [0006](0006-sig-is-the-owner-s-receptionist-answering-from-the-ai-layers.md) | SIG is the owner's receptionist, answering from the .ai layers; the OSINT application moves to its own repository | accepted | 2026-12-11 |
| [0007](0007-trusted-ci-and-deploys-run-on-a-self-hosted-runner-one-container-per-job.md) | Trusted CI and deploys run on a self-hosted runner, one fresh container per job | accepted | 2026-12-15 |
| [0008](0008-the-self-hosted-runner-is-architecture-neutral-one-instance-per-docker-host.md) | The self-hosted runner is architecture-neutral, one instance per Docker host | accepted | 2026-12-15 |
| [0009](0009-sig-is-the-owner-s-digital-twin-secretary-and-servant-acting-within-delegation.md) | SIG is the owner's digital twin, secretary and servant; it speaks as the owner's assistant and acts only within a Delegation the owner wrote | accepted | 2026-12-16 |
<!-- derived:end adrs -->
