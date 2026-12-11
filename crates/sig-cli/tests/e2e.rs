//! End to end against the real capabilities: the `majordomus` CLI and the AlgoGlyph MCP server
//! (`node algoglyph-mcp.mjs`). No stubs. A machine without them skips with the reason printed.

use serde_json::Value;
use std::path::{Path, PathBuf};
use std::process::Command;

const SHARE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../share");

fn algoglyph_dir() -> PathBuf {
    PathBuf::from(std::env::var("HOME").unwrap()).join(".local/share/algoglyph/current")
}

fn available() -> Result<(), String> {
    let have = |c: &str| {
        Command::new(c)
            .arg("--version")
            .output()
            .is_ok_and(|o| o.status.success())
    };
    if !have("majordomus") {
        return Err("majordomus is not on PATH".into());
    }
    if !have("node") || !algoglyph_dir().join("algoglyph-mcp.mjs").exists() {
        return Err("node or the AlgoGlyph MCP install is missing".into());
    }
    Ok(())
}

/// A private home with the example configuration, `output_domain` for the Slack output and
/// `share` as the intent directory.
fn home(output_domain: &str, share: &Path) -> tempfile::TempDir {
    let dir = tempfile::tempdir().unwrap();
    let config = std::fs::read_to_string(Path::new(SHARE).join("config.example.yaml"))
        .unwrap()
        .replace(
            "domain: client\n    channel_id",
            &format!("domain: {output_domain}\n    channel_id"),
        )
        + &format!("share: \"{}\"\n", share.display());
    std::fs::write(dir.path().join("config.yaml"), config).unwrap();
    std::fs::create_dir_all(dir.path().join("templates")).unwrap();
    std::fs::copy(
        Path::new(SHARE).join("templates/slack.proposal.example.md"),
        dir.path().join("templates/slack.proposal.md"),
    )
    .unwrap();
    dir
}

fn sig(home: &Path, args: &[&str]) -> (i32, Value, String) {
    let out = Command::new(env!("CARGO_BIN_EXE_sig"))
        .args(args)
        .env("SIG_HOME", home)
        .output()
        .unwrap();
    let stdout = String::from_utf8_lossy(&out.stdout).into_owned();
    let v = serde_json::from_str(&stdout).unwrap_or(Value::Null);
    (
        out.status.code().unwrap_or(-1),
        v,
        String::from_utf8_lossy(&out.stderr).into_owned(),
    )
}

fn evidence(home: &Path, run: &str) -> Vec<Value> {
    std::fs::read_to_string(home.join("evidence").join(format!("{run}.jsonl")))
        .unwrap()
        .lines()
        .map(|l| serde_json::from_str(l).unwrap())
        .collect()
}

fn step<'a>(ev: &'a [Value], name: &str) -> Vec<&'a Value> {
    ev.iter().filter(|e| e["step"] == name).collect()
}

