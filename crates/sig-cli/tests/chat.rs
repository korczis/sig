//! `sig chat` end to end: the real binary in a temporary `$SIG_HOME`, never touching a
//! network. The test backend answers in-core; Anthropic and the local backends answer from
//! recorded replies (`SIG_LLM_REPLAY`), Anthropic with a fake key of the right shape. Proves
//! the channels and their IRC commands, the LLM channels, direct messages with users and
//! assistants, the management overview, a `repl` session's presence, that a request is
//! refused before anything is sent when it may not leave the machine, and that the key is
//! in no output or file.

use serde_json::{json, Value};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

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

fn command(home: &Path, env: &[(&str, &str)], args: &[&str]) -> Command {
    let mut c = Command::new(env!("CARGO_BIN_EXE_sig"));
    c.arg("chat")
        .args(args)
        .env("SIG_HOME", home)
        .env_remove("SIG_SHARE")
        .env_remove("ANTHROPIC_API_KEY")
        .env_remove("OPENAI_API_KEY")
        .env_remove("SIG_LLM_REPLAY");
    for (k, v) in env {
        c.env(k, v);
    }
    c
}

fn sig(home: &Path, env: &[(&str, &str)], args: &[&str]) -> (i32, String) {
    let o = command(home, env, args).output().unwrap();
    (
        o.status.code().unwrap_or(-1),
        format!(
            "{}{}",
            String::from_utf8_lossy(&o.stdout),
            String::from_utf8_lossy(&o.stderr)
        ),
    )
}

fn ok(home: &Path, env: &[(&str, &str)], args: &[&str]) -> Value {
    let (code, out) = sig(home, env, args);
    assert_eq!(code, 0, "sig chat {args:?}: {out}");
    serde_json::from_str(&out).unwrap_or_else(|e| panic!("{e}: {out}"))
}

fn replay(dir: &Path, replies: &[Value]) -> PathBuf {
    std::fs::create_dir_all(dir).unwrap();
    let p = dir.join("replies.jsonl");
    let text: String = replies.iter().map(|r| format!("{r}\n")).collect();
    std::fs::write(&p, text).unwrap();
    p
}

fn sent(rep: &Path) -> Vec<Value> {
    std::fs::read_to_string(format!("{}.sent.jsonl", rep.display()))
        .unwrap_or_default()
        .lines()
        .map(|l| serde_json::from_str(l).unwrap())
        .collect()
}

fn anthropic_reply(text: &str) -> Value {
    json!({"status": 200, "body": {"id": "msg_1", "model": "claude-sonnet-5-5",
        "content": [{"type": "text", "text": text}], "stop_reason": "end_turn",
        "usage": {"input_tokens": 12, "output_tokens": 4}}})
}

fn files_under(dir: &Path) -> Vec<PathBuf> {
    let mut out = vec![];
    for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let p = e.path();
        if p.is_dir() {
            out.extend(files_under(&p));
        } else {
            out.push(p);
        }
    }
    out
}

fn contents(v: &Value) -> Vec<String> {
    v["messages"]
        .as_array()
        .unwrap()
        .iter()
        .map(|m| m["content"].as_str().unwrap().to_string())
        .collect()
}

#[test]
fn channels_messages_and_history() {
    let h = home();
    let v = ok(&h.path, &[], &["channels"]);
    assert_eq!(v["default"], "#general");
    let channels = v["channels"].as_array().unwrap();
    assert!(channels.contains(&json!("#claude")) && channels.contains(&json!("#general")));
    assert_eq!(v["llm_channels"]["#claude"], "anthropic");

    let v = ok(
        &h.path,
        &[],
        &["send", "General", "hello all", "--as", "alice"],
    );
    assert_eq!(v["channel"], "#general");
    assert_eq!(v["nick"], "alice");
    assert_eq!(v["posted"][0]["type"], "message");
    ok(&h.path, &[], &["send", "#general", "ping @bob"]);
    ok(&h.path, &[], &["send", "general", "   "]);
    let v = ok(&h.path, &[], &["history"]);
    assert_eq!(contents(&v), ["hello all", "ping @bob"]);
    assert_eq!(v["messages"][1]["sender"], "owner");
    assert_eq!(v["messages"][1]["type"], "mention");
    let v = ok(&h.path, &[], &["history", "GENERAL", "--limit", "1"]);
    assert_eq!(contents(&v), ["ping @bob"]);
    // a channel that does not exist opens empty and is not created
    let v = ok(&h.path, &[], &["history", "nowhere"]);
    assert_eq!(
        (v["channel"].clone(), contents(&v).len()),
        (json!("#nowhere"), 0)
    );
    let v = ok(&h.path, &[], &["channels"]);
    assert!(!v["channels"]
        .as_array()
        .unwrap()
        .contains(&json!("#nowhere")));
}

