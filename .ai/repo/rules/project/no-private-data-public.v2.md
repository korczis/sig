---
id: project.no-private-data-public
version: 2
kind: rule
title: No private data in the public repository or its history
description: The public GitHub repository and every commit of its history carry no secret, token, credential or private value; CI's gitleaks scan of GitHub's history and the pre-push scan of what a push sends refuse any.
statement: No secret, token, credential or private value is committed to the public history, and no history GitHub never had is pushed to it; the CI privacy job (gitleaks over every ref of its clone of GitHub) passes on every change, the pre-push hook scans exactly the commits a push sends, and the allowlist names only placeholders that are fake by construction, by exact file and exact value.
status: active
class: blocking
depends_on: [project.sig-private-by-default@1]
tags: [security, privacy, ci]
---

# Rationale

The repository is public on GitHub (`korczis/sig`), and a public history cannot be taken back:
a secret in any commit is published even after a later commit deletes it. The owner's order is
"no sensitive private data live nor in history". `project.sig-private-by-default` says where
private values live; this rule is the gate that refuses one on its way in.

ADR 0003 published a fresh root and kept the GitLab history, with the tokens it carried, only
locally. A developer's clone therefore holds commits GitHub must never get: `refs/archive/*`,
`refs/remotes/gitlab/*`, the old tags `v0.2.*` and old local branches such as
`feature/flowbite-pro-ui`. Version 1 told a developer to run gitleaks with `--log-opts=--all`
before a push. On 2026-12-15 that scan reported 6 leaks in a clone whose GitHub history was
clean (CI green): every finding was in those local refs, none in what GitHub holds or what the
branch would push. A local check that is always red is not run, so version 2 scans what is
public and what a push sends, and refuses the archived history outright: the same day, a branch
created by `majordomus worktree create` started on `gitlab/main` (Majordomus I4684), and a push
of it would have published that history.

# Required behaviour

- Secrets live in the macOS Keychain locally (read by direnv) and in the deployment's secret
  store; the repository carries placeholders only (`share/config.example.yaml`, test fakes).
- `scripts/gates/privacy.sh` runs gitleaks with `.gitleaks.toml` and `--redact`:
  - in CI (`CI=true`, the `privacy` job, gitleaks version and checksum pinned in the job, a
    `fetch-depth: 0` clone, which is a copy of GitHub) over every ref;
  - on a developer's clone over `HEAD` and every branch of `origin`;
  - with `--pre-push <remote>` (wired in `.githooks/pre-push`) over exactly the commits each
    pushed ref adds (`<sha> --not --remotes=<remote>`), after refusing a ref whose history
    shares no commit with `<remote>/main`;
  - with `--all` over every ref of the clone, which on a developer's clone reports the
    archived history: a reading of local state, never a gate.
- `bash scripts/gates/privacy.sh --self-test` plants a token on a branch never pushed, a token
  at HEAD and an unrelated root, and must see each mode judge them as above; CI runs it.
- An allowlist entry in `.gitleaks.toml` names exact files AND an exact placeholder value, so
  the same value elsewhere, or a real secret in the same file, is still found. It is added
  only for a value that is fake by construction.
- The archived refs are never pushed (`git push --all`, `--tags` and `--mirror` would send
  them), and they are not deleted either: the owner keeps them (ADR 0003).

# Failure behaviour

The privacy job fails and the change does not merge; the pre-push hook refuses the push. A real
secret that reached a commit is revoked at its issuer first, then removed from the history; an
allowlist entry never hides it. A branch refused for unrelated history is recreated from
`origin/main` (`majordomus worktree create <branch> --base origin/main`).

# Verification

The privacy job is green on `main` and on every pull request, and its self-test passes. Each
self-test case was proven against a mutated gate: scanning `--all` by default fails the case of
the stale branch, and dropping the history check fails the case of the unrelated root. On the
real clone of 2026-12-15 the default passes (117 commits, no leak), `--all` reports the 6
archived leaks, and `--pre-push` refuses `gitlab/main` and the tag `v0.2.4-dev`.
