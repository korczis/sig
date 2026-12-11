//! `sig bb` end to end: the real binary over a WAL in a temporary `$SIG_HOME`, with the
//! repository's `share/blackboard/` policy and projections. Proves the WAL survives across
//! invocations, replays to the same board, refuses writes when tampered and is repaired to
//! its good prefix, and that the policy refuses before anything is committed.

use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::process::Command;

struct Home {
    _tmp: tempfile::TempDir,
    path: PathBuf,
}

fn home() -> Home {
    let tmp = tempfile::tempdir().unwrap();
    let path = tmp.path().join("sig-home");
    Home { _tmp: tmp, path }
}

fn sig(home: &Path, args: &[&str]) -> (i32, String) {
    let o = Command::new(env!("CARGO_BIN_EXE_sig"))
        .arg("bb")
        .args(args)
        .env("SIG_HOME", home)
        .env_remove("SIG_SHARE")
        .output()
        .unwrap();
    let err = String::from_utf8_lossy(&o.stderr);
    (
        o.status.code().unwrap_or(-1),
        format!("{}{err}", String::from_utf8_lossy(&o.stdout)),
    )
}

fn ok(home: &Path, args: &[&str]) -> Value {
    let (code, out) = sig(home, args);
    assert_eq!(code, 0, "sig bb {args:?}: {out}");
    serde_json::from_str(&out).unwrap_or_else(|e| panic!("{e}: {out}"))
}

fn wal(home: &Path) -> PathBuf {
    home.join("blackboard").join("default.wal.jsonl")
}

