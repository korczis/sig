//! `sig mcp` end to end: the real binary over stdio, one JSON-RPC message per line, in a
//! temporary `$SIG_HOME`. Every tool is called on its happy path and on an error path; the
//! protocol's own errors (malformed JSON, an invalid request, an unknown method or tool,
//! arguments that fail the input schema) are answered as JSON-RPC errors. No network.

use serde_json::{json, Value};
use std::io::Write;
use std::path::Path;
use std::process::{Command, Stdio};

fn session_with(home: &Path, env: &[(&str, &Path)], args: &[&str], lines: &[String]) -> Vec<Value> {
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_sig"));
    cmd.arg("mcp")
        .args(args)
        .env("SIG_HOME", home)
        .env_remove("SIG_SHARE")
        .env_remove("SIG_ROOT")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    for (k, v) in env {
        cmd.env(k, v);
    }
    let mut child = cmd.spawn().unwrap();
    {
        let mut stdin = child.stdin.take().unwrap();
        for l in lines {
            writeln!(stdin, "{l}").unwrap();
        }
    }
    let out = child.wait_with_output().unwrap();
    assert!(
        out.status.success(),
        "sig mcp exited {:?}: {}",
        out.status,
        String::from_utf8_lossy(&out.stderr)
    );
    String::from_utf8(out.stdout)
        .unwrap()
        .lines()
        .map(|l| serde_json::from_str(l).unwrap_or_else(|e| panic!("{e}: {l}")))
        .collect()
}

fn session(home: &Path, msgs: &[Value]) -> Vec<Value> {
    let lines: Vec<String> = msgs.iter().map(Value::to_string).collect();
    session_with(home, &[], &[], &lines)
}

fn call(id: u64, name: &str, arguments: Value) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "method": "tools/call",
           "params": {"name": name, "arguments": arguments}})
}

/// The structured result of a successful call.
fn ok(reply: &Value) -> &Value {
    assert_eq!(reply["result"]["isError"], false, "{reply}");
    let s = &reply["result"]["structuredContent"];
    let text: Value =
        serde_json::from_str(reply["result"]["content"][0]["text"].as_str().unwrap()).unwrap();
    assert_eq!(&text, s, "the text content is the structured content");
    s
}

/// The refusal of a call that ran and failed.
fn refused(reply: &Value) -> Value {
    assert_eq!(reply["result"]["isError"], true, "{reply}");
    assert!(reply["result"].get("structuredContent").is_none());
    serde_json::from_str(reply["result"]["content"][0]["text"].as_str().unwrap()).unwrap()
}

fn home() -> tempfile::TempDir {
    tempfile::tempdir().unwrap()
}

#[test]
fn initialize_negotiates_and_lists_the_tools_with_schemas() {
    let h = home();
    let out = session(
        h.path(),
        &[
            json!({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
                "protocolVersion": "2025-03-26", "capabilities": {},
                "clientInfo": {"name": "t", "version": "0"}}}),
            json!({"jsonrpc": "2.0", "method": "notifications/initialized"}),
            json!({"jsonrpc": "2.0", "id": 2, "method": "initialize",
                   "params": {"protocolVersion": "1999-01-01"}}),
            json!({"jsonrpc": "2.0", "id": 3, "method": "ping"}),
            json!({"jsonrpc": "2.0", "id": 4, "method": "tools/list"}),
        ],
    );
    assert_eq!(out.len(), 4, "the notification gets no reply: {out:?}");
    assert_eq!(out[0]["result"]["protocolVersion"], "2025-03-26");
    assert_eq!(out[0]["result"]["serverInfo"]["name"], "sig");
    assert!(out[0]["result"]["capabilities"]["tools"].is_object());
    assert!(out[0]["result"]["capabilities"]["resources"].is_object());
    assert_eq!(out[1]["result"]["protocolVersion"], "2025-06-18");
    assert_eq!(out[2]["result"], json!({}));
    let tools = out[3]["result"]["tools"].as_array().unwrap();
    let names: Vec<&str> = tools.iter().map(|t| t["name"].as_str().unwrap()).collect();
    for want in [
        "osint_providers",
        "osint_normalize",
        "osint_search",
        "osint_entity",
        "osint_relationships",
        "osint_documents",
        "osint_report",
        "osint_health",
        "osint_stats",
        "osint_validate",
        "bb_put",
        "bb_get",
        "bb_list",
        "bb_search",
        "bb_verify",
        "bb_stats",
        "port_status",
        "dev_envrc",
        "plan_verify",
    ] {
        assert!(names.contains(&want), "{want} in {names:?}");
    }
    for t in tools {
        assert_eq!(t["inputSchema"]["type"], "object", "{t}");
        assert_eq!(t["inputSchema"]["additionalProperties"], false, "{t}");
        assert_eq!(t["outputSchema"]["type"], "object", "{t}");
        assert!(t["description"].as_str().unwrap().len() > 40, "{t}");
        assert!(t["annotations"]["readOnlyHint"].is_boolean());
    }
}

