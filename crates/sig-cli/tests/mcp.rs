//! `sig mcp` end to end: the real binary started as a stdio MCP server over invented `.ai`
//! layers in a temporary directory, every tool called, a refused domain included.

use serde_json::{json, Value};
use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};

const SHARE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../share");

struct Fx {
    _tmp: tempfile::TempDir,
    root: PathBuf,
    home: PathBuf,
    gitconfig: PathBuf,
}

fn write(p: &Path, text: &str) {
    std::fs::create_dir_all(p.parent().unwrap()).unwrap();
    std::fs::write(p, text).unwrap();
}

fn git(fx: &Fx, dir: &Path, args: &[&str]) {
    let o = Command::new("git")
        .args(["-c", "user.name=t", "-c", "user.email=t@example.invalid"])
        .args(args)
        .current_dir(dir)
        .env("GIT_CONFIG_GLOBAL", &fx.gitconfig)
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .output()
        .unwrap();
    assert!(o.status.success(), "{}", String::from_utf8_lossy(&o.stderr));
}

/// Four layers: a public site, the owner's notes (personal by default) and two clients, each
/// answering about the receptionist with its own marker. Two named clients flow only to
/// themselves; public flows to every audience.
fn fixture() -> Fx {
    let tmp = tempfile::tempdir().unwrap();
    let base = std::fs::canonicalize(tmp.path()).unwrap();
    let fx = Fx {
        root: base.join("dev"),
        home: base.join("sighome"),
        gitconfig: base.join("gitconfig"),
        _tmp: tmp,
    };
    write(&fx.gitconfig, "");
    for (rel, marker) in [
        ("site", "publicmarker"),
        ("notes", "personalmarker"),
        ("clients/acme", "acmemarker"),
        ("clients/globex", "globexmarker"),
    ] {
        let d = fx.root.join(rel);
        write(&d.join(".ai/manifest.yaml"), "schema: ai-repository/v1\n");
        write(
            &d.join(".ai/repo/knowledge/curated/answer.md"),
            &format!(
                "---\nid: {marker}\nkind: context\ntitle: Receptionist {marker}\n\
                 description: The receptionist answers with {marker}.\n---\n"
            ),
        );
        git(&fx, &d, &["init", "-q"]);
        git(&fx, &d, &["add", "-A"]);
        git(&fx, &d, &["commit", "-q", "-m", "fixture"]);
    }
    let example = std::fs::read_to_string(Path::new(SHARE).join("config.example.yaml")).unwrap();
    let head = &example[..example.find("\n# The knowledge base").unwrap()];
    let head = head
        .replace(
            "  public:   { flows_to: [public, personal, client] }\n",
            "  public:   { flows_to: [public, personal, client, acme, globex] }\n",
        )
        .replace(
            "  client:   { flows_to: [client] }\n",
            "  client:   { flows_to: [client] }\n  acme:     { flows_to: [acme], class: client }\n  \
             globex:   { flows_to: [globex], class: client }\n",
        );
    write(
        &fx.home.join("config.yaml"),
        &format!(
            "{head}\nknowledge:\n  domains:\n    - {{ glob: \"clients/acme\", domain: acme }}\n    \
             - {{ glob: \"clients/globex\", domain: globex }}\n    \
             - {{ glob: \"site\", domain: public }}\n"
        ),
    );
    fx
}

fn scan(fx: &Fx) {
    let o = Command::new(env!("CARGO_BIN_EXE_sig"))
        .args(["know", "scan", "--root", fx.root.to_str().unwrap()])
        .env("SIG_HOME", &fx.home)
        .env("GIT_CONFIG_GLOBAL", &fx.gitconfig)
        .output()
        .unwrap();
    assert!(o.status.success(), "{}", String::from_utf8_lossy(&o.stderr));
}

/// A running `sig mcp`, spoken to one line at a time as an MCP client does.
struct Session {
    child: Child,
    stdin: Option<ChildStdin>,
    stdout: BufReader<ChildStdout>,
    next: i64,
}

