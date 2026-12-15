//! `sig mcp` end to end: the real binary started as a stdio MCP server over invented `.ai`
//! layers, a dev registry, evidence, intents and drafts in a temporary directory, every tool
//! called, a refused domain and a refused audience included.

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

fn sig(fx: &Fx, args: &[&str]) -> Value {
    let o = Command::new(env!("CARGO_BIN_EXE_sig"))
        .args(args)
        .env("SIG_HOME", &fx.home)
        .env("GIT_CONFIG_GLOBAL", &fx.gitconfig)
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .output()
        .unwrap();
    assert!(o.status.success(), "{}", String::from_utf8_lossy(&o.stderr));
    serde_json::from_slice(&o.stdout).unwrap()
}

/// Every evidence line of the home, as one text.
fn evidence(fx: &Fx) -> String {
    std::fs::read_dir(fx.home.join("evidence"))
        .unwrap()
        .map(|e| std::fs::read_to_string(e.unwrap().path()).unwrap())
        .collect()
}

fn repos_of(v: &Value) -> Vec<&str> {
    v["repositories"]
        .as_array()
        .unwrap()
        .iter()
        .map(|r| r["repo"].as_str().unwrap())
        .collect()
}

fn refusal<'a>(v: &'a Value, domain: &str) -> &'a Value {
    v["refused"]
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["domain"] == domain)
        .unwrap_or_else(|| panic!("no {domain} refusal: {v}"))
}

fn refused_audience(s: &mut Session, tool: &str, mut args: Value, audience: &str) {
    args["audience"] = json!(audience);
    let (err, v) = s.call(tool, args);
    assert!(err, "{tool}: {v}");
    assert!(
        v.as_str()
            .unwrap()
            .starts_with("audience_refused: this session is bounded by"),
        "{tool}: {v}"
    );
}

#[test]
fn m05_dev_registry_lists_only_the_repositories_the_audience_may_see() {
    let fx = fixture();
    let mut s = Session::start(&fx, &[]);
    let (err, v) = s.call("dev_registry", json!({}));
    assert!(err && v.as_str().unwrap().contains("no registry"), "{v}");
    s.close();
    let scan = sig(&fx, &["dev", "scan", "--root", fx.root.to_str().unwrap()]);
    assert_eq!(scan["outcome"], "completed", "{scan}");

    let mut s = Session::start(&fx, &[]);
    let (err, v) = s.call("dev_registry", json!({"audience": "public"}));
    assert!(!err, "{v}");
    assert_eq!(repos_of(&v), ["site"]);
    let site = &v["repositories"][0];
    assert_eq!(site["domain"], "public");
    assert_eq!(site["supervised"], true);
    assert!(
        site.get("tenant").is_none() && site.get("nested_in").is_none(),
        "{v}"
    );
    assert_eq!(v["registry"]["digest"], scan["summary"]["digest"]);
    assert_eq!(refusal(&v, "client")["repositories"], 2);
    assert_eq!(
        refusal(&v, "personal")["reason"],
        "flow_denied: personal may not flow to public"
    );
    let text = v.to_string();
    for hidden in ["acme", "globex", "notes", fx.root.to_str().unwrap()] {
        assert!(!text.contains(hidden), "{hidden}: {text}");
    }
    refused_audience(&mut s, "dev_registry", json!({}), "personal");
    s.close();

    // a client's session sees its own repository and the public one, the other client by class
    let mut s = Session::start(&fx, &["--audience", "acme"]);
    let (_, v) = s.call("dev_registry", json!({}));
    assert_eq!(repos_of(&v), ["clients/acme", "site"]);
    assert_eq!(refusal(&v, "client")["repositories"], 1);
    assert!(!v.to_string().contains("globex"), "{v}");
    s.close();
    assert!(evidence(&fx).contains("\"step\":\"mcp.dev_registry\""));
}