#[test]
fn irc_commands_answer_as_the_live_view_did() {
    let h = home();
    let send = |text: &str, nick: &str| ok(&h.path, &[], &["send", "general", text, "--as", nick]);
    let flash = |v: &Value| v["flash"]["text"].as_str().unwrap_or_default().to_string();

    let v = send("/help", "alice");
    assert_eq!(v["command"], "help");
    assert_eq!(v["help"].as_array().unwrap().len(), 7);
    assert_eq!(v["help"][0]["usage"], "/help");

    let v = send("/join Research-1", "alice");
    assert_eq!(
        (v["channel"].clone(), flash(&v)),
        (json!("#research-1"), "Joined #research-1".into())
    );
    let v = send("/JOIN research-1", "bob");
    assert_eq!(
        v["channel"], "#research-1",
        "joining again finds the channel"
    );
    let v = send("/join bad!name", "alice");
    assert!(
        flash(&v).starts_with("Invalid channel name: bad!name"),
        "{v}"
    );
    assert_eq!(v["flash"]["kind"], "error");
    let v = send("/join", "alice");
    assert_eq!(flash(&v), "Usage: /join <channel>");
    let v = send("/join a b", "alice");
    assert_eq!(flash(&v), "Usage: /join <channel>");
    let long = format!("/join {}", "x".repeat(51));
    assert!(flash(&send(&long, "alice")).starts_with("Invalid channel name"));

    let v = send("/me waves hello", "alice");
    assert_eq!(v["posted"][0]["type"], "action");
    assert_eq!(v["posted"][0]["content"], "waves hello");
    assert_eq!(flash(&send("/me", "alice")), "Usage: /me <action>");

    assert_eq!(
        flash(&send("/agents", "alice")),
        "No agents currently online."
    );
    let v = send("/nick bob extra", "alice");
    assert_eq!(
        (v["nick"].clone(), flash(&v)),
        (json!("bob"), "Nickname changed to bob".into())
    );
    assert_eq!(flash(&send("/agents", "alice")), "Online Agents: bob");
    let v = send("/nick bob", "carol");
    assert_eq!(flash(&v), "Nickname bob is already in use");
    assert_eq!(v["nick"], "carol");
    assert_eq!(flash(&send("/nick bob", "bob")), "Nickname changed to bob");
    assert_eq!(
        flash(&send("/nick", "alice")),
        "Usage: /nick <new_nickname>"
    );

    let v = send("/clear", "alice");
    assert_eq!(
        (v["cleared"].clone(), flash(&v)),
        (json!(true), "Chat history cleared locally".into())
    );
    let v = send("/channels", "alice");
    assert!(
        flash(&v).starts_with("Available Channels: #agents, "),
        "{v}"
    );
    assert!(flash(&v).contains("#research-1"));
    let v = send("/bogus", "alice");
    assert_eq!(
        flash(&v),
        "Unknown command: /bogus. Type /help for available commands."
    );
    assert_eq!(
        flash(&send("/", "alice")),
        "Unknown command: /. Type /help for available commands."
    );

    let v = ok(&h.path, &[], &["history", "general"]);
    let kinds: Vec<&str> = v["messages"]
        .as_array()
        .unwrap()
        .iter()
        .map(|m| m["type"].as_str().unwrap())
        .collect();
    assert_eq!(kinds, ["action", "system", "system"], "{v}");
    assert_eq!(v["messages"][1]["content"], "alice is now known as bob");

    let v = ok(&h.path, &[], &["agents"]);
    assert_eq!(v["online"], json!(["bob"]));
}

