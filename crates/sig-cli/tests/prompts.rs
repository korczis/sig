//! `sig prompts` end to end, ported from `test/mix/tasks/prompts/list_test.exs`: the real
//! binary over a temporary `prompts/` tree with the Elixir test's fixture.

use serde_json::Value;
use std::path::Path;
use std::process::Command;

fn fixture() -> tempfile::TempDir {
    let tmp = tempfile::tempdir().unwrap();
    let write = |path: &str, content: &str| {
        let full = tmp.path().join("prompts").join(path);
        std::fs::create_dir_all(full.parent().unwrap()).unwrap();
        std::fs::write(full, content).unwrap();
    };
    write(
        "development/feature.md.eex",
        "---\ndescription: Build a feature end to end\ntags: elixir, phoenix\nversion: 2.0.0\n---\nBuild <%= @feature %>\n",
    );
    write(
        "architecture/adr.md.eex",
        "@description Write an architecture decision record\n@tags adr, architecture\n",
    );
    write("quality/review.md.eex", "Review the change\n");
    write("quality/notes.txt", "Not a prompt template\n");
    tmp
}

fn sig(cwd: &Path, args: &[&str]) -> (i32, String, String) {
    let o = Command::new(env!("CARGO_BIN_EXE_sig"))
        .arg("prompts")
        .args(args)
        .current_dir(cwd)
        .env_remove("SIG_SHARE")
        .output()
        .unwrap();
    (
        o.status.code().unwrap_or(-1),
        String::from_utf8_lossy(&o.stdout).into_owned(),
        String::from_utf8_lossy(&o.stderr).into_owned(),
    )
}

fn table(cwd: &Path, args: &[&str]) -> String {
    let mut a = vec!["list", "--format", "table"];
    a.extend_from_slice(args);
    let (code, out, err) = sig(cwd, &a);
    assert_eq!(code, 0, "{err}");
    out
}

#[test]
fn lists_every_template_by_category_with_its_metadata() {
    let d = fixture();
    let out = table(d.path(), &[]);
    assert!(out.contains("DEVELOPMENT (Feature development, bug fixing, refactoring workflows)"));
    for s in [
        "feature.md",
        "Build a feature end to end",
        "adr.md",
        "Write an architecture decision record",
        "review.md",
        "No description available",
        "Summary: 3 prompts available",
    ] {
        assert!(out.contains(s), "{s}: {out}");
    }
    assert!(!out.contains("notes"));
}

#[test]
fn lists_one_category() {
    let d = fixture();
    let out = table(d.path(), &["quality"]);
    assert!(out.contains("review.md"));
    assert!(out.contains("Summary: 1 prompts available"));
}

#[test]
fn searches_names_descriptions_and_tags() {
    let d = fixture();
    assert!(table(d.path(), &["--search", "ARCHITECTURE"]).contains("Summary: 1 prompts available"));
    assert!(table(d.path(), &["--search", "review"]).contains("review.md"));
    assert!(table(d.path(), &["--search", "phoenix"]).contains("feature.md"));
}

#[test]
fn keeps_templates_carrying_every_requested_tag() {
    let d = fixture();
    let out = table(d.path(), &["--tags", "Elixir, PHOENIX"]);
    assert!(out.contains("feature.md") && out.contains("Summary: 1 prompts available"));
    assert!(
        table(d.path(), &["--tags", "elixir,adr"]).contains("No prompts found matching criteria")
    );
}

#[test]
fn shows_details_with_verbose() {
    let d = fixture();
    let out = table(d.path(), &["--verbose"]);
    assert!(out.contains("Description: Build a feature end to end"));
    assert!(out.contains("Tags: elixir, phoenix"));
    assert!(out.contains("Version: 2.0.0"));
    assert!(regex::Regex::new(r"Modified: \d{4}-\d{2}-\d{2}")
        .unwrap()
        .is_match(&out));
    assert!(regex::Regex::new(r"Size: \d+ B").unwrap().is_match(&out));
}

#[test]
fn prints_json_by_default() {
    let d = fixture();
    let (code, out, _) = sig(d.path(), &["list"]);
    assert_eq!(code, 0);
    let v: Value = serde_json::from_str(&out).unwrap();
    assert_eq!(v["total_count"], 3);
    let names: Vec<&str> = v["prompts"]
        .as_array()
        .unwrap()
        .iter()
        .map(|p| p["name"].as_str().unwrap())
        .collect();
    assert_eq!(names, ["adr.md", "feature.md", "review.md"]);
    assert!(v["categories"]["quality"]
        .as_str()
        .unwrap()
        .contains("Code review"));
    assert_eq!(
        v["prompts"][1]["tags"],
        serde_json::json!(["elixir", "phoenix"])
    );
    assert_eq!(v["prompts"][0]["author"], "Unknown");
}

#[test]
fn prints_yaml() {
    let d = fixture();
    let (_, out, _) = sig(d.path(), &["list", "--format", "yaml"]);
    assert!(out.contains("prompts:\n  architecture:\n    - name: adr.md"));
    assert!(out.contains("description: \"Build a feature end to end\""));
    assert!(out.contains("tags: [elixir, phoenix]"));
    assert!(out.contains("total_count: 3"));
}

#[test]
fn stops_with_an_error_for_an_unknown_format_or_switch() {
    let d = fixture();
    let (code, _, err) = sig(d.path(), &["list", "--format", "xml"]);
    assert_eq!(code, 2);
    assert!(err.contains("Unknown format: xml. Available formats: table, json, yaml"));
    let (code, _, err) = sig(d.path(), &["list", "--colour"]);
    assert_eq!(code, 2);
    assert!(err.contains("--colour"));
    let (code, _, _) = sig(d.path(), &["nope"]);
    assert_eq!(code, 2);
}

#[test]
fn reports_a_missing_prompts_directory() {
    let d = fixture();
    let empty = d.path().join("empty");
    std::fs::create_dir_all(&empty).unwrap();
    let (code, out, err) = sig(&empty, &["list", "--format", "table"]);
    assert_eq!(code, 0);
    assert!(out.contains("No prompts found"));
    assert!(err.contains("Prompts directory not found"));
}

#[test]
fn shows_one_prompt_whole_and_lists_markdown_prompts_too() {
    let d = fixture();
    std::fs::write(
        d.path().join("prompts/quality/checklist.md"),
        "@description A checklist\nbody\n",
    )
    .unwrap();
    let (code, out, _) = sig(d.path(), &["show", "development/feature.md"]);
    assert_eq!(code, 0);
    let v: Value = serde_json::from_str(&out).unwrap();
    assert!(v["content"]
        .as_str()
        .unwrap()
        .contains("Build <%= @feature %>"));
    assert_eq!(v["prompt"]["version"], "2.0.0");
    let (code, _, err) = sig(d.path(), &["show", "quality/missing"]);
    assert_eq!(code, 2);
    assert!(err.contains("no prompt quality/missing"));
    let (code, _, _) = sig(d.path(), &["show", "no-slash"]);
    assert_eq!(code, 2);
    let (_, out, _) = sig(
        d.path(),
        &["list", "--dir", d.path().join("prompts").to_str().unwrap()],
    );
    let v: Value = serde_json::from_str(&out).unwrap();
    assert_eq!(v["total_count"], 4);
    // the repository's own prompts
    let repo = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../prompts");
    let (_, out, _) = sig(d.path(), &["list", "--dir", repo.to_str().unwrap()]);
    let v: Value = serde_json::from_str(&out).unwrap();
    assert!(v["total_count"].as_u64().unwrap() >= 17);
}
