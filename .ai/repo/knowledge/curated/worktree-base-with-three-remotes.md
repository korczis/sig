---
schema: context/v1
id: ai.repo.knowledge.curated.worktree-base-with-three-remotes
kind: context
title: A new worktree here can start on GitLab's archived history; pass --base origin/main
description: With gitlab/HEAD present, majordomus 1.5.0 worktree create bases a new branch on gitlab/main, an unrelated history that must never reach GitHub.
status: active
scope: subtree
providers: ["*"]
audience: [human, agent]
composition: extend
order: 100
---

# A new worktree's base, with three remotes

The primary checkout has three remotes: `origin` (GitHub, the trunk), `gitlab` (the archived
GitLab project, whose history ADR 0003 kept off GitHub) and `osint` (`korczis/sig-osint`).
All three remotes' HEADs name a branch called `main`.

Majordomus 1.5.0 picks the trunk's remote for `worktree create` as the first remote, in
alphabetical order, whose `refs/remotes/<remote>/HEAD` names the trunk. It reads
`branch.main.remote` (here `origin`) only when no remote's HEAD names the trunk. So once a
`git fetch gitlab` has created `refs/remotes/gitlab/HEAD`, `gitlab` wins over `origin`, and a
new branch starts on `gitlab/main`: 593 commits GitHub never had, with the tokens of ADR 0003.
`worktree trunk` still reports `origin/main`, because it reads the upstream first.

Observed on 2026-12-15: `records/close-i016-add-i019` started at `gitlab/main` (72a34d7) right
after such a fetch, while `feature/mcp-last-gaps`, created before it, started at `origin/main`.
Reproduced the same day in a throwaway repository with two unrelated remotes: the reflog said
`branch: Created from gitlab/main`; `--base origin/main`, or no `gitlab/HEAD`, gave
`origin/main`. This is Majordomus I4684 (p1); its fix is prismatic-majordomus PR #3142, not
released in 1.5.0.

Until a release carries it:

- Create every worktree with `--base origin/main` and read `git log --oneline -1` against
  `git rev-parse origin/main` before the first commit.
- The pre-push hook refuses a ref whose history shares no commit with `origin/main`
  (`scripts/gates/privacy.sh --pre-push`, rule `project.no-private-data-public`), so a branch
  that started on GitLab's history cannot be pushed by mistake.
- `git remote set-head gitlab -d` removes only the symbolic `gitlab/HEAD`, which is what makes
  `gitlab` win, but git 2.56 recreates it on the next `git fetch gitlab` (`followRemoteHEAD`
  defaults to `create`, which matches how it appeared here). With
  `git config remote.gitlab.followRemoteHEAD never` set first, a fetch leaves it absent and
  `worktree create` takes `origin/main` again (both proven in the throwaway repository). Doing
  this in the primary checkout is the owner's call; the archived refs themselves stay.