#[test]
fn an_llm_channel_answers_and_a_missing_key_sends_nothing() {
    let h = home();
    let rep = replay(
        &h.path.join("rec"),
        &[anthropic_reply("Hello from Claude.")],
    );
    let r = rep.to_str().unwrap();
    // without the key: refused before anything is sent, nothing posted
    let v = ok(
        &h.path,
        &[("SIG_LLM_REPLAY", r)],
        &["send", "claude", "hi there", "--as", "alice"],
    );
    assert_eq!(v["flash"]["text"], "The assistant could not answer");
    assert_eq!(v["failure"]["error"]["code"], "missing_api_key");
    assert_eq!(v["failure"]["classified"]["code"], "unavailable");
    assert!(sent(&rep).is_empty());
    assert!(contents(&ok(&h.path, &[], &["history", "claude"])).is_empty());

    let env = [("ANTHROPIC_API_KEY", FAKE_KEY), ("SIG_LLM_REPLAY", r)];
    let v = ok(
        &h.path,
        &env,
        &["send", "#Claude", "hi there", "--as", "alice"],
    );
    assert_eq!(v["reply"]["content"], "Hello from Claude.");
    assert_eq!(v["reply"]["sender"], "anthropic-assistant");
    assert_eq!(v["reply"]["metadata"]["model"], "claude-opus-5-5");
    let req = &sent(&rep)[0];
    assert_eq!(req["url"], "https://api.anthropic.com/v1/messages");
    let prompt = req["body"]["messages"][0]["content"].to_string();
    assert!(
        prompt.contains("chat room: #claude") && prompt.contains("hi there"),
        "{prompt}"
    );
    let v = ok(&h.path, &[], &["history", "claude"]);
    assert_eq!(contents(&v), ["hi there", "Hello from Claude."]);

    // the key is in no output, file or recorded request
    let out = sig(&h.path, &env, &["history", "claude"]).1;
    assert!(!out.contains(FAKE_KEY));
    for f in files_under(&h.path) {
        let text = std::fs::read_to_string(&f).unwrap_or_default();
        assert!(!text.contains(FAKE_KEY), "{} holds the key", f.display());
    }
}

#[test]
fn ask_names_a_backend_in_any_channel() {
    let h = home();
    let v = ok(
        &h.path,
        &[],
        &[
            "ask",
            "general",
            "hello",
            "--backend",
            "test",
            "--as",
            "alice",
        ],
    );
    assert_eq!(
        (v["channel"].clone(), v["reply"]["content"].clone()),
        (json!("#general"), json!("Quick test response!"))
    );
    assert_eq!(v["reply"]["llm_backend"], "test");
    let (code, out) = sig(
        &h.path,
        &[],
        &["ask", "general", "hello", "--backend", "anthropic"],
    );
    assert_eq!(code, 10, "{out}");
    let v: Value = serde_json::from_str(&out).unwrap();
    assert_eq!(
        (v["outcome"].clone(), v["error"]["code"].clone()),
        (json!("failed"), json!("missing_api_key"))
    );
    let (code, out) = sig(
        &h.path,
        &[],
        &["ask", "general", "hello", "--backend", "nope"],
    );
    assert_eq!(code, 2);
    assert!(out.contains("unknown backend nope"), "{out}");
    let (code, out) = sig(&h.path, &[], &["ask", "general", "hello"]);
    assert_eq!(code, 2);
    assert!(out.contains("--backend needed"), "{out}");
    let (code, out) = sig(&h.path, &[], &["ask", "general"]);
    assert_eq!(code, 2);
    assert!(out.contains("a message needed"), "{out}");
}

#[test]
fn direct_messages_with_users_and_assistants() {
    let h = home();
    let v = ok(&h.path, &[], &["dm", "--as", "alice"]);
    assert_eq!(v["conversations"], json!([]));
    let v = ok(&h.path, &[], &["dm", "bob", "hi bob", "--as", "alice"]);
    assert_eq!(v["channel"], "dm:alice:bob");
    assert_eq!(v["posted"][0]["type"], "direct_message");
    assert_eq!(v["posted"][0]["recipient"], "bob");
    let v = ok(&h.path, &[], &["dm", "alice", "--as", "bob"]);
    assert_eq!(contents(&v), ["hi bob"]);
    assert_eq!(v["backend"], Value::Null);

    let v = ok(
        &h.path,
        &[],
        &["dm", "test-assistant", "hello", "--as", "alice"],
    );
    assert_eq!(v["reply"]["content"], "Quick test response!");
    assert_eq!(v["reply"]["type"], "direct_message_llm_response");
    assert_eq!(v["channel"], "dm:alice:test-assistant");

    let rep = replay(&h.path.join("rec"), &[anthropic_reply("Private hello.")]);
    let env = [
        ("ANTHROPIC_API_KEY", FAKE_KEY),
        ("SIG_LLM_REPLAY", rep.to_str().unwrap()),
    ];
    let v = ok(
        &h.path,
        &env,
        &["dm", "claude-assistant", "psst", "--as", "alice"],
    );
    assert_eq!(
        (v["backend"].clone(), v["reply"]["content"].clone()),
        (json!("anthropic"), json!("Private hello."))
    );
    assert_eq!(v["channel"], "dm:alice:anthropic-assistant");
    let prompt = sent(&rep)[0]["body"]["messages"][0]["content"].to_string();
    assert!(
        prompt.contains("private conversation with alice"),
        "{prompt}"
    );

    let (code, out) = sig(
        &h.path,
        &[],
        &["dm", "openai-assistant", "hi", "--as", "alice"],
    );
    assert_eq!(code, 10, "{out}");
    assert!(out.contains("missing_api_key"));
    let (code, out) = sig(&h.path, &[], &["dm", "nobody-assistant", "hi"]);
    assert_eq!(code, 2);
    assert!(out.contains("unknown assistant nobody-assistant"), "{out}");

    let v = ok(&h.path, &[], &["dm", "--as", "alice"]);
    let others: Vec<&str> = v["conversations"]
        .as_array()
        .unwrap()
        .iter()
        .map(|c| c["other_participant"].as_str().unwrap())
        .collect();
    assert_eq!(others.len(), 3, "{v}");
    assert!(others.contains(&"bob") && others.contains(&"anthropic-assistant"));
}

