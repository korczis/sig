//! `sig mcp [--audience DOMAIN]`: SIG as a Model Context Protocol server over stdio
//! (newline-delimited JSON-RPC 2.0: `initialize`, `ping`, `tools/list`, `tools/call`).
//!
//! Tools over the knowledge base, the same core as `sig ask` (`know/ask.rs`):
//!
//! * `know_search {query, limit?}`: the ranked records, each with its file;
//! * `know_ask {question, limit?}`: the answer of `sig ask`, the facts with their files;
//! * `know_layers {}`: the layers the session may read, with their record counts.
//!
//! Tools over the host's own records, every one read-only:
//!
//! * `dev_registry {}`: the registry of `sig dev` (the Dev Federation), `sig dev list` without
//!   the tenant and the enclosing repository, only the repositories whose domain (the
//!   `knowledge.domains` rules) flows to the audience;
//! * `evidence_read {run?, limit?}`: `sig evidence <run>`, or the newest runs without one. The
//!   evidence lives in the owner's private home, so it is in the `personal` domain, and a run is
//!   read only when `personal` and every declared domain its lines name (outside `refused`, as
//!   a value or a key) flow to the audience. A line that names a repository (`sig dev activate`,
//!   `sig dev verify <repo>`) records its `domain` beside it, so a run that touched a client's
//!   repository reaches no other audience, the owner's `personal` included; a line that names
//!   a repository without a declared domain is refused to every audience;
//! * `intent_steps {kind}`: the steps of an intent that `sig run` executes (`slack.proposal`),
//!   each with its dependencies and Rhai function, and whether the declared order keeps them;
//! * `intent_drafts {kind?, limit?}`: the unapproved drafts runs left in the ledger outbox
//!   (`slack.proposal`, `receptionist.answer`), only those whose domain flows to the audience,
//!   never the channel they are meant for.
//!
//! No tool writes, sends or approves: `sig run` and `sig record` stay on the command line.
//!
//! The session is bounded by the audience the client declares when it starts the server
//! (`--audience`, default `public`): only what flows to it is read, and every refused domain is
//! reported (a client other than the audience by its class only). A call may name its
//! `audience` only to repeat that bound; any other is refused, so a client cannot widen what it
//! was started with. Every call is a line of evidence in `$SIG_HOME/evidence/`, a question only
//! as its SHA-256.

use crate::config::{self, Config};
use crate::dev::{self, redact, registry};
use crate::host::{self, Evidence};
use crate::know::{ask, domains, index};
use crate::run;
use serde_json::{json, Map, Value};
use sig_core::plan;
use std::collections::{BTreeMap, BTreeSet};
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
    cfg: Config,
    ev: Evidence,
}

/// A JSON-RPC error: its code and message.
type RpcError = (i64, String);

fn rpc_error(id: Value, code: i64, message: &str) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": message}})
}

/// Each tool and the arguments it takes; anything else is refused.
const TOOLS: [(&str, &[&str]); 7] = [
    ("know_search", &["query", "limit", "audience"]),
    ("know_ask", &["question", "limit", "audience"]),
    ("know_layers", &["audience"]),
    ("dev_registry", &["audience"]),
    ("evidence_read", &["run", "limit", "audience"]),
    ("intent_steps", &["kind", "audience"]),
    ("intent_drafts", &["kind", "limit", "audience"]),
];

