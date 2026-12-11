---
schema: adr/v1
id: adr-0003
kind: adr
title: SIG moves to GitHub with a fresh history; GitHub Pages is the deploy target; GitLab is made private and archived
status: accepted
date: 2026-12-11
tags:
  - sig
  - security
  - deploy
provenance:
  origin: authored
---

# 3. SIG moves to GitHub with a fresh history; GitHub Pages is the deploy target; GitLab is made private and archived

## Context

Until 2026-12-11 the origin was the GitLab project `korczis/sig` and production was the Fly.io
app `sig-prismatic`. Three facts changed that:

- The Fly.io organisation is suspended for non-payment, `sig-prismatic.fly.dev` no longer
  resolves, and the owner decided not to pay for it for now: "fly se zatim platit nebude,
  zatim ciste free github pages" (2026-12-11).
- The owner then ordered the move: "tak to cele ciste migruj na github pres gh cli api"
  (2026-12-11).
- A secret scan before the move (gitleaks over the whole history) found two real-looking
  tokens committed since September 2025 and still present at HEAD: an OpenAI-style `sk-` key
  in `.envrc` (since 2025-09-09) and a GitLab personal access token in `docs/ENVIRONMENT.md`
  (since 2025-09-04), plus the Fly Postgres password in an `.envrc` comment. The GitLab project
  is public, so all three have been publicly readable for over a year.

## Decision

The owner was asked and answered (session `3c8ecb02-2e35-4ee0-9039-9757d9657de8`,
2026-12-11 ~04:00 CET):

> **Q:** Git history of sig contains two real-looking tokens: an `sk-…` API key in .envrc
> (since 2025-09-09) and a GitLab PAT `glp…` in docs/ENVIRONMENT.md (since 2025-09-04). Both are
> still at HEAD, and the GitLab repo korczis/sig is PUBLIC, so both have been public for over a
> year; you need to rotate them either way. How should the history go to the new public GitHub
> repo korczis/sig?
> **A:** Fresh history

> **Q:** What happens to the public GitLab repo korczis/sig (origin today), which serves those
> tokens in its history?
> **A:** Make private + archive (Recommended)

Therefore:

1. The tokens are removed from the tree: `.envrc` reads `OPENAI_API_KEY` from the macOS
   Keychain (service `korczis.sig.openai-api-key`), the Fly Postgres password is named only by
   its Keychain service, and the GitLab token in the docs is a `glpat-xxxx` placeholder.
2. The public GitHub repository `korczis/sig` starts from one root commit holding that tree.
   The earlier history is not published; locally it is kept under `refs/archive/gitlab-main`.
3. GitHub becomes `origin`. The GitLab project is made private and archived through its API.
4. GitHub Pages (`https://korczis.github.io/sig/`) is the deploy target. Fly.io configuration
   stays in the tree, dormant, until the owner pays for it again.

## Consequences

- The three leaked values must be rotated by the owner (OpenAI or Anthropic key, GitLab PAT,
  Fly Postgres password); removing them from files does not make them secret again.
- Commit hashes in older documents (MVP.md, ADR amendments, `docs/changelog/`) refer to the
  archived history, which is not on GitHub.
- CI moves from GitLab CI to GitHub Actions, and the deploy job publishes the static Pages
  site; the Phoenix application itself has no host while Fly.io is dormant.
