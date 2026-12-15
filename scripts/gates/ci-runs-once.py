#!/usr/bin/env python3
"""ci-runs-once: a change runs its CI once (fleet rule fleet.ci-runs-once-per-change).

A GitHub workflow that triggers on `pull_request` and also on `push` to branches other than the
trunk runs every pull request's head twice: once for the push to its branch, once for the pull
request. On a shared account's hosted runners that doubles the queue for everyone (measured
2026-12-15: 4 of 15 GitHub repositories of the fleet, 65 of 65 pull-request heads in their recent
runs ran twice). This check reads the workflows of one repository, or of every supervised
repository under a directory, and refuses each workflow file that does it.

A workflow passes when its `push` trigger is limited to the trunk (and any branch named with
--allow-branch) or to tags, or when it has no `pull_request` trigger. A cancel-in-progress
concurrency group does not make it pass: the duplicate still starts, and a cancelled run reads
as a failed required check (fleet rule a-missing-or-cancelled-check-is-not-a-verdict). A file
that must keep both carries `# ci-runs-once: exempt <reason>`; the reason is printed on every run.

usage:
  ci-runs-once.py <repo>                      the workflows of <repo>'s trunk (origin/HEAD)
  ci-runs-once.py <repo> --worktree           the workflows in <repo>'s working tree
  ci-runs-once.py --fleet <dir> [--baseline <json>]
        every repository <dir>/*/ with .ai/manifest.yaml and a github.com origin, read at its
        origin/HEAD, minus the fleet pack's excludes; a baseline lists offenders already known
        ({"offenders": ["repo:path", ...]}) and may only shrink: an offender not listed fails,
        and so does a listed one that no longer offends
  ci-runs-once.py --self-test
options: --trunk <name> (default: origin/HEAD's branch), --allow-branch <name> (repeatable)
exit: 0 clean, 1 refused, 2 usage or unreadable input
"""
import fnmatch
import json
import os
import re
import subprocess
import sys
import tempfile

EXEMPT = re.compile(r"#\s*ci-runs-once:\s*exempt\s+(\S.*)$", re.M)


def load_yaml(text):
    try:
        import yaml  # PyYAML when present
        return yaml.safe_load(text)
    except ImportError:
        out = subprocess.run(
            ["ruby", "-ryaml", "-rjson", "-e", "puts JSON.generate(YAML.safe_load(STDIN.read))"],
            input=text, capture_output=True, text=True, check=True)
        return json.loads(out.stdout)


def triggers(doc):
    if not isinstance(doc, dict):
        return {}
    on = None
    for key in ("on", True, "true"):
        if key in doc:
            on = doc[key]
            break
    if isinstance(on, str):
        return {on: None}
    if isinstance(on, list):
        return {k: None for k in on}
    return on if isinstance(on, dict) else {}


def judge(text, trunk, allowed):
    """None when the workflow runs a change once, else the reason it runs it twice."""
    on = triggers(load_yaml(text))
    if "pull_request" not in on or "push" not in on:
        return None
    push = on["push"] or {}
    if not isinstance(push, dict):
        push = {}
    branches = push.get("branches")
    if "branches-ignore" in push:
        return "push runs on every branch except %s, and pull_request runs the same heads" % (
            ", ".join(map(str, push["branches-ignore"])))
    if branches is None:
        if push.get("tags") is not None:
            return None  # tags only: a branch push starts nothing
        return "push runs on every branch, and pull_request runs the same heads"
    ok = {trunk, *allowed}
    extra = [b for b in branches if str(b) not in ok]
    if extra:
        return "push runs on %s beside the trunk, and pull_request runs the same heads" % (
            ", ".join(map(str, extra)))
    return None


def git(repo, *args):
    return subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True)


def trunk_of(repo):
    out = git(repo, "symbolic-ref", "-q", "--short", "refs/remotes/origin/HEAD").stdout.strip()
    if out:
        return out.split("/", 1)[1], out
    for name in ("main", "master"):
        if git(repo, "rev-parse", "-q", "--verify", "origin/" + name).returncode == 0:
            return name, "origin/" + name
    return None, None


def workflows(repo, ref):
    """(path, text) of every workflow file, at ref, or in the working tree when ref is None."""
    if ref is None:
        base = os.path.join(repo, ".github", "workflows")
        names = sorted(os.listdir(base)) if os.path.isdir(base) else []
        for n in names:
            if n.endswith((".yml", ".yaml")):
                with open(os.path.join(base, n), encoding="utf-8") as f:
                    yield ".github/workflows/" + n, f.read()
        return
    ls = git(repo, "ls-tree", "--name-only", ref, ".github/workflows/")
    for path in ls.stdout.split():
        if path.endswith((".yml", ".yaml")):
            yield path, git(repo, "show", "%s:%s" % (ref, path)).stdout


