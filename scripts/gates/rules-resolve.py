#!/usr/bin/env python3
"""rules-resolve: every rule dependency names a rule the repository holds.

A rule under .ai/repo/rules/ (project rules, the vendored fleet pack and the vendored majordomus
package) carries `depends_on: [<id>@<version>, ...]`. Majordomus refuses a layer whose rules do
not resolve: `majordomus doctor` in the pre-commit hook then refuses every commit. CI installs no
majordomus for that, so a rule that named a version the tree does not hold reached main (2978649:
project.every-entity-has-a-page depended on project.no-private-data-public@1 while the repository
holds only v2). This check reads the frontmatter of every rule file itself (Python standard
library only, no PyYAML) and refuses:

  - a `depends_on` entry that no rule file provides (id and version both),
  - a `depends_on` entry that is not of the form <id>@<version>,
  - two rule files that provide the same id@version,
  - a rule file without an `id` or a `version`.

A rule file is a Markdown file under the rules directory whose frontmatter has `kind: rule` or,
lacking `kind`, an `id`; README.md files are never rules.

usage:
  rules-resolve.py [<repo>]      the rules under <repo>/.ai/repo/rules (default: .)
  rules-resolve.py --self-test
exit: 0 clean, 1 refused, 2 usage or unreadable input
"""
import os
import re
import sys
import tempfile

RULES = os.path.join(".ai", "repo", "rules")
DEP = re.compile(r"^([A-Za-z0-9_.-]+)@([0-9]+)$")


class Unreadable(Exception):
    pass


def scalar(value):
    value = value.split(" #", 1)[0].strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
        value = value[1:-1]
    return value


def frontmatter(text, path):
    """The top-level `id`, `version`, `kind` and `depends_on` of a rule file's frontmatter."""
    lines = text.splitlines()
    if not lines or lines[0].strip() != "---":
        return None
    try:
        end = next(i for i in range(1, len(lines)) if lines[i].strip() == "---")
    except StopIteration:
        raise Unreadable("%s: frontmatter is not closed by ---" % path)
    fields, deps, key = {}, None, None
    for line in lines[1:end]:
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if line[0] not in " \t-":
            key, _, value = line.partition(":")
            key, value = key.strip(), value.strip()
            if key == "depends_on":
                if value.startswith("["):
                    if not value.endswith("]"):
                        raise Unreadable("%s: depends_on is not closed by ]" % path)
                    deps = [scalar(x) for x in value[1:-1].split(",") if x.strip()]
                elif value in ("", "[]"):
                    deps = []
                else:
                    raise Unreadable("%s: depends_on is neither a list nor empty" % path)
            elif key in ("id", "version", "kind"):
                fields[key] = scalar(value)
        elif key == "depends_on" and line.lstrip().startswith("-"):
            deps.append(scalar(line.lstrip()[1:]))
    fields["depends_on"] = deps or []
    return fields


def rule_files(repo):
    base = os.path.join(repo, RULES)
    if not os.path.isdir(base):
        raise Unreadable("%s: no rules directory" % base)
    for root, dirs, files in os.walk(base):
        dirs.sort()
        for name in sorted(files):
            if name.endswith(".md") and name != "README.md":
                yield os.path.join(root, name)


def check(repo):
    """([refusal], {id@version: path}) of the rules under repo."""
    provided, refusals, rules = {}, [], []
    for path in rule_files(repo):
        rel = os.path.relpath(path, repo)
        try:
            with open(path, encoding="utf-8") as f:
                fm = frontmatter(f.read(), rel)
        except (OSError, UnicodeDecodeError) as e:
            raise Unreadable("%s: %s" % (rel, e))
        if fm is None or fm.get("kind", "rule") != "rule" or ("kind" not in fm and "id" not in fm):
            continue
        if not fm.get("id") or not fm.get("version"):
            refusals.append("%s: a rule without an id or a version" % rel)
            continue
        key = "%s@%s" % (fm["id"], fm["version"])
        if key in provided:
            refusals.append("%s: %s is also provided by %s" % (rel, key, provided[key]))
        else:
            provided[key] = rel
        rules.append((rel, key, fm["depends_on"]))
    for rel, key, deps in rules:
        for dep in deps:
            if not DEP.match(dep):
                refusals.append("%s: %s depends on %r, which is not <id>@<version>" % (
                    rel, key, dep))
            elif dep not in provided:
                held = sorted(k for k in provided if k.split("@")[0] == dep.split("@")[0])
                refusals.append("%s: %s depends on %s, which no rule provides%s" % (
                    rel, key, dep, " (held: %s)" % ", ".join(held) if held else ""))
    return refusals, provided


def run(repo):
    try:
        refusals, provided = check(repo)
    except Unreadable as e:
        print("rules-resolve: unreadable: %s" % e, file=sys.stderr)
        return 2
    for r in refusals:
        print("FAIL  %s" % r)
    print("rules-resolve: %d rule(s), %d refused" % (len(provided), len(refusals)))
    return 1 if refusals else 0