#[test]
fn malformed_and_invalid_messages_are_json_rpc_errors() {
    let h = home();
    let lines = [
        "{not json".to_string(),
        String::new(),
        "[]".to_string(),
        json!([{"jsonrpc": "2.0", "id": 1, "method": "ping"},
               {"jsonrpc": "2.0", "method": "notifications/initialized"}])
        .to_string(),
        json!({"id": 2, "method": "ping"}).to_string(),
        json!("a string").to_string(),
        json!({"jsonrpc": "2.0", "id": 3, "method": "nope/never"}).to_string(),
        call(4, "nope", json!({})).to_string(),
        call(5, "osint_providers", json!({"live": "yes"})).to_string(),
        call(6, "osint_providers", json!({"unknown": 1})).to_string(),
        call(7, "plan_verify", json!({"steps": []})).to_string(),
        json!({"jsonrpc": "2.0", "id": 8, "method": "tools/call",
               "params": {"name": "osint_providers"}})
        .to_string(),
    ];
    let out = session_with(h.path(), &[], &[], &lines);
    assert_eq!(out.len(), 11, "{out:?}");
    let code = |v: &Value| v["error"]["code"].as_i64().unwrap();
    assert_eq!((code(&out[0]), out[0]["id"].clone()), (-32700, Value::Null));
    assert_eq!(code(&out[1]), -32600);
    assert_eq!(out[2], json!([{"jsonrpc": "2.0", "id": 1, "result": {}}]));
    assert_eq!((code(&out[3]), out[3]["id"].clone()), (-32600, json!(2)));
    assert_eq!(code(&out[4]), -32600);
    assert_eq!(code(&out[5]), -32601);
    assert_eq!(code(&out[6]), -32602);
    assert!(out[6]["error"]["message"]
        .as_str()
        .unwrap()
        .contains("unknown tool"));
    assert_eq!(code(&out[7]), -32602);
    assert_eq!(
        out[7]["error"]["message"],
        "arguments.live: expected boolean"
    );
    assert_eq!(
        out[8]["error"]["message"],
        "arguments: unknown property 'unknown'"
    );
    assert_eq!(
        out[9]["error"]["message"],
        "arguments: missing required property 'order'"
    );
    // no arguments are the empty object
    assert!(ok(&out[10])["count"].as_u64().unwrap() > 100);
}

#[test]
fn osint_providers_filters_the_catalogue() {
    let h = home();
    let out = session(
        h.path(),
        &[
            call(1, "osint_providers", json!({"live": true, "country": "cz"})),
            call(2, "osint_providers", json!({"live": false})),
            call(3, "osint_providers", json!({"feature": "no_such_feature"})),
        ],
    );
    let live = ok(&out[0]);
    let list = live["providers"].as_array().unwrap();
    assert_eq!(live["count"].as_u64().unwrap() as usize, list.len());
    assert!(list.iter().any(|p| p["id"] == "ares"));
    assert!(list
        .iter()
        .all(|p| p["live"] == true && p["country"] == "CZ"));
    assert!(
        list.iter().all(|p| p.get("search").is_none()),
        "summaries, not definitions"
    );
    let stubs = ok(&out[1]);
    assert!(stubs["providers"]
        .as_array()
        .unwrap()
        .iter()
        .all(|p| p["live"] == false));
    assert!(stubs["count"].as_u64().unwrap() > 100);
    assert_eq!(ok(&out[2])["count"], 0);
}

#[test]
fn osint_providers_refuses_a_broken_share() {
    let h = home();
    let share = h.path().join("share");
    std::fs::create_dir_all(share.join("osint/providers")).unwrap();
    std::fs::write(
        share.join("osint/providers/x.yaml"),
        "id: y\nname: Y\ncountry: CZ\n",
    )
    .unwrap();
    let out = session_with(
        h.path(),
        &[("SIG_SHARE", &share)],
        &[],
        &[call(1, "osint_providers", json!({})).to_string()],
    );
    assert!(refused(&out[0])["error"]
        .as_str()
        .unwrap()
        .contains("id must be x"));
}