impl Session {
    fn start(fx: &Fx, args: &[&str]) -> Session {
        let mut child = Command::new(env!("CARGO_BIN_EXE_sig"))
            .arg("mcp")
            .args(args)
            .env("SIG_HOME", &fx.home)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let stdin = child.stdin.take();
        let stdout = BufReader::new(child.stdout.take().unwrap());
        let mut s = Session {
            child,
            stdin,
            stdout,
            next: 0,
        };
        let init = s.request(
            "initialize",
            json!({"protocolVersion": "2025-06-18", "capabilities": {},
                "clientInfo": {"name": "test", "version": "0"}}),
        );
        assert_eq!(init["result"]["serverInfo"]["name"], "sig", "{init}");
        s.send(&json!({"jsonrpc": "2.0", "method": "notifications/initialized"}).to_string());
        s
    }

    fn send(&mut self, line: &str) {
        let stdin = self.stdin.as_mut().unwrap();
        writeln!(stdin, "{line}").unwrap();
        stdin.flush().unwrap();
    }

    /// The next line the server writes: it answers before its input closes.
    fn read(&mut self) -> Value {
        let mut line = String::new();
        self.stdout.read_line(&mut line).unwrap();
        serde_json::from_str(&line).unwrap_or_else(|e| panic!("{e}: {line:?}"))
    }

    fn request(&mut self, method: &str, params: Value) -> Value {
        self.next += 1;
        let id = self.next;
        self.send(
            &json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params}).to_string(),
        );
        let reply = self.read();
        assert_eq!(reply["id"], id, "{reply}");
        assert_eq!(reply["jsonrpc"], "2.0");
        reply
    }

    /// A tool's result: its structured content, or the refusal text when it is an error.
    fn call(&mut self, tool: &str, arguments: Value) -> (bool, Value) {
        let reply = self.request("tools/call", json!({"name": tool, "arguments": arguments}));
        let r = &reply["result"];
        let text = r["content"][0]["text"].as_str().unwrap().to_string();
        if r["isError"] == true {
            (true, json!(text))
        } else {
            assert_eq!(r["isError"], false, "{reply}");
            // the text content carries the same JSON as the structured content
            assert_eq!(
                serde_json::from_str::<Value>(&text).unwrap(),
                r["structuredContent"]
            );
            (false, r["structuredContent"].clone())
        }
    }

    /// Close the input and collect what is left: the exit status and standard error.
    fn close(mut self) -> (i32, String) {
        drop(self.stdin.take());
        let out = self.child.wait_with_output().unwrap();
        (
            out.status.code().unwrap_or(-1),
            String::from_utf8_lossy(&out.stderr).into(),
        )
    }
}

fn domains_of(v: &Value, key: &str) -> Vec<String> {
    let mut d: Vec<String> = v[key]
        .as_array()
        .unwrap()
        .iter()
        .map(|x| x["domain"].as_str().unwrap().to_string())
        .collect();
    d.sort();
    d.dedup();
    d
}