#[test]
fn m06_evidence_is_read_back_only_by_an_audience_it_may_flow_to() {
    let fx = fixture();
    let scan = sig(&fx, &["dev", "scan", "--root", fx.root.to_str().unwrap()]);
    let run = scan["run"].as_str().unwrap();
    // a client's session leaves evidence that names its client
    let mut s = Session::start(&fx, &["--audience", "acme"]);
    s.call("intent_steps", json!({"kind": "slack.proposal"}));
    s.close();

    // the owner's evidence is personal: a public session reads none of it and says why
    let mut s = Session::start(&fx, &[]);
    let (err, v) = s.call("evidence_read", json!({}));
    assert!(!err, "{v}");
    assert_eq!(v["runs"], json!([]));
    assert_eq!(v["of"], 3);
    let personal = refusal(&v, "personal");
    assert_eq!(
        (personal["reason"].clone(), personal["runs"].clone()),
        (
            json!("flow_denied: personal may not flow to public"),
            json!(3)
        )
    );
    let (err, v) = s.call("evidence_read", json!({"run": run}));
    assert!(!err, "{v}");
    assert_eq!(v["lines"], json!([]));
    assert_eq!(refusal(&v, "personal")["runs"], 1);
    refused_audience(&mut s, "evidence_read", json!({"run": run}), "personal");
    s.close();

    // the owner's session reads a run back as `sig evidence` prints it
    let mut s = Session::start(&fx, &["--audience", "personal"]);
    let (err, v) = s.call("evidence_read", json!({"run": run}));
    assert!(!err, "{v}");
    let printed = sig(&fx, &["evidence", run]);
    assert_eq!(v["lines"], printed);
    assert!(v["lines"]
        .as_array()
        .unwrap()
        .iter()
        .any(|l| l["step"] == "dev.scan"));
    assert_eq!(v["refused"], json!([]));
    // the newest runs, the client's session refused by class; the limit holds
    let (_, v) = s.call("evidence_read", json!({"limit": 50}));
    let runs: Vec<&str> = v["runs"]
        .as_array()
        .unwrap()
        .iter()
        .map(|r| r["run"].as_str().unwrap())
        .collect();
    assert_eq!(v["of"], 4, "{v}");
    assert_eq!(runs.len(), 3, "{v}");
    assert!(runs.contains(&run), "{v}");
    assert!(runs.windows(2).all(|w| w[0] >= w[1]), "newest first: {v}");
    assert!(v["runs"][0]["first_at"].is_string(), "{v}");
    let client = refusal(&v, "client");
    assert_eq!(
        (client["reason"].clone(), client["runs"].clone()),
        (
            json!("flow_denied: client may not flow to personal"),
            json!(1)
        )
    );
    assert!(!v.to_string().contains("acme"), "{v}");
    let (_, v) = s.call("evidence_read", json!({"limit": 1}));
    assert_eq!(v["runs"].as_array().unwrap().len(), 1);
    for (args, says) in [
        (json!({"run": "sig-nope"}), "unknown run: sig-nope"),
        (json!({"run": "../config"}), "unknown run: ../config"),
        (json!({"run": ""}), "run must be a non-empty string"),
        (json!({"run": 7}), "run must be a non-empty string"),
    ] {
        let (err, v) = s.call("evidence_read", args.clone());
        assert!(err && v.as_str().unwrap().contains(says), "{args}: {v}");
    }
    s.close();
    assert!(evidence(&fx).contains("\"step\":\"mcp.evidence_read\""));
}

/// A draft as `sig run` writes it under the ledger's outbox, with its SHA-256 beside it.
fn draft(fx: &Fx, run: &str, payload: &Value, tamper: bool) {
    let dir = fx.home.join("ledger/outbox").join(run);
    let bytes = serde_json::to_vec_pretty(payload).unwrap();
    write(
        &dir.join("draft.json"),
        std::str::from_utf8(&bytes).unwrap(),
    );
    let o = Command::new("shasum")
        .args(["-a", "256"])
        .arg(dir.join("draft.json"))
        .output()
        .unwrap();
    let digest = String::from_utf8_lossy(&o.stdout)
        .split_whitespace()
        .next()
        .unwrap()
        .to_string();
    write(
        &dir.join("draft.sha256"),
        &format!("{digest}  outbox/{run}/draft.json\n"),
    );
    if tamper {
        write(
            &dir.join("draft.json"),
            "{\"message\": \"edited\", \"domain\": \"public\"}",
        );
    }
}