#[test]
fn port_status_answers_the_ledger_and_one_area() {
    let h = home();
    let out = session(
        h.path(),
        &[
            call(1, "port_status", json!({})),
            call(2, "port_status", json!({"area": "osint"})),
            call(3, "port_status", json!({"full": true})),
            call(4, "port_status", json!({"area": "nowhere"})),
        ],
    );
    let summary = ok(&out[0]);
    assert_eq!(summary["schema"], "sig.port.ledger/v1");
    assert_eq!(summary["check"]["ok"], true, "{}", summary["check"]);
    assert!(summary.get("modules").is_none() && summary.get("markers").is_none());
    assert!(summary["areas"]
        .as_array()
        .unwrap()
        .iter()
        .any(|a| a["id"] == "api-live"));
    let area = ok(&out[1]);
    let modules = area["modules"].as_array().unwrap();
    assert!(!modules.is_empty());
    assert!(modules.iter().all(|m| m["area"] == "osint"));
    let full = ok(&out[2]);
    assert!(full["modules"].as_array().unwrap().len() > modules.len());
    assert!(full["markers"].is_array());
    assert_eq!(refused(&out[3])["error"], "unknown area: nowhere");
}

#[test]
fn dev_envrc_classifies_without_values() {
    let h = home();
    let text = "export DATABASE_URL=ecto://u:hunter2@localhost/db\n\
                export SLACK_TOKEN=$(security find-generic-password -s x -w)\n\
                PATH_add bin\n\
                if true; then\n  export A=1\nfi\n";
    let out = session(
        h.path(),
        &[
            call(1, "dev_envrc", json!({"text": text})),
            call(2, "dev_envrc", json!({"text": 7})),
        ],
    );
    let envrc = ok(&out[0]);
    let body = envrc.to_string();
    assert!(
        !body.contains("hunter2") && !body.contains("find-generic-password"),
        "{body}"
    );
    let lines = envrc["lines"].as_array().unwrap();
    assert!(lines.len() >= 4, "{envrc}");
    assert!(body.contains("DATABASE_URL") && body.contains("SLACK_TOKEN"));
    assert!(lines.iter().any(|l| l["conditional"] == true));
    assert_eq!(out[1]["error"]["code"], -32602);
}

#[test]
fn plan_verify_accepts_a_forward_order_only() {
    let h = home();
    let steps =
        json!([{"id": "a"}, {"id": "b", "requires": ["a"]}, {"id": "c", "requires": ["b"]}]);
    let out = session(
        h.path(),
        &[
            call(
                1,
                "plan_verify",
                json!({"steps": steps, "order": [0, 1, 2]}),
            ),
            call(
                2,
                "plan_verify",
                json!({"steps": steps, "order": [1, 0, 2]}),
            ),
            call(3, "plan_verify", json!({"steps": steps, "order": [0, 1]})),
            call(
                4,
                "plan_verify",
                json!({"steps": [{"id": "a", "requires": ["z"]}], "order": [0]}),
            ),
            call(5, "plan_verify", json!({"steps": steps, "order": [-1]})),
        ],
    );
    assert_eq!(ok(&out[0])["ok"], true);
    assert_eq!(ok(&out[0])["edges"], json!([[0, 1], [1, 2]]));
    assert_eq!(ok(&out[1])["error"], "edge_points_backward: 0 -> 1");
    assert_eq!(ok(&out[2])["error"], "order_not_a_permutation");
    assert_eq!(ok(&out[3])["error"], "unknown_dependency: a needs z");
    assert_eq!(
        out[4]["error"]["message"],
        "arguments.order[0]: must be at least 0"
    );
}

