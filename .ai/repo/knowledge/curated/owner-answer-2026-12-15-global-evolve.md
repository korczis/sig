---
schema: context/v1
id: ai.repo.knowledge.curated.owner-answer-2026-12-15-global-evolve
kind: context
title: The owner approved applying the global /evolve from SIG's findings (2026-12-15)
description: The owner's answer, verbatim, that applied fleet pack v7, the CLAUDE.md bullets and /evolve principle 81 drawn from this repository's findings.
status: active
scope: subtree
providers: ["*"]
audience: [human, agent]
composition: extend
order: 100
---

# Owner answer: apply the global /evolve proposal

- **Session:** 1650f8c5-a641-489a-bd4b-65218b836f98 (Claude Code, this repository), 2026-12-15,
  about 15:10 UTC, asked through AskUserQuestion.
- **Question, verbatim:** "Should this session apply the global /evolve proposal: fleet pack v6
  -> v7 (new rules fleet.ci-runs-once-per-change and fleet.landed-work-names-its-issue) and
  ~/.claude/CLAUDE.md 2.7.3 -> 2.8.0 (three Git Workflow bullets, one Security bullet), plus
  principle 79 in evolve.md? The "Dění v able" session's loop also writes these files."
- **Options:** "Apply now (Recommended)", "Pack only", "Don't apply".
- **Answer, verbatim:** "Apply now (Recommended)".

## Why it was asked

The proposal (`~/.config/majordomus/fleet-proposals/2026-12-15-sig/`) came from four findings in
this repository, each measured across the fleet: 4 of 15 GitHub repositories ran CI twice per
pull request, and `majordomus plan delivery` read 829 of 1087 DONE issues as `none`. Two other
sessions were evolving the global files in loops, and the session asked to apply it declined to
write on a peer's request, so the decision was the owner's.

## What was applied

- Fleet pack v6 -> v7: `rules/ci-runs-once-per-change.v1.md` and
  `rules/landed-work-names-its-issue.v1.md`, through the proposal's `apply.sh`.
- `~/.claude/commands/evolve.md` 2.66.0 -> 2.67.0, principle 81 (principles had reached 80
  meanwhile, so 79 became 81).
- `~/.claude/CLAUDE.md`: the three Git Workflow bullets and the Security bullet, with the next
  minor version, applied once the file had been quiet for 90 seconds (another session had moved
  it to 2.8.0 in the meantime, so the version hunk was redone by hand).

This repository adopts v7 through its own change: `majordomus rules vendor update`, then CI that
runs once per change (`ci.yml`), and the delivery gate of PR #21.
