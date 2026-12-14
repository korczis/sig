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
    for kind in ["slack.proposal", "receptionist.answer"] {
        std::fs::copy(
            Path::new(SHARE).join(format!("templates/{kind}.example.md")),
            dir.path().join(format!("templates/{kind}.md")),
        )
        .unwrap();
    }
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

/// Invented `.ai` layers under `root`, each a git repository: `public-site` (public by the
/// example configuration's rule), `notes` (personal, the default) and `clients/x` (client),
/// each answering about the receptionist with its own marker.
fn layers(root: &Path) {
    let gitconfig = root.join(".gitconfig-empty");
    std::fs::write(&gitconfig, "").unwrap();
    for (rel, marker) in [
        ("public-site", "publicmarker"),
        ("notes", "personalmarker"),
        ("clients/x", "clientmarker"),
    ] {
        let d = root.join(rel);
        let doc = format!(
            "---\nid: {marker}\nkind: context\ntitle: The receptionist {marker}\n\
             description: The receptionist answers visitors with {marker}.\n---\n"
        );
        std::fs::create_dir_all(d.join(".ai/repo/knowledge/curated")).unwrap();
        std::fs::write(d.join(".ai/manifest.yaml"), "schema: ai-repository/v1\n").unwrap();
        std::fs::write(d.join(".ai/repo/knowledge/curated/answer.md"), doc).unwrap();
        for args in [
            &["init", "-q"][..],
            &["add", "-A"],
            &["commit", "-q", "-m", "fixture"],
        ] {
            let o = Command::new("git")
                .args(["-c", "user.name=t", "-c", "user.email=t@example.invalid"])
                .args(args)
                .current_dir(&d)
                .env("GIT_CONFIG_GLOBAL", &gitconfig)
                .env("GIT_CONFIG_NOSYSTEM", "1")
                .output()
                .unwrap();
            assert!(o.status.success(), "{}", String::from_utf8_lossy(&o.stderr));
        }
    }
}

/// A home whose knowledge index holds the invented layers.
fn answering_home() -> (tempfile::TempDir, tempfile::TempDir) {
    let root = tempfile::tempdir().unwrap();
    layers(root.path());
    let h = home("client", Path::new(SHARE));
    let (code, out, err) = sig(
        h.path(),
        &["know", "scan", "--root", root.path().to_str().unwrap()],
    );
    assert_eq!(code, 0, "{out}{err}");
    (h, root)
}

#[test]
fn receptionist_answer_drafts_a_reply_with_its_sources_and_never_sends() {
    if let Err(why) = available() {
        eprintln!("skipped: {why}");
        return;
    }
    let (h, _root) = answering_home();
    let question = "What does the receptionist answer visitors?";
    let (code, summary, err) = sig(
        h.path(),
        &["run", "receptionist.answer", "--text", question],
    );
    assert_eq!(code, 0, "stderr: {err}\nsummary: {summary}");
    assert_eq!(summary["outcome"], "completed");
    let run = summary["run"].as_str().unwrap();
    let ev = evidence(h.path(), run);

    // AlgoGlyph ordered the steps, SIG verified the order, Majordomus governed the task.
    let call = step(&ev, "algoglyph.call")[0];
    assert_eq!(call["independent_check"], "pass");
    assert_eq!(
        call["order_names"],
        serde_json::json!([
            "majordomus.start",
            "know.ask",
            "draft.compose",
            "draft.write",
            "majordomus.finish",
            "ledger.commit"
        ])
    );
    assert_eq!(step(&ev, "majordomus.start")[0]["exit"], 0);
    assert_eq!(step(&ev, "majordomus.finish")[0]["exit"], 0);
    assert!(summary["majordomus_task"]
        .as_str()
        .unwrap()
        .starts_with("t-"));

    // Only the public layer was read for the public reply; the others are refused, by reason.
    let asked = step(&ev, "know.ask")[0];
    assert_eq!(asked["read"], serde_json::json!(["public"]));
    let refused: Vec<(&str, &str)> = asked["refused"]
        .as_array()
        .unwrap()
        .iter()
        .map(|r| (r["domain"].as_str().unwrap(), r["reason"].as_str().unwrap()))
        .collect();
    assert_eq!(
        refused,
        [
            ("client", "flow_denied: client may not flow to public"),
            ("personal", "flow_denied: personal may not flow to public"),
        ]
    );
    assert!(!serde_json::to_string(asked).unwrap().contains(question));

    // The draft cites each fact's file, is not approved, and carries nothing refused.
    let draft_path = h.path().join("ledger/outbox").join(run).join("draft.json");
    let draft: serde_json::Value =
        serde_json::from_str(&std::fs::read_to_string(&draft_path).unwrap()).unwrap();
    assert_eq!(draft["approved"], false);
    assert_eq!(draft["domain"], "public");
    assert_eq!(draft["intent"], "receptionist.answer");
    let message = draft["message"].as_str().unwrap();
    assert!(message.contains(question), "{message}");
    assert!(
        message.contains(
            "1. The receptionist answers visitors with publicmarker. \
             (public-site/.ai/repo/knowledge/curated/answer.md)"
        ),
        "{message}"
    );
    assert!(!message.contains("personalmarker") && !message.contains("clientmarker"));
    assert_eq!(
        draft["facts"][0]["source"],
        "public-site/.ai/repo/knowledge/curated/answer.md"
    );

    // The draft is committed in the ledger under the task; nothing was sent anywhere.
    let log = Command::new("git")
        .args(["log", "--format=%s", "-1"])
        .current_dir(h.path().join("ledger"))
        .output()
        .unwrap();
    assert_eq!(
        String::from_utf8_lossy(&log.stdout).trim(),
        format!("sig: receptionist.answer {run}")
    );
    assert!(step(&ev, "draft.write")[0]["approved"] == false);
}

#[test]
fn receptionist_answer_fails_rather_than_answer_from_a_refused_layer() {
    if let Err(why) = available() {
        eprintln!("skipped: {why}");
        return;
    }
    let (h, _root) = answering_home();
    // only the personal layer knows this word, and a public reply may not read it
    let (code, summary, err) = sig(
        h.path(),
        &["run", "receptionist.answer", "--text", "personalmarker"],
    );
    assert_eq!(code, 10, "stderr: {err}\nsummary: {summary}");
    let run = summary["run"].as_str().unwrap();
    let ev = evidence(h.path(), run);
    let failed = step(&ev, "rhai.know.ask")[0];
    assert!(
        failed["reason"]
            .as_str()
            .unwrap()
            .contains("no fact the audience may read answers the question (2 refused)"),
        "{failed}"
    );
    assert!(!h
        .path()
        .join("ledger/outbox")
        .join(run)
        .join("draft.json")
        .exists());
    let finish = step(&ev, "majordomus.finish");
    assert_eq!(finish[0]["args"][3], "failed");
    assert_eq!(finish[0]["exit"], 0, "{finish:?}");
}
