---
id: project.no-private-data-public
version: 1
kind: rule
title: No private data in the public repository or its history
description: The public GitHub repository and every commit of its history carry no secret, token, credential or private value; CI's gitleaks scan of the full history refuses any.
statement: No secret, token, credential or private value is committed, in any commit of the history; the CI privacy job (gitleaks over the full git history) passes on every change, and its allowlist names only placeholders that are fake by construction, by exact file and exact value.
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

# Required behaviour

- Secrets live in the macOS Keychain locally (read by direnv) and in the deployment's secret
  store; the repository carries placeholders only (`share/config.example.yaml`, test fakes).
- The `privacy` job of `.github/workflows/ci.yml` runs gitleaks (version and checksum pinned
  in the job) with `.gitleaks.toml` over every commit the checkout fetched (`fetch-depth: 0`,
  `--log-opts=--all`), with `--redact` so the log never repeats a finding.
- An allowlist entry in `.gitleaks.toml` names exact files AND an exact placeholder value, so
  the same value elsewhere, or a real secret in the same file, is still found. It is added
  only for a value that is fake by construction.
- Before a push: `gitleaks git --redact --log-opts=--all .` locally.

# Failure behaviour

The privacy job fails and the change does not merge. A real secret that reached a commit is
revoked at its issuer first, then removed from the history; an allowlist entry never hides it.

# Verification

The privacy job is green on `main` and on every pull request. It was proven against a scratch
commit carrying a real-looking token, which it refused, and passes on the allowlisted
placeholders the history holds.
