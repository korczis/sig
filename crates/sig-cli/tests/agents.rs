//! `sig agents` end to end: the real binary in a temporary `$SIG_HOME` with the repository's
//! Blackboard policy. Agents are registered from templates, a coordination naming them is
//! planned and written to the WAL, its tasks are claimed and completed by their agents (as
//! `agent:<id>` under the policy) across invocations, and its status is derived from them.

use serde_json::Value;
use std::path::Path;
use std::process::Command;

fn sig(home: &Path, args: &[&str]) -> (i32, Value, String) {
    let o = Command::new(env!("CARGO_BIN_EXE_sig"))
        .arg("agents")
        .args(args)
        .env("SIG_HOME", home)
        .env_remove("SIG_SHARE")
        .output()
        .unwrap();
    let out = String::from_utf8_lossy(&o.stdout).into_owned();
    let err = String::from_utf8_lossy(&o.stderr).into_owned();
    (
        o.status.code().unwrap_or(-1),
        serde_json::from_str(&out).unwrap_or(Value::Null),
        err,
    )
}

fn ok(home: &Path, args: &[&str]) -> Value {
    let (code, v, err) = sig(home, args);
    assert_eq!(code, 0, "sig agents {args:?}: {v} {err}");
    v
}

#[test]
fn a_named_pipeline_runs_through_its_agents_on_the_wal() {
    let tmp = tempfile::tempdir().unwrap();
    let h = tmp.path().join("home");
    ok(
        &h,
        &[
            "register",
            "ann",
            "--template",
            "analyst",
            "--trait",
            "leadership=0.2",
        ],
    );
    ok(
        &h,
        &[
            "register",
            "bob",
            "--template",
            "coordinator",
            "--capability",
            "negotiation",
        ],
    );
    ok(
        &h,
        &[
            "register",
            "cid",
            "--capability",
            "cooking",
            "--trait",
            "efficiency=0.9",
        ],
    );
    assert_eq!(ok(&h, &["list"])["agents"].as_array().unwrap().len(), 3);
    let task = r#"{"description": "quarterly report", "subtasks": ["collect data", "write"], "agents": ["ann", "bob"]}"#;
    let c = ok(&h, &["coordinate", task, "--strategy", "pipeline"]);
    assert_eq!(c["agents"], serde_json::json!(["ann", "bob"]));
    let id = c["coordination"].as_str().unwrap().to_string();
    let t0 = format!("{id}:stage_0");
    let t1 = format!("{id}:stage_1");
    assert_eq!(ok(&h, &["status", &id])["status"], "executing");
    // bob cannot claim ann's stage nor the stage still waiting
    let (code, v, _) = sig(&h, &["claim", &t0, "--as", "bob"]);
    assert_eq!((code, v["outcome"].as_str()), (10, Some("failed")));
    assert!(v["error"].as_str().unwrap().contains("assigned to ann"));
    let (code, _, _) = sig(&h, &["claim", &t1, "--as", "bob"]);
    assert_eq!(code, 10);
    assert_eq!(
        ok(&h, &["claim", &t0, "--as", "ann"])["status"],
        "in_progress"
    );
    assert_eq!(ok(&h, &["status", &id])["status"], "active");
    ok(
        &h,
        &["complete", &t0, "--as", "ann", "--result", r#"{"rows": 3}"#],
    );
    ok(&h, &["claim", &t1, "--as", "bob"]);
    ok(&h, &["complete", &t1, "--as", "bob", "--result", "done"]);
    let st = ok(&h, &["status", &id]);
    assert_eq!(st["status"], "completed");
    assert_eq!(st["counts"]["done"], 2);
    assert_eq!(ok(&h, &["list"])["metrics"]["coordinations_completed"], 1);
    // the tasks are Blackboard documents: the WAL verifies
    let wal = std::fs::read_to_string(h.join("blackboard/default.wal.jsonl")).unwrap();
    assert!(wal.contains("stage_1") && wal.contains("in_progress"));
}

#[test]
fn refusals_exit_ten_and_bad_input_exits_two() {
    let tmp = tempfile::tempdir().unwrap();
    let h = tmp.path().join("home");
    ok(&h, &["register", "ann", "--template", "analyst"]);
    let (code, v, _) = sig(
        &h,
        &[
            "coordinate",
            r#"{"description": "x", "agents": ["ann", "ghost"]}"#,
        ],
    );
    assert_eq!(code, 10);
    assert_eq!(
        v["error"],
        "Agents not registered with the coordination engine: ghost"
    );
    let (code, v, _) = sig(
        &h,
        &["coordinate", r#"{"type": "creative", "description": "x"}"#],
    );
    assert_eq!(code, 10);
    assert_eq!(
        v["error"],
        "No suitable agents available for task requirements"
    );
    // fail: claimed, then failed with a reason
    let c = ok(
        &h,
        &[
            "coordinate",
            r#"{"description": "x", "agents": ["ann"]}"#,
            "--strategy",
            "swarm",
            "--board",
            "work",
        ],
    );
    let t = format!("{}:swarm_task_0", c["coordination"].as_str().unwrap());
    ok(&h, &["claim", &t, "--as", "ann", "--board", "work"]);
    assert_eq!(
        ok(
            &h,
            &["fail", &t, "--as", "ann", "--reason", "no data", "--board", "work"]
        )["status"],
        "failed"
    );
    for bad in [
        vec!["register", "x", "--template", "nope"],
        vec!["register", "x", "--trait", "k=2"],
        vec!["register", "x", "--trait", "k"],
        vec!["coordinate", "{", "--strategy", "pipeline"],
        vec!["coordinate", "{}", "--strategy", "nope"],
        vec!["claim", "t"],
        vec!["nope"],
        vec!["list", "--colour"],
    ] {
        let (code, _, err) = sig(&h, &bad);
        assert_eq!(code, 2, "{bad:?}: {err}");
    }
    assert_eq!(ok(&h, &["traits", "--category", "social"])["count"], 22);
    assert!(ok(&h, &["templates"])["templates"]["analyst"].is_object());
}

#[test]
fn a_society_runs_on_the_wal_through_the_binary() {
    let tmp = tempfile::tempdir().unwrap();
    let h = tmp.path().join("home");
    // bisnode is a stub: the coordinator asks it without the network
    let s = ok(
        &h,
        &[
            "society",
            "create",
            "Acme",
            "--type",
            "threat_analysis",
            "--provider",
            "bisnode",
        ],
    );
    let id = s["society_id"].as_str().unwrap().to_string();
    let r = ok(&h, &["society", "investigate", &id]);
    assert_eq!(r["intelligence_summary"]["results_found"], 0);
    assert_eq!(r["intelligence_summary"]["search_error"], Value::Null);
    let restored = ok(&h, &["society", "restore", &id]);
    assert_eq!(restored["name"], "Threat Analysis Society");
    let (code, v, _) = sig(&h, &["society", "say", "nope", "x"]);
    assert_eq!((code, v["outcome"].as_str()), (10, Some("failed")));
    let a = ok(&h, &["osint", "agent", "intelligence_gatherer"]);
    let aid = a["agent_id"].as_str().unwrap();
    let found = ok(
        &h,
        &[
            "osint",
            "search",
            "Acme",
            "--agent",
            aid,
            "--provider",
            "bisnode",
        ],
    );
    assert_eq!(found["agent_results"][0]["role"], "intelligence_gatherer");
    let wal = std::fs::read_to_string(h.join("blackboard/default.wal.jsonl")).unwrap();
    assert!(wal.contains("irc_message:") && wal.contains("osint_agent:"));
}