fn tools() -> Value {
    let limit = json!({"type": "integer", "minimum": 1, "maximum": ask::MAX_LIMIT,
        "default": ask::DEFAULT_LIMIT, "description": "How many results at most."});
    let audience = json!({"type": "string",
        "description": "Optional; only the audience this server was started with is accepted."});
    let kind = json!({"type": "string",
        "description": "An intent kind under share/intents/, such as `slack.proposal`."});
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
        {"name": "dev_registry",
         "title": "The registry of the Dev Federation",
         "description": "The repositories of the registry `sig dev scan` wrote (the Dev \
            Federation), as `sig dev list` shows them without tenant or enclosing repository: \
            kind, supervision, build systems, toolchains and counts. Only repositories whose \
            domain flows to this session's audience; the rest are counted as refused. Run \
            `sig dev scan` to refresh it; this tool never scans.",
         "inputSchema": {"type": "object", "additionalProperties": false,
            "properties": {"audience": audience}}},
        {"name": "evidence_read",
         "title": "Read a run's evidence back",
         "description": "`sig evidence <run>` over MCP: every evidence line of one run, or \
            without `run` the newest runs with their line counts. Evidence is the owner's \
            private record (domain personal): a run is read only when personal and every \
            domain its lines name flow to this session's audience. A line naming a repository \
            carries its domain, so a run in a client's repository reaches no other audience; \
            refused runs are counted, a client by its class only.",
         "inputSchema": {"type": "object", "additionalProperties": false,
            "properties": {"run": {"type": "string",
                "description": "A run id, as `sig run` or `sig dev scan` printed it."},
                "limit": limit, "audience": audience}}},
        {"name": "intent_steps",
         "title": "The steps of an intent",
         "description": "The steps `sig run <kind>` executes for an intent such as \
            `slack.proposal` (the Slack proposal), each with the steps it requires and the Rhai \
            function that runs it, and whether the declared order keeps every dependency. \
            AlgoGlyph orders them at run time; nothing runs here.",
         "inputSchema": {"type": "object", "additionalProperties": false,
            "required": ["kind"],
            "properties": {"kind": kind, "audience": audience}}},
        {"name": "intent_drafts",
         "title": "The unapproved drafts of intent runs",
         "description": "The drafts `sig run` left in the ledger outbox (a `slack.proposal` \
            draft is the Slack proposal, a `receptionist.answer` draft the reply), newest first: the message, its facts' sources, \
            whether it is approved and whether it still matches its SHA-256. Only drafts whose \
            domain flows to this session's audience; never the channel. Read only: SIG never \
            sends or approves a draft.",
         "inputSchema": {"type": "object", "additionalProperties": false,
            "properties": {"kind": kind, "limit": limit, "audience": audience}}},
    ])
}

/// Refusals counted by the domain as the audience may see it and the reason.
type Refusals = BTreeMap<(String, String), usize>;

fn refused_list(refused: &Refusals, what: &str) -> Vec<Value> {
    refused
        .iter()
        .map(|((domain, reason), n)| json!({"domain": domain, "reason": reason, what: n}))
        .collect()
}

/// The domain of a registry repository when it flows to the session, else the refusal as the
/// audience may see it. A repository a client rule matches and an earlier rule names
/// otherwise is refused as a client's.
fn repo_domain(cfg: &Config, b: &ask::Bound, repo: &str) -> Result<String, (String, String)> {
    let domain = domains::classify(cfg, repo).map_err(|_| {
        (
            "client".to_string(),
            "domain_refused: a client rule matches the repository".to_string(),
        )
    })?;
    match b.refusal(&domain) {
        None => Ok(domain),
        Some(reason) => Err((b.shown(&domain), reason)),
    }
}

/// Every string and every object key of `v` that names a declared domain, outside the
/// `refused` lists (a refusal names what was not read, by class). A key counts: a count by
/// domain (`records_by_domain`) names each domain it counts.
fn named_domains<'a>(cfg: &Config, v: &'a Value, out: &mut BTreeSet<&'a str>) {
    match v {
        Value::String(s) if cfg.domains.contains_key(s) => {
            out.insert(s);
        }
        Value::Array(a) => a.iter().for_each(|x| named_domains(cfg, x, out)),
        Value::Object(o) => o
            .iter()
            .filter(|(k, _)| k.as_str() != "refused")
            .for_each(|(k, x)| {
                if cfg.domains.contains_key(k) {
                    out.insert(k);
                }
                named_domains(cfg, x, out);
            }),
        _ => {}
    }
}

/// The refusal of a line that names a repository (`repo`) without a declared `domain` beside
/// it: written before lines carried one, or without a config to classify it. Such a line
/// cannot be judged, so it is read by no audience.
const UNCLASSIFIED: (&str, &str) = (
    "unclassified",
    "domain_unknown: a line names a repository without a declared domain",
);

