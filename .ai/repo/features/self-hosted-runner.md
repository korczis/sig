---
schema: feature/v1
id: self-hosted-runner
kind: feature
title: Trusted CI and deploys run on a self-hosted runner, one fresh container per job
short_title: Self-hosted runner
headline: Every trusted CI job and every deploy runs in a fresh container on the owner's own runner (ADR 0007), and a fork's pull request never reaches it.
summary: "scripts/runner.sh runs each job in a fresh container of the pinned image ci/runner/Dockerfile on a one-job runner, x86_64 or arm64; one runs-on rule sends a job there while SIG_RUNNER names it, and keeps a fork's pull request on GitHub-hosted runners. The gate runner-self-test proves it."
status: stable
weight: 26
docs: [README.md]
adrs: [adr-0007, adr-0008]
rules: [project.no-private-data-public]
related: [sig-page, entity-pages, static-api]
tags: [ci, runner, docker, deploy]
---

## What it does

`scripts/runner.sh` runs on a machine whose `gh` has admin on the repository. Each instance
(`default` when none is named) is a systemd user unit that loops: it mints a just-in-time
runner config for one job, labelled `sig-ci` and the architecture `docker info` reports for the
Docker host the instance's env file names, and runs that job in a fresh container of the image
`ci/runner/Dockerfile` builds from the repository's pins. Nothing a job installs reaches the next,
and the public job log names no machine.

Every job of `ci.yml`, `pages.yml` and `verify.yml` carries one `runs-on` expression: the runner
`SIG_RUNNER` names, unless the run is a pull request from a fork, and GitHub-hosted
`ubuntu-latest` while the variable is unset. The privacy job asks for `X64` beside it (ADR 0008).
The site derives a page per workflow and per job from the workflow files, each naming where it
runs and why, and `api/ci.json` serves the same model.

## What it does not do

It never names a host, an address or a tailnet in the repository: the env file of an instance,
outside the repository, names its Docker host (rule project.no-private-data-public). A pull
request from a fork never runs on it.

## Existence

- Terms: `runner.sh`, `self-hosted runner`