#[test]
fn resources_list_and_read() {
    let h = home();
    let out = session(
        h.path(),
        &[
            json!({"jsonrpc": "2.0", "id": 1, "method": "resources/list"}),
            json!({"jsonrpc": "2.0", "id": 2, "method": "resources/read",
                   "params": {"uri": "sig://osint/providers"}}),
            json!({"jsonrpc": "2.0", "id": 3, "method": "resources/read",
                   "params": {"uri": "sig://port/ledger"}}),
            json!({"jsonrpc": "2.0", "id": 4, "method": "resources/read",
                   "params": {"uri": "sig://nope"}}),
            json!({"jsonrpc": "2.0", "id": 5, "method": "resources/read", "params": {}}),
            json!({"jsonrpc": "2.0", "id": 6, "method": "resources/read",
                   "params": {"uri": "sig://api/openapi.json"}}),
        ],
    );
    let uris: Vec<&str> = out[0]["result"]["resources"]
        .as_array()
        .unwrap()
        .iter()
        .map(|r| r["uri"].as_str().unwrap())
        .collect();
    assert!(uris.contains(&"sig://osint/providers") && uris.contains(&"sig://port/ledger"));
    let read = |v: &Value| -> Value {
        let c = &v["result"]["contents"][0];
        assert_eq!(c["mimeType"], "application/json");
        serde_json::from_str(c["text"].as_str().unwrap()).unwrap()
    };
    assert!(read(&out[1])["count"].as_u64().unwrap() > 100);
    assert_eq!(read(&out[2])["schema"], "sig.port.ledger/v1");
    assert_eq!(out[3]["error"]["code"], -32002);
    assert_eq!(out[4]["error"]["code"], -32602);
    let api = read(&out[5]);
    assert_eq!(api["openapi"], "3.1.0");
    assert!(api["paths"]["/api/osint/providers.json"].is_object());
}

#[test]
fn a_bad_flag_is_a_usage_error() {
    let o = Command::new(env!("CARGO_BIN_EXE_sig"))
        .args(["mcp", "--board", "../x"])
        .output()
        .unwrap();
    assert_eq!(o.status.code(), Some(2));
    let o = Command::new(env!("CARGO_BIN_EXE_sig"))
        .args(["mcp", "--nope"])
        .output()
        .unwrap();
    assert_eq!(o.status.code(), Some(2));
    assert!(String::from_utf8_lossy(&o.stderr).contains("usage"));
}

/// A recorded registry on loopback: ARES's subject body for IČO 00177041, a 404 for any
/// other IČO, and the search answer for a name. Answers every connection it gets.
fn recorded_ares() -> String {
    use std::io::{BufRead, BufReader, Read};
    let subject = std::fs::read_to_string(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../sig-osint/tests/fixtures/ares_subject.json"
    ))
    .unwrap();
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            let mut stream = stream.unwrap();
            let mut reader = BufReader::new(stream.try_clone().unwrap());
            let mut head = String::new();
            let mut length = 0usize;
            loop {
                let mut line = String::new();
                if reader.read_line(&mut line).unwrap() == 0 || line == "\r\n" {
                    break;
                }
                if let Some(v) = line.to_ascii_lowercase().strip_prefix("content-length:") {
                    length = v.trim().parse().unwrap();
                }
                head.push_str(&line);
            }
            let mut body = vec![0; length];
            reader.read_exact(&mut body).unwrap();
            let (status, answer) = if head.starts_with("GET ") && head.contains("/00177041 ") {
                ("200 OK", subject.clone())
            } else if head.starts_with("GET ") {
                ("404 Not Found", "{}".to_string())
            } else {
                let found = format!("{{\"pocetCelkem\":1,\"ekonomickeSubjekty\":[{subject}]}}");
                ("200 OK", found)
            };
            let reply = format!(
                "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\
                 Connection: close\r\n\r\n{answer}",
                answer.len()
            );
            stream.write_all(reply.as_bytes()).unwrap();
        }
    });
    base
}

/// A share holding only ARES, its endpoints moved to `base`.
fn share_with_ares(dir: &Path, base: &str) -> std::path::PathBuf {
    let share = dir.join("share");
    std::fs::create_dir_all(share.join("osint/providers")).unwrap();
    let ares = std::fs::read_to_string(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../share/osint/providers/ares.yaml"
    ))
    .unwrap();
    std::fs::write(
        share.join("osint/providers/ares.yaml"),
        ares.replace("https://ares.gov.cz", base),
    )
    .unwrap();
    share
}

