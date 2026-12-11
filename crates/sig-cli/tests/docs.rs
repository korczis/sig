//! `sig docs` end to end, on fixture trees it must accept or refuse (the cases of the Elixir
//! suites it replaces, test/mix/tasks/docs_validate_test.exs and docs_sync_test.exs) and on
//! this repository. git runs with an empty global configuration, so the machine's own ignore
//! rules cannot change a verdict.

use std::path::{Path, PathBuf};
use std::process::{Command, Output};

const REPO: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");
const BEGIN: &str = "<!-- contents:begin -->";
const END: &str = "<!-- contents:end -->";
const BROKEN: &str = "(no such file or directory in the repository)";

struct Fx {
    _tmp: tempfile::TempDir,
    root: PathBuf,
    gitconfig: PathBuf,
}

fn fx() -> Fx {
    let tmp = tempfile::tempdir().unwrap();
    let base = std::fs::canonicalize(tmp.path()).unwrap();
    let root = base.join("repo");
    std::fs::create_dir_all(&root).unwrap();
    let gitconfig = base.join("gitconfig");
    std::fs::write(&gitconfig, "").unwrap();
    Fx {
        _tmp: tmp,
        root,
        gitconfig,
    }
}

impl Fx {
    fn write(&self, files: &[(&str, &str)]) {
        for (path, text) in files {
            let p = self.root.join(path);
            std::fs::create_dir_all(p.parent().unwrap()).unwrap();
            std::fs::write(p, text).unwrap();
        }
    }

    fn tree(&self, entries: &[&str]) {
        for e in entries {
            let p = self.root.join(e);
            if e.ends_with('/') {
                std::fs::create_dir_all(p).unwrap();
            } else {
                std::fs::create_dir_all(p.parent().unwrap()).unwrap();
                std::fs::write(p, "x").unwrap();
            }
        }
    }

    fn read(&self, path: &str) -> String {
        std::fs::read_to_string(self.root.join(path)).unwrap()
    }

    fn git(&self, args: &[&str]) {
        let o = Command::new("git")
            .args(["-c", "init.defaultBranch=main"])
            .args(args)
            .current_dir(&self.root)
            .env("GIT_CONFIG_GLOBAL", &self.gitconfig)
            .env("GIT_CONFIG_NOSYSTEM", "1")
            .output()
            .unwrap();
        assert!(o.status.success(), "git {args:?}");
    }

    /// `sig docs <args>` run from the fixture root.
    fn sig(&self, args: &[&str]) -> Run {
        run_in(&self.root, &self.gitconfig, args)
    }

    fn readme(&self, section: &str) -> String {
        self.write(&[(
            "README.md",
            &format!("# Fixture\n\n{section}\nMore text.\n"),
        )]);
        "README.md".into()
    }
}

struct Run {
    code: i32,
    out: Vec<String>,
    err: Vec<String>,
}

fn lines(b: &[u8]) -> Vec<String> {
    String::from_utf8_lossy(b)
        .lines()
        .map(str::to_string)
        .collect()
}

fn run_in(dir: &Path, gitconfig: &Path, args: &[&str]) -> Run {
    let o: Output = Command::new(env!("CARGO_BIN_EXE_sig"))
        .arg("docs")
        .args(args)
        .current_dir(dir)
        .env("GIT_CONFIG_GLOBAL", gitconfig)
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .env_remove("GIT_DIR")
        .env_remove("GIT_INDEX_FILE")
        .env_remove("GIT_WORK_TREE")
        .output()
        .unwrap();
    Run {
        code: o.status.code().unwrap_or(-1),
        out: lines(&o.stdout),
        err: lines(&o.stderr),
    }
}

fn section(lines: &[&str]) -> String {
    let mut all = vec![BEGIN];
    all.extend_from_slice(lines);
    all.push(END);
    all.join("\n")
}

// ---- sig docs links (mix docs.validate) -------------------------------------------------

const GOOD: &str = r#"# Good