#[test]
fn documents_persist_in_the_wal_across_invocations() {
    let h = home();
    let task = json!({"id": "t1", "bb_id": "work", "ns": "tasks", "kind": "task",
                      "value": {"title": "Review the parser", "status": "pending"}});
    let put = ok(&h.path, &["put", &task.to_string()]);
    assert_eq!(
        (put["wal_seq"].as_u64(), put["doc"]["seq"].as_u64()),
        (Some(1), Some(1))
    );

    let claimed = ok(
        &h.path,
        &[
            "update",
            "t1",
            r#"{"value": {"status": "in_progress", "assigned_to": "agent:w1"}}"#,
            "--as",
            "agent:w1",
            "--rev",
            "0",
        ],
    );
    assert_eq!(claimed["doc"]["meta"]["rev"], 1);
    assert_eq!(claimed["doc"]["value"]["title"], "Review the parser");

    let (code, out) = sig(&h.path, &["update", "t1", r#"{"value": {}}"#, "--rev", "0"]);
    assert_eq!(code, 10, "{out}");
    assert!(out.contains("\"conflict\""));

    ok(
        &h.path,
        &[
            "put",
            r#"{"id": "n1", "bb_id": "work", "ns": "notes", "value": {"text": "parser notes"}}"#,
        ],
    );
    let got = ok(&h.path, &["get", "t1"]);
    assert_eq!(got["doc"]["value"]["status"], "in_progress");

    let listed = ok(&h.path, &["list", "--filters", r#"[{"kind": "task"}]"#]);
    assert_eq!(listed["pagination"]["total_count"], 1);
    let found = ok(&h.path, &["search", "parser"]);
    assert_eq!(found["items"].as_array().unwrap().len(), 2);

    ok(&h.path, &["delete", "n1"]);
    let (code, _) = sig(&h.path, &["get", "n1"]);
    assert_eq!(code, 10);

    let text = std::fs::read_to_string(wal(&h.path)).unwrap();
    assert_eq!(text.lines().count(), 4, "put, update, put, delete");
    assert!(
        !h.path.join("blackboard").join("default.wal.lock").exists(),
        "the lock is released"
    );

    let replay = ok(&h.path, &["replay"]);
    assert_eq!(
        (replay["replay"]["count"].as_u64(), replay["docs"].as_u64()),
        (Some(4), Some(1))
    );
    let verify = ok(&h.path, &["verify"]);
    assert_eq!(
        (verify["outcome"].as_str(), verify["last_seq"].as_u64()),
        (Some("ok"), Some(4))
    );
}

#[test]
fn the_shipped_policy_refuses_before_the_wal() {
    let h = home();
    let (code, out) = sig(
        &h.path,
        &["put", r#"{"ns": "talk", "value": 1}"#, "--as", "agent:w1"],
    );
    assert_eq!(code, 10, "{out}");
    assert!(out.contains("\"forbidden\"") && out.contains("\"default\""));
    assert!(!wal(&h.path).exists(), "nothing committed");
    ok(
        &h.path,
        &[
            "put",
            r#"{"ns": "agent:w1", "value": {"status": "idle"}}"#,
            "--as",
            "agent:w1",
        ],
    );
    assert_eq!(
        std::fs::read_to_string(wal(&h.path))
            .unwrap()
            .lines()
            .count(),
        1
    );

    std::fs::write(
        h.path.join("blackboard").join("policy.yaml"),
        "default: allow\nrules: []\n",
    )
    .unwrap();
    ok(
        &h.path,
        &["put", r#"{"ns": "talk", "value": 1}"#, "--as", "agent:w1"],
    );
}

#[test]
fn a_tampered_wal_refuses_writes_until_repaired() {
    let h = home();
    for i in 0..3 {
        ok(
            &h.path,
            &[
                "put",
                &json!({"id": format!("d{i}"), "value": {"i": i}}).to_string(),
            ],
        );
    }
    let text = std::fs::read_to_string(wal(&h.path)).unwrap();
    std::fs::write(wal(&h.path), text.replacen("\"i\":1", "\"i\":9", 1)).unwrap();

    let (code, out) = sig(&h.path, &["verify"]);
    assert_eq!(code, 10, "{out}");
    assert!(out.contains("checksum_mismatch"));
    let (code, out) = sig(&h.path, &["put", r#"{"value": 1}"#]);
    assert_eq!(code, 10);
    assert!(out.contains("wal_corrupt"));
    assert_eq!(
        ok(&h.path, &["get", "d0"])["doc"]["value"]["i"],
        0,
        "reads use the good prefix"
    );

    let repaired = ok(&h.path, &["repair"]);
    assert_eq!(
        (repaired["repaired"].as_bool(), repaired["kept"].as_u64()),
        (Some(true), Some(1))
    );
    assert!(Path::new(repaired["set_aside"].as_str().unwrap()).exists());
    assert_eq!(ok(&h.path, &["verify"])["outcome"], "ok");
    assert_eq!(ok(&h.path, &["put", r#"{"value": 1}"#])["wal_seq"], 2);
}

#[test]
fn tail_prints_wal_records_and_project_applies_the_shipped_projections() {
    let h = home();
    ok(
        &h.path,
        &[
            "put",
            r#"{"id": "t1", "kind": "task", "value": {"title": "Ship", "status": "pending"}}"#,
        ],
    );
    ok(&h.path, &["put", r#"{"id": "t2", "value": "x"}"#]);
    let (code, out) = sig(&h.path, &["tail", "-n", "1"]);
    assert_eq!(code, 0);
    let lines: Vec<Value> = out
        .lines()
        .map(|l| serde_json::from_str(l).unwrap())
        .collect();
    assert_eq!(lines.len(), 1);
    assert_eq!(
        (
            lines[0]["seq"].as_u64(),
            lines[0]["event"]["doc"]["id"].as_str()
        ),
        (Some(2), Some("t2"))
    );

    let p = ok(&h.path, &["project", "t1"]);
    assert_eq!(p["rows"][0]["projection"], "task-board");
    assert_eq!(p["rows"][0]["row"]["title"], "Ship");
    assert_eq!(p["kuzu"][1][2], "t1");
    assert_eq!(
        p["rhai"],
        json!({"id": "t1", "open": true, "claimed": false, "edits": 0, "age_ms": 0})
    );
    assert_eq!(
        ok(&h.path, &["project", "t2"])["rhai"],
        Value::Null,
        "the script skips non-tasks"
    );
    let stats = ok(&h.path, &["stats", "--board", "default"]);
    assert_eq!(
        (stats["docs"].as_u64(), stats["wal"]["last_seq"].as_u64()),
        (Some(2), Some(2))
    );
    // per ns:topic, as Blackboard.ApiService's statistics: both documents on the default topic
    let topics = stats["topics"].as_object().unwrap();
    assert_eq!(topics.len(), 1, "{stats}");
    let (key, t) = topics.iter().next().unwrap();
    assert!(key.ends_with(":bb~default~board"), "{key}");
    assert_eq!(
        (t["count"].as_u64(), t["last_seq"].as_u64()),
        (Some(2), Some(2))
    );
    let bytes = stats["memory_bytes"].as_f64().unwrap();
    assert_eq!(
        stats["avg_doc_bytes"].as_f64().unwrap(),
        (bytes / 2.0 * 100.0).round() / 100.0
    );
    let (code, _) = sig(&h.path, &["stats", "--board", "../escape"]);
    assert_eq!(code, 2, "a board name cannot leave $SIG_HOME/blackboard");
}