#[test]
fn osint_search_and_entity_over_a_recorded_registry() {
    let h = home();
    let share = share_with_ares(h.path(), &recorded_ares());
    let lines: Vec<String> = [
        call(1, "osint_search", json!({"query": "00177041"})),
        call(
            2,
            "osint_search",
            json!({"query": "Škoda Auto", "providers": ["ares"], "max": 5,
                                       "timeout_ms": 10000, "strategy": "any"}),
        ),
        call(
            3,
            "osint_search",
            json!({"query": "00177041", "providers": ["nope"]}),
        ),
        call(4, "osint_search", json!({"query": "x", "strategy": "some"})),
        call(
            5,
            "osint_entity",
            json!({"id": "00177041", "provider": "ares"}),
        ),
        call(
            6,
            "osint_entity",
            json!({"id": "00000019", "provider": "ares"}),
        ),
        call(
            7,
            "osint_entity",
            json!({"id": "00177041", "provider": "nope"}),
        ),
        call(
            8,
            "osint_relationships",
            json!({"id": "00177041", "provider": "ares", "max": 3}),
        ),
        call(
            9,
            "osint_documents",
            json!({"id": "00177041", "provider": "ares"}),
        ),
        call(10, "osint_documents", json!({"id": "00177041"})),
        call(11, "osint_normalize", json!({"query": " CZ00177041 "})),
        call(12, "osint_normalize", json!({})),
    ]
    .iter()
    .map(Value::to_string)
    .collect();
    let out = session_with(h.path(), &[("SIG_SHARE", &share)], &[], &lines);
    let by_ico = ok(&out[0]);
    assert_eq!(by_ico["query"], "00177041");
    assert_eq!(by_ico["results"][0]["ico"], "00177041");
    assert_eq!(by_ico["results"][0]["name"], "Škoda Auto a.s.");
    assert_eq!(by_ico["results"][0]["__provider__"], "ares");
    assert_eq!(by_ico["metadata"]["providers_successful"], 1);
    assert_eq!(by_ico["providers"]["ares"]["status"], "ok");
    let by_name = ok(&out[1]);
    assert_eq!(by_name["metadata"]["strategy"], "any");
    assert_eq!(by_name["results"][0]["dic"], "CZ00177041");
    assert!(refused(&out[2])["error"].as_str().unwrap().contains("nope"));
    assert_eq!(out[3]["error"]["code"], -32602);
    let entity = ok(&out[4]);
    assert_eq!(
        (entity["ico"].as_str(), entity["provider"].as_str()),
        (Some("00177041"), Some("ares"))
    );
    assert_eq!(refused(&out[5])["error"], "not_found");
    assert!(refused(&out[6])["error"].as_str().unwrap().contains("nope"));
    let rel = ok(&out[7]);
    assert_eq!(
        (rel["count"].as_u64(), rel["provider"].as_str()),
        (Some(0), Some("ares"))
    );
    assert_eq!(rel["relationships"], json!([]));
    assert_eq!(ok(&out[8])["documents"], json!([]));
    assert_eq!(
        out[9]["error"]["message"],
        "arguments: missing required property 'provider'"
    );
    let n = ok(&out[10]);
    assert_eq!(
        (n["type"].as_str(), n["ico"].as_str()),
        (Some("dic"), Some("00177041"))
    );
    assert_eq!(out[11]["error"]["code"], -32602);
}

