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
- The Rust jobs build from a cache on the runner's own host (I022). Restoring the 2.6 GB cargo
  cache from GitHub at about 8 MB/s took over five minutes of every Rust job (PR #24's run
  49598863261). Every container of a runner slot mounts the slot's Docker volume
  (`<label>-<instance>-cache`, `...-cache-<n>` for slot n) at `/var/cache/sig-ci`, and
  `SIG_RUNNER_CACHE` names it. The step before each `actions/cache`, `scripts/runner.sh cache
  <kind>`, links `~/.cargo/registry`, `~/.cargo/git` and the workspace's `target` into it and
  answers `host=true`, and the workflow skips `actions/cache`; without `SIG_RUNNER_CACHE` (a
  hosted runner) it answers `host=false` and touches nothing. So cargo's registry and build output
  reach the next job of the slot, which is what `actions/cache` carried before and nothing more:
  the majordomus CLI, the browsers and every other install still end with the container, and the
  end-to-end skips and the coverage read as on a hosted runner. Measured on 2026-12-16 in the
  runner image on an arm64 Docker host, 3 CPUs and 3 GiB per container, beside another runner's
  job: the rust job's fmt, clippy and tests took 161 s cold and 21 s warm (66 s with no volume
  and an idle neighbour), 105 tests passed and 5 end-to-end tests skipped in each run, and
  `cargo llvm-cov` gave the same 4689 of 5924 lines (sig-cli 74.36 %, sig-core 96.49 %) with no
  volume, a cold one, a warm one and inside the plain build's `target`; a plain `cargo test`
  after it there recompiled nothing and wrote no profile.
- A persistent `target` per job kind, not sccache. It is what `actions/cache` of `target` already
  restored (from any older run of the kind, through `restore-keys`), so cargo's fingerprints judge
  what is fresh exactly as before. sccache would add a binary, a wrapper and an environment a
  hosted runner does not have, cannot cache incremental workspace crates or links, and still
  hashes and copies every dependency on a warm run, where a warm `target` has nothing to do. It
  is safe because a slot runs one container at a time, so no two cargo processes share a
  directory; the kinds (`rust`, `wasm`, `coverage`, `site`) keep the cache keys' split, and a
  kind's directory of an older toolchain is removed; `cargo llvm-cov` builds the instrumented
  artefacts in their own `llvm-cov-target`, with `-C instrument-coverage` in their fingerprint,
  and, without `--no-clean`, clears its old artefacts and profiles first.
  `SIG_RUNNER_CACHE_GB` (default 20) caps a volume: a job that finds it larger clears the build
  output and keeps the registry; 0 mounts no volume.
  `SIG_RUNNER_PARALLEL` (1, the default, or 2) runs that many slots, each with its own volume and
  an equal share of the host's caps.
- What the volume lets through: a pull request's job writes what a later deploy's job of the same
  slot reads. That adds no principal: a fork never reaches the runner (above), and whoever can
  push a branch here already runs code on it. A `SIG_RUNNER_ROLE=deploy` instance has volumes of
  its own, written only by jobs that ask for the deploy label.
- `scripts/runner.sh --self-test` proves the volume and `SIG_RUNNER_CACHE` handed to `docker run`
  per slot and neither with `SIG_RUNNER_CACHE_GB=0`, the job step's links on the runner and its
  `host=false` elsewhere, the pruning and the cap, the refusal of a malformed
  `SIG_RUNNER_CACHE_GB`, cache kind or `SIG_RUNNER_PARALLEL`, the split caps of two slots, and that
  every `actions/cache` of the workflows waits for the step's answer.
- Removing the runner: `scripts/runner.sh uninstall` on the host, then
  `gh variable delete SIG_RUNNER`; its cache goes with `docker volume rm` of its volumes.