#[test]
fn backends_report_health_breakers_and_a_test_call() {
    let h = home();
    let rep = replay(
        &h.path.join("rec"),
        &[
            json!({"status": 200, "body": {"data": [{"id": "local-model"}]}}),
            json!({"status": 200, "body": {"choices": [{"message": {"content": "Hi."}, "finish_reason": "stop"}],
                   "model": "local-model", "usage": {"prompt_tokens": 9, "completion_tokens": 2}}}),
            json!({"error": "connection refused"}),
            json!({"error": "connection refused"}),
        ],
    );
    let v = ok(
        &h.path,
        &[("SIG_LLM_REPLAY", rep.to_str().unwrap())],
        &["backends", "--test"],
    );
    assert_eq!(v["default_backend"], "test");
    let by: std::collections::BTreeMap<String, Value> = v["backends"]
        .as_array()
        .unwrap()
        .iter()
        .map(|b| (b["name"].as_str().unwrap().to_string(), b.clone()))
        .collect();
    assert_eq!(by.len(), 5);
    assert_eq!(by["test"]["health"]["status"], "ok");
    assert_eq!(by["test"]["test"]["status"], "success");
    assert_eq!(by["test"]["circuit_breaker"], "closed");
    for keyed in ["anthropic", "openai"] {
        assert_eq!(by[keyed]["health"]["reason"], "missing_api_key", "{v}");
        assert_eq!(by[keyed]["key_present"], false);
        assert_eq!(by[keyed]["test"]["error"]["code"], "missing_api_key");
    }
    assert_eq!(by["lm_studio"]["health"]["status"], "ok", "{v}");
    assert_eq!(by["lm_studio"]["test"]["response"], "Hi.");
    assert_eq!(
        by["ollama"]["health"]["reason"], "ollama_not_accessible",
        "{v}"
    );
    assert_eq!(by["ollama"]["test"]["status"], "error");
    // only the two local backends were asked, once each for health and the test
    assert_eq!(sent(&rep).len(), 4);
    assert!(sent(&rep)
        .iter()
        .all(|r| r["url"].as_str().unwrap().starts_with("http://localhost")));

    let v = ok(
        &h.path,
        &[("ANTHROPIC_API_KEY", FAKE_KEY)],
        &["backends", "--backend", "test"],
    );
    assert_eq!(v["backends"].as_array().unwrap().len(), 1);
    assert!(v["backends"][0].get("test").is_none());
    let (code, out) = sig(&h.path, &[], &["backends", "--backend", "nope"]);
    assert_eq!(code, 10, "{out}");
    assert!(out.contains("unknown_backend"));

    // a keyless backend moved off the loopback is never asked
    std::fs::create_dir_all(h.path.join("llm")).unwrap();
    std::fs::write(
        h.path.join("llm/config.yaml"),
        "backends:\n  ollama:\n    base_url: http://192.0.2.1:11434\n",
    )
    .unwrap();
    let rep2 = replay(&h.path.join("rec2"), &[]);
    let v = ok(
        &h.path,
        &[("SIG_LLM_REPLAY", rep2.to_str().unwrap())],
        &["backends", "--backend", "ollama"],
    );
    assert_eq!(v["backends"][0]["health"]["reason"], "not_local", "{v}");
    assert!(sent(&rep2).is_empty());
}

