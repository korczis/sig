//! `sig api build` end to end: the static JSON API written for the Pages site, its revision
//! from the flag, `GITHUB_SHA` or git, and its usage errors.

use serde_json::Value;
use std::path::Path;
use std::process::Command;

fn root() -> &'static Path {
    Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../.."))
}

fn sig(args: &[&str], env: &[(&str, &str)]) -> (i32, String) {
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_sig"));
    cmd.args(args)
        .env_remove("GITHUB_SHA")
        .env_remove("SIG_SHARE");
    for (k, v) in env {
        cmd.env(k, v);
    }
    let o = cmd.output().unwrap();
    (
        o.status.code().unwrap_or(-1),
        format!(
            "{}{}",
            String::from_utf8_lossy(&o.stdout),
            String::from_utf8_lossy(&o.stderr)
        ),
    )
}

fn read(dir: &Path, rel: &str) -> Value {
    serde_json::from_str(&std::fs::read_to_string(dir.join(rel)).unwrap()).unwrap()
}

#[test]
fn builds_the_api_with_the_named_revision() {
    let tmp = tempfile::tempdir().unwrap();
    let out = tmp.path().join("site");
    let rev = "0123456789abcdef0123456789abcdef01234567";
    let root = root().to_str().unwrap();
    let (code, text) = sig(
        &[
            "api",
            "build",
            "--out",
            out.to_str().unwrap(),
            "--base",
            "/x",
            "--revision",
            rev,
            "--root",
            root,
        ],
        &[],
    );
    assert_eq!(code, 0, "{text}");
    assert!(text.contains(&format!("(revision {rev})")), "{text}");
    assert_eq!(read(&out, "api/health.json")["commit"], rev);
    let doc = read(&out, "api/openapi.json");
    assert_eq!(doc["servers"][0]["url"], "/x/");
    assert_eq!(doc["x-revision"], rev);
    let ledger = read(&out, "api/port.json");
    assert_eq!(ledger["schema"], "sig.port.ledger/v1");
    assert!(ledger["areas"]
        .as_array()
        .unwrap()
        .iter()
        .any(|a| a["id"] == "api-live"));
    let list = read(&out, "api/osint/providers.json");
    let n = list["providers"].as_array().unwrap().len();
    assert_eq!(list["total_count"], n);
    assert_eq!(
        std::fs::read_dir(out.join("api/osint/providers"))
            .unwrap()
            .count(),
        n
    );
    assert_eq!(read(&out, "api/osint/providers/ares.json")["id"], "ares");
}

#[test]
fn the_revision_comes_from_github_sha_else_git() {
    let tmp = tempfile::tempdir().unwrap();
    let a = tmp.path().join("a");
    let (code, text) = sig(
        &["api", "build", "--out", a.to_str().unwrap()],
        &[("GITHUB_SHA", "feedface")],
    );
    assert_eq!(code, 0, "{text}");
    assert_eq!(read(&a, "api/health.json")["commit"], "feedface");

    let b = tmp.path().join("b");
    let (code, text) = sig(&["api", "build", "--out", b.to_str().unwrap()], &[]);
    assert_eq!(code, 0, "{text}");
    let head = Command::new("git")
        .args(["rev-parse", "HEAD"])
        .current_dir(root())
        .output()
        .unwrap();
    let head = String::from_utf8_lossy(&head.stdout).trim().to_string();
    assert_eq!(read(&b, "api/health.json")["commit"], head.as_str());
}

#[test]
fn usage_errors_exit_2() {
    for args in [
        &["api"][..],
        &["api", "nope"],
        &["api", "build", "--nope"],
        &["api", "build", "--out"],
    ] {
        let (code, text) = sig(args, &[]);
        assert_eq!(code, 2, "{args:?}: {text}");
        assert!(
            text.contains("usage") || text.contains("needs a value"),
            "{text}"
        );
    }
    let tmp = tempfile::tempdir().unwrap();
    let (code, text) = sig(
        &[
            "api",
            "build",
            "--out",
            tmp.path().join("o").to_str().unwrap(),
        ],
        &[("SIG_SHARE", tmp.path().to_str().unwrap())],
    );
    assert_eq!(code, 2, "{text}");
    assert!(text.contains("osint/providers"), "{text}");
}