#[test]
fn the_blackboard_tools_write_the_wal_and_answer_from_it() {
    let h = home();
    let task = json!({"id": "t1", "bb_id": "work", "ns": "tasks", "kind": "task",
                      "value": {"title": "Review the parser", "status": "pending"}});
    let note = json!({"id": "n1", "bb_id": "chat", "ns": "notes",
                      "value": {"text": "parser review scheduled"}});
    let out = session(
        h.path(),
        &[
            call(1, "bb_put", json!({"doc": task})),
            call(2, "bb_put", json!({"doc": note})),
            call(3, "bb_get", json!({"id": "t1"})),
            call(4, "bb_list", json!({"ns": "tasks", "topic": "work"})),
            call(5, "bb_list", json!({"ns": "notes", "since": 0, "limit": 1})),
            call(6, "bb_search", json!({"query": "parser", "limit": 10})),
            call(
                7,
                "bb_search",
                json!({"query": "parser", "filters": [{"ns": "notes"}]}),
            ),
            call(8, "bb_verify", json!({})),
            call(9, "bb_stats", json!({})),
            call(10, "bb_get", json!({"id": "nope"})),
            call(11, "bb_put", json!({"doc": {"id": "x"}})),
            call(12, "bb_list", json!({"filters": [{"colour": "red"}]})),
            call(13, "bb_list", json!({"board": "../etc"})),
            call(14, "bb_put", json!({"doc": "not an object"})),
            call(15, "bb_list", json!({"board": "other"})),
            call(16, "bb_list", json!({"ns": "notes", "since": 1})),
        ],
    );
    let put = ok(&out[0]);
    assert_eq!(
        (put["wal_seq"].as_u64(), put["doc"]["seq"].as_u64()),
        (Some(1), Some(1))
    );
    assert_eq!(ok(&out[1])["wal_seq"], 2);
    assert_eq!(ok(&out[2])["doc"]["value"]["title"], "Review the parser");
    let listed = ok(&out[3]);
    assert_eq!(listed["items"].as_array().unwrap().len(), 1);
    assert_eq!(listed["items"][0]["id"], "t1");
    assert_eq!(listed["pagination"]["total_count"], 1);
    let page = ok(&out[4]);
    assert_eq!(page["items"][0]["id"], "n1");
    assert_eq!(page["pagination"]["next_seq"], 2, "{page}");
    let hits = ok(&out[5])["items"].as_array().unwrap().clone();
    assert_eq!(hits.len(), 2);
    let notes = ok(&out[6])["items"].as_array().unwrap().clone();
    assert_eq!((notes.len(), notes[0]["id"].as_str()), (1, Some("n1")));
    let verify = ok(&out[7]);
    assert_eq!(
        (verify["outcome"].as_str(), verify["last_seq"].as_u64()),
        (Some("ok"), Some(2))
    );
    assert_eq!(ok(&out[8])["docs"], 2, "{}", out[8]);
    assert_eq!(refused(&out[9])["error"], "not_found");
    assert_eq!(
        out[10]["error"]["message"],
        "arguments.doc: missing required property 'value'"
    );
    assert!(refused(&out[11])["error"]
        .as_str()
        .unwrap()
        .starts_with("unknown_filter"));
    assert!(refused(&out[12])["error"]
        .as_str()
        .unwrap()
        .contains("--board"));
    assert_eq!(out[13]["error"]["code"], -32602);
    assert_eq!(ok(&out[14])["items"], json!([]));
    let after = ok(&out[15]);
    assert_eq!(
        (
            after["items"].clone(),
            after["pagination"]["next_seq"].as_u64()
        ),
        (json!([]), Some(2))
    );

    // the WAL is sig bb's: a later session (and the CLI) replays it
    let wal = h.path().join("blackboard/default.wal.jsonl");
    assert_eq!(std::fs::read_to_string(&wal).unwrap().lines().count(), 2);
    let again = session(h.path(), &[call(1, "bb_get", json!({"id": "n1"}))]);
    assert_eq!(
        ok(&again[0])["doc"]["value"]["text"],
        "parser review scheduled"
    );
}

