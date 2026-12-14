//! `sig mcp [--audience DOMAIN]`: the knowledge base as a Model Context Protocol server over
//! stdio (newline-delimited JSON-RPC 2.0: `initialize`, `ping`, `tools/list`, `tools/call`).
//!
//! Tools, over the same core as `sig ask` (`know/ask.rs`):
//!
//! * `know_search {query, limit?}`: the ranked records, each with its file;
//! * `know_ask {question, limit?}`: the answer of `sig ask`, the facts with their files;
//! * `know_layers {}`: the layers the session may read, with their record counts.
//!
//! The session is bounded by the audience the client declares when it starts the server
//! (`--audience`, default `public`): only layers whose domain flows to it are read, and every
//! refused domain is reported (a client other than the audience by its class only). A call
//! may name its `audience` only to repeat that bound; any other is refused, so a client cannot
//! widen what it was started with. Every call is a line of evidence in `$SIG_HOME/evidence/`,
//! a question only as its SHA-256.

use crate::config;
use crate::dev::redact;
use crate::host::{self, Evidence};
use crate::know::{ask, index};
use serde_json::{json, Value};
use sig_core::policy::Domains;
use std::io::{BufRead, Write};
use std::path::{Path, PathBuf};
use std::process::ExitCode;

pub const USAGE: &str = "usage:
  sig mcp [--audience DOMAIN]";

/// The protocol revision answered when the client asks for one this server does not know.
const PROTOCOL: &str = "2025-06-18";
const PROTOCOLS: [&str; 3] = ["2024-11-05", "2025-03-26", "2025-06-18"];

/// Serve until standard input closes. A configuration that cannot bound the session (no
/// config, an undeclared audience, an unknown argument) is refused before anything is served.
pub fn serve(home: &Path, args: &[String]) -> ExitCode {
    match Server::start(home, args) {
        Ok(server) => {
            server.run(std::io::stdin().lock(), std::io::stdout().lock());
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("sig: {e}");
            ExitCode::from(2)
        }
    }
}

struct Server {
    home: PathBuf,
    audience: String,
    domains: Domains,
    ev: Evidence,
}

/// A JSON-RPC error: its code and message.
type RpcError = (i64, String);

fn rpc_error(id: Value, code: i64, message: &str) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": message}})
}

fn tools() -> Value {
    let limit = json!({"type": "integer", "minimum": 1, "maximum": ask::MAX_LIMIT,
        "default": ask::DEFAULT_LIMIT, "description": "How many results at most."});
    let audience = json!({"type": "string",
        "description": "Optional; only the audience this server was started with is accepted."});
    json!([
        {"name": "know_search",
         "title": "Search the owner's knowledge base",
         "description": "Rank the records of the owner's .ai layers for a query (BM25), each \
            with the file it comes from, reading only layers whose domain flows to this \
            session's audience; every refused domain is reported.",
         "inputSchema": {"type": "object", "additionalProperties": false,
            "required": ["query"],
            "properties": {"query": {"type": "string"}, "limit": limit,
                "audience": audience}}},
        {"name": "know_ask",
         "title": "Ask the owner's receptionist",
         "description": "The top facts for a question about the owner and the owner's \
            projects, each citing its file, bounded by this session's audience; every refused \
            domain is reported, never silently dropped.",
         "inputSchema": {"type": "object", "additionalProperties": false,
            "required": ["question"],
            "properties": {"question": {"type": "string"}, "limit": limit,
                "audience": audience}}},
        {"name": "know_layers",
         "title": "The layers this session may read",
         "description": "The repositories whose .ai layers flow to this session's audience, \
            with their record counts by kind, and the refused domains.",
         "inputSchema": {"type": "object", "additionalProperties": false,
            "properties": {"audience": audience}}},
    ])
}

impl Server {
    fn start(home: &Path, args: &[String]) -> Result<Server, String> {
        let mut audience = ask::DEFAULT_AUDIENCE.to_string();
        let mut it = args.iter();
        while let Some(a) = it.next() {
            match a.as_str() {
                "--audience" => audience = it.next().ok_or("--audience needs a domain")?.clone(),
                other => return Err(format!("unknown argument {other}\n{USAGE}")),
            }
        }
        let cfg = config::load(home)?;
        ask::Bound {
            domains: &cfg.domains,
            audience: &audience,
            readable: None,
        }
        .check()?;
        let ev = Evidence::open(home, &host::run_id());
        ev.record(json!({"step": "mcp.start", "outcome": "ok", "audience": audience}));
        Ok(Server {
            home: home.into(),
            audience,
            domains: cfg.domains,
            ev,
        })
    }

    fn run<R: BufRead, W: Write>(&self, input: R, mut output: W) {
        for line in input.lines().map_while(Result::ok) {
            if line.trim().is_empty() {
                continue;
            }
            if let Some(reply) = self.handle(&line) {
                if writeln!(output, "{reply}")
                    .and_then(|_| output.flush())
                    .is_err()
                {
                    return;
                }
            }
        }
    }

