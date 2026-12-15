---
schema: context/v1
id: ai.repo.knowledge.curated.owner-answer-2026-12-15-arm64-runner
kind: context
title: The owner chose how a second, arm64 CI runner gets its JIT configs (2026-12-15)
description: The owner's answer, verbatim, on how an arm64 host without a GitHub login runs sig's self-hosted CI jobs beside the x86_64 one (ADR 0007).
status: active
scope: subtree
providers: ["*"]
audience: [human, agent]
composition: extend
order: 100
---

# Owner answer: how the arm64 runner gets its JIT configs

- **Session:** 1650f8c5-a641-489a-bd4b-65218b836f98 (Claude Code, this repository), 2026-12-15,
  about 18:30 UTC. The question was asked in that session's other window (the one verifying
  production in a browser); this record is written by the window that owns the runner work, from
  that window's verbatim relay.
- **Question, in substance:** an idle arm64 host could take sig's CI jobs beside the x86_64
  runner, but it has no GitHub login, and minting a JIT runner config needs admin on the
  repository. Options: "(a) the owner runs `gh auth login` on the arm64 host; (b) runner.sh
  mints the JIT configs on the x86_64 host, which has the login, and passes them to the arm64
  host".
- **Answer, verbatim:** "all of above".
- **Confirmed directly:** the owner wrote the same answer, "all of above", in this window
  too (session 1650f8c5, 2026-12-15, about 18:35 UTC), right after the options were reported.

## What it decides

- **(b) is the primary path.** The x86_64 host mints each one-time JIT config and runs the
  container on the arm64 host through `DOCKER_HOST` over ssh (measured: `docker info` there
  answers `aarch64`). No long-lived token reaches the arm64 host. The Docker host is named in an
  env file outside the repository, never in it.
- **(a) is a fallback the owner does by hand** (an interactive login). Once it exists, the arm64
  host may mint its own configs; (b) never depends on it.
- The arm64 runner starts only after the change that makes the jobs arch-neutral is on main
  (gitleaks, the image's Node, the JIT labels): a pull request's run uses the workflow of its
  merge ref, so a runner that took jobs earlier would fail them.
