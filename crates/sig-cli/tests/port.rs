//! `sig port status` end to end: the fixture application under `tests/fixtures/port` (a small
//! Elixir tree, a Rust workspace with port markers and a map), copied to a temporary
//! directory and changed per case; and the repository itself, whose map must cover every
//! module of `lib/` (the gate that keeps new Elixir code from appearing unmapped).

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

    fn ledger(&self) -> Value {
        let o = self.sig(&["--json"]);
        assert!(o.status.success(), "{}", String::from_utf8_lossy(&o.stderr));
        serde_json::from_slice(&o.stdout).unwrap()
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
fn the_fixture_ledger_assigns_every_module_with_status_reachability_and_evidence() {
    let fx = Fx::new();
    let l = fx.ledger();
    assert_eq!(l["schema"], "sig.port.ledger/v1");
    assert_eq!(l["check"]["ok"], true, "{}", l["check"]);

    // Lines: every file's lines belong to exactly one module.
    let mut file_lines = 0;
    for f in [
        "application.ex",
        "worker.ex",
        "helpers/fmt.ex",
        "dead.ex",
        "plan.ex",
        "plugins/alpha.ex",
        "plugins/beta.ex",
        "web/router.ex",
        "web/page_live.ex",
        "web/badge.ex",
        "configured.ex",
        "release.ex",
    ] {
        let t = std::fs::read_to_string(fx.root.join("lib/app").join(f)).unwrap();
        file_lines += t.lines().count();
    }
    file_lines += std::fs::read_to_string(fx.root.join("lib/mix/tasks/app.hello.ex"))
        .unwrap()
        .lines()
        .count();
    assert_eq!(l["totals"]["lines"], file_lines);
    assert_eq!(l["totals"]["files"], 13);
    assert_eq!(l["totals"]["modules"], 14);

    for (name, area_id, status, reachable) in [
        ("App.Application", "runtime", "dropped", true),
        ("App.Worker", "core", "ported", true),
        ("App.Helpers.Fmt", "core", "ported", true),
        ("App.Helpers.Fmt.Options", "core", "ported", true),
        ("App.Dead", "dead-code", "dropped", false),
        ("App.Plan", "plan", "dropped", false),
        ("App.Plugins.Alpha", "plugins", "todo", true),
        ("App.Plugins.Beta", "plugins", "todo", false),
        ("App.Web.Router", "web", "todo", true),
        ("App.Web.PageLive", "web", "todo", true),
        ("App.Web.Badge", "web", "todo", true),
        ("App.Configured", "runtime", "dropped", true),
        ("App.Release", "runtime", "dropped", true),
        ("Mix.Tasks.App.Hello", "tasks", "todo", true),
    ] {
        let m = module(&l, name);
        assert_eq!(m["area"], area_id, "{name}");
        assert_eq!(m["status"], status, "{name}");
        assert_eq!(m["reachable"], reachable, "{name}");
    }
    assert_eq!(
        module(&l, "App.Worker")["evidence"],
        "crates/app-core/src/lib.rs"
    );
    assert_eq!(
        module(&l, "App.Helpers.Fmt.Options")["evidence"],
        "crates/app-core/src/fmt.rs"
    );
    assert!(module(&l, "App.Plugins.Alpha").get("evidence").is_none());

    assert_eq!(area(&l, "core")["status"], "ported");
    assert_eq!(area(&l, "core")["started"], true);
    assert_eq!(area(&l, "core")["counts"]["done_percent"], 100.0);
    assert_eq!(area(&l, "plugins")["status"], "todo");
    assert_eq!(area(&l, "plugins")["counts"]["unreachable"]["modules"], 1);
    assert_eq!(area(&l, "plan")["status"], "dropped");
    assert_eq!(area(&l, "web")["target_label"], "site / (app-site)");
    assert_eq!(area(&l, "tasks")["target_label"], "cli `sig hello`");

    let t = &l["totals"];
    let sum = |k: &str| t[k]["lines"].as_u64().unwrap();
    assert_eq!(
        sum("todo") + sum("in_progress") + sum("ported") + sum("dropped") + sum("unmapped"),
        t["lines"].as_u64().unwrap()
    );
    let done = (sum("ported") + sum("dropped")) as f64 * 100.0 / t["lines"].as_f64().unwrap();
    assert_eq!(t["done_percent"], (done * 10.0).round() / 10.0);
    assert_eq!(t["unreachable"]["modules"], 1); // Beta: mapped to a port target, yet dead

    let waves = l["waves"].as_array().unwrap();
    assert_eq!(waves.len(), 2);
    assert_eq!(waves[0]["areas"][0], "core");
    assert_eq!(
        waves[0]["counts"]["lines"].as_u64().unwrap()
            + waves[1]["counts"]["lines"].as_u64().unwrap(),
        t["lines"].as_u64().unwrap()
    );
    assert_eq!(l["roots"]["dynamic"][0]["modules"], "App.Plugins.**");
    assert_eq!(l["roots"]["reached"]["modules"], 11);
    assert_eq!(l["markers"].as_array().unwrap().len(), 2);
}

#[test]
fn the_text_report_shows_every_area_and_the_totals() {
    let fx = Fx::new();
    let o = fx.sig(&["--check"]);
    assert!(o.status.success(), "{}", stderr(&o));
    let out = String::from_utf8(o.stdout).unwrap();
    for want in [
        "wave area",
        "core",
        "ported",
        "crate app-core",
        "site / (app-site)",
        "dead-code",
        "done (ported or dropped):",
        "unreachable yet mapped to a port target: 1 modules",
    ] {
        assert!(out.contains(want), "{want} in\n{out}");
    }
}

#[test]
fn json_and_out_write_the_same_deterministic_bytes() {
    let fx = Fx::new();
    let a = fx.sig(&["--json"]).stdout;
    let b = fx.sig(&["--json"]).stdout;
    assert_eq!(a, b);
    let out = fx.root.join("site/data/port.json");
    let o = fx.sig(&["--out", out.to_str().unwrap()]);
    assert!(o.status.success(), "{}", stderr(&o));
    assert!(o.stdout.is_empty(), "--out alone prints nothing");
    assert_eq!(std::fs::read(&out).unwrap(), a);
    // --json with --out prints and writes.
    let o = fx.sig(&["--json", "--out", out.to_str().unwrap()]);
    assert_eq!(o.stdout, a);
}

#[test]
fn a_reachable_module_that_matches_no_area_fails_the_check() {
    let fx = Fx::new();
    fx.write(
        "lib/other/new.ex",
        "defmodule Other.New do\n  def x, do: 1\nend\n",
    );
    fx.write(
        "lib/app/worker.ex",
        "defmodule App.Worker do\n  def init(s), do: Other.New.x() && s\nend\n",
    );
    let o = fx.sig(&["--check", "--json"]);
    assert_eq!(o.status.code(), Some(10), "{}", stderr(&o));
    assert!(stderr(&o).contains("unmapped: Other.New (lib/other/new.ex:1)"));
    let l: Value = serde_json::from_slice(&o.stdout).unwrap();
    assert_eq!(l["check"]["ok"], false);
    assert!(module(&l, "Other.New")["area"].is_null());
    assert_eq!(l["totals"]["unmapped"]["modules"], 1);
    // Without --check the same tree reports and exits 0.
    assert!(fx.sig(&[]).status.success());
}

#[test]
fn a_dead_new_module_is_dropped_by_the_derived_rule() {
    let fx = Fx::new();
    fx.write("lib/other/unused.ex", "defmodule Other.Unused do\nend\n");
    let l = fx.ledger();
    assert_eq!(l["check"]["ok"], true);
    assert_eq!(module(&l, "Other.Unused")["area"], "dead-code");
}

#[test]
fn a_marker_in_another_crate_than_the_target_fails() {
    let fx = Fx::new();
    fx.write(
        "crates/app-web/Cargo.toml",
        "[package]\nname = \"app-web\"\n",
    );
    fx.write(
        "crates/app-web/src/lib.rs",
        "//! port: App.Worker\npub fn x() {}\n",
    );
    let o = fx.sig(&["--check"]);
    assert_eq!(o.status.code(), Some(10));
    assert!(
        stderr(&o).contains(
            "crates/app-web/src/lib.rs:1: ports App.Worker into crate app-web, \
             but area core targets crate app-core"
        ),
        "{}",
        stderr(&o)
    );
}

#[test]
fn a_marker_without_rust_code_is_not_evidence() {
    let fx = Fx::new();
    fx.write(
        "crates/app-core/src/fmt.rs",
        "//! port: App.Helpers.**\n// fn format() was never written\n",
    );
    let o = fx.sig(&["--check", "--json"]);
    assert_eq!(o.status.code(), Some(10));
    assert!(stderr(&o).contains("claims `port: App.Helpers.**` but the file holds no Rust item"));
    let l: Value = serde_json::from_slice(&o.stdout).unwrap();
    assert_eq!(module(&l, "App.Helpers.Fmt")["status"], "in-progress");
    assert_eq!(area(&l, "core")["status"], "in-progress");
}

#[test]
fn a_marker_claiming_a_dropped_module_fails() {
    let fx = Fx::new();
    fx.write(
        "crates/app-core/src/plan.rs",
        "/// port: App.Plan, App.Gone\npub struct Plan;\n",
    );
    let o = fx.sig(&["--check", "--json"]);
    assert_eq!(o.status.code(), Some(10));
    assert!(stderr(&o).contains("marks App.Plan as ported, but area plan drops it"));
    let l: Value = serde_json::from_slice(&o.stdout).unwrap();
    assert_eq!(module(&l, "App.Plan")["status"], "dropped");
    let warnings = l["check"]["warnings"].to_string();
    assert!(warnings.contains("`port: App.Gone` matches no Elixir module"));
}

#[test]
fn a_started_target_is_in_progress() {
    let fx = Fx::new();
    // The crate alone does not start a target that names a module...
    fx.write(
        "crates/app-plugins/Cargo.toml",
        "[package]\nname = \"app-plugins\"\n",
    );
    let l = fx.ledger();
    assert_eq!(area(&l, "plugins")["status"], "todo");
    // ...its module file does; and a cli target starts with its subcommand's module.
    fx.write("crates/app-plugins/src/registry/mod.rs", "pub fn r() {}\n");
    fx.write(
        "crates/sig-cli/Cargo.toml",
        "[package]\nname = \"sig-cli\"\n",
    );
    fx.write("crates/sig-cli/src/hello.rs", "pub fn hello() {}\n");
    let l = fx.ledger();
    assert_eq!(area(&l, "plugins")["status"], "in-progress");
    assert_eq!(module(&l, "App.Plugins.Alpha")["status"], "in-progress");
    assert_eq!(area(&l, "tasks")["status"], "in-progress");
    // Porting one plugin keeps the area in progress; porting both completes it.
    fx.write(
        "crates/app-plugins/src/alpha.rs",
        "//! port: App.Plugins.Alpha\npub fn run() {}\n",
    );
    let l = fx.ledger();
    assert_eq!(module(&l, "App.Plugins.Alpha")["status"], "ported");
    assert_eq!(area(&l, "plugins")["status"], "in-progress");
    fx.write(
        "crates/app-plugins/src/beta.rs",
        "//! port: App.Plugins.Beta\npub fn run() {}\n",
    );
    assert_eq!(area(&fx.ledger(), "plugins")["status"], "ported");
    // A static-site target starts with its crate.
    fx.write(
        "crates/app-site/Cargo.toml",
        "[package]\nname = \"app-site\"\n",
    );
    let l = fx.ledger();
    assert_eq!(area(&l, "web")["status"], "in-progress");
    let text = String::from_utf8(fx.sig(&[]).stdout).unwrap();
    assert!(text.contains("in-progress"), "{text}");
}

#[test]
fn no_rust_workspace_means_no_evidence() {
    let fx = Fx::new();
    std::fs::remove_dir_all(fx.root.join("crates")).unwrap();
    let l = fx.ledger();
    assert_eq!(l["markers"].as_array().unwrap().len(), 0);
    assert_eq!(module(&l, "App.Worker")["status"], "todo");
    assert_eq!(l["totals"]["ported"]["lines"], 0);
}

#[test]
fn sig_root_and_a_relative_out_path_are_honoured() {
    let fx = Fx::new();
    let o = Command::new(env!("CARGO_BIN_EXE_sig"))
        .args(["port", "status", "--out", "port.json"])
        .env("SIG_ROOT", &fx.root)
        .current_dir(&fx.root)
        .output()
        .unwrap();
    assert!(o.status.success(), "{}", stderr(&o));
    let written = std::fs::read(fx.root.join("port.json")).unwrap();
    assert_eq!(written, fx.sig(&["--json"]).stdout);
}

#[test]
fn an_area_matching_nothing_is_empty_and_warned() {
    let fx = Fx::new();
    let map = std::fs::read_to_string(fx.root.join("share/port/map.yaml")).unwrap();
    fx.write(
        "share/port/map.yaml",
        &map.replace("modules: [App.Plan]", "modules: [App.Plan, App.Gone]")
            .replace(
                "areas:\n",
                "areas:\n  - {id: gone, title: G, modules: [Gone.**], wave: 1, reason: r, \
                 target: {kind: crate, crate: g}}\n",
            ),
    );
    let l = fx.ledger();
    assert_eq!(area(&l, "gone")["status"], "empty");
    let text = String::from_utf8(fx.sig(&[]).stdout).unwrap();
    assert!(
        text.contains("warning: area gone: its globs match no module"),
        "{text}"
    );
    assert!(l["check"]["warnings"]
        .to_string()
        .contains("area gone: its globs match no module"));
    assert_eq!(l["check"]["ok"], true);
}

#[test]
fn bad_invocations_and_bad_maps_exit_2() {
    let fx = Fx::new();
    for args in [
        vec!["port"],
        vec!["port", "nope"],
        vec!["port", "status", "--bogus"],
        vec!["port", "status", "--root"],
    ] {
        let o = sig(&args);
        assert_eq!(o.status.code(), Some(2), "{args:?}");
        assert!(stderr(&o).contains("usage:"), "{args:?}: {}", stderr(&o));
    }
    let o = fx.sig(&["--map", "/nonexistent/map.yaml"]);
    assert_eq!(o.status.code(), Some(2));
    assert!(stderr(&o).contains("/nonexistent/map.yaml"));

    fx.write(
        "share/port/map.yaml",
        "schema: sig.port.map/v1\nwaves: []\nareas: [{}]\n",
    );
    let o = fx.sig(&[]);
    assert_eq!(o.status.code(), Some(2));
    assert!(stderr(&o).contains("port map:"), "{}", stderr(&o));

    let out = fx.root.join("lib/app/worker.ex/port.json");
    let o = fx.sig(&["--out", out.to_str().unwrap()]);
    assert_eq!(o.status.code(), Some(2), "a file is not a directory");
}

#[test]
fn the_repository_map_covers_every_elixir_module() {
    let o = sig(&["port", "status", "--root", REPO, "--check", "--json"]);
    assert!(
        o.status.success(),
        "share/port/map.yaml must map every module of lib/:\n{}",
        stderr(&o)
    );
    let l: Value = serde_json::from_slice(&o.stdout).unwrap();
    assert_eq!(l["check"]["ok"], true);
    assert_eq!(l["totals"]["unmapped"]["modules"], 0);
    // The derived default root is this repository.
    let d = sig(&["port", "status", "--json"]);
    assert_eq!(d.stdout, o.stdout);
}
