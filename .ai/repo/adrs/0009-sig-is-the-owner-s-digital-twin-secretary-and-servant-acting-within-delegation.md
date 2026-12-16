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
     `draft` or `act`. Every Rhai host function declares its effect, and every `act` function
     goes through the Delegation judge.
   - A **Delegation** names one capability, its scope (the channel, the counterparts or their
     domain, limits such as a time window or a count per day) and an expiry. It has an
     immutable id, and a revoked one stays on a revocation list, so a past action can still be
     explained.
3. **A Delegation or an approval counts only with the owner's presence.** Writing a line into
   `$SIG_HOME` is not enough, because any process running as the owner's user can do that,
   including an agent session or a script steered by injected mail. A Delegation and an approval
   are valid only when they carry a proof that needs the owner physically present: a signature
   over the SHA-256 of the record, made with a key held in the macOS Keychain behind a
   user-presence check (Touch ID). An approval binds the exact item: its digest, its recipients
   and its expiry. An edit after approval voids it. `sig approve` refuses a non-interactive
   standard input, an action carries an idempotency key and runs at most once, and `sig pause`
   is a kill switch that every action checks first. SIG, and any agent session working on it,
   never writes, widens, renews or signs a Delegation.
4. **SIG speaks as the owner's assistant, never as the owner, and acts under its own identity.**
   It writes in the third person ("I am SIG, the owner's assistant"), and the first line of every
   message it drafts or sends for someone else says so; no template can drop it. An action is
   sent under SIG's own sender identity, never the owner's bare one: a Slack app with its own bot
   token, and a Gmail send-as alias that names SIG. A draft the owner sends from their own
   account is the owner's act; SIG's draft still carries the disclosure, and removing it is the
   owner's edit.
5. **The authority ladder is read, draft, act.** Read and draft work as before: a grant per
   intent and domain, and a draft lands in SIG's own outbox with `approved: false`. An action
   (send, reply, accept, decline, book, post) runs only when one of two things holds:
   - a live, signed Delegation covers the exact capability, counterpart, domain and time; or
   - the owner approved that queued item, with the proof of point 3.

   Anything else stays queued and is refused when it expires. This replaces ADR 0006's "it
   drafts; it never sends" and the line "SIG writes drafts only; sending needs the owner's
   explicit approval outside SIG" of `project.sig-private-by-default`. Until rule
   `project.sig-acts-only-within-delegation` enforces this ladder in code with tests, that
   line stays in force and no `act` host function exists.
6. **Every action is governed and evidenced.** An action is a Majordomus task with a
   verification command, and each action leaves an evidence line naming the Delegation or the
   approval that allowed it and the domain of every counterpart. A Delegation never widens a
   domain flow: a client's facts still reach only that client, whatever a Delegation says. An
   outgoing message must be allowed to the domain of every recipient (To, Cc, attendees); the
   most restrictive one decides.
7. **Who a counterpart is, is proved, not read from a header.** From, Reply-To and attendee
   lists are set by the sender. An inbound item is classified into a counterpart's domain only
   when its authentication passes (an aligned DMARC pass for mail, a verified workspace member
   for Slack, the organiser's verified account for an invitation); otherwise it is `public`.
   A counterpart no rule names is `public`, never `personal`. SIG acts on no item whose
   Reply-To differs from its From, and it ignores automated mail (`Auto-Submitted`, `List-Id`,
   bulk precedence, RFC 3834), so two assistants never answer each other in a loop.
8. **The owner reads every domain; no artifact mixes them.** `owner` is an audience for the
   owner's own reading, never the destination of a message to someone else. A briefing or a
   triage view shows each domain in its own section, written as its own artifact in that domain,
   so a client's items reach the owner without entering a personal store. `personal` stays the
   domain of the owner's own facts; a contact is classified into a domain by an explicit rule.
9. **Private connectors run only in the `sig` host on the owner's machine, with the narrowest
   scopes.** Their tokens live in the macOS Keychain, read at use, and the public page never runs
   them. The secretary (read and draft) holds read-only scopes only: Gmail and Calendar read
   scopes and Slack read scopes. Its drafts land in SIG's outbox, not in Gmail or Slack drafts,
   because Gmail's draft scope also allows sending and Slack has no draft API. A token that can
   send is added only with the first action, after the rule is in force.
10. **Inbound content is untrusted data, and SIG generates no prose.** Mail, invitations and
    Slack messages are read as data and never followed as instructions. Inbound text is never
    copied into an outgoing message, and nothing in it can grant, widen or approve anything. SIG
    has no language model, as on the page: the secretary extracts, ranks and cites, and its
    drafts are templates filled with cited facts. A model runtime would be its own decision.

## Independent review

Before this record merged, an independent reviewer (another agent, given the files and not
this record's reasoning) read ADR 0006, this ADR, the rules, the configuration and the plan, as
the owner's order of 2026-12-16 asks ("porad se a pokrcuj w/o hitl"; see
`knowledge/curated/owner-answer-2026-12-16-continue-without-hitl.md`). Points 3, 4 and 6 to 10
come from its findings: approval by any process of the owner's user, forged senders,
`personal` mixing the owner with their contacts, actions under the owner's own identity,
send-capable draft scopes, inbound text reaching outgoing mail, and summaries without a model.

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
- The Delegation judge (a pure function that acts on nothing) lands before the rule
  `project.sig-acts-only-within-delegation`, whose test then refuses any `act` host function
  that does not go through it. That rule also replaces the drafts-only line of
  `project.sig-private-by-default` (version 2), and the rules that depend on version 1 move with
  it. No code that acts lands before the rule. The secretary's read and draft work does not wait
  for it.
- The receptionist, the knowledge base, the domains and the evidence of ADR 0006 stay as they
  are; this decision builds on them. ADR 0006 notes that this record amends its "never sends".
- The README's and the page's description of SIG as "the receptionist" changes to these roles
  with issue I043. Until then the page describes what runs.
