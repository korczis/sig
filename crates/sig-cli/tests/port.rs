//! `sig port status` end to end over a frozen port record (`.ai/repo/adrs/0005`): the fixture
//! under `tests/fixtures/port` (a Rust workspace with port markers and the record that
//! `sig port freeze` wrote for a small Elixir application, ported or dropped to 100 %), copied
//! to a temporary directory and changed per case; and the repository itself, whose record must
//! still hold against the tree.

use serde_json::Value;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};

const FIXTURE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/port");
const REPO: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");

fn copy(from: &Path, to: &Path) {
    std::fs::create_dir_all(to).unwrap();
    for e in std::fs::read_dir(from).unwrap().flatten() {
        let dest = to.join(e.file_name());
        if e.file_type().unwrap().is_dir() {
            copy(&e.path(), &dest);
        } else {
            std::fs::copy(e.path(), dest).unwrap();
        }
    }
}

struct Fx {
    _tmp: tempfile::TempDir,
    root: PathBuf,
}

impl Fx {
    fn new() -> Fx {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path().join("repo");
        copy(Path::new(FIXTURE), &root);
        Fx { _tmp: tmp, root }
    }

    fn write(&self, rel: &str, text: &str) {
        let p = self.root.join(rel);
        std::fs::create_dir_all(p.parent().unwrap()).unwrap();
        std::fs::write(p, text).unwrap();
    }

    fn sig(&self, args: &[&str]) -> Output {
        let mut a = vec!["port", "status", "--root", self.root.to_str().unwrap()];
        a.extend_from_slice(args);
        sig(&a)
    }
}

fn sig(args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_sig"))
        .args(args)
        .env_remove("SIG_ROOT")
        .output()
        .unwrap()
}

fn module<'a>(l: &'a Value, name: &str) -> &'a Value {
    l["modules"]
        .as_array()
        .unwrap()
        .iter()
        .find(|m| m["module"] == name)
        .unwrap_or_else(|| panic!("no module {name}"))
}

fn area<'a>(l: &'a Value, id: &str) -> &'a Value {
    l["areas"]
        .as_array()
        .unwrap()
        .iter()
        .find(|a| a["id"] == id)
        .unwrap_or_else(|| panic!("no area {id}"))
}

fn stderr(o: &Output) -> String {
    String::from_utf8_lossy(&o.stderr).into_owned()
}

#[test]
fn the_repositorys_record_holds() {
    let o = sig(&["port", "status", "--root", REPO, "--check", "--json"]);
    assert!(
        o.status.success(),
        "share/port/ledger.json must still hold against the tree:\n{}",
        stderr(&o)
    );
    let l: Value = serde_json::from_slice(&o.stdout).unwrap();
    assert_eq!(l["check"]["ok"], true);
    assert_eq!(l["sources"]["record"], "share/port/ledger.json");
    assert_eq!(l["totals"]["done_percent"], 100.0);
    assert!(l["retired"]["elixir_commit"].is_string());
    assert!(!l["routes"].as_array().unwrap().is_empty());
    // The derived default root is this repository.
    let d = sig(&["port", "status", "--json"]);
    assert_eq!(d.stdout, o.stdout);
}

