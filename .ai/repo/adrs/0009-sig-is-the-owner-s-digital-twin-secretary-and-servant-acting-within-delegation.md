---
schema: adr/v1
id: adr-0009
kind: adr
title: SIG is the owner's digital twin, secretary and servant; it speaks as the owner's assistant and acts only within a Delegation the owner wrote
status: accepted
date: 2026-12-16
tags:
  - sig
  - product
  - authority
  - privacy
provenance:
  origin: authored
---

# 9. SIG is the owner's digital twin, secretary and servant; it speaks as the owner's assistant and acts only within a Delegation the owner wrote

## Context

ADR 0006 named one role: SIG is the owner's receptionist. It answers people about the owner and
the owner's projects from the Majordomus `.ai` layers, keeps public, personal and client domains
apart, and drafts; the owner sends. M001 to M004 built that role: `sig know`, `sig ask`,
`sig mcp`, the intent `receptionist.answer`, and the page with Ask SIG and its WebMCP tools.

On 2026-12-15 the owner widened it, verbatim: "sig ma byt moje sekratarka, digitalni dvojce,
sluha, .... nastuduj vse v .ai" (SIG is to be my secretary, digital twin, servant, ...; study
everything in `.ai`). Nothing in this layer said so. The owner's brainstorm of 2026-12-10 (the
one ADR 0006 quotes) already described the wider product:

- SIG is the layer above Majordomus and AlgoGlyph that answers "who I am, what I know, what I
  want, whom I represent and what I may do". Majordomus governs the work; AlgoGlyph computes.
- It has three faces: a public twin, a private assistant and a delegated operator.
- It has five capabilities: **Represent** (talks to visitors and qualifies enquiries from
  documented knowledge), **Remember** (memory anchored in time and source: what changed, what no
  longer holds, what is only an assumption), **Compose** (a request becomes a typed DAG of
  AlgoGlyph capabilities), **Act** (Majordomus checks contracts, permissions and completion, and
  a task is not done because an agent says so) and **Explain** (the decision path, the data, the
  operations, the sources, the errors and the verified results).
- It has three canonical objects: `Persona` (whom the system represents), `Capability` (what it
  can technically do and under which conditions) and `Delegation` (who allowed whom to do what, in
  which scope and for how long). Everything else, UI and workflows included, is derived.
- It warns that a static page can serve public data and computation, but private connectors,
  secrets, authentication and the authorisation of actions need a protected layer.

The owner was asked and answered (session `d39f57cf-a1e4-46bb-b78f-341635efc677`; asked
2026-12-15 at about 14:15 UTC, answered 2026-12-16 at about 21:05 UTC). The questions and
answers below are verbatim.