/// Why a run's evidence may not be read in this session: one refusal per domain that does not
/// flow to the audience (the owner's own `personal` among them), a client by its class, and
/// one for a repository named without its domain.
fn run_refusals(cfg: &Config, b: &ask::Bound, lines: &[Value]) -> Vec<(String, String)> {
    let mut named = BTreeSet::from([domains::DEFAULT]);
    lines.iter().for_each(|l| named_domains(cfg, l, &mut named));
    let mut out: BTreeSet<(String, String)> = named
        .into_iter()
        .filter_map(|d| b.refusal(d).map(|r| (b.shown(d), r)))
        .collect();
    let declared = |l: &Value| {
        l["domain"]
            .as_str()
            .is_some_and(|d| cfg.domains.contains_key(d))
    };
    if lines.iter().any(|l| !l["repo"].is_null() && !declared(l)) {
        out.insert((UNCLASSIFIED.0.into(), UNCLASSIFIED.1.into()));
    }
    out.into_iter().collect()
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
            cfg,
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
                 layers, and reads back its own records (the dev registry, evidence, intents and \
                 their drafts) without changing any. This session is bounded by the audience \
                 `{}`: only what flows to it is read, every fact names its file, and every \
                 refused domain is reported.", self.audience),
        })
    }

    fn call(&self, params: &Value) -> Result<Value, RpcError> {
        let name = params["name"].as_str().unwrap_or_default();
        let Some((_, known)) = TOOLS.iter().find(|(t, _)| *t == name) else {
            return Err((-32602, format!("unknown tool: {name}")));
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
            domains: &self.cfg.domains,
            audience: &self.audience,
            readable: None,
        };
        let given = |key: &str| {
            obj.get(key)
                .and_then(Value::as_str)
                .filter(|t| !t.trim().is_empty())
        };
        let required =
            |key: &str| given(key).ok_or_else(|| format!("{key} is required: a non-empty string"));
        // an optional text argument must be a non-empty string when it is given
        let text = |key: &str| match obj.get(key) {
            None => Ok(None),
            Some(_) => given(key)
                .map(Some)
                .ok_or_else(|| format!("{key} must be a non-empty string")),
        };
        match name {
            "dev_registry" => self.dev_registry(&bound),
            "evidence_read" => self.evidence_read(&bound, text("run")?, limit),
            "intent_steps" => self.intent_steps(&bound, required("kind")?),
            "intent_drafts" => self.intent_drafts(&bound, text("kind")?, limit),
            "know_layers" => {
                let idx = index::read(&self.home)?;
                self.ev.record(
                    json!({"step": "mcp.know_layers", "outcome": "ok", "audience": self.audience}),
                );
                ask::layers(&bound, &idx)
            }
            _ => {
                let key = if name == "know_search" {
                    "query"
                } else {
                    "question"
                };
                let question = required(key)?;
                let idx = index::read(&self.home)?;
                let answer = ask::ask(&bound, &idx, question, limit)?;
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
    }

    /// `sig dev list` over the registry, bounded by the audience: the tenant and the enclosing
    /// repository are left out (a tenant may name a client; the enclosing repository may be in
    /// another domain), and so is the scanned root.
    fn dev_registry(&self, b: &ask::Bound) -> Result<Value, String> {
        let reg = registry::read(&self.home)?;
        let mut refused = Refusals::new();
        let mut repos = vec![];
        for mut entry in dev::list(&reg).as_array().cloned().unwrap_or_default() {
            let id = entry["repo"].as_str().unwrap_or_default();
            match repo_domain(&self.cfg, b, id) {
                Ok(domain) => {
                    let o = entry.as_object_mut().expect("a listed repository");
                    o.remove("tenant");
                    o.remove("nested_in");
                    o.insert("domain".into(), json!(domain));
                    repos.push(entry);
                }
                Err(key) => *refused.entry(key).or_default() += 1,
            }
        }
        let refused = refused_list(&refused, "repositories");
        self.ev
            .record(json!({"step": "mcp.dev_registry", "outcome": "ok",
            "audience": self.audience, "registry": reg.digest, "repositories": repos.len(),
            "refused": refused}));
        Ok(json!({"audience": self.audience,
            "registry": {"digest": reg.digest, "generated_at": reg.generated_at},
            "repositories": repos, "refused": refused}))
    }

    /// `sig evidence <run>`, or the newest runs, each read only when it may flow to the audience.
    fn evidence_read(
        &self,
        b: &ask::Bound,
        run: Option<&str>,
        limit: usize,
    ) -> Result<Value, String> {
        let dir = self.home.join("evidence");
        let mut runs: Vec<String> = std::fs::read_dir(&dir)
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|e| {
                let name = e.file_name().to_string_lossy().into_owned();
                name.strip_suffix(".jsonl").map(String::from)
            })
            .collect();
        // run ids begin with their UTC time, so the newest sorts last
        runs.sort_unstable_by(|a, b| b.cmp(a));
        let mut refused = Refusals::new();
        let mut admit = |lines: &[Value]| {
            let why = run_refusals(&self.cfg, b, lines);
            why.iter()
                .for_each(|k| *refused.entry(k.clone()).or_default() += 1);
            why.is_empty()
        };
        let out = match run {
            Some(run) => {
                if !runs.iter().any(|r| r == run) {
                    return Err(format!(
                        "unknown run: {run} (evidence_read without `run` lists them)"
                    ));
                }
                let lines = Evidence::open(&self.home, run).read();
                let n = lines.len();
                let lines = if admit(&lines) { lines } else { vec![] };
                json!({"audience": self.audience, "run": run, "lines": lines, "of": n})
            }
            None => {
                let mut shown = vec![];
                for r in &runs {
                    if shown.len() == limit {
                        break;
                    }
                    let lines = Evidence::open(&self.home, r).read();
                    if admit(&lines) {
                        let at = |l: Option<&Value>| l.map_or(Value::Null, |l| l["at"].clone());
                        shown.push(json!({"run": r, "lines": lines.len(),
                            "first_at": at(lines.first()), "last_at": at(lines.last())}));
                    }
                }
                json!({"audience": self.audience, "runs": shown, "of": runs.len()})
            }
        };
        let refused = refused_list(&refused, "runs");
        self.ev
            .record(json!({"step": "mcp.evidence_read", "outcome": "ok",
            "audience": self.audience, "run": run, "refused": refused}));
        let mut out = out;
        out["refused"] = json!(refused);
        Ok(out)
    }

    /// The intent's steps as declared, each with its dependencies and Rhai function, and whether
    /// the declared order keeps every dependency (`sig_core::plan::verify`, as a run checks
    /// AlgoGlyph's order).
    fn intent_steps(&self, b: &ask::Bound, kind: &str) -> Result<Value, String> {
        let intent = run::load_intent(&self.cfg.share_dir(), kind)?;
        let steps: Vec<plan::Step> = intent
            .steps
            .iter()
            .map(|s| (s.id.clone(), s.requires.clone()))
            .collect();
        let edges = plan::edges(&steps)?;
        let declared: Vec<usize> = (0..steps.len()).collect();
        let order_error = plan::verify(&declared, steps.len(), &edges).err();
        self.ev
            .record(json!({"step": "mcp.intent_steps", "outcome": "ok",
            "audience": self.audience, "kind": kind}));
        Ok(json!({
            "audience": self.audience, "kind": intent.kind, "summary": intent.summary,
            "read": intent.read.iter().map(|d| b.shown(d)).collect::<Vec<_>>(),
            "output": intent.output,
            "steps": steps.iter().map(|(id, requires)| json!({"id": id, "requires": requires,
                "function": id.replace('.', "_")})).collect::<Vec<_>>(),
            "declared_order_keeps_dependencies": order_error.is_none(),
            "declared_order_error": order_error,
            "ordered_by": "AlgoGlyph's algoglyph_topological-sort when `sig run` starts, the \
                answer checked by sig_core::plan::verify before any step runs",
        }))
    }

    /// The drafts under `ledger/outbox/<run>/draft.json`, newest first, bounded by the audience.
    fn intent_drafts(
        &self,
        b: &ask::Bound,
        kind: Option<&str>,
        limit: usize,
    ) -> Result<Value, String> {
        let outbox = self.home.join("ledger").join("outbox");
        let mut runs: Vec<String> = std::fs::read_dir(&outbox)
            .into_iter()
            .flatten()
            .flatten()
            .filter(|e| e.path().join("draft.json").is_file())
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        runs.sort_unstable_by(|a, b| b.cmp(a));
        let mut refused = Refusals::new();
        let mut drafts = vec![];
        for run in &runs {
            let dir = outbox.join(run);
            let bytes = std::fs::read(dir.join("draft.json")).unwrap_or_default();
            let Ok(Value::Object(d)) = serde_json::from_slice::<Value>(&bytes) else {
                *refused
                    .entry((
                        "unknown".into(),
                        "draft_unreadable: not a JSON object".into(),
                    ))
                    .or_default() += 1;
                continue;
            };
            let field = |k: &str| d.get(k).and_then(Value::as_str).unwrap_or_default();
            if kind.is_some_and(|k| k != field("intent")) {
                continue;
            }
            if let Some(reason) = b.refusal(field("domain")) {
                *refused
                    .entry((b.shown(field("domain")), reason))
                    .or_default() += 1;
                continue;
            }
            if drafts.len() == limit {
                continue;
            }
            let digest = sig_core::sha256_hex(&bytes);
            let intact = std::fs::read_to_string(dir.join("draft.sha256"))
                .is_ok_and(|s| s.split_whitespace().next() == Some(digest.as_str()));
            let keep = ["intent", "domain", "approved", "message", "facts"];
            let mut out: Map<String, Value> = d
                .into_iter()
                .filter(|(k, _)| keep.contains(&k.as_str()))
                .collect();
            out.insert("run".into(), json!(run));
            out.insert("path".into(), json!(format!("outbox/{run}/draft.json")));
            out.insert("sha256".into(), json!(digest));
            out.insert("intact".into(), json!(intact));
            drafts.push(Value::Object(out));
        }
        let refused = refused_list(&refused, "drafts");
        self.ev
            .record(json!({"step": "mcp.intent_drafts", "outcome": "ok",
            "audience": self.audience, "kind": kind, "drafts": drafts.len(),
            "refused": refused}));
        Ok(
            json!({"audience": self.audience, "kind": kind, "drafts": drafts,
            "refused": refused}),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The placeholder configuration of share/, with `rules` as its knowledge domain rules.
    fn example(rules: &str) -> Config {
        let text = include_str!("../../../../share/config.example.yaml");
        let head = &text[..text.find("\nknowledge:").unwrap()];
        serde_yaml::from_str(&format!("{head}\nknowledge:\n  domains:\n{rules}")).unwrap()
    }

    #[test]
    fn a_repository_is_listed_only_when_its_domain_flows_to_the_audience() {
        let cfg = example(
            "    - { glob: \"site*\", domain: public }\n    - { glob: \"*e\", domain: client }\n",
        );
        let b = ask::Bound {
            domains: &cfg.domains,
            audience: "public",
            readable: None,
        };
        assert_eq!(repo_domain(&cfg, &b, "site-docs"), Ok("public".into()));
        assert_eq!(
            repo_domain(&cfg, &b, "notes"),
            Err((
                "personal".into(),
                "flow_denied: personal may not flow to public".into()
            ))
        );
        // `site` is public by the first rule and a client's by the second: refused as a client's
        assert_eq!(
            repo_domain(&cfg, &b, "site"),
            Err((
                "client".into(),
                "domain_refused: a client rule matches the repository".into()
            ))
        );
    }

    #[test]
    fn a_run_is_refused_for_every_domain_its_lines_name_that_does_not_flow() {
        let cfg = example("");
        let b = |audience| ask::Bound {
            domains: &cfg.domains,
            audience,
            readable: None,
        };
        let lines = [
            json!({"step": "know.ask", "audience": "public", "read": ["public"],
                "refused": [{"domain": "client"}, {"domain": "personal"}]}),
            json!({"step": "policy.flow", "fact_domains": ["public", "client"], "n": 3}),
        ];
        // the owner's session reads the first line, not the second: it names a client
        assert!(run_refusals(&cfg, &b("personal"), &lines[..1]).is_empty());
        assert_eq!(
            run_refusals(&cfg, &b("personal"), &lines),
            [(
                "client".to_string(),
                "flow_denied: client may not flow to personal".to_string()
            )]
        );
        // evidence is the owner's own: a public session reads none of it
        assert_eq!(
            run_refusals(&cfg, &b("public"), &[]),
            [(
                "personal".to_string(),
                "flow_denied: personal may not flow to public".to_string()
            )]
        );
    }

    #[test]
    fn a_run_that_names_a_repository_is_judged_by_the_domain_beside_it() {
        let cfg = example("");
        let personal = ask::Bound {
            domains: &cfg.domains,
            audience: "personal",
            readable: None,
        };
        let line = |v: Value| run_refusals(&cfg, &personal, &[v]);
        let denied = || {
            vec![(
                "client".to_string(),
                "flow_denied: client may not flow to personal".to_string(),
            )]
        };
        assert!(
            line(json!({"step": "dev.activate", "repo": "notes", "domain": "personal"})).is_empty()
        );
        assert_eq!(
            line(json!({"step": "dev.activate", "repo": "x", "domain": "client"})),
            denied()
        );
        // a count keyed by domain names the domain it counts
        assert_eq!(
            line(json!({"step": "know.scan", "summary": {"records_by_domain": {"client": 2}}})),
            denied()
        );
        // a repository named without its domain, or with one the config does not declare
        let unclassified = vec![(UNCLASSIFIED.0.to_string(), UNCLASSIFIED.1.to_string())];
        for v in [
            json!({"step": "dev.activate", "repo": "x"}),
            json!({"step": "dev.activate", "repo": "x", "domain": null}),
            json!({"step": "dev.activate", "repo": "x", "domain": "gone"}),
        ] {
            assert_eq!(line(v.clone()), unclassified, "{v}");
        }
    }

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
            cfg: example(""),
            ev: Evidence::open(tmp.path(), "sig-test"),
        };
        let ping = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}\n";
        s.run(ping.repeat(2).as_bytes(), Gone);
        let mut out = vec![];
        s.run(ping.repeat(2).as_bytes(), &mut out);
        assert_eq!(String::from_utf8(out).unwrap().lines().count(), 2);
    }
}
