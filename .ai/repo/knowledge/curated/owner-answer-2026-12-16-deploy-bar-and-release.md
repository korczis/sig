---
schema: context/v1
id: ai.repo.knowledge.curated.owner-answer-2026-12-16-deploy-bar-and-release
kind: context
title: The owner's bar for a deploy and the first public release (2026-12-16)
description: The owner's order, verbatim, on what every deploy of sig carries, and the owner's answer, verbatim, approving the first public release v0.3.0 (I031).
status: active
scope: subtree
providers: ["*"]
audience: [human, agent]
composition: extend
order: 100
---

# Owner order and answer: the deploy bar and v0.3.0

## The bar for every deploy

- **Session:** 1650f8c5-a641-489a-bd4b-65218b836f98 (Claude Code, this repository),
  2026-12-16, given as a `/loop` prompt in both windows of the session.
- **Order, verbatim:** "pokracuj, nasad a ukaz mi to live v browseru - v kazdem nasazani nejmin
  dotazenych 15 issues + 5 mrs, pokryto testy, vcetne playwright overeno v browseru"
  ("continue, deploy and show it to me live in the browser: every deploy carries at least 15
  finished issues and 5 merged pull requests, covered by tests, Playwright included, verified
  in a browser").
- **How it is applied:** a deploy is counted by the plan issues it lands with their acceptance
  evidence and the pull requests merged into it. The deploy of 2026-12-16 counts its issues and
  pull requests in the records change that stamps them done, each with the commit production
  serves and the Pages run whose Verify production passed.

## The first public release (I031)

- **Question, verbatim** (asked through AskUserQuestion in the session's second window,
  2026-12-16 about 14:10 UTC): "Can sig get its first public release (I031)? That means one tag
  on main (e.g. v0.3.0), pushed by name, never --tags, plus a GitHub release whose notes are
  derived from the merged PRs. The local v0.2.4-* tags are not in main's history and never
  leave the clone. Without I031 the next deploy closes 14 issues, not 15."
- **Answer, verbatim:** "Yes, v0.3.0 (Recommended)".
- **Confirmed in the first window, verbatim** (2026-12-16 about 16:30 UTC, three times): "ano,
  v0.3.0 tag a release po nasazeni" ("yes, the v0.3.0 tag and release after the deploy").
- **How it is applied:** after the deploy of 2026-12-16 is served and verified, `v0.3.0` tags
  the commit production serves, is pushed alone by name (`git push origin refs/tags/v0.3.0`),
  and a GitHub release carries notes derived from the pull requests merged since the start of
  the repository's public history. No other local tag leaves the clone.
- **Done:** production served 7fd1809 with Pages run 49894275171 green, Verify production
  included; `v0.3.0` tags that commit and was pushed alone by name; the release
  https://github.com/korczis/sig/releases/tag/v0.3.0 names all 45 merged pull requests (I031).