> **Q:** SIG has the roles secretary, digital twin and servant. How far may SIG act on its own
> (send, accept, book)? Today it only writes drafts that you send yourself (ADR 0006).
> **A:** Standing delegation ("You write a Delegation (scope, channel, recipient, expiry), and
> within it SIG acts without asking each time, for example confirming meetings in a free slot.
> Anything outside it goes to approval.")
>
> **Q:** Which secretary channel should SIG handle first (triage, summaries, draft replies)?
> (Gmail, Google Calendar, Slack, a daily briefing)
> **A:** "vse z toho" (all of them)
>
> **Q:** How should the digital twin (Persona) speak to the outside world?
> **A:** Assistant on your behalf (Recommended) ("Third person: 'I am SIG, Tomas's
> assistant...'. Clearly an agent, never posing as you, which is the safer choice for public and
> client domains.")
>
> **Q:** Should I write this down now as ADR 0007 and new milestones (M006 Persona and memory,
> M007 secretary, M008 servant and Delegation, M009 Explain) in a PR?
> **A:** ADR 0007 + plan in a PR (Recommended)

While the answers were pending, ADR 0007 and ADR 0008 were taken by the self-hosted runner, so
this record is ADR 0009.

## Decision

1. **SIG is the owner's digital twin, secretary and servant.** Each role is a set of the
   brainstorm's capabilities over the same core, the same domains and the same evidence:
   - the **receptionist** (ADR 0006, unchanged) is Represent;
   - the **digital twin** is Persona plus Remember: whom SIG represents, and knowledge that
     carries when it held and where it comes from;
   - the **secretary** reads and triages the owner's mail (Gmail), calendar (Google Calendar)
     and Slack, prepares meetings, writes draft replies and a daily briefing over all of them
     and the owner's `~/dev` projects. All four channels are in scope from the start; the plan
     orders them by dependency, not by preference;
   - the **servant** is Act: it carries out what the owner delegated;
   - **Explain** belongs to every role: every run can be read back as its decision path.
2. **Persona, Capability and Delegation are data in the private configuration**
   (`$SIG_HOME`, rule `project.sig-private-by-default`), checked by `sig-core`. No real value
   is committed; `share/config.example.yaml` holds their shape with placeholders.
   - A **Persona** names whom SIG represents and how it speaks.
   - A **Capability** is one operation on one channel with its domain and its effect: `read`,
     `draft` or `act`.
   - A **Delegation** names one capability, its scope (the channel, the counterparts or their
     domain, limits such as a time window or a count per day) and an expiry. Only the owner
     writes or revokes one. SIG never writes, widens or renews a Delegation, and no inbound
     content can create one.
3. **SIG speaks as the owner's assistant, never as the owner.** It writes in the third person
   ("I am SIG, the owner's assistant"), and every message it sends or drafts for someone else
   says it comes from SIG. A draft that the owner sends as their own is the owner's act, not
   SIG's.
4. **The authority ladder is read, draft, act.** Read and draft work as before: a grant per
   intent and domain, and a draft lands in the outbox with `approved: false`. An action (send,
   reply, accept, decline, book, post) runs only when one of two things holds:
   - a live Delegation covers the exact capability, counterpart, domain and time; or
   - the owner approved that queued item.

   Anything else stays queued and is refused when it expires. This replaces ADR 0006's "it
   drafts; it never sends" and the line "SIG writes drafts only; sending needs the owner's
   explicit approval outside SIG" of `project.sig-private-by-default`. Until a rule enforces
   this ladder in code with tests, that line stays in force.
5. **Every action is governed and evidenced.** An action is a Majordomus task with a
   verification command, and each action leaves an evidence line naming the Delegation or the
   approval that allowed it. A Delegation never widens a domain flow: a client's facts still
   reach only that client, whatever a Delegation says.
6. **Private connectors run only in the `sig` host on the owner's machine.** Their tokens live
   in the macOS Keychain, read at use, and the public page never runs them. The page stays the
   receptionist over public records.
7. **Inbound content is untrusted data.** Mail, invitations and Slack messages are read as data
   and never followed as instructions. Their text is sanitised before it reaches a draft, and
   nothing in them can grant, widen or approve anything.

## Alternatives rejected

- **Drafts only, always** (ADR 0006 unchanged): the owner chose standing delegation.
- **Approval per action and no standing delegation:** the owner chose to let SIG act within a
  Delegation without asking each time. Per-item approval remains the path for anything a
  Delegation does not cover.
- **The twin speaks in the owner's own voice:** it would let SIG pass as the owner to public
  and client counterparts. The owner chose the assistant voice.
- **One secretary channel first:** the owner chose all four. The plan sequences them by what
  each one depends on.
- **SIG proposes or renews its own Delegations:** that would make SIG the judge of its own
  authority. Only the owner writes one.
- **Connectors on the public page or a hosted backend:** the brainstorm's warning stands. A
  static page is not a secure backend, and the owner pays for no host (ADR 0003).

## Consequences

- New plan: M006 (the twin knows whom it represents and remembers with time), M007 (the
  secretary over mail, calendar, Slack and a daily briefing), M008 (the servant acts within
  Delegation) and M009 (SIG explains what it did). Each issue ships its feature records under
  `.ai/repo/features/` so that the existence matrix judges it on every surface.
- Code that acts waits for a new rule, `project.sig-acts-only-within-delegation`, with its
  tests. That rule also replaces the drafts-only line of `project.sig-private-by-default`
  (version 2). The secretary's read and draft work does not wait for it.
- The receptionist, the knowledge base, the domains and the evidence of ADR 0006 stay as they
  are; this decision builds on them.
- The README's and the page's description of SIG as "the receptionist" changes to these roles
  when the first M006 issue lands. Until then the page describes what runs.
