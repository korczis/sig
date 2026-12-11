//! `sig site build` end to end on a copy of this repository's inputs with stand-ins for the
//! toolchain (`sig_site::fixture`): the site is written, its `api/` is the static JSON API of
//! `sig api build` for the same tree and commit (health names the commit, every OpenAPI path
//! is a file, `api/port.json` is the ledger `sig port status --json` derives), and usage and
//! build errors exit 2 and 1.

use serde_json::Value;
use std::process::{Command, Output};

fn sig(args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_sig"))
        .args(args)
        .env("GITHUB_SHA", sig_site::fixture::REVISION)
        .env_remove("SIG_ROOT")
        .output()
        .unwrap()
}

#[test]
fn site_build_writes_the_site_with_the_ledger_of_the_same_tree() {
    let tmp = tempfile::tempdir().unwrap();
    let root = sig_site::fixture::create(tmp.path()).unwrap();
    let out = tmp.path().join("out");
    let docs = tmp.path().join("rustdoc");
    let o = sig(&[
        "site",
        "build",
        "--root",
        root.to_str().unwrap(),
        "--out",
        out.to_str().unwrap(),
        "--base",
        "/",
        "--docs",
        docs.to_str().unwrap(),
    ]);
    let stdout = String::from_utf8_lossy(&o.stdout);
    assert!(
        o.status.success(),
        "{stdout}{}",
        String::from_utf8_lossy(&o.stderr)
    );
    assert!(
        stdout.contains("(base /, revision 0123456789abcdef"),
        "{stdout}"
    );
    assert!(stdout.contains("every internal link of the site resolves"));
    assert_eq!(
        std::fs::read_to_string(out.join("revision.txt")).unwrap(),
        format!("{}\n", sig_site::fixture::REVISION)
    );

    let read = |rel: &str| -> Value {
        serde_json::from_str(&std::fs::read_to_string(out.join(rel)).unwrap()).unwrap()
    };
    assert_eq!(
        read("api/health.json"),
        serde_json::json!({"status": "ok", "service": "sig",
                           "commit": sig_site::fixture::REVISION})
    );
    let doc = read("api/openapi.json");
    assert_eq!(doc["openapi"], "3.1.0");
    assert_eq!(doc["servers"][0]["url"], "/");
    assert_eq!(doc["x-revision"], sig_site::fixture::REVISION);
    // every path of the document is a file the site serves; a templated one, for every id
    let mut served = 0;
    for (path, item) in doc["paths"].as_object().unwrap() {
        let ids: Vec<String> = match item["get"]["parameters"][0]["schema"]["enum"].as_array() {
            Some(ids) => ids
                .iter()
                .map(|i| i.as_str().unwrap().to_string())
                .collect(),
            None => vec![String::new()],
        };
        for id in ids {
            let file = path.trim_start_matches('/').replace("{id}", &id);
            assert!(out.join(&file).is_file(), "{path} -> {file}");
            served += 1;
        }
    }
    let index = read("api/index.json");
    let files = index["files"].as_array().unwrap();
    assert_eq!(
        files.len(),
        served,
        "index.json lists every file the document describes"
    );
    assert_eq!(index["revision"], sig_site::fixture::REVISION);
    assert!(
        stdout.contains(&format!("API: {served} files, 6 operations")),
        "{stdout}"
    );
    let page = std::fs::read_to_string(out.join("api/index.html")).unwrap();
    assert!(page.contains("openapi.json (6 paths)"));

    let ledger = sig(&["port", "status", "--json", "--root", root.to_str().unwrap()]);
    assert!(ledger.status.success());
    let derived: Value = serde_json::from_slice(&ledger.stdout).unwrap();
    let published: Value =
        serde_json::from_str(&std::fs::read_to_string(out.join("api/port.json")).unwrap()).unwrap();
    assert_eq!(published, derived);
    // The CLI prints the f64 with Display (76.0 as "76"); the landing's template renders the
    // JSON number as JSON does (76.0 as "76.0"). Each is checked in its own form.
    let done = &derived["totals"]["done_percent"];
    let shown = done.as_f64().unwrap().to_string();
    assert!(stdout.contains(&format!("port: {shown}% done")), "{stdout}");
    let landing = std::fs::read_to_string(out.join("index.html")).unwrap();
    assert!(landing.contains(&format!(r#"data-port-stat="done_percent">{done}<"#)));
}

#[test]
fn site_usage_and_build_errors_exit_2_and_1() {
    assert_eq!(sig(&["site"]).status.code(), Some(2));
    assert_eq!(sig(&["site", "serve"]).status.code(), Some(2));
    assert_eq!(sig(&["site", "build", "--bogus"]).status.code(), Some(2));
    assert_eq!(sig(&["site", "build", "--out"]).status.code(), Some(2));
    let tmp = tempfile::tempdir().unwrap();
    let root = sig_site::fixture::create(tmp.path()).unwrap();
    let o = sig(&[
        "site",
        "build",
        "--root",
        root.to_str().unwrap(),
        "--out",
        tmp.path().join("out").to_str().unwrap(),
        "--docs",
        tmp.path().join("nowhere").to_str().unwrap(),
    ]);
    assert_eq!(o.status.code(), Some(1));
    assert!(
        String::from_utf8_lossy(&o.stderr).contains("run `cargo doc --no-deps --workspace` first")
    );
    // the site and its API name one commit; a value that is not one builds neither
    let o = Command::new(env!("CARGO_BIN_EXE_sig"))
        .args(["site", "build", "--root", root.to_str().unwrap(), "--out"])
        .arg(tmp.path().join("out2"))
        .env("GITHUB_SHA", "main")
        .env_remove("SIG_ROOT")
        .output()
        .unwrap();
    assert_eq!(o.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&o.stderr).contains("not a commit: main"));
    assert!(!tmp.path().join("out2").exists());
}