fn repl(home: &Path, env: &[(&str, &str)], args: &[&str], input: &str) -> String {
    let mut c = command(home, env, &[&["repl"], args].concat());
    let mut child = c
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    child
        .stdin
        .take()
        .unwrap()
        .write_all(input.as_bytes())
        .unwrap();
    let o = child.wait_with_output().unwrap();
    assert!(o.status.success(), "{}", String::from_utf8_lossy(&o.stderr));
    String::from_utf8(o.stdout).unwrap()
}

#[test]
fn a_repl_session_holds_its_presence_and_prints_the_channel() {
    let h = home();
    ok(
        &h.path,
        &[],
        &["send", "general", "before the session", "--as", "alice"],
    );
    let out = repl(
        &h.path,
        &[],
        &["--as", "carol"],
        "hi\n/help\n/agents\n/join Debug\n/me waves\n/nick dave\n/clear\n\nlast words\n/join claude\nhello\n",
    );
    let lines: Vec<&str> = out.lines().collect();
    assert!(lines[0].ends_with("<alice> before the session"), "{out}");
    assert_eq!(lines[1], "-- carol in #general (/help lists the commands)");
    assert!(lines[2].ends_with("<carol> hi"), "{out}");
    assert!(
        out.contains("  /join <channel>    Join or create a channel"),
        "{out}"
    );
    assert!(out.contains("-- info: Online Agents: carol\n"), "{out}");
    assert!(out.contains("-- info: Joined #debug\n"));
    assert!(out.contains("* carol waves\n"));
    assert!(out.contains("-- info: Nickname changed to dave\n"));
    assert!(out.contains("-- carol is now known as dave\n"));
    assert!(out.contains("-- info: Chat history cleared locally\n"));
    assert!(out.contains("<dave> last words\n"));
    assert!(
        out.contains("-- error: The assistant could not answer\n-- error: missing_api_key\n"),
        "{out}"
    );
    assert!(out.ends_with("-- dave left\n"), "{out}");
    // the session's names went offline with it
    let v = ok(&h.path, &[], &["agents"]);
    assert_eq!(v["online"], json!([]));
    let statuses: Vec<&str> = v["agents"]
        .as_array()
        .unwrap()
        .iter()
        .map(|a| a["status"].as_str().unwrap())
        .collect();
    assert_eq!(statuses, ["offline", "offline"], "{v}");

    // a session opens the channel it is given, existing or not
    let out = repl(
        &h.path,
        &[],
        &["--channel", "nowhere", "--as", "erin"],
        "/join general\nhello\n",
    );
    assert!(out.starts_with("-- erin in #nowhere"), "{out}");
    assert!(out.contains("<erin> hello\n"));
}

#[test]
fn usage_errors_exit_two() {
    let h = home();
    for args in [
        &[][..],
        &["nope"],
        &["history", "--limit", "many"],
        &["send", "general", "x", "--as"],
        &["send", "general", "x", "--loud"],
        &["send", "general"],
        &["send"],
    ] {
        let (code, out) = sig(&h.path, &[], args);
        assert_eq!(code, 2, "{args:?}: {out}");
    }
    std::fs::create_dir_all(h.path.join("chat")).unwrap();
    std::fs::write(h.path.join("chat/chat.json"), "{not json").unwrap();
    let (code, out) = sig(&h.path, &[], &["channels"]);
    assert_eq!(code, 2);
    assert!(out.contains("chat.json"), "{out}");
}

#[test]
fn a_broken_llm_configuration_is_an_error_and_the_session_still_ends() {
    let h = home();
    std::fs::create_dir_all(h.path.join("llm")).unwrap();
    std::fs::write(h.path.join("llm/config.yaml"), "default_backend: [unclosed").unwrap();
    for args in [
        &["send", "claude", "hi"][..],
        &["ask", "general", "hi", "--backend", "test"],
        &["dm", "test-assistant", "hi"],
        &["backends"],
    ] {
        let (code, out) = sig(&h.path, &[], args);
        assert_eq!(code, 2, "{args:?}: {out}");
        assert!(out.contains("config.yaml"), "{out}");
    }
    let mut child = command(&h.path, &[], &["repl", "--as", "carol"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    child
        .stdin
        .take()
        .unwrap()
        .write_all(b"/join claude\nhello\n")
        .unwrap();
    let o = child.wait_with_output().unwrap();
    assert_eq!(o.status.code(), Some(2));
    assert!(String::from_utf8_lossy(&o.stdout).ends_with("-- carol left\n"));
    assert_eq!(ok(&h.path, &[], &["agents"])["online"], json!([]));
}
