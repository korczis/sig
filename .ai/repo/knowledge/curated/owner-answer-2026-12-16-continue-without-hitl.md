---
schema: context/v1
id: ai.repo.knowledge.curated.owner-answer-2026-12-16-continue-without-hitl
kind: context
title: The owner ordered SIG's ADR 0009 work to land and continue without asking (2026-12-16)
description: The owner's answer, verbatim, that lets the session merge PR #48 once green, deploy and verify it, and go on with the M006 plan after an independent review instead of a human check.
status: active
scope: subtree
providers: ["*"]
audience: [human, agent]
composition: extend
order: 100
---

# Owner answer: consult, then continue without a human in the loop

- **Session:** d39f57cf-a1e4-46bb-b78f-341635efc677 (Claude Code, this repository), 2026-12-16,
  at about 21:40 UTC, asked in the session's reply.
- **Question, verbatim:** "Mám PR #48 po zelené CI mergnout, počkat na nasazení a ukázat ti nové
  stránky na produkci?" (Shall I merge PR #48 once CI is green, wait for the deploy and show you
  the new pages in production?)
- **Answer, verbatim:** "porad se a pokrcuj w/o hitl" (consult and continue without a human in
  the loop).

## What it allows

- PR #48 (ADR 0009, the plan M006-M009, the audiences and the table font fix) merges once CI is
  green and an independent review has found nothing that blocks it; the session then reads
  production and runs the production checks itself.
- The session continues with the plan of ADR 0009 in dependency order, one issue per branch
  named by its slug (rule `project.landed-work-names-its-issue`), each merged, deployed and
  verified before it is called done.
- "Consult" is an independent review (another agent or an advisor of `majordomus reasoning`)
  before a merge, never the owner.

## What it does not allow

It changes no rule. Nothing acts on the owner's mail, calendar or Slack before rule
`project.sig-acts-only-within-delegation` (I049) is in force, and no Delegation is written by a
session: ADR 0009 keeps that the owner's act.
