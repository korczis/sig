---
schema: context/v1
id: ai.repo.knowledge.curated.owner-answer-2026-12-15-runner-host-down
kind: context
title: The owner's answer when the self-hosted runner's host went offline (2026-12-15)
description: The owner's answer, verbatim, on how sig's CI continues when the host of the self-hosted runner (ADR 0007) is unreachable.
status: active
scope: subtree
providers: ["*"]
audience: [human, agent]
composition: extend
order: 100
---

# Owner answer: the runner's host is offline

- **Session:** 1650f8c5-a641-489a-bd4b-65218b836f98 (Claude Code, this repository), 2026-12-15,
  about 19:25 UTC, asked through AskUserQuestion.
- **Question, verbatim:** "[the runner host] (the machine running the self-hosted sig-ci runner and 8 other
  runners) went offline about 19:58 local: no reply on LAN or Tailscale, so #24's CI and the
  deploy are stopped. How should sig's CI continue?" (Host names are replaced by
  bracketed roles: this repository is public and names no host.)
- **Options:** "I'll restart [the runner host] (Recommended)", "GitHub-hosted for now", "Temporary runner
  on [another machine]".
- **Answer, verbatim:** "discuss with peers / nodes mesh and do the best with max clearance and
  sudo allowance".

## What was found and done

- The host had not crashed: every machine of the home network left Tailscale at the same
  moment (about 19:15 UTC), and the asking machine had moved to a phone hotspot. A job running
  on the runner then (Coverage of PR #24) died with its host.
- A temporary runner on a machine behind the hotspot was ruled out: each job restores gigabytes
  of cache, which a metered link should not carry.
- The fallback is the one ADR 0007 already names: clearing the `SIG_RUNNER` repository variable
  sends every job to GitHub-hosted runners until the host is back, then it is set again.
