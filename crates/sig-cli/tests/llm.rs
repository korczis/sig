//! `sig llm` end to end: the real binary in a temporary `$SIG_HOME`, never touching a
//! network. The test backend answers in-core; the Anthropic backend answers from recorded
//! replies (`SIG_LLM_REPLAY`), with a fake key of the right shape in the environment. Proves
//! the request the binary sends, that the key is in no output, file or recorded request,
//! that a missing key is refused before anything is sent, that breakers persist across
//! invocations, and that the interaction log lands on the Blackboard.

use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::process::Command;

const FAKE_KEY: &str = "sk-ant-api03-e2e-fake-0123456789";

struct Home {
    _tmp: tempfile::TempDir,
    path: PathBuf,
}

fn home() -> Home {
    let tmp = tempfile::tempdir().unwrap();
    let path = tmp.path().join("sig-home");
    Home { _tmp: tmp, path }
}

fn sig(home: &Path, env: &[(&str, &str)], args: &[&str]) -> (i32, String) {
    let mut c = Command::new(env!("CARGO_BIN_EXE_sig"));
    c.arg("llm")
        .args(args)
        .env("SIG_HOME", home)
        .env_remove("SIG_SHARE")
        .env_remove("ANTHROPIC_API_KEY")
        .env_remove("OPENAI_API_KEY")
        .env_remove("SIG_LLM_REPLAY");
    for (k, v) in env {
        c.env(k, v);
    }
    let o = c.output().unwrap();
    let err = String::from_utf8_lossy(&o.stderr);
    (
        o.status.code().unwrap_or(-1),
        format!("{}{err}", String::from_utf8_lossy(&o.stdout)),
    )
}

fn json_of(out: &str) -> Value {
    serde_json::from_str(out).unwrap_or_else(|e| panic!("{e}: {out}"))
}

fn replay(dir: &Path, replies: &[Value]) -> PathBuf {
    let p = dir.join("replies.jsonl");
    std::fs::create_dir_all(dir).unwrap();
    let text: String = replies.iter().map(|r| format!("{r}\n")).collect();
    std::fs::write(&p, text).unwrap();
    p
}

fn files_under(dir: &Path) -> Vec<PathBuf> {
    let mut out = vec![];
    if let Ok(rd) = std::fs::read_dir(dir) {
        for e in rd.flatten() {
            let p = e.path();
            if p.is_dir() {
                out.extend(files_under(&p));
            } else {
                out.push(p);
            }
        }
    }
    out
}

#[test]
fn the_test_backend_answers_in_core() {
    let h = home();
    let (code, out) = sig(&h.path, &[], &["complete", "Who are you?", "--text"]);
    assert_eq!(code, 0, "{out}");
    assert!(out.starts_with("I am a test LLM backend"), "{out}");
    let (code, out) = sig(&h.path, &[], &["test"]);
    assert_eq!(code, 0, "{out}");
    let v = json_of(&out);
    assert_eq!(
        (v["passed"].clone(), v["failed"].clone()),
        (json!(4), json!(0))
    );
}

#[test]
fn anthropic_sends_the_messages_request_and_never_shows_the_key() {
    let h = home();
    let rep = replay(
        &h.path.join("rec"),
        &[
            json!({"status": 200, "body": {"id": "msg_1", "model": "claude-opus-5-5",
            "content": [{"type": "text", "text": "Paris."}], "stop_reason": "end_turn",
            "usage": {"input_tokens": 10, "output_tokens": 3}}}),
        ],
    );
    let env = [
        ("ANTHROPIC_API_KEY", FAKE_KEY),
        ("SIG_LLM_REPLAY", rep.to_str().unwrap()),
    ];
    let (code, out) = sig(
        &h.path,
        &env,
        &[
            "complete",
            "--backend",
            "anthropic",
            "--system",
            "Be terse.",
            "Capital of France?",
        ],
    );
    assert_eq!(code, 0, "{out}");
    let v = json_of(&out);
    assert_eq!(v["response"]["content"], "Paris.");
    assert_eq!(
        v["response"]["metadata"]["estimated_cost_usd"],
        json!((10.0 * 4.0 + 3.0 * 20.0) / 1e6)
    );
    let sent = std::fs::read_to_string(format!("{}.sent.jsonl", rep.display())).unwrap();
    let req: Value = serde_json::from_str(sent.lines().next().unwrap()).unwrap();
    assert_eq!(req["url"], "https://api.anthropic.com/v1/messages");
    assert_eq!(req["body"]["system"], "Be terse.");
    assert_eq!(req["body"]["model"], "claude-opus-5-5");
    assert!(req["body"].get("temperature").is_none());
    assert!(req["headers"]
        .as_array()
        .unwrap()
        .iter()
        .any(|h| h["value"]["secret"]["env"] == "ANTHROPIC_API_KEY"));
    // The key is in no output and no file the run left behind.
    assert!(!out.contains(FAKE_KEY));
    for f in files_under(&h.path) {
        let text = std::fs::read_to_string(&f).unwrap_or_default();
        assert!(!text.contains(FAKE_KEY), "{} holds the key", f.display());
    }
}