#[test]
fn m07_intent_steps_and_drafts_are_read_without_running_or_sending() {
    let fx = fixture();
    let mut s = Session::start(&fx, &[]);
    let (err, v) = s.call("intent_steps", json!({"kind": "slack.proposal"}));
    assert!(!err, "{v}");
    let steps: Vec<&str> = v["steps"]
        .as_array()
        .unwrap()
        .iter()
        .map(|x| x["id"].as_str().unwrap())
        .collect();
    assert_eq!(steps[0], "majordomus.start");
    assert_eq!(steps.len(), 6);
    assert_eq!(v["steps"][2]["requires"], json!(["sources.read"]));
    assert_eq!(v["steps"][2]["function"], "draft_compose");
    assert_eq!(v["declared_order_keeps_dependencies"], true);
    assert_eq!(v["declared_order_error"], Value::Null);
    assert_eq!(v["read"], json!(["public", "client"]));
    for (args, says) in [
        (json!({}), "kind is required"),
        (json!({"kind": "nope"}), "intent_unknown: nope"),
        (json!({"kind": "../config"}), "intent_kind_invalid"),
    ] {
        let (err, v) = s.call("intent_steps", args.clone());
        assert!(err && v.as_str().unwrap().contains(says), "{args}: {v}");
    }
    refused_audience(
        &mut s,
        "intent_steps",
        json!({"kind": "slack.proposal"}),
        "acme",
    );

    // no ledger yet: no drafts, nothing refused
    let (err, v) = s.call("intent_drafts", json!({}));
    assert!(!err, "{v}");
    assert_eq!(
        (v["drafts"].clone(), v["refused"].clone()),
        (json!([]), json!([]))
    );

    let facts = json!([{"key": "majordomus_url", "source": "public.majordomus.url",
        "domain": "public", "obtained": "asserted"}]);
    draft(
        &fx,
        "sig-20261201T000000Z-aaaaaa",
        &json!({"channel_id": "visitor", "message": "Public reply.", "approved": false,
            "domain": "public", "intent": "receptionist.answer", "facts": facts}),
        false,
    );
    draft(
        &fx,
        "sig-20261202T000000Z-bbbbbb",
        &json!({"channel_id": "C0ACMECHANNEL", "message": "Proposal for acmemarker.",
            "approved": false, "domain": "acme", "intent": "slack.proposal", "facts": facts}),
        false,
    );
    draft(
        &fx,
        "sig-20261203T000000Z-cccccc",
        &json!({"message": "x", "approved": false, "domain": "public",
            "intent": "slack.proposal"}),
        true,
    );
    write(
        &fx.home
            .join("ledger/outbox/sig-20261204T000000Z-dddddd/draft.json"),
        "not json",
    );
    write(&fx.home.join("ledger/outbox/.keep"), "");

    let (err, v) = s.call("intent_drafts", json!({}));
    assert!(!err, "{v}");
    let runs: Vec<&str> = v["drafts"]
        .as_array()
        .unwrap()
        .iter()
        .map(|d| d["run"].as_str().unwrap())
        .collect();
    assert_eq!(
        runs,
        ["sig-20261203T000000Z-cccccc", "sig-20261201T000000Z-aaaaaa"]
    );
    let (edited, reply) = (&v["drafts"][0], &v["drafts"][1]);
    assert_eq!(
        (edited["intact"].clone(), reply["intact"].clone()),
        (json!(false), json!(true))
    );
    assert_eq!(reply["message"], "Public reply.");
    assert_eq!(reply["approved"], false);
    assert_eq!(
        reply["path"],
        "outbox/sig-20261201T000000Z-aaaaaa/draft.json"
    );
    assert_eq!(reply["facts"][0]["source"], "public.majordomus.url");
    assert!(reply.get("channel_id").is_none(), "{v}");
    assert_eq!(refusal(&v, "client")["drafts"], 1);
    assert_eq!(
        refusal(&v, "unknown")["reason"],
        "draft_unreadable: not a JSON object"
    );
    let text = v.to_string();
    for hidden in ["acme", "C0ACMECHANNEL", "visitor"] {
        assert!(!text.contains(hidden), "{hidden}: {text}");
    }
    let (_, v) = s.call("intent_drafts", json!({"kind": "receptionist.answer"}));
    assert_eq!(v["drafts"].as_array().unwrap().len(), 1, "{v}");
    let (_, v) = s.call("intent_drafts", json!({"limit": 1}));
    assert_eq!(v["drafts"].as_array().unwrap().len(), 1, "{v}");
    let (err, v) = s.call("intent_drafts", json!({"kind": ""}));
    assert!(
        err && v
            .as_str()
            .unwrap()
            .contains("kind must be a non-empty string"),
        "{v}"
    );
    refused_audience(&mut s, "intent_drafts", json!({}), "acme");
    s.close();

    // the client's own session reads its draft, still without the channel
    let mut s = Session::start(&fx, &["--audience", "acme"]);
    let (_, v) = s.call("intent_drafts", json!({"kind": "slack.proposal"}));
    let drafts = v["drafts"].as_array().unwrap();
    assert_eq!(drafts.len(), 1, "{v}");
    assert_eq!(drafts[0]["message"], "Proposal for acmemarker.");
    assert_eq!(drafts[0]["domain"], "acme");
    assert!(!v.to_string().contains("C0ACMECHANNEL"), "{v}");
    s.close();

    // every call is evidence; nothing was written outside it
    let ev = evidence(&fx);
    for step in ["mcp.intent_steps", "mcp.intent_drafts"] {
        assert!(ev.contains(&format!("\"step\":\"{step}\"")), "{step}: {ev}");
    }
    assert!(!ev.contains("C0ACMECHANNEL"));
    assert!(fx
        .home
        .join("ledger/outbox/sig-20261201T000000Z-aaaaaa/draft.json")
        .is_file());
}