def check_repo(repo, ref, trunk, allowed, name):
    """[(id, reason)] offenders and [(id, reason)] exemptions; unreadable files are offenders."""
    offenders, exempt = [], []
    for path, text in workflows(repo, ref):
        ident = "%s:%s" % (name, path)
        try:
            reason = judge(text, trunk, allowed)
        except Exception as e:  # an unparseable workflow is no reading
            offenders.append((ident, "unreadable: %s" % e.__class__.__name__))
            continue
        if reason is None:
            continue
        m = EXEMPT.search(text)
        if m:
            exempt.append((ident, m.group(1).strip()))
        else:
            offenders.append((ident, reason))
    return offenders, exempt


def pack_excludes():
    pack = os.environ.get("MAJORDOMUS_FLEET_PACK") or os.path.join(
        os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"), "majordomus", "fleet")
    try:
        with open(os.path.join(pack, "manifest.yaml"), encoding="utf-8") as f:
            return [str(x) for x in (load_yaml(f.read()) or {}).get("excludes") or []]
    except OSError:
        return []


def fleet(root, baseline_path, allowed):
    excludes = pack_excludes()
    offenders, exempt, judged = [], [], 0
    for name in sorted(os.listdir(root)):
        repo = os.path.join(root, name)
        if os.path.islink(repo) or not os.path.isfile(os.path.join(repo, ".ai", "manifest.yaml")):
            continue
        if any(fnmatch.fnmatch(repo + "/", x) or fnmatch.fnmatch(repo, x) for x in excludes):
            continue
        if "github.com" not in git(repo, "remote", "get-url", "origin").stdout:
            continue
        trunk, ref = trunk_of(repo)
        if ref is None:
            offenders.append((name, "no origin trunk to read"))
            continue
        judged += 1
        o, e = check_repo(repo, ref, trunk, allowed, name)
        offenders += o
        exempt += e
    known = set()
    if baseline_path:
        with open(baseline_path, encoding="utf-8") as f:
            known = set(json.load(f).get("offenders", []))
    ids = {i for i, _ in offenders}
    new = [(i, r) for i, r in offenders if i not in known]
    paid = sorted(known - ids)
    return judged, offenders, exempt, new, paid


def report(offenders, exempt, new=None, paid=()):
    for i, r in exempt:
        print("EXEMPT  %s  (%s)" % (i, r))
    for i, r in offenders:
        tag = "FAIL" if new is None or (i, r) in new else "KNOWN"
        print("%-7s %s  %s" % (tag, i, r))
    for i in paid:
        print("PAID    %s  runs once now: remove it from the baseline" % i)


def main(argv):
    args = list(argv)
    if not args or args[0] in ("-h", "--help"):
        print(__doc__)
        return 0 if args else 2
    if args[0] == "--self-test":
        return self_test()
    allowed, trunk, baseline, worktree = [], None, None, False
    rest = []
    it = iter(args)
    for a in it:
        if a == "--allow-branch":
            allowed.append(next(it))
        elif a == "--trunk":
            trunk = next(it)
        elif a == "--baseline":
            baseline = next(it)
        elif a == "--worktree":
            worktree = True
        else:
            rest.append(a)
    if rest and rest[0] == "--fleet" and len(rest) == 2:
        judged, offenders, exempt, new, paid = fleet(rest[1], baseline, allowed)
        report(offenders, exempt, new, paid)
        print("ci-runs-once: %d repositories judged, %d offending workflow(s), %d new, "
              "%d paid, %d exempt" % (judged, len(offenders), len(new), len(paid), len(exempt)))
        return 1 if new or paid else 0
    if len(rest) != 1:
        print(__doc__, file=sys.stderr)
        return 2
    repo = rest[0]
    t, ref = trunk_of(repo)
    trunk = trunk or t
    if trunk is None:
        print("ci-runs-once: no trunk for %s (pass --trunk)" % repo, file=sys.stderr)
        return 2
    offenders, exempt = check_repo(repo, None if worktree else ref, trunk, allowed,
                                   os.path.basename(os.path.abspath(repo)))
    report(offenders, exempt)
    print("ci-runs-once: %d offending workflow(s), %d exempt" % (len(offenders), len(exempt)))
    return 1 if offenders else 0


CASES = [
    ("push to every branch but the trunk (sig, sonic-playground)",
     "on:\n  push:\n    branches-ignore: [main]\n  pull_request:\n", True),
    ("push on the trunk only", "on:\n  push:\n    branches: [main]\n  pull_request:\n", False),
    ("pull_request only", "on:\n  pull_request:\n  workflow_dispatch:\n", False),
    ("a list of both", "on: [push, pull_request]\n", True),
    ("push '**' with a concurrency group that cancels",
     "on:\n  push:\n    branches: ['**']\n  pull_request:\nconcurrency:\n  group: x-${{ github.ref }}\n"
     "  cancel-in-progress: true\n", True),
    ("push on tags only", "on:\n  push:\n    tags: ['v*']\n  pull_request:\n", False),
    ("push with paths only", "on:\n  push:\n    paths: ['src/**']\n  pull_request:\n", True),
    ("push on the trunk and feature branches",
     "on:\n  push:\n    branches: [main, 'feature/**']\n  pull_request:\n", True),
    ("push everywhere, no pull_request", "on: push\n", False),
]


def self_test():
    fails = 0

    def expect(label, cond):
        nonlocal fails
        print("%s  %s" % ("ok  " if cond else "FAIL", label))
        fails += 0 if cond else 1

    for label, text, refused in CASES:
        expect(label, (judge(text, "main", []) is not None) == refused)
    expect("--allow-branch admits a named long-lived branch",
           judge("on:\n  push:\n    branches: [main, develop]\n  pull_request:\n", "main",
                 ["develop"]) is None)
    with tempfile.TemporaryDirectory() as tmp:
        env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}

        def repo(name, files, origin="git@github.com:o/%s.git"):
            path = os.path.join(tmp, name)
            os.makedirs(os.path.join(path, ".github", "workflows"))
            os.makedirs(os.path.join(path, ".ai"))
            open(os.path.join(path, ".ai", "manifest.yaml"), "w").write("schema: x\n")
            for n, t in files.items():
                open(os.path.join(path, ".github", "workflows", n), "w").write(t)
            run = lambda *a: subprocess.run(["git", "-C", path, *a], env=env, check=True,
                                            capture_output=True)
            run("init", "-q", "-b", "main")
            run("-c", "user.name=t", "-c", "user.email=t@t", "add", "-A")
            run("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "x")
            run("remote", "add", "origin", origin % name)
            run("update-ref", "refs/remotes/origin/main", "HEAD")
            run("symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
            return path

        repo("twice", {"ci.yml": CASES[0][1], "pages.yml": CASES[1][1]})
        repo("once", {"ci.yml": CASES[1][1]})
        repo("exempt", {"ci.yml": "# ci-runs-once: exempt a fork's upstream sync\n" + CASES[0][1]})
        repo("elsewhere", {"ci.yml": CASES[0][1]}, origin="git@gitlab.com:o/%s.git")
        o, e = check_repo(os.path.join(tmp, "twice"), "origin/HEAD", "main", [], "twice")
        expect("a repository reads at its trunk: one offender, its sibling passes",
               [i for i, _ in o] == ["twice:.github/workflows/ci.yml"])
        os.environ["MAJORDOMUS_FLEET_PACK"] = os.path.join(tmp, "no-pack")
        judged, o, e, new, paid = fleet(tmp, None, [])
        expect("the fleet reads github repositories only (3 judged, gitlab skipped)", judged == 3)
        expect("an exempt file is listed with its reason, never failed",
               e == [("exempt:.github/workflows/ci.yml", "a fork's upstream sync")])
        expect("with no baseline, the offender is new", [i for i, _ in new] == [
            "twice:.github/workflows/ci.yml"])
        base = os.path.join(tmp, "baseline.json")
        json.dump({"offenders": ["twice:.github/workflows/ci.yml"]}, open(base, "w"))
        judged, o, e, new, paid = fleet(tmp, base, [])
        expect("a listed offender passes", not new and not paid)
        json.dump({"offenders": ["twice:.github/workflows/ci.yml",
                                 "once:.github/workflows/ci.yml"]}, open(base, "w"))
        judged, o, e, new, paid = fleet(tmp, base, [])
        expect("a listed entry that runs once now is refused (the list only shrinks)",
               paid == ["once:.github/workflows/ci.yml"])
        json.dump({"offenders": []}, open(base, "w"))
        rc = main(["--fleet", tmp, "--baseline", base])
        expect("the command exits 1 on a new offender", rc == 1)
        rc = main([os.path.join(tmp, "once")])
        expect("the command exits 0 on a repository that runs once", rc == 0)
    print("self-test: %s" % ("ok" if not fails else "%d failed" % fails))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
