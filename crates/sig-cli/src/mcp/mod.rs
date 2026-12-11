//! `sig mcp`: SIG's MCP server over stdio, the port of the write and stream API the Phoenix
//! application served (`SigWeb.BlackboardController`, `SigWeb.SSE`; area `api-live`).
//!
//! ```text
//! sig mcp [--as SUBJECT] [--board NAME]
//! ```
//!
//! JSON-RPC 2.0, one message per line (the MCP stdio transport), protocol revisions
//! [`PROTOCOL_VERSIONS`]: `initialize`, `ping`, `tools/list`, `tools/call`, `resources/list`,
//! `resources/read`. Every tool calls a Rust port (see [`tools`]); a tool's arguments are checked
//! against its input schema before it runs (`-32602` when they fail), its answer is redacted as
//! `sig dev` redacts (tokens, the home directory) and returned as `structuredContent` that
//! conforms to its output schema. A refusal (the Blackboard's policy, an unknown provider, an
//! upstream failure) is a result with `isError: true` whose text is `{"error": ...}`.
//!
//! The Blackboard tools act as the subject the server was started with (`--as`, default
//! `owner`, the same default as `sig bb`), never as one a caller names: whoever registers the
//! server decides whose rights its tools carry. What the controller's endpoints did, the tools
//! do: `emit` is `bb_put`, `messages` and `entries` are `bb_list` (with `ns`, `topic`, `since`,
//! `limit`), `health` and `stats` are `bb_stats`, and the SSE subscription is `bb_list` polled
//! from its `pagination.next_seq` (the bootstrap replay `since_seq` gave, without a held
//! stream; stdio cannot push to a client that did not ask). `SigWeb.ChatController`'s
//! message endpoint is `chat_message` ([`chat`]); the wave-2 ports are served too: `llm_*`
//! ([`llm`]), `agents_*` and `prompts_*` ([`agents`]).
//!
//! port: SigWeb.BlackboardController, SigWeb.SSE

pub mod agents;
pub mod chat;
pub mod llm;
pub mod osint;
pub mod schema;
pub mod tools;

use serde_json::{json, Value};
use std::io::{BufRead, Write};
use std::path::PathBuf;
use std::process::ExitCode;

/// Protocol revisions this server accepts, newest first; a client asking for another gets the
/// first (as Majordomus and AlgoGlyph answer).
pub const PROTOCOL_VERSIONS: &[&str] = &["2025-06-18", "2025-03-26", "2024-11-05"];

pub const USAGE: &str = "usage:\n  sig mcp [--as SUBJECT] [--board NAME]";

const PARSE_ERROR: i64 = -32700;
const INVALID_REQUEST: i64 = -32600;
const METHOD_NOT_FOUND: i64 = -32601;
const INVALID_PARAMS: i64 = -32602;
const RESOURCE_NOT_FOUND: i64 = -32002;

/// Where the tools read and write: `$SIG_HOME`, `share/`, the repository root (for the port
/// ledger), the acting subject and the default board.
pub struct Ctx {
    pub home: PathBuf,
    pub share: PathBuf,
    pub root: PathBuf,
    pub subject: String,
    pub board: String,
}

type RpcError = (i64, String, Value);

fn initialize(params: &Value) -> Value {
    let asked = params["protocolVersion"].as_str().unwrap_or_default();
    let version = PROTOCOL_VERSIONS
        .iter()
        .find(|v| **v == asked)
        .unwrap_or(&PROTOCOL_VERSIONS[0]);
    json!({
        "protocolVersion": version,
        "capabilities": {
            "tools": {"listChanged": false},
            "resources": {"listChanged": false, "subscribe": false},
        },
        "serverInfo": {"name": "sig", "title": "SIG", "version": env!("CARGO_PKG_VERSION")},
        "instructions": "SIG's tools: OSINT over Czech and other public registries \
            (osint_*), the Blackboard over a WAL in $SIG_HOME (bb_*), LLM backends with keys \
            read from the server's environment only (llm_*), the chat and an LLM answering \
            in it (chat_*), agents and their coordinations on the Blackboard (agents_*), the \
            prompt library (prompts_*), the derived Elixir-to-Rust port ledger (port_status), \
            .envrc analysis without values (dev_envrc) and plan order verification \
            (plan_verify). Resources: the static JSON API's OpenAPI document, the provider \
            catalogue and the port ledger.",
    })
}