/// The lines of one run, as `sig evidence` prints them.
fn lines_of(fx: &Fx, run: &str) -> Vec<Value> {
    sig(fx, &["evidence", run]).as_array().unwrap().clone()
}

#[test]
fn m08_a_run_that_touched_a_client_repository_reaches_no_other_audience() {
    let fx = fixture();
    sig(&fx, &["dev", "scan", "--root", fx.root.to_str().unwrap()]);
    // the same activation in a client's repository and in the owner's notes
    let acme = sig(&fx, &["dev", "activate", "clients/acme", "--", "true"]);
    let notes = sig(&fx, &["dev", "activate", "notes", "--", "true"]);
    assert_eq!(acme["outcome"], "completed", "{acme}");
    let (acme, notes) = (
        acme["run"].as_str().unwrap(),
        notes["run"].as_str().unwrap(),
    );
    // the line that names the repository and its tenant names its domain beside them
    let activated = |run| {
        lines_of(&fx, run)
            .into_iter()
            .find(|l| l["step"] == "dev.activate")
            .unwrap()
    };
    assert_eq!(activated(acme)["domain"], "acme");
    assert_eq!(activated(acme)["repo"], "clients/acme");
    assert_eq!(activated(notes)["domain"], "personal");

    // the owner's session reads the notes run, and refuses the client's by class only
    let mut s = Session::start(&fx, &["--audience", "personal"]);
    let (err, v) = s.call("evidence_read", json!({"run": notes}));
    assert!(!err, "{v}");
    assert_eq!(v["lines"], json!(lines_of(&fx, notes)));
    assert_eq!(v["refused"], json!([]));
    let (err, v) = s.call("evidence_read", json!({"run": acme}));
    assert!(!err, "{v}");
    assert_eq!(v["lines"], json!([]));
    assert_eq!(v["of"], 2, "{v}");
    let client = refusal(&v, "client");
    assert_eq!(
        (client["reason"].clone(), client["runs"].clone()),
        (
            json!("flow_denied: client may not flow to personal"),
            json!(1)
        )
    );
    let (_, v) = s.call("evidence_read", json!({"limit": 50}));
    let runs = v["runs"].to_string();
    assert!(runs.contains(notes) && !runs.contains(acme), "{v}");
    assert_eq!(refusal(&v, "client")["runs"], 1);
    s.close();
    // never the client's name to another audience, the refusals' own evidence included
    let mut s = Session::start(&fx, &["--audience", "globex"]);
    let (_, v) = s.call("evidence_read", json!({"run": acme}));
    assert_eq!(v["lines"], json!([]));
    assert_eq!(refusal(&v, "client")["runs"], 1);
    s.close();
    let ev = evidence(&fx);
    for l in ev
        .lines()
        .filter(|l| l.contains("\"step\":\"mcp.evidence_read\""))
    {
        assert!(!l.contains("acme"), "{l}");
    }
}
