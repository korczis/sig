---
schema: adr/v1
id: adr-0007
kind: adr
title: Trusted CI and deploys run on a self-hosted runner, one fresh container per job
status: accepted
date: 2026-12-15
tags:
  - ci
  - delivery
provenance:
  origin: authored
---

# 7. Trusted CI and deploys run on a self-hosted runner, one fresh container per job

## Context

On 2026-12-15 GitHub ran two hosted jobs at a time for the owner's whole account while 77 runs
waited in twelve repositories (githubstatus.com reported Actions operational). sig's deploys
of #17, #21 and #19 waited from 13:47 UTC onwards, and production stayed on b5b4755 while main
moved three merges ahead. GitHub Pages with `build_type: workflow` deploys only through an
Actions run. The owner was asked, in session 1650f8c5-a641-489a-bd4b-65218b836f98 at about
16:56 UTC, verbatim: "Should I set up a self-hosted GitHub Actions runner for sig on one of
your machines?". The answer, verbatim: "ano, nastav self-hosted runner pro sig" ("yes, set up a
self-hosted runner for sig").

The repository is public, so two more facts bound the choice. A job's public log names its
runner and the machine's host name, and a host name is a private word (rule
`project.no-private-data-public`). A self-hosted runner on a public repository runs whatever a
pull request's workflow says, so code from a fork must never reach it.

## Decision

- Every job's `runs-on` is one expression: the label in the repository variable `SIG_RUNNER`,
  unless the run is a pull request whose head lives in another repository (a fork); with the
  variable unset, every job runs on `ubuntu-latest` as before. Turning the runner off is
  `gh variable delete SIG_RUNNER`, no commit.
- The runner lives on one of the owner's fleet machines that has Docker and a `gh` logged in
  with admin on the repository (the machine is named in the owner's private notes, never
  here). `scripts/runner.sh serve`, kept running by a systemd user unit (`scripts/runner.sh
  install`), mints a one-job JIT runner configuration through the GitHub API and runs it in a
  fresh container of `ci/runner/Dockerfile` (GitHub's runner image, a C toolchain and the Rust
  pinned in `.tool-versions`) under the host name `sig-ci`, capped at 3 CPUs and 6 GB. The
  container ends with its job and its registration is removed, so nothing a job installs (the
  majordomus CLI, browsers, caches) reaches the next one, and a job measures what a hosted
  runner measures.
- The JIT configuration goes into the container through a 0600 env file, never a command line.

## Alternatives rejected

- Waiting for hosted runners: no known end, and the owner asked for deployed, verified work.
- A persistent (non-ephemeral) runner: what one job installs changes the next (the gates job
  installs majordomus, which un-skips the end-to-end tests in the rust job), and it keeps a
  registration a stolen host could reuse.
- A runner straight on the host, like the fleet's other repositories: its log would publish the
  machine's host name, and its jobs would share the host's home.
- Pull requests from forks on the runner: arbitrary code on an owner's machine.

## Consequences

- One runner runs one job at a time, so a pipeline's jobs run one after another (slower than
  hosted parallelism, never stuck behind the account's queue). The host's other runners share
  its CPU; the container's caps keep sig's share bounded.
- `scripts/runner.sh --self-test` proves the image tag, the JIT request's labels, the refusal of
  a missing Rust pin, and that no workflow job is pinned to `ubuntu-latest` past the expression;
  the CI's gates job runs it.
- A deploy does not wait behind pull-request CI (I027; on 2026-12-16 the deploy of 4534551
  waited 30 minutes while the only runner ran PR #31's jobs). On main a job asks for
  `<label>-deploy`, which every runner carries; a pull request's job asks for `<label>`, which an
  instance with `SIG_RUNNER_ROLE=deploy` does not carry. Such an instance is a slot no pull
  request can take, and when it is down the other runners still take the deploy. A label rather
  than a second repository variable: removing the runner still needs only
  `gh variable delete SIG_RUNNER`. The self-test proves the labels of both roles and refuses a
  workflow job that does not route main to the deploy label.
- Removing the runner: `scripts/runner.sh uninstall` on the host, then
  `gh variable delete SIG_RUNNER`.