#[test]
fn the_record_is_judged_again_against_the_tree() {
    let fx = Fx::new();
    let record: Value =
        serde_json::from_slice(&std::fs::read(fx.root.join("share/port/ledger.json")).unwrap())
            .unwrap();
    let head = record["retired"]["elixir_commit"]
        .as_str()
        .unwrap()
        .to_string();
    assert_eq!(record["routes"][0]["path"], "/");
    assert_eq!(record["routes"][0]["module"], "App.Web.PageLive");

    let o = fx.sig(&["--check", "--json"]);
    assert!(o.status.success(), "{}", stderr(&o));
    let l: Value = serde_json::from_slice(&o.stdout).unwrap();
    assert_eq!(l["check"]["ok"], true);
    assert_eq!(l["totals"], record["totals"]);
    assert_eq!(l["areas"], record["areas"]);
    assert_eq!(l["routes"], record["routes"]);
    assert_eq!(l["sources"]["record"], "share/port/ledger.json");
    assert_eq!(l["markers"].as_array().unwrap().len(), 2);
    assert_eq!(
        module(&l, "App.Helpers.Fmt.Options")["evidence"],
        "crates/app-core/src/fmt.rs"
    );
    assert_eq!(area(&l, "core")["status"], "ported");
    assert_eq!(area(&l, "plan")["status"], "dropped");
    // the same tree gives the same bytes; --out writes them
    let a = fx.sig(&["--json"]).stdout;
    assert_eq!(a, fx.sig(&["--json"]).stdout);
    let out = fx.root.join("site/data/port.json");
    let o = fx.sig(&["--out", out.to_str().unwrap()]);
    assert!(o.status.success() && o.stdout.is_empty(), "{}", stderr(&o));
    assert_eq!(std::fs::read(&out).unwrap(), a);
    let o = fx.sig(&["--json", "--out", out.to_str().unwrap()]);
    assert_eq!(o.stdout, a);
    // $SIG_ROOT is the default root
    let o = Command::new(env!("CARGO_BIN_EXE_sig"))
        .args(["port", "status", "--json"])
        .env("SIG_ROOT", &fx.root)
        .output()
        .unwrap();
    assert_eq!(o.stdout, a);
    assert_eq!(
        module(&l, "App.Worker")["evidence"],
        "crates/app-core/src/lib.rs"
    );
    let text = String::from_utf8(fx.sig(&[]).stdout).unwrap();
    assert!(
        text.starts_with(&format!(
            "retired: the record share/port/ledger.json of the Elixir tree at {head}"
        )),
        "{text}"
    );
    assert!(text.contains("done (ported or dropped): 100.0%"), "{text}");

    // Deleting the Rust port fails the check.
    let lib = std::fs::read_to_string(fx.root.join("crates/app-core/src/lib.rs")).unwrap();
    fx.write(
        "crates/app-core/src/lib.rs",
        &lib.replace("//! port: App.Worker\n", ""),
    );
    let o = fx.sig(&["--check", "--json"]);
    assert_eq!(o.status.code(), Some(10));
    assert!(
        stderr(&o).contains("App.Worker: ported by the record (area core), but no marker over Rust code in crate app-core claims it"),
        "{}",
        stderr(&o)
    );
    let l: Value = serde_json::from_slice(&o.stdout).unwrap();
    assert!(module(&l, "App.Worker").get("evidence").is_none());
    fx.write("crates/app-core/src/lib.rs", &lib);

    // Elixir coming back, a marker claiming a dropped module, a marker in another crate, a
    // marker without code, and a typo.
    fx.write("lib/app/new.ex", "defmodule App.New do\nend\n");
    fx.write("mix.exs", "defmodule App.MixProject do\nend\n");
    fx.write(
        "crates/app-core/src/plan.rs",
        "//! port: App.Plan\npub fn p() {}\n",
    );
    fx.write(
        "crates/other/src/lib.rs",
        "//! port: App.Worker\npub fn w() {}\n",
    );
    fx.write("crates/app-core/src/empty.rs", "//! port: App.Helpers.**\n");
    fx.write(
        "crates/app-core/src/typo.rs",
        "//! port: App.Wroker\npub fn t() {}\n",
    );
    let o = fx.sig(&["--check", "--json"]);
    assert_eq!(o.status.code(), Some(10));
    let l: Value = serde_json::from_slice(&o.stdout).unwrap();
    let failures = l["check"]["failures"].to_string();
    for want in [
        "lib/app/new.ex: Elixir source after the retirement",
        "mix.exs: Elixir source after the retirement",
        "crates/app-core/src/plan.rs:1: marks App.Plan as ported, but area plan drops it",
        "crates/other/src/lib.rs:1: ports App.Worker into crate other, but area core targets crate app-core",
        "crates/app-core/src/empty.rs:1: claims `port: App.Helpers.**` but the file holds no Rust item",
    ] {
        assert!(failures.contains(want), "{want} in {failures}");
    }
    assert!(l["check"]["warnings"].to_string().contains(
        "crates/app-core/src/typo.rs:1: `port: App.Wroker` matches no module of the record"
    ));
    let text = String::from_utf8(fx.sig(&[]).stdout).unwrap();
    assert!(
        text.contains("failure: lib/app/new.ex: Elixir source"),
        "{text}"
    );
    assert!(
        text.contains("warning: crates/app-core/src/typo.rs:1"),
        "{text}"
    );
}

#[test]
fn a_record_that_does_not_add_up_or_is_not_frozen_fails() {
    let fx = Fx::new();
    let file = fx.root.join("share/port/ledger.json");
    let record: Value = serde_json::from_slice(&std::fs::read(&file).unwrap()).unwrap();

    let mut r = record.clone();
    r["totals"]["done_percent"] = serde_json::json!(99.9);
    r["totals"]["modules"] = serde_json::json!(1);
    r["areas"][0]["counts"]["modules"] = serde_json::json!(0);
    r["modules"][0]["area"] = serde_json::json!("nowhere");
    std::fs::write(&file, r.to_string()).unwrap();
    let o = fx.sig(&["--check", "--json"]);
    assert_eq!(o.status.code(), Some(10));
    let failures = String::from_utf8_lossy(&o.stdout).to_string();
    for want in [
        "the record's totals are not its modules'",
        "the record is 99.9% done",
        "is not in the record",
        "the record's counts are not its modules'",
    ] {
        assert!(failures.contains(want), "{want} in {failures}");
    }

    let mut r = record.clone();
    r["retired"] = Value::Null;
    std::fs::write(&file, r.to_string()).unwrap();
    let o = fx.sig(&[]);
    assert_eq!(o.status.code(), Some(2));
    assert!(stderr(&o).contains("not a frozen record"), "{}", stderr(&o));
    let mut r = record;
    r["schema"] = serde_json::json!("other");
    std::fs::write(&file, r.to_string()).unwrap();
    assert!(stderr(&fx.sig(&[])).contains("expected \"sig.port.ledger/v1\""));
    std::fs::write(&file, "{").unwrap();
    assert_eq!(fx.sig(&[]).status.code(), Some(2));
    std::fs::remove_file(&file).unwrap();
    let o = fx.sig(&[]);
    assert_eq!(o.status.code(), Some(2));
    assert!(
        stderr(&o).contains("share/port/ledger.json"),
        "{}",
        stderr(&o)
    );
    // --record names another file.
    let o = fx.sig(&["--record", "/nonexistent/ledger.json"]);
    assert!(stderr(&o).contains("/nonexistent/ledger.json"));
}

#[test]
fn bad_invocations_exit_2() {
    for args in [
        vec!["port"],
        vec!["port", "nope"],
        vec!["port", "freeze"],
        vec!["port", "status", "--bogus"],
        vec!["port", "status", "--root"],
        vec!["port", "status", "--map", "share/port/map.yaml"],
    ] {
        let o = sig(&args);
        assert_eq!(o.status.code(), Some(2), "{args:?}");
        assert!(stderr(&o).contains("usage:"), "{args:?}: {}", stderr(&o));
    }
    let fx = Fx::new();
    let out = fx.root.join("crates/app-core/Cargo.toml/port.json");
    let o = fx.sig(&["--out", out.to_str().unwrap()]);
    assert_eq!(o.status.code(), Some(2), "a file is not a directory");
}
