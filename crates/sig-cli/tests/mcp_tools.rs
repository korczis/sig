//! `sig mcp`'s LLM, chat, agent and prompt tools end to end: the real binary over stdio in a
//! temporary `$SIG_HOME`, every tool on its happy path and on a refusal, every successful
//! answer checked against the output schema `tools/list` announced. No network: the test
//! backend answers in-core, Anthropic and the local backends from recorded replies
//! (`SIG_LLM_REPLAY`), Anthropic with a fake key, and a request that may not leave the
//! machine is refused before anything is sent.

use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

const FAKE_KEY: &str = "sk-ant-api03-e2e-fake-0123456789";

struct Env {
    _tmp: tempfile::TempDir,
    home: PathBuf,
    root: PathBuf,
}

/// A home and a repository root with two prompts.
fn env() -> Env {
    let tmp = tempfile::tempdir().unwrap();
    let home = tmp.path().join("home");
    let root = tmp.path().join("root");
    for (cat, name, tags) in [
        ("agents", "scout", "osint, search"),
        ("quality", "review", "code"),
    ] {
        let dir = root.join("prompts").join(cat);
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(
            dir.join(format!("{name}.md")),
            format!("---\ndescription: The {name} prompt\ntags: {tags}\nversion: 1.0\n---\nYou are the {name}.\n"),
        )
        .unwrap();
    }
    Env {
        _tmp: tmp,
        home,
        root,
    }
}

fn session(e: &Env, vars: &[(&str, &str)], msgs: &[Value]) -> Vec<Value> {
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_sig"));
    cmd.arg("mcp")
        .env("SIG_HOME", &e.home)
        .env("SIG_ROOT", &e.root)
        .env_remove("SIG_SHARE")
        .env_remove("ANTHROPIC_API_KEY")
        .env_remove("OPENAI_API_KEY")
        .env_remove("SIG_LLM_REPLAY")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    for (k, v) in vars {
        cmd.env(k, v);
    }
    let mut child = cmd.spawn().unwrap();
    {
        let mut stdin = child.stdin.take().unwrap();
        for m in msgs {
            writeln!(stdin, "{m}").unwrap();
        }
    }
    let out = child.wait_with_output().unwrap();
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    let text = String::from_utf8(out.stdout).unwrap();
    assert!(!text.contains(FAKE_KEY), "the key is in an answer");
    text.lines()
        .map(|l| serde_json::from_str(l).unwrap())
        .collect()
}

fn call(id: u64, name: &str, arguments: Value) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "method": "tools/call",
           "params": {"name": name, "arguments": arguments}})
}

/// The output schemas, by tool name.
fn schemas(e: &Env) -> BTreeMap<String, Value> {
    let out = session(
        e,
        &[],
        &[json!({"jsonrpc": "2.0", "id": 1, "method": "tools/list"})],
    );
    out[0]["result"]["tools"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| {
            (
                t["name"].as_str().unwrap().to_string(),
                t["outputSchema"].clone(),
            )
        })
        .collect()
}

fn type_ok(t: &str, v: &Value) -> bool {
    match t {
        "object" => v.is_object(),
        "array" => v.is_array(),
        "string" => v.is_string(),
        "integer" => v.is_i64() || v.is_u64(),
        "number" => v.is_number(),
        "boolean" => v.is_boolean(),
        _ => true,
    }
}

/// The structured result of a successful call, conforming to the tool's output schema.
fn ok<'a>(schemas: &BTreeMap<String, Value>, name: &str, reply: &'a Value) -> &'a Value {
    assert_eq!(reply["result"]["isError"], false, "{reply}");
    let s = &reply["result"]["structuredContent"];
    let text: Value =
        serde_json::from_str(reply["result"]["content"][0]["text"].as_str().unwrap()).unwrap();
    assert_eq!(&text, s);
    let schema = &schemas[name];
    for r in schema["required"].as_array().unwrap() {
        assert!(
            s.get(r.as_str().unwrap()).is_some(),
            "{name}: {r} missing in {s}"
        );
    }
    for (k, p) in schema["properties"].as_object().unwrap() {
        if let (Some(v), Some(t)) = (s.get(k), p["type"].as_str()) {
            assert!(type_ok(t, v), "{name}.{k}: expected {t}, got {v}");
        }
    }
    s
}