#[test]
fn slack_proposal_runs_through_majordomus_and_algoglyph() {
    if let Err(why) = available() {
        eprintln!("skipped: {why}");
        return;
    }
    let h = home("client", Path::new(SHARE));
    let (code, summary, err) = sig(
        h.path(),
        &["run", "slack.proposal", "--text", "draft the proposal"],
    );
    assert_eq!(code, 0, "stderr: {err}\nsummary: {summary}");
    assert_eq!(summary["outcome"], "completed");
    let run = summary["run"].as_str().unwrap();
    let ev = evidence(h.path(), run);

    // AlgoGlyph ordered the steps and SIG verified the order independently.
    let call = step(&ev, "algoglyph.call")[0];
    assert_eq!(call["tool"], "algoglyph_topological-sort");
    assert_eq!(call["independent_check"], "pass");
    assert_eq!(step(&ev, "algoglyph.install_verified")[0]["outcome"], "ok");

    // Majordomus started and finished the task, with its verification.
    assert_eq!(step(&ev, "majordomus.start")[0]["exit"], 0);
    assert_eq!(step(&ev, "majordomus.finish")[0]["exit"], 0);
    assert!(summary["majordomus_task"]
        .as_str()
        .unwrap()
        .starts_with("t-"));

    // The personal source was never read: denied before retrieval.
    let personal: Vec<_> = step(&ev, "sources.read")
        .into_iter()
        .filter(|e| e["domain"] == "personal")
        .collect();
    assert_eq!(personal[0]["outcome"], "denied");
    assert!(personal[0]["reason"]
        .as_str()
        .unwrap()
        .starts_with("read_denied"));

    // The draft exists, is not approved, and names only facts from public and client.
    let draft: Value = serde_json::from_str(
        &std::fs::read_to_string(h.path().join("ledger/outbox").join(run).join("draft.json"))
            .unwrap(),
    )
    .unwrap();
    assert_eq!(draft["approved"], false);
    assert!(draft["message"]
        .as_str()
        .unwrap()
        .contains("https://majordomus.dev/"));
    assert!(draft["facts"]
        .as_array()
        .unwrap()
        .iter()
        .all(|f| f["domain"] != "personal"));

    // An operator-side outcome is appended to the same evidence.
    let (code, _, _) = sig(
        h.path(),
        &["record", run, "slack.draft_saved", "blocked", "reason=test"],
    );
    assert_eq!(code, 0);
    assert!(!step(&evidence(h.path(), run), "slack.draft_saved").is_empty());

    // Nothing recorded carries the home path.
    let home = std::env::var("HOME").unwrap();
    assert!(
        !std::fs::read_to_string(h.path().join("evidence").join(format!("{run}.jsonl")))
            .unwrap()
            .contains(&home)
    );
}

#[test]
fn client_facts_cannot_flow_into_a_personal_output() {
    if let Err(why) = available() {
        eprintln!("skipped: {why}");
        return;
    }
    let h = home("personal", Path::new(SHARE));
    let (code, summary, err) = sig(h.path(), &["run", "slack.proposal", "--text", "leak it"]);
    assert_eq!(code, 10, "stderr: {err}");
    assert_eq!(summary["outcome"], "failed");
    let run = summary["run"].as_str().unwrap();
    let ev = evidence(h.path(), run);
    let flow = step(&ev, "policy.flow")[0];
    assert_eq!(flow["decision"]["decision"], "deny");
    assert!(flow["decision"]["reason"]
        .as_str()
        .unwrap()
        .starts_with("flow_denied"));
    assert!(!h
        .path()
        .join("ledger/outbox")
        .join(run)
        .join("draft.json")
        .exists());
    // The task Majordomus started was closed with the outcome that happened.
    let finish = step(&ev, "majordomus.finish");
    assert_eq!(finish[0]["args"][3], "failed");
    assert_eq!(
        finish[0]["exit"], 0,
        "Majordomus must accept the failed outcome: {finish:?}"
    );
}

#[test]
fn majordomus_refuses_a_draft_written_outside_the_task_scope() {
    if let Err(why) = available() {
        eprintln!("skipped: {why}");
        return;
    }
    let share = tempfile::tempdir().unwrap();
    std::fs::create_dir_all(share.path().join("intents")).unwrap();
    let manifest = std::fs::read_to_string(Path::new(SHARE).join("intents/slack.proposal.yaml"))
        .unwrap()
        .replace("scope: [\"outbox/{run}\"]", "scope: [\"notes-only\"]");
    std::fs::write(share.path().join("intents/slack.proposal.yaml"), manifest).unwrap();
    std::fs::copy(
        Path::new(SHARE).join("intents/slack.proposal.rhai"),
        share.path().join("intents/slack.proposal.rhai"),
    )
    .unwrap();
    let h = home("client", share.path());
    let (code, summary, err) = sig(
        h.path(),
        &["run", "slack.proposal", "--text", "out of scope"],
    );
    assert_eq!(code, 10, "stderr: {err}\nsummary: {summary}");
    let ev = evidence(h.path(), summary["run"].as_str().unwrap());
    let finish = step(&ev, "majordomus.finish");
    assert_eq!(finish[0]["outcome"], "refused", "{finish:?}");
    assert_ne!(finish[0]["exit"], 0);
}