#[test]
fn a_missing_key_is_refused_before_anything_is_sent() {
    let h = home();
    let rep = replay(&h.path.join("rec"), &[json!({"status": 200, "body": {}})]);
    let env = [("SIG_LLM_REPLAY", rep.to_str().unwrap())];
    let (code, out) = sig(&h.path, &env, &["complete", "--backend", "anthropic", "hi"]);
    assert_eq!(code, 10, "{out}");
    let v = json_of(&out);
    assert_eq!(v["error"]["code"], "missing_api_key");
    assert_eq!(v["classified"]["code"], "unavailable");
    assert!(!Path::new(&format!("{}.sent.jsonl", rep.display())).exists());
}

#[test]
fn provider_errors_are_classified_and_open_the_persisted_breaker() {
    let h = home();
    let busy = json!({"status": 529, "body": {"type": "error", "error": {"type": "overloaded_error", "message": "busy"}}});
    let rep = replay(&h.path.join("rec"), &vec![busy; 5]);
    let env = [
        ("ANTHROPIC_API_KEY", FAKE_KEY),
        ("SIG_LLM_REPLAY", rep.to_str().unwrap()),
    ];
    for _ in 0..5 {
        let (code, out) = sig(
            &h.path,
            &env,
            &["complete", "--backend", "anthropic", "--no-retry", "hi"],
        );
        assert_eq!(code, 10, "{out}");
        assert_eq!(json_of(&out)["error"]["code"], "service_unavailable");
    }
    // a new process reads the open breaker and refuses without a request
    let (code, out) = sig(
        &h.path,
        &env,
        &["complete", "--backend", "anthropic", "--no-retry", "hi"],
    );
    assert_eq!(code, 10);
    assert_eq!(json_of(&out)["error"]["code"], "circuit_breaker_open");
    let (_, out) = sig(&h.path, &[], &["breakers"]);
    assert_eq!(json_of(&out)["breakers"][0]["state"], "open");
    let (_, out) = sig(
        &h.path,
        &[],
        &["breakers", "--reset", "llm_circuit_breaker_anthropic"],
    );
    assert_eq!(json_of(&out)["breakers"][0]["state"], "closed");
}

#[test]
fn the_interaction_log_lands_on_the_blackboard() {
    let h = home();
    let (code, out) = sig(&h.path, &[], &["complete", "hello", "--log"]);
    assert_eq!(code, 0, "{out}");
    assert_eq!(json_of(&out)["logged"], true);
    let wal = std::fs::read_to_string(h.path.join("blackboard/default.wal.jsonl")).unwrap();
    assert!(
        wal.contains("llm_interaction") && wal.contains("Hi there!"),
        "{wal}"
    );
}

#[test]
fn backends_models_health_and_build_answer_without_a_network() {
    let h = home();
    let (_, out) = sig(&h.path, &[], &["backends"]);
    let v = json_of(&out);
    let names: Vec<&str> = v["backends"]
        .as_array()
        .unwrap()
        .iter()
        .map(|b| b["name"].as_str().unwrap())
        .collect();
    assert_eq!(
        names,
        ["anthropic", "lm_studio", "ollama", "openai", "test"]
    );
    let (_, out) = sig(&h.path, &[], &["models"]);
    assert_eq!(json_of(&out)["models"].as_array().unwrap().len(), 2);
    let (code, out) = sig(&h.path, &[], &["health", "--backend", "test"]);
    assert_eq!(code, 0, "{out}");
    let (code, out) = sig(&h.path, &[], &["build", "prismatic-sig", "--dry-run"]);
    assert_eq!(code, 0, "{out}");
    assert_eq!(
        json_of(&out)["would_run"],
        "ollama create prismatic-sig -f Modelfile"
    );
    let (code, out) = sig(&h.path, &[], &["benchmark", "-n", "3"]);
    assert_eq!(code, 0, "{out}");
    assert_eq!(json_of(&out)["requests"], 3);
}
