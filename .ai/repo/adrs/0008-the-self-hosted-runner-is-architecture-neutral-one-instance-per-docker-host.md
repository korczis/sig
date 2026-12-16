---
schema: adr/v1
id: adr-0008
kind: adr
title: The self-hosted runner is architecture-neutral, one instance per Docker host
status: accepted
date: 2026-12-15
tags:
  - ci
  - delivery
provenance:
  origin: authored
---

# 8. The self-hosted runner is architecture-neutral, one instance per Docker host

## Context

ADR 0007 put trusted CI and deploys on one self-hosted runner: one job at a time, so a
pipeline's jobs run one after another. An idle arm64 machine of the owner's fleet can take
jobs beside the x86_64 one and double the throughput. It has Docker but no `gh` login, and no
token is copied to it. The x86_64 host has `gh` with admin on the repository and reaches the
arm64 host's Docker over SSH (`DOCKER_HOST=ssh://...`). The arm64 host's Docker is older
(API 1.41), below what a current docker CLI asks for unless `DOCKER_API_VERSION` says so.

ADR 0007's runner assumed x86_64 in four places: the Node.js download in
`ci/runner/Dockerfile`, the `X64` label of every JIT runner, the gitleaks archive of the
privacy job, and the cargo cache keys, which named the OS but not the architecture, so an
arm64 job would have restored x86_64 build output.

## Decision

- `scripts/runner.sh` takes the architecture from the Docker host it drives (`docker info`,
  x86_64 to `X64`, aarch64 to `ARM64`), never from the machine it runs on, and refuses any
  other answer, including the empty one `docker info` gives with exit 0 when the daemon is out
  of reach. The JIT runner's labels and the image tag (`...-x64`, `...-arm64`) follow it.
  `gh` mints the JIT configuration where it is logged in; the container runs wherever
  `DOCKER_HOST` points, and the docker CLI reads the 0600 env file locally, so the JIT
  configuration never touches a command line on either host.
- An instance is one runner loop: `scripts/runner.sh <command> [instance]`, `default` when none
  is named. Each has its own systemd user unit (`sig-ci-runner.service` for `default`,
  `sig-ci-runner-<instance>.service` otherwise) and its own container and runner names
  (`sig-ci-<instance>-<time>`), so two instances driven from one machine never collide. An
  instance reads the optional env file `~/.config/sig-ci-runner/<instance>.env`, outside the
  repository: the env file names the Docker host (`DOCKER_HOST`, and `DOCKER_API_VERSION` for an
  older daemon) and may set the caps. No file of the repository names a host.
- A container is capped at 3 CPUs and 6 GiB, or at the Docker host's CPUs and three quarters of
  its memory when that is less; `SIG_RUNNER_CPUS` and `SIG_RUNNER_MEMORY` win.
- `ci/runner/Dockerfile` builds for the architecture of the daemon that builds it: the base
  image is multi-arch, and rustup and the Node.js download follow `uname -m`. It carries the
  Node of `.node-version`, the one yarn the workflows install and the privacy job's gitleaks at its
  pinned version and per-architecture checksum (I025, I026): a job on the runner sets up no Node
  and downloads nothing, and a hosted runner still runs `actions/setup-node` and fetches gitleaks.
  `scripts/runner.sh build` reads those pins from the repository and tags the image with them.
- Every cargo cache key names `runner.arch`. The privacy job pins one gitleaks SHA-256 per
  architecture, from the release's checksums file, and picks it by `RUNNER_ARCH`.
- Both runners carry the label `sig-ci`, so every job may run on either; a job that must run
  on one architecture asks for `X64` or `ARM64` beside it. The privacy job asks for the
  capability label `gitleaks`, which `serve` gives a runner only when the image's gitleaks
  answers its pinned version on that Docker host (I027). On the arm64 host gitleaks 8.30.1 dies
  with SIGILL, because its wazero reads `ID_AA64ISAR0_EL1` from user space and that host's 4.9
  kernel does not emulate the read (mainline does from 4.11); its checksum matched, so the
  binary was the right one (run 49697448862, 2026-12-16). Asking for `X64` instead (#31) also
  kept Privacy off an arm64 host where gitleaks runs, so on a loaded x86_64 host it waited.
- The job's own timeouts allow for a loaded shared host (#32); a runner on a quiet Docker host
  (a workstation through `serve`, without systemd) took a whole run in 28 minutes while the
  loaded host had not finished one job in an hour (Pages run 49788919419).

## Alternatives rejected

- A `gh` login or a copied token on the arm64 host: one more machine holding admin on the
  repository, for no gain over driving its Docker from the host that already has one.
- The architecture from `uname -m`: wrong as soon as the script drives a remote Docker host.
- The Docker host's address in the unit file or the repository: the repository is public, and
  an address or host name is a private word (rule `project.no-private-data-public`).

## Consequences

- `scripts/runner.sh --self-test` stubs `docker info` for an x86_64, an arm64 and a small arm64
  host, and refuses an unknown architecture and an unreachable daemon; it proves an instance's
  env file, unit and names, and refuses a malformed instance name.
- Bringing up the arm64 runner, on the machine that has `gh`: write the instance's env file,
  then `scripts/runner.sh install arm64`; removing it: `scripts/runner.sh uninstall arm64`.