[sibling](other.md), [dir](sub/), [anchored](other.md#a-heading), [query](other.md?plain=1)
[root-relative](/sub/deep.md) and ![image](sub/deep.md "title") and [angle](<other.md>)
[encoded](with%20space.md) [external](https://example.com) [mail](mailto:a@b.c) [anchor](#x)
[protocol-relative](//example.com/x) [stray percent](100%.md) [empty]()

[ref]: other.md

`[in code](missing-in-span.md)`

```elixir
[in a fence](missing-in-fence.md)
```elixir
still in the fence: [x](missing-too.md)
```

~~~
[tilde fence](missing-tilde.md)
~~~
"#;

#[test]
fn links_accepts_a_tree_whose_relative_links_all_resolve() {
    let f = fx();
    f.write(&[
        ("README.md", GOOD),
        ("other.md", "# Other\n"),
        ("with space.md", "x\n"),
        ("100%.md", "x\n"),
        ("sub/deep.md", "[up](../README.md)\n"),
    ]);
    f.git(&["init", "-q"]);
    let r = f.sig(&["links", "--verbose"]);
    assert_eq!(r.code, 0, "{:?}", r.err);
    assert_eq!(
        r.out,
        [
            "  .: 10 links",
            "  sub: 1 links",
            "5 files, 11 relative links: 0 broken, 0 into git-ignored paths"
        ]
    );
    assert!(r.err.is_empty());
}

#[test]
fn links_refuses_broken_outside_and_broken_references() {
    let f = fx();
    f.write(&[
        (
            "README.md",
            "[gone](gone.md)\n\n[out](../../outside.md)\n[r]: missing/\n",
        ),
        ("docs/a.md", "text [nested ![img](pic.png)](../README.md)\n"),
    ]);
    f.git(&["init", "-q"]);
    let r = f.sig(&["links"]);
    let summary = "2 files, 5 relative links: 4 broken, 0 into git-ignored paths";
    assert_eq!(r.code, 10);
    assert_eq!(r.out, [summary]);
    assert_eq!(
        r.err,
        [
            format!("  README.md:1: broken link gone.md {BROKEN}"),
            format!("  README.md:3: broken link ../../outside.md {BROKEN}"),
            format!("  README.md:4: broken link missing/ {BROKEN}"),
            format!("  docs/a.md:1: broken link pic.png {BROKEN}"),
            format!("sig docs links: {summary}"),
        ]
    );
}

// macOS file systems ignore case by default, git and Linux (CI, GitHub Pages) do not
#[test]
fn links_refuses_a_link_whose_case_differs_from_the_entry() {
    let f = fx();
    f.write(&[
        (
            "README.md",
            "[a](docs/IDEA-0012-x.md) [b](Docs/idea-0012-x.md) [ok](docs/idea-0012-x.md)\n",
        ),
        (
            "docs/idea-0012-x.md",
            "[up](../readme.md) [dir](../DOCS/) [root](../)\n",
        ),
    ]);
    f.git(&["init", "-q"]);
    let r = f.sig(&["links"]);
    assert_eq!(r.code, 10);
    assert_eq!(
        r.err[..4],
        [
            format!("  README.md:1: broken link Docs/idea-0012-x.md {BROKEN}"),
            format!("  README.md:1: broken link docs/IDEA-0012-x.md {BROKEN}"),
            format!("  docs/idea-0012-x.md:1: broken link ../DOCS/ {BROKEN}"),
            format!("  docs/idea-0012-x.md:1: broken link ../readme.md {BROKEN}"),
        ]
    );
    assert_eq!(
        r.out,
        ["2 files, 6 relative links: 4 broken, 0 into git-ignored paths"]
    );
}

#[test]
fn links_warns_on_a_git_ignored_target_and_fails_on_it_when_strict() {
    let f = fx();
    f.write(&[
        (".gitignore", "build/\n"),
        ("build/out.md", "x\n"),
        ("README.md", "[built](build/out.md)\n"),
    ]);
    f.git(&["init", "-q"]);
    let r = f.sig(&["links", "--verbose"]);
    assert_eq!(r.code, 0);
    assert_eq!(
        r.err,
        ["  README.md:1: link into a git-ignored path build/out.md (missing from every clone)"]
    );
    assert_eq!(
        r.out,
        [
            "  .: 1 links",
            "1 files, 1 relative links: 0 broken, 1 into git-ignored paths"
        ]
    );
    let strict = f.sig(&["links", "--strict"]);
    assert_eq!(strict.code, 10);
    assert!(strict
        .err
        .last()
        .unwrap()
        .contains("1 into git-ignored paths"));
}

#[test]
fn links_skips_symlinked_files_which_are_read_where_they_point() {
    let f = fx();
    f.write(&[("real/doc.md", "[ok](../other.md)\n"), ("other.md", "x\n")]);
    std::os::unix::fs::symlink("real/doc.md", f.root.join("link.md")).unwrap();
    f.git(&["init", "-q"]);
    assert_eq!(
        sig_cli_files(&f.root, false),
        ["other.md", "real/doc.md"],
        "the symlink is not read"
    );
    let r = f.sig(&["links"]);
    assert_eq!(
        r.out,
        ["2 files, 1 relative links: 0 broken, 0 into git-ignored paths"]
    );
}

/// The files `sig docs links` reads: its junit report holds one testcase per file.
fn sig_cli_files(root: &Path, staged: bool) -> Vec<String> {
    let cfg = root.parent().unwrap().join("gitconfig");
    let mut args = vec!["links", "--format", "junit"];
    if staged {
        args.push("--staged-only");
    }
    let r = run_in(root, &cfg, &args);
    r.out
        .iter()
        .filter(|l| l.trim_start().starts_with("<testcase "))
        .filter_map(|l| l.split(" name=\"").nth(1))
        .map(|l| l.split('"').next().unwrap().to_string())
        .collect()
}

#[test]
fn links_staged_only_reads_only_staged_markdown_and_nothing_outside_git() {
    let f = fx();
    f.write(&[
        ("staged.md", "[x](gone.md)\n"),
        ("unstaged.md", "[y](gone.md)\n"),
    ]);
    f.git(&["init", "-q"]);
    f.git(&["add", "staged.md"]);
    let r = f.sig(&["links", "--staged-only"]);
    assert_eq!(r.code, 10);
    assert!(r.out[0].starts_with("1 files, 1 relative links: 1 broken"));
    std::fs::remove_dir_all(f.root.join(".git")).unwrap();
    assert!(sig_cli_files(&f.root, true).is_empty());
    let none = f.sig(&["links", "--staged-only"]);
    assert_eq!(none.code, 0);
    assert_eq!(
        none.out,
        ["0 files, 0 relative links: 0 broken, 0 into git-ignored paths"]
    );
}

#[test]
fn links_outside_git_reads_every_md_except_dependencies_and_build_output() {
    let f = fx();
    f.write(&[
        ("a.md", "x"),
        ("docs/b.md", "x"),
        ("deps/c.md", "x"),
        ("_build/d.md", "x"),
        ("node_modules/e.md", "x"),
        ("garden/legacy/f.md", "x"),
        (".hidden/g.md", "x"),
    ]);
    assert_eq!(sig_cli_files(&f.root, false), ["a.md", "docs/b.md"]);
}

#[test]
fn links_writes_json_and_junit_reports_to_a_file_or_stdout() {
    let f = fx();
    f.write(&[("README.md", "[ok](a.md) [gone](b.md)\n"), ("a.md", "x\n")]);
    f.git(&["init", "-q"]);
    let json = f.root.join("report.json");
    let r = f.sig(&[
        "links",
        "--format",
        "json",
        "--output",
        json.to_str().unwrap(),
    ]);
    assert_eq!(r.code, 10);
    assert_eq!(r.out, [format!("Wrote {}", json.display())]);
    let v: serde_json::Value = serde_json::from_str(&f.read("report.json")).unwrap();
    assert_eq!(v["files"], 2);
    assert_eq!(v["links"], 2);
    assert_eq!(
        v["issues"],
        serde_json::json!([{"kind": "broken", "file": "README.md", "line": 1, "target": "b.md",
            "message": format!("broken link b.md {BROKEN}")}])
    );

    let x = f.sig(&["links", "-f", "junit"]);
    assert_eq!(x.code, 10);
    let xml = x.out.join("\n");
    assert!(xml.contains(r#"<testsuite name="sig docs links" tests="2" failures="1">"#));
    assert!(xml.contains(r#"<testcase classname="sig docs links" name="a.md"/>"#));
    assert!(xml.contains(r#"<failure message="1 link issues">README.md:1: broken link b.md"#));

    f.write(&[("README.md", "[ok](a.md)\n")]);
    let ok = f.sig(&["links", "--format", "json"]);
    assert_eq!(ok.code, 0);
    let v: serde_json::Value = serde_json::from_str(&ok.out.join("\n")).unwrap();
    assert_eq!(v["issues"], serde_json::json!([]));
}

#[test]
fn links_escapes_file_names_in_the_junit_report() {
    let f = fx();
    f.write(&[("a&<\">.md", "[x](gone.md)\n")]);
    f.git(&["init", "-q"]);
    let r = f.sig(&["links", "--format", "junit"]);
    assert_eq!(r.code, 10);
    assert!(r
        .out
        .join("\n")
        .contains(r#"name="a&amp;&lt;&quot;&gt;.md""#));
}

#[test]
fn help_and_bad_arguments() {
    let f = fx();
    let h = f.sig(&["links", "--help"]);
    assert_eq!(h.code, 0);
    assert!(h.out.join("\n").contains("sig docs links"));
    let other = f.sig(&["links", "other"]);
    assert_eq!(other.code, 2);
    assert!(other.err[0].contains("unknown argument other"));
    let fmt = f.sig(&["links", "-f", "xml"]);
    assert_eq!(fmt.code, 2);
    assert!(fmt.err[0].contains("--format must be one of"));
    assert_eq!(f.sig(&["links", "--fix"]).code, 2);
    assert_eq!(f.sig(&["contents", "--strict"]).code, 2);
    assert_eq!(f.sig(&["links", "--output"]).code, 2);
    assert_eq!(f.sig(&["nothing"]).code, 2);
    assert_eq!(f.sig(&[]).code, 2);
    let missing = f.sig(&["links", "--root", "/nonexistent/sig-docs"]);
    assert_eq!(missing.code, 2);
}

// ---- sig docs contents (mix docs.sync) ---------------------------------------------------

#[test]
fn contents_passes_a_section_that_lists_the_directory() {
    let f = fx();
    f.tree(&["lib/", "mix.exs", ".hidden"]);
    let p = f.readme(&section(&[
        "- [lib/](lib/) - the code",
        "  continued on an indented line",
        "",
        "* [mix.exs](./mix.exs#deps) - the project",
    ]));
    let r = f.sig(&["contents", "--check", &p]);
    assert_eq!(r.code, 0, "{:?}", r.err);
    assert_eq!(r.out, ["1 contents sections: 0 issues"]);
}

#[test]
fn contents_refuses_a_missing_entry_an_extra_item_and_a_duplicate() {
    let f = fx();
    f.tree(&["lib/", "mix.exs", "new.ex"]);
    let p = f.readme(&section(&[
        "- [lib/](lib/)",
        "- [mix.exs](mix.exs)",
        "- [mix.exs](mix.exs) - again",
        "- [gone.ex](gone.ex)",
    ]));
    let r = f.sig(&["contents", &p]);
    assert_eq!(r.code, 10);
    assert_eq!(
        r.err,
        [
            format!("  {p}: missing new.ex (in the directory, not in the contents section)"),
            format!("  {p}: extra gone.ex (in the contents section, not in the directory)"),
            format!("  {p}: duplicate mix.exs"),
            "sig docs contents: 1 contents sections: 3 issues".into(),
        ]
    );
}

#[test]
fn contents_an_url_item_is_named_by_its_text_which_the_url_must_end_with() {
    let f = fx();
    f.tree(&["lib/", "mix.exs"]);
    let url = "https://github.com/korczis/sig/tree/main/x";
    let p = f.readme(&section(&[
        &format!("- [lib/]({url}/lib) - the code"),
        &format!("- [mix.exs]({url}/mix.exs#L1)"),
    ]));
    assert_eq!(f.sig(&["contents", "--check", &p]).code, 0);
    f.readme(&section(&[
        &format!("- [lib/]({url}/src)"),
        &format!("- [mix.exs]({url}/mix.exs)"),
    ]));
    let r = f.sig(&["contents", &p]);
    assert_eq!(
        r.err[..2],
        [
            format!("  {p}: missing lib (in the directory, not in the contents section)"),
            format!(
                "  {p}: malformed line \"- [lib/]({url}/src)\" (not an item, a continuation or blank)"
            ),
        ]
    );
}

#[test]
fn contents_refuses_a_line_that_is_not_an_item_or_an_orphan_continuation() {
    let f = fx();
    f.tree(&["mix.exs"]);
    let p = f.readme(&section(&[
        "Some prose.",
        "- [mix.exs](mix.exs)",
        "  - nested",
    ]));
    let r = f.sig(&["contents", &p]);
    assert_eq!(
        r.err[0],
        format!("  {p}: malformed line \"Some prose.\" (not an item, a continuation or blank)")
    );
    assert_eq!(r.err.len(), 2);
    f.readme(&section(&["  stray", "- [mix.exs](mix.exs)"]));
    let r = f.sig(&["contents", &p]);
    assert!(r.err[0].contains("malformed line \"  stray\""));
}

#[test]
fn contents_refuses_broken_markers() {
    let f = fx();
    let cases = [
        (
            format!("{BEGIN}\n- [a](a)\n"),
            "a begin marker without an end marker",
        ),
        (
            format!("- [a](a)\n{END}\n"),
            "an end marker without a begin marker",
        ),
        (
            format!("{END}\n{BEGIN}\n"),
            "the end marker comes before the begin marker",
        ),
        (
            format!("{}\n{}", section(&[]), section(&[])),
            "more than one contents section",
        ),
    ];
    for (content, reason) in cases {
        let p = f.readme(&content);
        let r = f.sig(&["contents", &p]);
        assert_eq!(r.code, 10);
        assert_eq!(r.err[0], format!("  {p}: {reason}"));
    }
}

#[test]
fn contents_skips_a_readme_without_a_section() {
    let f = fx();
    f.tree(&["mix.exs"]);
    let p = f.readme("No section here.");
    assert_eq!(
        f.sig(&["contents", &p]).out,
        ["0 contents sections: 0 issues"]
    );
}

#[test]
fn contents_leaves_out_dotfiles_the_readme_and_what_git_ignores() {
    let f = fx();
    f.git(&["init", "--quiet"]);
    f.tree(&["kept.ex", "ignored.log", "build/", ".env"]);
    f.write(&[(".gitignore", "*.log\nbuild/\n")]);
    let p = f.readme(&section(&["- [kept.ex](kept.ex)"]));
    let r = f.sig(&["contents", &p]);
    assert_eq!(r.code, 0, "{:?}", r.err);
    assert_eq!(r.out, ["1 contents sections: 0 issues"]);
}

#[test]
fn contents_takes_an_empty_section_for_a_directory_holding_only_the_readme() {
    let f = fx();
    let p = f.readme(&section(&[]));
    assert_eq!(
        f.sig(&["contents", &p]).out,
        ["1 contents sections: 0 issues"]
    );
}

#[test]
fn contents_fix_rewrites_the_section_and_keeps_the_rest() {
    let f = fx();
    f.tree(&["b.ex", "c/", "d.ex"]);
    let p = f.readme(&section(&[
        "",
        "- [d.ex](d.ex) - kept, with its text",
        "  and its continuation",
        "- [gone.ex](gone.ex)",
        "- [d.ex](d.ex) - duplicate",
        "",
    ]));
    let r = f.sig(&["contents", "--fix", &p]);
    assert_eq!(r.code, 0, "{:?}", r.err);
    assert_eq!(
        f.read(&p),
        format!(
            "# Fixture\n\n{}\nMore text.\n",
            section(&[
                "",
                "- [d.ex](d.ex) - kept, with its text",
                "  and its continuation",
                "- [b.ex](b.ex)",
                "- [c/](c/)",
            ])
        )
    );
    assert_eq!(
        r.out,
        [
            format!("Fixed the contents section of {p}"),
            "1 contents sections: 0 issues".into()
        ]
    );
    assert_eq!(
        f.sig(&["contents", "--check", &p]).out,
        ["1 contents sections: 0 issues"]
    );
}

#[test]
fn contents_fix_leaves_malformed_lines_and_broken_markers_for_a_person() {
    let f = fx();
    f.tree(&["a.ex"]);
    let p = f.readme(&section(&["prose", "- [a.ex](a.ex)"]));
    let r = f.sig(&["contents", "--fix", &p]);
    assert_eq!(r.code, 10);
    assert!(r.err[0].contains("malformed"));
    assert!(r.out.is_empty());
    assert!(f.read(&p).contains("prose"));

    let p = f.readme(&format!("{BEGIN}\n"));
    assert_eq!(f.sig(&["contents", "--fix", &p]).code, 10);
    assert_eq!(f.read(&p), format!("# Fixture\n\n{BEGIN}\n\nMore text.\n"));
}

#[test]
fn contents_dry_run_prints_what_fix_would_write_and_writes_nothing() {
    let f = fx();
    f.tree(&["a.ex"]);
    let p = f.readme(&section(&["- [b.ex](b.ex)"]));
    let before = f.read(&p);
    let r = f.sig(&["contents", "--dry-run", &p]);
    assert_eq!(r.code, 10);
    assert_eq!(f.read(&p), before);
    assert_eq!(
        r.out,
        [
            format!("Would write the contents section of {p}:"),
            "  - [a.ex](a.ex)".into()
        ]
    );
    assert_eq!(r.err.len(), 3);

    let p = f.readme(&section(&["- [a.ex](a.ex)"]));
    assert_eq!(
        f.sig(&["contents", "--dry-run", &p]).out,
        ["1 contents sections: 0 issues"]
    );
}

#[test]
fn contents_reads_every_readme_git_knows_tracked_or_not() {
    let f = fx();
    f.git(&["init", "--quiet"]);
    f.tree(&["docs/a.md", "skipped/x.md"]);
    f.write(&[
        ("docs/README.md", &section(&["- [a.md](a.md)"])),
        ("skipped/README.md", &section(&[])),
        (".gitignore", "skipped/\n"),
        ("README.md", "No section.\n"),
    ]);
    // staged, then deleted from the working tree: git lists it, the check skips it
    f.tree(&["gone/README.md"]);
    f.git(&["add", "gone/README.md"]);
    std::fs::remove_dir_all(f.root.join("gone")).unwrap();
    let r = f.sig(&["contents"]);
    assert_eq!(r.out, ["1 contents sections: 0 issues"], "{:?}", r.err);
}

#[test]
fn contents_staged_only_reads_only_the_staged_readmes_and_nothing_outside_git() {
    let f = fx();
    f.git(&["init", "--quiet"]);
    f.tree(&["a/x.md", "b/y.md"]);
    f.write(&[
        ("a/README.md", &section(&["- [x.md](x.md)"])),
        ("b/README.md", &section(&["- [wrong.md](wrong.md)"])),
    ]);
    assert_eq!(
        f.sig(&["contents", "--staged-only"]).out,
        ["0 contents sections: 0 issues"]
    );
    f.git(&["add", "a/README.md"]);
    assert_eq!(
        f.sig(&["contents", "--staged-only"]).out,
        ["1 contents sections: 0 issues"]
    );
    std::fs::remove_dir_all(f.root.join(".git")).unwrap();
    assert_eq!(
        f.sig(&["contents", "--staged-only"]).out,
        ["0 contents sections: 0 issues"]
    );
}

#[test]
fn contents_outside_git_finds_readmes_by_walking() {
    let f = fx();
    f.tree(&["docs/a.md", "deps/dep/x.ex", "node_modules/pkg/y.js"]);
    f.write(&[
        ("docs/README.md", &section(&["- [a.md](a.md)"])),
        ("deps/dep/README.md", &section(&[])),
        ("node_modules/pkg/README.md", &section(&[])),
    ]);
    assert_eq!(f.sig(&["contents"]).out, ["1 contents sections: 0 issues"]);
}

// ---- sig docs check, and this repository ---------------------------------------------------

#[test]
fn check_runs_both_and_fails_when_either_fails() {
    let f = fx();
    f.git(&["init", "--quiet"]);
    f.tree(&["a.md"]);
    f.write(&[(
        "README.md",
        &format!("[a](a.md)\n{}\n", section(&["- [a.md](a.md)"])),
    )]);
    let r = f.sig(&["check", "--strict"]);
    assert_eq!(r.code, 0, "{:?}", r.err);
    assert_eq!(
        r.out,
        [
            "2 files, 2 relative links: 0 broken, 0 into git-ignored paths",
            "1 contents sections: 0 issues"
        ]
    );
    f.tree(&["b.md"]);
    let r = f.sig(&["check"]);
    assert_eq!(r.code, 10);
    assert!(r.err.iter().any(|l| l.contains("missing b.md")));
    f.write(&[("b.md", "[x](gone.md)\n")]);
    let r = f.sig(&["check", "--root", f.root.to_str().unwrap()]);
    assert!(r.err.iter().any(|l| l.contains("broken link gone.md")));
}

#[test]
fn the_repository_s_links_and_contents_sections_hold() {
    let cfg = tempfile::NamedTempFile::new().unwrap();
    let r = run_in(Path::new(REPO), cfg.path(), &["check", "--strict"]);
    assert_eq!(r.code, 0, "{}", r.err.join("\n"));
    assert!(r.out[0].ends_with("0 broken, 0 into git-ignored paths"));
    assert!(r.out[1].ends_with("contents sections: 0 issues"));
}