#[test]
fn m01_every_tool_over_stdio_bounded_by_the_default_public_audience() {
    let fx = fixture();
    scan(&fx);
    let mut s = Session::start(&fx, &[]);
    assert_eq!(s.request("ping", json!({}))["result"], json!({}));

    let list = s.request("tools/list", json!({}));
    let tools = list["result"]["tools"].as_array().unwrap();
    let names: Vec<&str> = tools.iter().map(|t| t["name"].as_str().unwrap()).collect();
    assert_eq!(
        names,
        [
            "know_search",
            "know_ask",
            "know_layers",
            "dev_registry",
            "evidence_read",
            "intent_steps",
            "intent_drafts"
        ]
    );
    assert!(tools.iter().all(|t| t["inputSchema"]["type"] == "object"));
    assert_eq!(tools[1]["inputSchema"]["required"], json!(["question"]));

    // know_search: the ranked records, only public ones, each with its file
    let (err, v) = s.call("know_search", json!({"query": "receptionist", "limit": 10}));
    assert!(!err, "{v}");
    assert_eq!(v["audience"], "public");
    let hits = v["hits"].as_array().unwrap();
    assert_eq!(hits.len(), 1, "{v}");
    assert_eq!(hits[0]["path"], "site/.ai/repo/knowledge/curated/answer.md");
    assert_eq!(hits[0]["matched"], json!(["receptionist"]));
    assert_eq!(domains_of(&v, "refused"), ["client", "personal"]);

    // know_ask: the facts with their files, the refused domains reported
    let (err, v) = s.call(
        "know_ask",
        json!({"question": "What does the receptionist answer?"}),
    );
    assert!(!err, "{v}");
    assert_eq!(
        v["facts"][0]["fact"],
        "The receptionist answers with publicmarker."
    );
    assert_eq!(
        v["facts"][0]["path"],
        "site/.ai/repo/knowledge/curated/answer.md"
    );
    assert_eq!(v["read"], json!(["public"]));
    let text = v.to_string();
    for hidden in ["personalmarker", "acme", "globex", "notes"] {
        assert!(!text.contains(hidden), "{hidden}: {text}");
    }

    // know_layers: only the layers the audience may read, the rest counted as refused
    let (err, v) = s.call("know_layers", json!({}));
    assert!(!err, "{v}");
    let layers = v["layers"].as_array().unwrap();
    assert_eq!(layers.len(), 1);
    assert_eq!(
        (layers[0]["repo"].clone(), layers[0]["records"].clone()),
        (json!("site"), json!(1))
    );
    assert_eq!(layers[0]["kinds"]["knowledge"], 1);
    let clients = v["refused"]
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["domain"] == "client")
        .unwrap();
    assert_eq!(
        (clients["layers"].clone(), clients["records"].clone()),
        (json!(2), json!(2))
    );
    assert!(!v.to_string().contains("acme"), "{v}");

    let (code, err) = s.close();
    assert_eq!(code, 0, "{err}");

    // every call is evidence, the question only as its digest
    let ev: String = std::fs::read_dir(fx.home.join("evidence"))
        .unwrap()
        .map(|e| std::fs::read_to_string(e.unwrap().path()).unwrap())
        .collect();
    for step in [
        "mcp.start",
        "mcp.know_search",
        "mcp.know_ask",
        "mcp.know_layers",
    ] {
        assert!(ev.contains(&format!("\"step\":\"{step}\"")), "{step}: {ev}");
    }
    assert!(!ev.contains("What does the receptionist answer?"));
}

#[test]
fn m02_a_refused_domain_is_reported_and_a_call_cannot_widen_the_audience() {
    let fx = fixture();
    scan(&fx);
    let mut s = Session::start(&fx, &["--audience", "public"]);
    // the personal layer knows the answer; a public session reads none of it, and says why
    let (err, v) = s.call("know_ask", json!({"question": "personalmarker"}));
    assert!(!err, "{v}");
    assert!(v["facts"].as_array().unwrap().is_empty(), "{v}");
    let personal = v["refused"]
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["domain"] == "personal")
        .unwrap();
    assert_eq!(
        personal["reason"],
        "flow_denied: personal may not flow to public"
    );
    // naming the bound audience is accepted; naming another is refused, for every tool
    let (err, _) = s.call("know_layers", json!({"audience": "public"}));
    assert!(!err);
    for (tool, args) in [
        (
            "know_ask",
            json!({"question": "personalmarker", "audience": "personal"}),
        ),
        (
            "know_search",
            json!({"query": "acmemarker", "audience": "acme"}),
        ),
        ("know_layers", json!({"audience": "personal"})),
    ] {
        let (err, v) = s.call(tool, args);
        assert!(err, "{tool}: {v}");
        assert!(
            v.as_str()
                .unwrap()
                .starts_with("audience_refused: this session is bounded by `public`"),
            "{v}"
        );
    }
    s.close();

    // a client's session reads its own layer and public ones; the other client stays a class
    let mut s = Session::start(&fx, &["--audience", "acme"]);
    let (_, v) = s.call("know_search", json!({"query": "receptionist", "limit": 50}));
    assert_eq!(domains_of(&v, "hits"), ["acme", "public"]);
    assert!(!v.to_string().contains("globex"), "{v}");
    let other = v["refused"]
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["domain"] == "client")
        .unwrap();
    assert_eq!(other["reason"], "flow_denied: client may not flow to acme");
    let (_, v) = s.call("know_layers", json!({}));
    let repos: Vec<&str> = v["layers"]
        .as_array()
        .unwrap()
        .iter()
        .map(|l| l["repo"].as_str().unwrap())
        .collect();
    assert_eq!(repos, ["clients/acme", "site"]);
    s.close();
}