def main(argv):
    if argv and argv[0] in ("-h", "--help"):
        print(__doc__)
        return 0
    if argv == ["--self-test"]:
        return self_test()
    if len(argv) > 1 or (argv and argv[0].startswith("-")):
        print("usage: rules-resolve.py [<repo>] | --self-test | --help", file=sys.stderr)
        return 2
    return run(argv[0] if argv else ".")


def rule(rid, version, deps, style="flow"):
    if style == "flow":
        dep = "depends_on: [%s]\n" % ", ".join(deps)
    else:
        dep = "depends_on:\n" + "".join("  - %s\n" % d for d in deps)
    return ("---\nid: %s\nversion: %s\nkind: rule\ntitle: t\n%stags: [x]\n\nx-majordomus:\n"
            "  depends_on: [ignored.nested@9]\n---\n\n# Rationale\n" % (rid, version, dep))


def self_test():
    fails = 0

    def expect(label, cond):
        nonlocal fails
        print("%s  %s" % ("ok  " if cond else "FAIL", label))
        fails += 0 if cond else 1

    def tree(tmp, name, files):
        repo = os.path.join(tmp, name)
        for rel, text in files.items():
            path = os.path.join(repo, RULES, rel)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8") as f:
                f.write(text)
        return repo

    clean = {
        "README.md": "# Rules\n\ndepends_on: [nothing@1]\n",
        "project/README.md": "# Project rules\n",
        "project/no-private-data-public.v2.md": rule("project.no-private-data-public", 2, []),
        "project/sig-private-by-default.v1.md": rule("project.sig-private-by-default", 1, []),
        "project/every-entity-has-a-page.v1.md": rule(
            "project.every-entity-has-a-page", 1,
            ["fleet.every-entity-has-a-page@1", "project.sig-private-by-default@1",
             "project.no-private-data-public@2"]),
        "vendor/fleet/rules/every-entity-has-a-page.v1.md": rule(
            "fleet.every-entity-has-a-page", 1, ["majordomus.one-worker-one-scope@1"], "block"),
        "vendor/majordomus/rules/principle-04-one-worker-one-scope.v1.md": rule(
            "majordomus.one-worker-one-scope", 1, []),
        "vendor/majordomus/manifest.yaml": "rules:\n  - id: x\n",
    }
    with tempfile.TemporaryDirectory() as tmp:
        repo = tree(tmp, "clean", clean)
        expect("a clean tree (flow and block lists, READMEs and a manifest beside) exits 0",
               main([repo]) == 0)

        broken = dict(clean)
        broken["project/every-entity-has-a-page.v1.md"] = rule(
            "project.every-entity-has-a-page", 1,
            ["fleet.every-entity-has-a-page@1", "project.sig-private-by-default@1",
             "project.no-private-data-public@1"])
        repo = tree(tmp, "2978649", broken)
        refusals, _ = check(repo)
        expect("2978649: a dependency on v1 when only v2 exists exits 1",
               main([repo]) == 1)
        expect("... and the refusal names the dependency and the version held",
               len(refusals) == 1 and "project.no-private-data-public@1" in refusals[0]
               and "held: project.no-private-data-public@2" in refusals[0])

        dup = dict(clean)
        dup["vendor/fleet/rules/copy.v2.md"] = rule("project.no-private-data-public", 2, [])
        repo = tree(tmp, "duplicate", dup)
        refusals, _ = check(repo)
        expect("a duplicate id@version exits 1", main([repo]) == 1)
        expect("... and the refusal names both files",
               len(refusals) == 1 and "copy.v2.md" in refusals[0]
               and "no-private-data-public.v2.md" in refusals[0])

        block = dict(clean)
        block["vendor/fleet/rules/every-entity-has-a-page.v1.md"] = rule(
            "fleet.every-entity-has-a-page", 1, ["majordomus.one-worker-one-scope@2"], "block")
        expect("a missing dependency in a block list exits 1",
               main([tree(tmp, "block", block)]) == 1)

        bad = dict(clean)
        bad["project/sig-private-by-default.v1.md"] = rule(
            "project.sig-private-by-default", 1, ["project.no-private-data-public"])
        expect("a dependency without @<version> exits 1", main([tree(tmp, "bad", bad)]) == 1)

        noid = dict(clean)
        noid["project/anonymous.v1.md"] = "---\nkind: rule\nversion: 1\ndepends_on: []\n---\n"
        expect("a rule without an id exits 1", main([tree(tmp, "noid", noid)]) == 1)

        torn = dict(clean)
        torn["project/torn.v1.md"] = "---\nid: project.torn\nversion: 1\n"
        expect("an unclosed frontmatter exits 2", main([tree(tmp, "torn", torn)]) == 2)
        expect("a repository without .ai/repo/rules exits 2",
               main([os.path.join(tmp, "nowhere")]) == 2)
    expect("an unknown option exits 2", main(["--nope"]) == 2)
    print("self-test: %s" % ("ok" if not fails else "%d failed" % fails))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