/// `Blackboard.ApiService` (and its contract `Blackboard.Api.Behaviour`) operation by operation,
/// as the `bb_*` tools: emit, query with since and limit, subscription by polling from
/// `next_seq`, the latest entries, health and statistics, and invalid parameters.
#[test]
fn the_blackboard_api_service_operations_are_the_bb_tools() {
    let h = home();
    let ttl = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs()
        + 3600;
    let emit = |id: &str, topic: &str| {
        json!({"doc": {"id": id, "ns": "agents", "bb_id": topic, "kind": "api_message",
                       "meta": {"tags": ["api"], "ttl": ttl, "actor": "api_client"},
                       "value": {"text": format!("hello {id}")}}})
    };
    let out = session(
        h.path(),
        &[
            call(1, "bb_put", emit("m1", "coordination")),
            call(2, "bb_put", emit("m2", "coordination")),
            call(3, "bb_put", emit("t1", "tasks")),
            call(
                4,
                "bb_list",
                json!({"ns": "agents", "topic": "coordination"}),
            ),
            call(
                5,
                "bb_list",
                json!({"ns": "agents", "topic": "coordination",
                                      "since": 0, "limit": 1}),
            ),
            call(6, "bb_put", emit("m3", "coordination")),
            call(
                7,
                "bb_list",
                json!({"ns": "agents", "topic": "coordination", "since": 2}),
            ),
            call(8, "bb_list", json!({"limit": 2})),
            call(9, "bb_verify", json!({})),
            call(10, "bb_stats", json!({})),
            call(11, "bb_list", json!({"limit": 501})),
            call(12, "bb_put", json!({"doc": {"ns": "agents"}})),
        ],
    );
    // emit_message: the id, ns, topic, seq and inserted_at of what was stored
    let d = &ok(&out[0])["doc"];
    assert_eq!(
        (
            d["id"].as_str(),
            d["ns"].as_str(),
            d["bb_id"].as_str(),
            d["seq"].as_u64()
        ),
        (Some("m1"), Some("agents"), Some("coordination"), Some(1))
    );
    assert!(d["inserted_at"].as_i64().unwrap() > 0);
    assert_eq!(
        (d["meta"]["ttl"].as_u64(), d["kind"].as_str()),
        (Some(ttl), Some("api_message"))
    );
    assert_eq!(d["meta"]["tags"], json!(["api"]));
    assert_eq!(
        ok(&out[2])["doc"]["seq"],
        1,
        "a sequence is per ns and topic"
    );
    // query_messages: oldest first, the default limit 100, next_seq after the newest
    let q = ok(&out[3]);
    let ids: Vec<&str> = q["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|d| d["id"].as_str().unwrap())
        .collect();
    assert_eq!(ids, ["m1", "m2"]);
    assert_eq!(
        q["pagination"],
        json!({"next_seq": 3, "total_count": 2, "has_more": false, "limit": 100})
    );
    let first = ok(&out[4]);
    assert_eq!(first["items"][0]["id"], "m1");
    assert_eq!(
        (
            first["pagination"]["has_more"].as_bool(),
            first["pagination"]["next_seq"].as_u64()
        ),
        (Some(true), Some(2))
    );
    // prepare_subscription: polling from where the last page ended gives only what is new
    let polled = ok(&out[6]);
    assert_eq!(polled["items"].as_array().unwrap().len(), 1);
    assert_eq!(polled["items"][0]["id"], "m3");
    assert_eq!(polled["pagination"]["next_seq"], 4);
    // list_entries: the latest documents across every topic
    let latest = ok(&out[7]);
    assert_eq!(latest["items"].as_array().unwrap().len(), 2);
    assert_eq!(latest["pagination"]["total_count"], 4);
    // get_health_info and get_statistics
    let health = ok(&out[8]);
    assert_eq!(
        (health["outcome"].as_str(), health["last_seq"].as_u64()),
        (Some("ok"), Some(4))
    );
    let stats = ok(&out[9]);
    assert_eq!(stats["docs"], 4);
    assert_eq!(
        stats["topics"],
        json!({"agents:coordination": {"count": 3, "last_seq": 3},
               "agents:tasks": {"count": 1, "last_seq": 1}})
    );
    assert!(stats["engine"].as_str().unwrap().ends_with("+wal"));
    assert!(stats["avg_doc_bytes"].as_f64().unwrap() > 0.0);
    // invalid_params: refused before anything runs, the WAL untouched
    assert_eq!(out[10]["error"]["code"], -32602);
    assert_eq!(
        out[11]["error"]["message"],
        "arguments.doc: missing required property 'value'"
    );
    let wal = h.path().join("blackboard/default.wal.jsonl");
    assert_eq!(std::fs::read_to_string(wal).unwrap().lines().count(), 4);
}

#[test]
fn the_server_acts_as_its_subject_under_the_policy() {
    let h = home();
    let mine = json!({"id": "s1", "ns": "agent:scout", "value": {"state": "ready"}});
    let theirs = json!({"id": "s2", "ns": "tasks", "value": {"state": "stolen"}});
    let lines: Vec<String> = [
        call(1, "bb_put", json!({"doc": mine})),
        call(2, "bb_put", json!({"doc": theirs})),
        call(3, "bb_list", json!({})),
    ]
    .iter()
    .map(Value::to_string)
    .collect();
    let out = session_with(
        h.path(),
        &[],
        &["--as", "agent:scout", "--board", "field"],
        &lines,
    );
    assert_eq!(ok(&out[0])["doc"]["id"], "s1");
    let denied = refused(&out[1]);
    assert_eq!(denied["error"], "forbidden", "{denied}");
    assert_eq!(ok(&out[2])["items"].as_array().unwrap().len(), 1);
    assert!(h.path().join("blackboard/field.wal.jsonl").exists());
    assert!(!h.path().join("blackboard/default.wal.jsonl").exists());
}

#[test]
fn a_tampered_wal_is_reported_and_refuses_writes() {
    let h = home();
    let doc = json!({"id": "a", "value": {"n": 1}});
    ok(&session(h.path(), &[call(1, "bb_put", json!({"doc": doc}))])[0]);
    let wal = h.path().join("blackboard/default.wal.jsonl");
    let text = std::fs::read_to_string(&wal).unwrap();
    std::fs::write(&wal, text.replace("\"n\":1", "\"n\":2")).unwrap();
    let out = session(
        h.path(),
        &[
            call(1, "bb_verify", json!({})),
            call(2, "bb_put", json!({"doc": {"id": "b", "value": 1}})),
        ],
    );
    let verify = ok(&out[0]);
    assert_eq!(verify["outcome"], "failed");
    assert_eq!(verify["integrity"]["ok"], false);
    assert_eq!(refused(&out[1])["error"], "wal_corrupt");
}

#[test]
fn answers_are_redacted_as_sig_dev_redacts() {
    let h = home();
    // built at run time, so the source holds no token-shaped literal
    let token = format!("gh{}_{}", "p", "A1b2C3d4".repeat(4));
    let doc = json!({"id": "leak", "value": {"note": format!("token {token} here")}});
    let lines: Vec<String> = [
        call(1, "bb_put", json!({"doc": doc})),
        call(2, "bb_verify", json!({})),
    ]
    .iter()
    .map(Value::to_string)
    .collect();
    let out = session_with(h.path(), &[("HOME", h.path())], &[], &lines);
    let put = ok(&out[0]);
    assert_eq!(put["doc"]["value"]["note"], "token [REDACTED] here");
    assert!(!out[0].to_string().contains(&token));
    let verify = ok(&out[1]);
    assert_eq!(verify["wal"], "~/blackboard/default.wal.jsonl", "{verify}");
}

#[test]
fn osint_report_health_stats_and_validate() {
    let h = home();
    let share = share_with_ares(h.path(), &recorded_ares());
    let lines: Vec<String> = [
        call(1, "osint_report", json!({"input": "Škoda Auto"})),
        call(
            2,
            "osint_report",
            json!({"input": {"name": "Škoda Auto"}, "mode": "quick"}),
        ),
        call(
            3,
            "osint_report",
            json!({"input": "Škoda Auto", "relationships": true,
                                       "financial": true, "documents": true, "max": 5,
                                       "timeout_ms": 10000}),
        ),
        call(4, "osint_report", json!({"input": 5})),
        call(5, "osint_health", json!({"providers": ["ares"]})),
        call(6, "osint_health", json!({"providers": ["nope"]})),
        call(7, "osint_stats", json!({})),
        call(
            8,
            "osint_validate",
            json!({"provider": "ares", "strict": true}),
        ),
        call(9, "osint_validate", json!({"provider": "nope"})),
        call(
            10,
            "osint_search",
            json!({"query": "00177041", "strategy": "primary_first",
                                        "type": "entity", "dedup": false}),
        ),
        call(
            11,
            "osint_providers",
            json!({"region": "Central Europe",
                                           "category": "business_registry"}),
        ),
        call(12, "osint_report", json!({"input": {}})),
        call(13, "osint_report", json!({"input": "00177041"})),
    ]
    .iter()
    .map(Value::to_string)
    .collect();
    let out = session_with(h.path(), &[("SIG_SHARE", &share)], &[], &lines);
    let report = ok(&out[0]);
    assert!(report.to_string().contains("00177041"), "{report}");
    assert!(
        report["entities"].as_array().is_some_and(|e| !e.is_empty()),
        "{report}"
    );
    let quick = ok(&out[1]);
    assert_eq!(
        quick["count"].as_u64().unwrap() as usize,
        quick["entities"].as_array().unwrap().len()
    );
    assert!(quick.get("metadata").is_none(), "{quick}");
    // an IČO asks the Czech-region providers only: none in this share
    let deep = ok(&out[2]);
    assert!(!deep["entities"].as_array().unwrap().is_empty(), "{deep}");
    let by_ico = ok(&out[12]);
    assert_eq!(by_ico["query"]["type"], "ico");
    assert_eq!(by_ico["metadata"]["providers_queried"], 0);
    assert_eq!(out[3]["error"]["code"], -32602);
    let health = ok(&out[4]);
    assert!(
        health["providers"]["ares"]["status"].is_string(),
        "{health}"
    );
    assert!(health["summary"].is_object());
    assert!(refused(&out[5])["error"].as_str().unwrap().contains("nope"));
    assert!(ok(&out[6]).is_object());
    let valid = ok(&out[7]);
    assert_eq!(valid["outcome"], "completed", "{valid}");
    assert_eq!(valid["providers"], 1);
    assert!(refused(&out[8])["error"].is_string());
    let search = ok(&out[9]);
    assert_eq!(search["results"][0]["ico"], "00177041", "{search}");
    let providers = ok(&out[10]);
    assert!(providers["providers"]
        .as_array()
        .unwrap()
        .iter()
        .all(|p| p["id"] == "ares"));
    assert!(refused(&out[11])["error"].is_string(), "{}", out[11]);
}
