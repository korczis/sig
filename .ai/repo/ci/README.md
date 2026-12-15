---
schema: context/v1
id: ai.repo.ci
kind: context
title: The CI model
description: The gates majordomus must know about, read by doctor, check and finish from gates.yaml.
status: active
scope: subtree
providers: ["*"]
audience: [human, agent]
composition: extend
order: 100
---

# The CI model

`gates.yaml` lists the gates of this repository and the job of `.github/workflows/ci.yml` that
runs each: `majordomus doctor` checks the model, `majordomus check` plans the gates a change
selects, and `majordomus finish` runs every gate marked `at-finish: true` live.

The gate `published` (`scripts/gates/published.sh`, issue I002) is how
`finish --outcome completed` refuses work that is not on main, not served by
https://korczis.github.io/sig/ or not verified there (rule
`fleet.done-means-deployed-and-verified`, `publication_current` in `../policy.yaml`);
`scripts/gates/published.test.sh` proves its answers against local fakes. The gates
`existence`, `coverage` and `delivery` are ratchets whose baselines live beside their scripts in
`scripts/gates/` (`*-baseline.json`, which may only shrink or, for coverage floors, rise); every
gate that judges the tree has a self-test that plants the defect it must refuse. The gate
`readme` (`scripts/readme.mjs --check`) refuses a stale derived region of the public Markdown, and
the pre-commit hook runs it too. `README.md` (section Gates) draws and tables every gate from this
file, so a gate added here appears there with `just readme`; `just gates` runs every one that
needs no build. A job renamed in `ci.yml` is renamed here in the same commit.
