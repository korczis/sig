---
schema: adr/v1
id: adr-0006
kind: adr
title: SIG is the owner's receptionist, answering from the .ai layers; the OSINT application moves to its own repository
status: accepted
date: 2026-12-11
tags:
  - sig
  - product
  - architecture
provenance:
  origin: authored
---

# 6. SIG is the owner's receptionist, answering from the .ai layers; the OSINT application moves to its own repository

> **Amended by ADR 0009** (2026-12-16): SIG is also the owner's digital twin, secretary and
> servant. Its "it drafts; it never sends" gives way to the read, draft, act ladder of ADR 0009,
> in force once rule `project.sig-acts-only-within-delegation` is; everything else here stands.

## Context

This repository holds two products under one name. The first is the older Elixir/Phoenix
OSINT application (Czech public registries, a blackboard multi-agent system, LiveView labs).
The second is SIG, the Rust, wasm32 and Rhai agent merged here on 2026-12-10 (ADR 0001).
ADR 0004 and the work that followed it (the crates `sig-osint`, `sig-blackboard`,
`sig-agents`, `sig-llm` and `sig-site`, the GitHub Pages site, the branch
`feature/retire-phoenix`) treated porting the OSINT application as SIG's own work.

On 2026-12-11 the owner corrected this: "hele sig je muj receptioninst, tady doslo k nejakemu
nedorozumeni, vse si dostuduj, proto jsem te smeroval na ty markdowns vse je popsano v dev v
.ai majordomus folders", and "neplet majordomus a ostatni dev projekty v ~/dev/ s .ai/
majordomus".

The owner's brainstorm of 2026-12-10 describes the same thing: SIG Represent "talks to the
visitors of your portfolio, explains projects, qualifies enquiries, and answers from documented
knowledge, not from the model's improvisation"; "one SIG persona can work on a personal site,
in a messenger, as an organisation's receptionist and as a working agent"; and SIG is a private
product, kept separate from the environments it works in.

The owner was asked and answered (session `49fc1503-f819-4c55-91d9-affa9fee9587`,
2026-12-11 ~19:30 UTC):

> **Q:** I machine-searched all 64,211 unique ~/dev/\*\*/.ai/\*\*/\*.md files. None of them says
> 'SIG is my receptionist'. Your SIG brainstorm (2026-12-10) says 'SIG Represent: talks to
> visitors, explains projects, qualifies enquiries, answers from documented knowledge'. Is that
> what you mean?
> **A:** Answers from .ai layers ("SIG is my receptionist: it answers people (visitors,
> enquiries, calls) about me and my projects, and its knowledge base is what the ~/dev/\*\*/.ai
> Majordomus layers describe. It is not Majordomus itself and not the other projects' code.")
>
> **Q:** In ~/dev/sig a previous session ported the old Elixir OSINT app to Rust (crates
> sig-osint/blackboard/agents/llm/site, the Pages site, ADR 0004, branch
> feature/retire-phoenix) as if it were SIG. What should happen to that work?
> **A:** Separate repo ("Move the OSINT app and its Rust port out to its own repository, so
> ~/dev/sig is SIG the receptionist only.")

## Decision

1. **SIG is the owner's receptionist.** It answers people (visitors, enquiries, calls) about
   the owner and the owner's projects, and it drafts; it never sends without the owner's
   approval (`project.sig-private-by-default`).
2. **Its knowledge base is the Majordomus `.ai/` layers under `~/dev`**: what each
   repository's `.ai/` describes (why, features, ADRs, curated knowledge, project plans,
   rules). SIG reads those layers as data. It is not Majordomus, and it does not read the
   other projects' code as its knowledge. Majordomus and AlgoGlyph stay what ADR 0001 says:
   surfaces SIG calls through their CLI and MCP.
3. **Domains still bind the knowledge.** A layer belongs to a domain (public, personal, or a
   client's), and an answer carries only what its audience's domain may see: a client's layer
   never reaches a public or personal answer, and a client is never named here.
4. **The OSINT application moves to its own repository**, with its Rust port (the crates
   `sig-osint`, `sig-blackboard`, `sig-agents`, `sig-llm`, `sig-site`), its Pages site,
   ADR 0004 and the work of `feature/retire-phoenix`. After the move this repository is SIG
   the receptionist only. The new repository's name, visibility and history are decided when
   the move is planned.

## Alternatives rejected

- **SIG as the port of the OSINT application** (ADR 0004 as written): the owner's correction
  above.
- **SIG as only a voice receptionist on the pattern of a client's receptionist product**: the
  owner chose the knowledge-base answer; a voice channel may come later as one channel of it.

## Consequences

- ADR 0004 describes the OSINT application's port, not SIG; it moves with that application.
- Until the move, no session continues the OSINT port in this repository as SIG work.
- The next SIG work is the knowledge base: discover the `.ai/` layers under `~/dev`, classify
  each by domain, and answer from them with evidence (the file each fact comes from).