/// Answer one message; `None` for a notification, which gets no reply.
pub fn handle(ctx: &Ctx, msg: &Value) -> Option<Value> {
    let Some(obj) = msg.as_object() else {
        return Some(error(Value::Null, INVALID_REQUEST, "not a JSON-RPC object"));
    };
    let id = obj.get("id").cloned();
    let method = match obj.get("method").and_then(Value::as_str) {
        Some(m) if obj.get("jsonrpc") == Some(&json!("2.0")) => m,
        _ => {
            return Some(error(
                id.unwrap_or(Value::Null),
                INVALID_REQUEST,
                "a request needs \"jsonrpc\": \"2.0\" and a method",
            ))
        }
    };
    let id = id?; // a notification (initialized, cancelled, ...) gets no answer
    let params = obj.get("params").cloned().unwrap_or(Value::Null);
    let result: Result<Value, RpcError> = match method {
        "initialize" => Ok(initialize(&params)),
        "ping" => Ok(json!({})),
        "tools/list" => Ok(json!({"tools": tools::list()})),
        "tools/call" => tools::call(ctx, &params),
        "resources/list" => Ok(json!({"resources": tools::resources()})),
        "resources/read" => tools::read_resource(ctx, &params),
        other => Err((
            METHOD_NOT_FOUND,
            format!("method '{other}' is not served"),
            Value::Null,
        )),
    };
    Some(match result {
        Ok(r) => json!({"jsonrpc": "2.0", "id": id, "result": r}),
        Err((code, message, data)) => json!({"jsonrpc": "2.0", "id": id,
            "error": {"code": code, "message": message, "data": data}}),
    })
}

fn error(id: Value, code: i64, message: &str) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": message}})
}

/// The line the server writes for one line it reads, `None` when it writes none (a blank
/// line, a notification). A batch (an array) is answered as an array of its replies.
pub fn reply(ctx: &Ctx, line: &str) -> Option<String> {
    if line.trim().is_empty() {
        return None;
    }
    let answer = match serde_json::from_str::<Value>(line) {
        Ok(Value::Array(batch)) if batch.is_empty() => {
            Some(error(Value::Null, INVALID_REQUEST, "an empty batch"))
        }
        Ok(Value::Array(batch)) => {
            let out: Vec<Value> = batch.iter().filter_map(|m| handle(ctx, m)).collect();
            (!out.is_empty()).then_some(Value::Array(out))
        }
        Ok(msg) => handle(ctx, &msg),
        Err(e) => Some(error(
            Value::Null,
            PARSE_ERROR,
            &format!("parse error: {e}"),
        )),
    };
    answer.map(|r| r.to_string())
}

/// Serve messages from `input` until it closes, one JSON line in, one JSON line out.
pub fn serve(ctx: &Ctx, input: impl BufRead, mut output: impl Write) -> std::io::Result<()> {
    for line in input.lines() {
        if let Some(r) = reply(ctx, &line?) {
            writeln!(output, "{r}")?;
            output.flush()?;
        }
    }
    Ok(())
}

fn parse(args: &[String], ctx: &mut Ctx) -> Result<(), String> {
    let mut it = args.iter();
    while let Some(a) = it.next() {
        let mut value = || {
            it.next()
                .cloned()
                .filter(|v| !v.is_empty())
                .ok_or_else(|| format!("{a} needs a value\n{USAGE}"))
        };
        match a.as_str() {
            "--as" => ctx.subject = value()?,
            "--board" => ctx.board = value()?,
            _ => return Err(format!("unknown argument {a}\n{USAGE}")),
        }
    }
    tools::board_name(&ctx.board)
}

pub fn main(home: PathBuf, share: PathBuf, args: &[String]) -> ExitCode {
    let mut ctx = Ctx {
        home,
        share,
        root: crate::port::default_root(),
        subject: "owner".into(),
        board: "default".into(),
    };
    if let Err(e) = parse(args, &mut ctx) {
        eprintln!("sig: {e}");
        return ExitCode::from(2);
    }
    let stdin = std::io::stdin();
    match serve(&ctx, stdin.lock(), std::io::stdout().lock()) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("sig mcp: {e}");
            ExitCode::from(1)
        }
    }
}

pub(crate) fn invalid_params(message: String) -> RpcError {
    (INVALID_PARAMS, message, Value::Null)
}

pub(crate) fn resource_not_found(uri: &str) -> RpcError {
    (
        RESOURCE_NOT_FOUND,
        format!("resource '{uri}' does not exist"),
        json!({"uri": uri}),
    )
}