fn refused(reply: &Value) -> Value {
    assert_eq!(reply["result"]["isError"], true, "{reply}");
    assert!(reply["result"].get("structuredContent").is_none());
    serde_json::from_str(reply["result"]["content"][0]["text"].as_str().unwrap()).unwrap()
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

#[test]
fn the_new_tools_are_listed_with_closed_input_schemas() {
    let e = env();
    let s = schemas(&e);
    for name in [
        "llm_backends",
        "llm_complete",
        "llm_health",
        "llm_cost",
        "chat_message",
        "chat_history",
        "agents_list",
        "agents_traits",
        "agents_coordinate",
        "agents_status",
        "prompts_list",
        "prompts_show",
    ] {
        assert_eq!(s[name]["type"], "object", "{name}");
    }
    let out = session(
        &e,
        &[],
        &[
            json!({"jsonrpc": "2.0", "id": 1, "method": "tools/list"}),
            json!({"jsonrpc": "2.0", "id": 2, "method": "initialize", "params": {}}),
        ],
    );
    for t in out[0]["result"]["tools"].as_array().unwrap() {
        assert_eq!(t["inputSchema"]["additionalProperties"], false, "{t}");
    }
    let instructions = out[1]["result"]["instructions"].as_str().unwrap();
    assert!(instructions.contains("(llm_*)") && instructions.contains("(chat_*)"));
}

#[test]
fn llm_tools_answer_in_core_and_send_only_with_a_key() {
    let e = env();
    let s = schemas(&e);
    let rep = replay(
        &e.home.join("rec"),
        &[
            anthropic_reply("Paris."),
            json!({"status": 529, "body": {"type": "error", "error": {"type": "overloaded_error", "message": "busy"}}}),
        ],
    );
    let r = rep.to_str().unwrap();
    // without the key nothing is sent
    let out = session(
        &e,
        &[("SIG_LLM_REPLAY", r)],
        &[
            call(1, "llm_backends", json!({})),
            call(2, "llm_complete", json!({"prompt": "hello"})),
            call(
                3,
                "llm_complete",
                json!({"prompt": [{"role": "user", "content": "Who are you?"}], "backend": "test", "max_tokens": 8}),
            ),
            call(
                4,
                "llm_complete",
                json!({"prompt": "Capital of France?", "backend": "anthropic"}),
            ),
            call(5, "llm_complete", json!({"prompt": "x", "backend": "nope"})),
            call(6, "llm_health", json!({"backend": "test"})),
            call(7, "llm_health", json!({"backend": "anthropic"})),
            call(8, "llm_health", json!({"backend": "nope"})),
            call(
                9,
                "llm_cost",
                json!({"prompt": "hello world", "backend": "anthropic", "model": "claude-opus-5-5", "max_tokens": 100}),
            ),
            call(10, "llm_cost", json!({"prompt": "x", "backend": "nope"})),
            call(11, "llm_complete", json!({"prompt": 3})),
        ],
    );
    let b = ok(&s, "llm_backends", &out[0]);
    assert_eq!(b["default_backend"], "test");
    let anthropic = b["backends"]
        .as_array()
        .unwrap()
        .iter()
        .find(|x| x["name"] == "anthropic")
        .unwrap();
    assert_eq!(
        (
            anthropic["key_env"].clone(),
            anthropic["key_present"].clone()
        ),
        (json!("ANTHROPIC_API_KEY"), json!(false))
    );
    assert_eq!(
        ok(&s, "llm_complete", &out[1])["response"]["content"],
        "Hi there!"
    );
    let c = ok(&s, "llm_complete", &out[2]);
    assert_eq!(c["response"]["metadata"]["finish_reason"], "length");
    let f = refused(&out[3]);
    assert_eq!(
        (f["error"]["code"].clone(), f["classified"]["code"].clone()),
        (json!("missing_api_key"), json!("unavailable"))
    );
    assert_eq!(refused(&out[4])["error"]["code"], "unknown_backend");
    assert_eq!(
        ok(&s, "llm_health", &out[5])["health"]["test"]["status"],
        "ok"
    );
    assert_eq!(
        ok(&s, "llm_health", &out[6])["health"]["anthropic"]["reason"],
        "missing_api_key"
    );
    assert_eq!(refused(&out[7])["error"]["code"], "unknown_backend");
    assert!(
        ok(&s, "llm_cost", &out[8])["estimate"]["estimated_cost_usd"]
            .as_f64()
            .unwrap()
            > 0.0
    );
    assert_eq!(refused(&out[9])["error"]["code"], "unknown_backend");
    assert_eq!(out[10]["error"]["code"], -32602);
    assert!(sent(&rep).is_empty(), "nothing was sent without the key");

    // with the key the request goes out, the key only in the server's environment
    let out = session(
        &e,
        &[("SIG_LLM_REPLAY", r), ("ANTHROPIC_API_KEY", FAKE_KEY)],
        &[
            call(
                1,
                "llm_complete",
                json!({"prompt": "Capital of France?", "backend": "anthropic", "system": "Be terse.", "temperature": 0.2}),
            ),
            call(
                2,
                "llm_complete",
                json!({"prompt": "again", "backend": "anthropic"}),
            ),
            call(3, "llm_backends", json!({})),
        ],
    );
    let c = ok(&s, "llm_complete", &out[0]);
    assert_eq!(c["response"]["content"], "Paris.");
    assert_eq!(c["logged"], false);
    let f = refused(&out[1]);
    assert_eq!(f["classified"]["fallback"], true, "{f}");
    let b = ok(&s, "llm_backends", &out[2]);
    assert!(b["backends"]
        .as_array()
        .unwrap()
        .iter()
        .any(|x| x["key_present"] == true));
    let reqs = sent(&rep);
    assert_eq!(reqs.len(), 2);
    assert_eq!(reqs[0]["body"]["system"], "Be terse.");
    assert!(!reqs[0].to_string().contains(FAKE_KEY));

    // the local backends are asked on the loopback only
    let rep2 = replay(
        &e.home.join("rec2"),
        &[
            json!({"status": 200, "body": {"data": [{"id": "m"}]}}),
            json!({"error": "connection refused"}),
        ],
    );
    let out = session(
        &e,
        &[("SIG_LLM_REPLAY", rep2.to_str().unwrap())],
        &[call(1, "llm_health", json!({}))],
    );
    let h = ok(&s, "llm_health", &out[0]);
    assert_eq!(h["health"]["lm_studio"]["status"], "ok", "{h}");
    assert_eq!(h["health"]["ollama"]["reason"], "ollama_not_accessible");
    assert_eq!(h["health"]["openai"]["reason"], "missing_api_key");
    assert_eq!(sent(&rep2).len(), 2);
}

#[test]
fn llm_complete_logs_to_the_blackboard_when_the_log_is_on() {
    let e = env();
    let s = schemas(&e);
    std::fs::create_dir_all(e.home.join("llm")).unwrap();
    std::fs::write(
        e.home.join("llm/config.yaml"),
        "interaction_log:\n  enabled: true\n",
    )
    .unwrap();
    let out = session(
        &e,
        &[],
        &[
            call(1, "llm_complete", json!({"prompt": "hello"})),
            call(2, "bb_list", json!({"ns": "llm"})),
        ],
    );
    assert_eq!(ok(&s, "llm_complete", &out[0])["logged"], true);
    assert_eq!(
        out[1]["result"]["structuredContent"]["items"]
            .as_array()
            .unwrap()
            .len(),
        1,
        "{}",
        out[1]
    );
}

#[test]
fn chat_message_asks_in_a_channel_and_classifies_a_failure() {
    let e = env();
    let s = schemas(&e);
    let rep = replay(
        &e.home.join("rec"),
        &[
            anthropic_reply("Hello from Claude."),
            json!({"status": 400, "body": {"type": "error", "error": {"type": "invalid_request_error", "message": "bad"}}}),
        ],
    );
    let r = rep.to_str().unwrap();
    let out = session(
        &e,
        &[("SIG_LLM_REPLAY", r)],
        &[
            call(
                1,
                "chat_message",
                json!({"channel": "general", "backend": "test", "message": "hello",
            "opts": {"model": "test-model-v2", "max_tokens": 20, "temperature": 0.1, "timeout": 5000}}),
            ),
            call(
                2,
                "chat_message",
                json!({"channel": "support", "backend": "claude", "message": "hi"}),
            ),
            call(
                3,
                "chat_message",
                json!({"channel": "bad channel!", "backend": "test", "message": "x"}),
            ),
            call(
                4,
                "chat_message",
                json!({"channel": "general", "backend": "gemini", "message": "x"}),
            ),
            call(
                5,
                "chat_message",
                json!({"channel": "x".repeat(51), "backend": "test", "message": "x"}),
            ),
            call(6, "chat_history", json!({"channel": "general"})),
            call(7, "chat_history", json!({"channel": "support", "limit": 5})),
        ],
    );
    let m = ok(&s, "chat_message", &out[0]);
    assert_eq!(
        (m["channel"].clone(), m["backend"].clone()),
        (json!("general"), json!("test"))
    );
    assert_eq!(m["content"], "Quick test response!");
    assert_eq!(m["metadata"]["model"], "test-model-v2");
    assert!(m["timestamp"].as_str().unwrap().ends_with('Z'));
    let f = refused(&out[1]);
    assert_eq!(f["error"]["code"], "unavailable");
    assert_eq!(f["error"]["http_status"], 503);
    assert_eq!(f["error"]["reason"]["code"], "missing_api_key");
    assert_eq!(f["error"]["circuit_breaker_state"], "closed");
    assert_eq!(
        f["fallback"]["content"],
        "The language model is not reachable right now. Please try again later."
    );
    assert_eq!(refused(&out[2])["error"]["code"], "invalid_request");
    assert_eq!(out[3]["error"]["code"], -32602);
    assert_eq!(refused(&out[4])["error"]["code"], "invalid_request");
    let hist = ok(&s, "chat_history", &out[5]);
    let kinds: Vec<&str> = hist["messages"]
        .as_array()
        .unwrap()
        .iter()
        .map(|m| m["type"].as_str().unwrap())
        .collect();
    assert_eq!(kinds, ["user_message", "llm_response"]);
    assert_eq!(hist["messages"][0]["sender"], "owner");
    assert_eq!(
        ok(&s, "chat_history", &out[6])["messages"],
        json!([]),
        "a refusal posts nothing"
    );
    assert!(sent(&rep).is_empty());

    let out = session(
        &e,
        &[("SIG_LLM_REPLAY", r), ("ANTHROPIC_API_KEY", FAKE_KEY)],
        &[
            call(
                1,
                "chat_message",
                json!({"channel": "support", "backend": "claude", "message": "hi"}),
            ),
            call(
                2,
                "chat_message",
                json!({"channel": "support", "backend": "claude", "message": "again"}),
            ),
            call(3, "chat_history", json!({"channel": "support"})),
        ],
    );
    assert_eq!(
        ok(&s, "chat_message", &out[0])["content"],
        "Hello from Claude."
    );
    let f = refused(&out[1]);
    assert_eq!(
        (
            f["error"]["code"].clone(),
            f["error"]["fallback_available"].clone()
        ),
        (json!("invalid_request"), json!(false))
    );
    assert_eq!(f["error"]["http_status"], 400);
    let hist = ok(&s, "chat_history", &out[2]);
    assert_eq!(
        hist["messages"].as_array().unwrap().len(),
        4,
        "the apology is posted too: {hist}"
    );
    assert_eq!(hist["messages"][3]["type"], "error");
    let prompt = sent(&rep)[1]["body"]["messages"][0]["content"].to_string();
    assert!(
        prompt.contains("Hello from Claude."),
        "the history is in the prompt: {prompt}"
    );
}

#[test]
fn agent_and_prompt_tools() {
    let e = env();
    let s = schemas(&e);
    for (id, template) in [("ann", "analyst"), ("bob", "coordinator")] {
        let o = Command::new(env!("CARGO_BIN_EXE_sig"))
            .args(["agents", "register", id, "--template", template])
            .env("SIG_HOME", &e.home)
            .env_remove("SIG_SHARE")
            .output()
            .unwrap();
        assert!(o.status.success());
    }
    let task = json!({"description": "quarterly report", "subtasks": ["collect", "write"], "agents": ["ann", "bob"]});
    let out = session(
        &e,
        &[],
        &[
            call(1, "agents_list", json!({})),
            call(2, "agents_traits", json!({"category": "social"})),
            call(
                3,
                "agents_coordinate",
                json!({"task": task, "strategy": "pipeline", "max_agents": 2}),
            ),
            call(
                4,
                "agents_coordinate",
                json!({"task": {"description": "x", "agents": ["nobody"]}}),
            ),
            call(
                5,
                "agents_coordinate",
                json!({"task": task, "strategy": "nope"}),
            ),
            call(
                6,
                "agents_coordinate",
                json!({"task": task, "board": "../etc"}),
            ),
            call(7, "prompts_list", json!({})),
            call(
                8,
                "prompts_list",
                json!({"category": "agents", "search": "SCOUT", "tags": ["osint"]}),
            ),
            call(9, "prompts_show", json!({"id": "quality/review.md"})),
            call(10, "prompts_show", json!({"id": "quality/nope"})),
            call(11, "prompts_show", json!({"id": "no-slash"})),
        ],
    );
    assert_eq!(
        ok(&s, "agents_list", &out[0])["agents"]
            .as_array()
            .unwrap()
            .len(),
        2
    );
    assert!(ok(&s, "agents_traits", &out[1]).is_object());
    let c = ok(&s, "agents_coordinate", &out[2]);
    assert_eq!(c["agents"], json!(["ann", "bob"]));
    assert_eq!(c["board"], "default");
    assert!(refused(&out[3])["error"].is_string());
    assert!(refused(&out[4])["error"]
        .as_str()
        .unwrap()
        .contains("unknown strategy nope"));
    assert!(refused(&out[5])["error"]
        .as_str()
        .unwrap()
        .contains("--board"));
    let l = ok(&s, "prompts_list", &out[6]);
    assert_eq!(l["total_count"], 2);
    let l = ok(&s, "prompts_list", &out[7]);
    assert_eq!(l["prompts"][0]["name"], "scout.md");
    assert_eq!(l["total_count"], 1);
    let p = ok(&s, "prompts_show", &out[8]);
    assert!(p["content"]
        .as_str()
        .unwrap()
        .contains("You are the review."));
    assert!(refused(&out[9])["error"]
        .as_str()
        .unwrap()
        .starts_with("no prompt quality/nope"));
    assert!(refused(&out[10])["error"]
        .as_str()
        .unwrap()
        .starts_with("usage"));

    let id = c["coordination"].as_str().unwrap();
    let out = session(
        &e,
        &[],
        &[
            call(1, "agents_status", json!({"coordination": id})),
            call(
                2,
                "agents_status",
                json!({"coordination": id, "board": "other"}),
            ),
            call(3, "agents_list", json!({})),
        ],
    );
    assert_eq!(ok(&s, "agents_status", &out[0])["status"], "executing");
    assert!(ok(&s, "agents_status", &out[1])["status"].is_string());
    assert_eq!(ok(&s, "agents_list", &out[2])["coordinations"], json!([id]));
}

#[test]
fn broken_state_is_a_refusal() {
    let e = env();
    let s = schemas(&e);
    let out = session(
        &e,
        &[],
        &[call(
            1,
            "agents_status",
            json!({"coordination": "coord_none"}),
        )],
    );
    assert!(ok(&s, "agents_status", &out[0])["status"].is_string());
    std::fs::create_dir_all(e.home.join("llm")).unwrap();
    std::fs::write(e.home.join("llm/config.yaml"), "default_backend: [unclosed").unwrap();
    std::fs::create_dir_all(e.home.join("agents")).unwrap();
    std::fs::write(e.home.join("agents/engine.json"), "{not json").unwrap();
    let out = session(
        &e,
        &[],
        &[
            call(
                1,
                "chat_message",
                json!({"channel": "general", "backend": "test", "message": "hi"}),
            ),
            call(2, "llm_backends", json!({})),
            call(3, "agents_list", json!({})),
            call(4, "agents_status", json!({"coordination": "coord_none"})),
        ],
    );
    for (i, want) in [
        (0, "config.yaml"),
        (1, "config.yaml"),
        (2, "engine.json"),
        (3, "engine.json"),
    ] {
        assert!(
            refused(&out[i])["error"].as_str().unwrap().contains(want),
            "{}",
            out[i]
        );
    }
}
