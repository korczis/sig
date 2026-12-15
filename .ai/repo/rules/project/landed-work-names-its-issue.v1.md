---
id: project.landed-work-names-its-issue
version: 1
kind: rule
title: Landed work names the plan issue it delivers, in the form Majordomus reads back
description: Work that delivers a plan issue is merged from a branch named by the issue's slug, its pull request title and commit subjects name the id, and an issue is DONE only when `majordomus plan delivery` proves a merge.
statement: A change that delivers a plan issue lives on the branch `<type>/<slug>`, where `<slug>` is the issue record's declared slug; its pull request title and the subjects of its commits end with the id in parentheses (`(I016)`); and an issue's status is DONE only when `majordomus plan delivery --at HEAD` reads it as merged, released or deployed, unless scripts/gates/delivery-baseline.json lists it, and that list may only shrink.
status: active
class: blocking
depends_on: []
tags: [plan, traceability, ci]
---

# Rationale

On 2026-12-15 `majordomus plan delivery` showed every one of the 18 issues at stage `none`,
although 16 were DONE and had landed through pull requests #1-#18. Two causes, both measured:

- Most branches and titles named no issue (#1, #2, #10, #13, #14, #16, #17).
- Where a title did name one (#4 `(I002, I013, I014, I015)`, #5, #6, #8), Majordomus 1.5.0 did
  not read it: its title and subject matcher takes `I` and four digits, and this plan's ids have
  three (`I016`). A probe in a scratch clone, one merge per form, read I016 as `merged` only
  for the branch `feature/<slug>`. A subject or title `(I016)` read `none`, and so did the
  branch `feature/I016-<slug>` that `majordomus worktree create --issue I016` makes.

A plan whose delivery reads `none` cannot say what landed, so `plan next`, the roadmap and the
traceability of each commit say nothing true about this repository.

# Required behaviour

- The branch of work that delivers an issue has a path component equal to the issue's `slug`
  (`.ai/repo/project/issues/I0xx.yaml`): `majordomus worktree create feature/<slug> --base
  origin/main`. One issue per branch; work serving no issue uses any other name.
- The pull request title and every commit subject of that work end with `(I0xx)`. Majordomus
  does not read the three-digit id there yet, but a reader of the history does, and once the
  matcher accepts the plan's declared ids the title proves the merge on its own.
- `scripts/gates/delivery.sh` (gate `delivery`, CI job `gates`) refuses an issue whose status
  is DONE and whose stage at HEAD is below `merged`, unless `scripts/gates/delivery-baseline.json`
  lists it. It also refuses a listed issue that is proven (remove the entry), an entry for an id
  the plan does not hold, and a list that grew against the base. In a pull request it passes the
  merge to come (`--merge-branch`, `--merge-title`, `--merge-number`), so a change that stamps
  its own issue DONE is judged as it will land.
- `bash scripts/gates/delivery.sh --self-test` plants each refusal against a stub reading.

# Failure behaviour

The `gates` job fails and the change does not merge. An issue stamped DONE on work that merged
from an unnamed branch stays not DONE until a merge names it; the baseline is never grown to
admit it.

# Verification

The gate passes on main 036a1e5 with the 18 issues listed (16 DONE before the rule, I016 and
I017 in flight on unnamed branches when it landed). Removing I001 from the list makes it refuse
I001, and the self-test's eight cases pass. The tool gap (three-digit ids in titles and
subjects) is reported to Majordomus; when it is fixed, the entries of #4, #5, #6 and #8 read as
proven and the gate asks for their removal.