    /// One message in, at most one out: a notification (no `id`) is never answered.
    fn handle(&self, line: &str) -> Option<Value> {
        let msg: Value = match serde_json::from_str(line) {
            Ok(v) => v,
            Err(e) => return Some(rpc_error(Value::Null, -32700, &format!("parse error: {e}"))),
        };
        let id = msg.get("id").cloned();
        let Some(method) = msg.get("method").and_then(Value::as_str) else {
            return Some(rpc_error(
                id.unwrap_or(Value::Null),
                -32600,
                "invalid request: no method",
            ));
        };
        let id = id?;
        let result = match method {
            "initialize" => Ok(self.initialize(&msg["params"])),
            "ping" => Ok(json!({})),
            "tools/list" => Ok(json!({"tools": tools()})),
            "tools/call" => self.call(&msg["params"]),
            other => Err((-32601, format!("method not found: {other}"))),
        };
        Some(match result {
            Ok(r) => json!({"jsonrpc": "2.0", "id": id, "result": r}),
            Err((code, message)) => rpc_error(id, code, &message),
        })
    }

    fn initialize(&self, params: &Value) -> Value {
        let asked = params["protocolVersion"].as_str().unwrap_or(PROTOCOL);
        let version = if PROTOCOLS.contains(&asked) {
            asked
        } else {
            PROTOCOL
        };
        json!({
            "protocolVersion": version,
            "capabilities": {"tools": {"listChanged": false}},
            "serverInfo": {"name": "sig", "title": "SIG, the owner's receptionist",
                "version": env!("CARGO_PKG_VERSION")},
            "instructions": format!(
                "SIG answers about the owner and the owner's projects from their Majordomus .ai \
                 layers. This session is bounded by the audience `{}`: only layers whose domain \
                 flows to it are read, every fact names its file, and every refused domain is \
                 reported.", self.audience),
        })
    }

    fn call(&self, params: &Value) -> Result<Value, RpcError> {
        let name = params["name"].as_str().unwrap_or_default();
        let known = match name {
            "know_search" => ["query", "limit", "audience"].as_slice(),
            "know_ask" => &["question", "limit", "audience"],
            "know_layers" => &["audience"],
            other => return Err((-32602, format!("unknown tool: {other}"))),
        };
        let args = match &params["arguments"] {
            Value::Null => json!({}),
            v => v.clone(),
        };
        let step = format!("mcp.{name}");
        let result = self.tool(name, known, &args).map(redact);
        Ok(match result {
            Ok(v) => json!({"content": [{"type": "text", "text": v.to_string()}],
                "structuredContent": v, "isError": false}),
            Err(e) => {
                self.ev
                    .record(json!({"step": step, "outcome": "refused", "reason": e}));
                json!({"content": [{"type": "text", "text": e}], "isError": true})
            }
        })
    }

    fn tool(&self, name: &str, known: &[&str], args: &Value) -> Result<Value, String> {
        let obj = args.as_object().ok_or("arguments must be an object")?;
        if let Some(k) = obj.keys().find(|k| !known.contains(&k.as_str())) {
            return Err(format!("unknown argument `{k}` for {name}"));
        }
        if let Some(a) = obj.get("audience") {
            if a.as_str() != Some(self.audience.as_str()) {
                return Err(format!(
                    "audience_refused: this session is bounded by `{}`; a client declares its \
                     audience when it starts the server (`sig mcp --audience DOMAIN`)",
                    self.audience
                ));
            }
        }
        let limit = match obj.get("limit") {
            None => ask::DEFAULT_LIMIT,
            Some(v) => ask::limit(v.as_u64().map(|n| n.to_string()).as_deref())?,
        };
        let bound = ask::Bound {
            domains: &self.domains,
            audience: &self.audience,
            readable: None,
        };
        let idx = index::read(&self.home)?;
        if name == "know_layers" {
            self.ev.record(
                json!({"step": "mcp.know_layers", "outcome": "ok", "audience": self.audience}),
            );
            return ask::layers(&bound, &idx);
        }
        let key = if name == "know_search" {
            "query"
        } else {
            "question"
        };
        let text = obj
            .get(key)
            .and_then(Value::as_str)
            .filter(|t| !t.trim().is_empty())
            .ok_or_else(|| format!("{key} is required: a non-empty string"))?;
        let answer = ask::ask(&bound, &idx, text, limit)?;
        self.ev
            .record(ask::evidence(&format!("mcp.{name}"), &answer));
        Ok(if name == "know_search" {
            json!({"query": answer.question, "audience": answer.audience,
                "index": answer.index, "read": answer.read, "hits": answer.facts,
                "refused": answer.refused})
        } else {
            json!(answer)
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A client that went away: the server stops at the first reply it cannot write.
    struct Gone;

    impl Write for Gone {
        fn write(&mut self, _: &[u8]) -> std::io::Result<usize> {
            Err(std::io::ErrorKind::BrokenPipe.into())
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }

    #[test]
    fn the_server_stops_when_its_client_is_gone() {
        let tmp = tempfile::tempdir().unwrap();
        let s = Server {
            home: tmp.path().into(),
            audience: "public".into(),
            domains: Domains::new(),
            ev: Evidence::open(tmp.path(), "sig-test"),
        };
        let ping = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}\n";
        s.run(ping.repeat(2).as_bytes(), Gone);
        let mut out = vec![];
        s.run(ping.repeat(2).as_bytes(), &mut out);
        assert_eq!(String::from_utf8(out).unwrap().lines().count(), 2);
    }
}