#[test]
fn m03_protocol_and_argument_errors() {
    let fx = fixture();
    let mut s = Session::start(&fx, &[]);
    // no index yet: a tool error, not a crash
    let (err, v) = s.call("know_layers", json!({}));
    assert!(err && v.as_str().unwrap().contains("no index"), "{v}");
    scan(&fx);
    for (args, says) in [
        (json!({}), "query is required"),
        (json!({"query": "  "}), "query is required"),
        (json!({"query": 7}), "query is required"),
        (
            json!({"query": "x", "limit": 0}),
            "--limit needs a number from 1 to 50",
        ),
        (
            json!({"query": "x", "limit": "5"}),
            "--limit needs a number",
        ),
        (
            json!({"query": "x", "deep": true}),
            "unknown argument `deep` for know_search",
        ),
        (json!(["x"]), "arguments must be an object"),
    ] {
        let (err, v) = s.call("know_search", args.clone());
        assert!(err, "{args}: {v}");
        assert!(v.as_str().unwrap().contains(says), "{args}: {v}");
    }
    let (err, v) = s.call("know_ask", json!({"query": "x"}));
    assert!(
        err && v.as_str().unwrap().contains("unknown argument `query`"),
        "{v}"
    );
    // arguments may be left out for a tool that takes none
    let reply = s.request("tools/call", json!({"name": "know_layers"}));
    assert_eq!(reply["result"]["isError"], false, "{reply}");
    // JSON-RPC errors
    let unknown_tool = s.request("tools/call", json!({"name": "rm_rf", "arguments": {}}));
    assert_eq!(unknown_tool["error"]["code"], -32602);
    assert_eq!(
        s.request("resources/list", json!({}))["error"]["code"],
        -32601
    );
    s.send("{not json");
    let parse = s.read();
    assert_eq!(
        (parse["id"].clone(), parse["error"]["code"].clone()),
        (Value::Null, json!(-32700))
    );
    s.send(r#"{"jsonrpc": "2.0", "id": 99}"#);
    let invalid = s.read();
    assert_eq!(
        (invalid["id"].clone(), invalid["error"]["code"].clone()),
        (json!(99), json!(-32600))
    );
    s.send(r#"[{"jsonrpc": "2.0", "id": 1, "method": "ping"}]"#);
    assert_eq!(s.read()["error"]["code"], -32600);
    // a notification is never answered, a blank line is skipped: the next reply is the ping's
    s.send(r#"{"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {}}"#);
    s.send("");
    assert_eq!(s.request("ping", json!({}))["result"], json!({}));
    // an unknown protocol revision is answered with the server's own
    let init = s.request("initialize", json!({"protocolVersion": "1999-01-01"}));
    assert_eq!(init["result"]["protocolVersion"], "2025-06-18");
    let init = s.request("initialize", json!({"protocolVersion": "2024-11-05"}));
    assert_eq!(init["result"]["protocolVersion"], "2024-11-05");
    assert_eq!(
        init["result"]["capabilities"]["tools"]["listChanged"],
        false
    );
    assert!(init["result"]["instructions"]
        .as_str()
        .unwrap()
        .contains("`public`"));
    let (code, _) = s.close();
    assert_eq!(code, 0);
}

#[test]
fn m04_a_session_that_cannot_be_bounded_is_refused_before_it_serves() {
    let fx = fixture();
    let run = |args: &[&str], home: &Path| {
        let o = Command::new(env!("CARGO_BIN_EXE_sig"))
            .arg("mcp")
            .args(args)
            .env("SIG_HOME", home)
            .stdin(Stdio::null())
            .output()
            .unwrap();
        (
            o.status.code().unwrap_or(-1),
            String::from_utf8_lossy(&o.stdout).into_owned(),
            String::from_utf8_lossy(&o.stderr).into_owned(),
        )
    };
    for (args, says) in [
        (
            &["--audience", "nowhere"][..],
            "unknown_audience: `nowhere`",
        ),
        (&["--audience"], "--audience needs a domain"),
        (&["--stdio"], "unknown argument --stdio"),
    ] {
        let (code, out, err) = run(args, &fx.home);
        assert_eq!((code, out.as_str()), (2, ""), "{args:?}");
        assert!(err.contains(says), "{args:?}: {err}");
    }
    let (code, _, err) = run(&[], &fx.home.join("missing"));
    assert_eq!(code, 2);
    assert!(err.contains("config_missing"), "{err}");
    // with nothing on its input, a bounded server ends cleanly
    assert_eq!(run(&[], &fx.home).0, 0);
}
