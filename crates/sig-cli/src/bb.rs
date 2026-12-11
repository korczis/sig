//! `sig bb`: the Blackboard ([`sig_blackboard`]) over a file-backed WAL.
//!
//! ```text
//! sig bb put <doc-json|->            create or replace a document
//! sig bb get <id>
//! sig bb update <id> <patch-json|-> [--rev N]
//! sig bb delete <id>
//! sig bb list [--filters <json>] [--since N] [--limit N]
//! sig bb search <query> [--filters <json>] [--limit N]
//! sig bb project <id>                its declared projections, search and graph shapes
//! sig bb tail [-n N] [--follow]      the last WAL records, one JSON line each
//! sig bb replay                      rebuild from the WAL: integrity, counts
//! sig bb verify                      the WAL's integrity report (exit 10 when broken)
//! sig bb repair                      keep the WAL's good prefix, set the rest aside
//! sig bb stats                       documents, bytes, engine, WAL, per-topic counts
//! common: --board NAME (default `default`), --as SUBJECT (default `owner`)
//! ```
//!
//! The WAL is `$SIG_HOME/blackboard/<board>.wal.jsonl`: every invocation replays it into a
//! board, runs one operation and appends the records it committed (fsynced, under a lock
//! file). Nothing is written into the repository. The policy is
//! `$SIG_HOME/blackboard/policy.yaml` when it exists, `share/blackboard/policy.yaml`
//! otherwise; projections likewise (`projections.yaml` declared, `projections.rhai` scripted).
//! A refusal answers `"outcome": "failed"` (exit 10).

use serde_json::{json, Value};
use sig_blackboard::doc::Filter;
use sig_blackboard::policy::Policy;
use sig_blackboard::project::{self, Projection};
use sig_blackboard::store::{MemoryStore, Store};
use sig_blackboard::wal::{Integrity, Wal};
use sig_blackboard::{Board, Error};
use std::fs::OpenOptions;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const USAGE: &str =
    "usage: sig bb <put|get|update|delete|list|search|project|tail|replay|verify|repair|stats> \
[--board NAME] [--as SUBJECT] (see `sig bb` in crates/sig-cli/src/bb.rs)";

/// One invocation: the command and its operands (`positional`), and the options. `sig mcp`
/// builds it directly, so an operand is never read as a flag.
pub struct Args {
    pub positional: Vec<String>,
    pub board: String,
    pub subject: String,
    pub filters: Vec<Filter>,
    pub since: Option<u64>,
    pub limit: Option<usize>,
    pub rev: Option<u64>,
    pub n: usize,
    pub follow: bool,
}

impl Args {
    /// `cmd` with `operands` on the default board, as `owner`, without options.
    pub fn new(cmd: &str, operands: &[String]) -> Args {
        let mut positional = vec![cmd.to_string()];
        positional.extend_from_slice(operands);
        Args {
            positional,
            board: "default".into(),
            subject: "owner".into(),
            filters: vec![],
            since: None,
            limit: None,
            rev: None,
            n: 10,
            follow: false,
        }
    }
}

fn parse(args: &[String]) -> Result<Args, String> {
    let mut a = Args::new("", &[]);
    a.positional.clear();
    let mut it = args.iter();
    while let Some(x) = it.next() {
        let mut val = |flag: &str| {
            it.next()
                .cloned()
                .ok_or_else(|| format!("{flag} needs a value"))
        };
        let num = |s: String, flag: &str| {
            s.parse::<u64>()
                .map_err(|_| format!("{flag} needs a number"))
        };
        match x.as_str() {
            "--board" => a.board = val("--board")?,
            "--as" => a.subject = val("--as")?,
            "--filters" => {
                let v: Value = serde_json::from_str(&val("--filters")?)
                    .map_err(|e| format!("--filters: {e}"))?;
                a.filters = Filter::parse_all(Some(&v));
            }
            "--since" => a.since = Some(num(val("--since")?, "--since")?),
            "--limit" => a.limit = Some(num(val("--limit")?, "--limit")? as usize),
            "--rev" => a.rev = Some(num(val("--rev")?, "--rev")?),
            "-n" => a.n = num(val("-n")?, "-n")? as usize,
            "--follow" | "-f" => a.follow = true,
            _ => a.positional.push(x.clone()),
        }
    }
    Ok(a)
}

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}

fn json_arg(arg: Option<&String>, what: &str) -> Result<Value, String> {
    let text = match arg.map(String::as_str) {
        None => return Err(format!("{what} needed (JSON, or - for stdin)")),
        Some("-") => {
            let mut s = String::new();
            std::io::stdin()
                .read_to_string(&mut s)
                .map_err(|e| e.to_string())?;
            s
        }
        Some(s) => s.to_string(),
    };
    serde_json::from_str(&text).map_err(|e| format!("{what}: {e}"))
}

fn refused(e: Error) -> Value {
    json!({"outcome": "failed", "error": e.error, "ctx": e.ctx})
}

/// Our data file under `$SIG_HOME`, else the repository's `share/` default.
fn data_file(home: &Path, share: &Path, name: &str) -> PathBuf {
    let private = home.join("blackboard").join(name);
    if private.exists() {
        private
    } else {
        share.join("blackboard").join(name)
    }
}

fn load_policy(home: &Path, share: &Path) -> Result<Policy, String> {
    let path = data_file(home, share, "policy.yaml");
    let text = std::fs::read_to_string(&path).map_err(|e| format!("{}: {e}", path.display()))?;
    let p: Policy = serde_yaml::from_str(&text).map_err(|e| format!("{}: {e}", path.display()))?;
    p.validate()?;
    Ok(p)
}

pub(crate) struct Lock(PathBuf);

impl Lock {
    /// An exclusive lock file beside the WAL; a lock older than 30 s is taken as stale.
    pub(crate) fn take(wal: &Path) -> Result<Lock, String> {
        let path = wal.with_extension("lock");
        std::fs::create_dir_all(wal.parent().unwrap()).map_err(|e| e.to_string())?;
        for _ in 0..200 {
            match OpenOptions::new().write(true).create_new(true).open(&path) {
                Ok(_) => return Ok(Lock(path)),
                Err(_) => {
                    let stale = std::fs::metadata(&path)
                        .and_then(|m| m.modified())
                        .ok()
                        .and_then(|t| t.elapsed().ok())
                        .is_some_and(|age| age > Duration::from_secs(30));
                    if stale {
                        let _ = std::fs::remove_file(&path);
                    } else {
                        std::thread::sleep(Duration::from_millis(25));
                    }
                }
            }
        }
        Err(format!("wal_locked: {}", path.display()))
    }
}

impl Drop for Lock {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}

fn read_wal(path: &Path) -> Result<(Wal, Integrity), String> {
    match std::fs::read_to_string(path) {
        Ok(text) => Ok(Wal::parse(&text)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Wal::parse("")),
        Err(e) => Err(format!("{}: {e}", path.display())),
    }
}

/// Append the records committed after `from` and fsync.
fn append(path: &Path, wal: &Wal, from: u64) -> Result<(), String> {
    let lines = wal.lines_since(from);
    if lines.is_empty() {
        return Ok(());
    }
    std::fs::create_dir_all(path.parent().unwrap()).map_err(|e| e.to_string())?;
    let mut f = OpenOptions::new()
        .create(true)
        .append(true)
        .open(path)
        .map_err(|e| format!("{}: {e}", path.display()))?;
    let body: String = lines.iter().map(|l| format!("{l}\n")).collect();
    f.write_all(body.as_bytes()).map_err(|e| e.to_string())?;
    f.sync_all().map_err(|e| e.to_string())
}

/// Run `f` on board `name` replayed from its WAL, under the WAL's lock and policy, then
/// append what it committed. A broken WAL is refused before `f` runs (`sig bb repair`).
pub fn with_board<T>(
    home: &Path,
    share: &Path,
    name: &str,
    f: impl FnOnce(&mut Board<MemoryStore>) -> Result<T, String>,
) -> Result<T, String> {
    let path = home.join("blackboard").join(format!("{name}.wal.jsonl"));
    let _lock = Lock::take(&path)?;
    let (wal, integrity) = read_wal(&path)?;
    if !integrity.ok {
        return Err(format!(
            "wal_corrupt: {} (sig bb verify, then sig bb repair)",
            path.display()
        ));
    }
    let policy = load_policy(home, share)?;
    let (mut board, _) = Board::from_wal(MemoryStore::new(), Some(policy), wal);
    let before = board.wal.last_seq();
    let out = f(&mut board);
    append(&path, &board.wal, before + 1)?;
    out
}

pub fn main(home: &Path, share: &Path, args: &[String]) -> Result<Option<Value>, String> {
    exec(home, share, &parse(args)?)
}

/// Run one parsed invocation: replay the board's WAL, apply the operation under the policy,
/// append what it committed. `None` when the command printed its own output (`tail`).
pub fn exec(home: &Path, share: &Path, a: &Args) -> Result<Option<Value>, String> {
    if a.board.is_empty()
        || !a
            .board
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
    {
        return Err("--board: letters, digits, '-' and '_' only".into());
    }
    let cmd = a.positional.first().map(String::as_str).ok_or(USAGE)?;
    let path = home
        .join("blackboard")
        .join(format!("{}.wal.jsonl", a.board));
    let writes = matches!(cmd, "put" | "update" | "delete");
    let _lock = if writes || cmd == "repair" {
        Some(Lock::take(&path)?)
    } else {
        None
    };
    let (wal, integrity) = read_wal(&path)?;

    match cmd {
        "verify" => {
            let failed = !integrity.ok;
            return Ok(Some(
                json!({"wal": path, "integrity": integrity, "last_seq": wal.last_seq(),
                "head": wal.head(), "outcome": if failed { "failed" } else { "ok" }}),
            ));
        }
        "repair" => {
            if integrity.ok {
                return Ok(Some(
                    json!({"wal": path, "repaired": false, "last_seq": wal.last_seq()}),
                ));
            }
            let aside = path.with_extension(format!("corrupt-{}", now_ms()));
            std::fs::rename(&path, &aside).map_err(|e| e.to_string())?;
            append(&path, &wal, 1)?;
            return Ok(Some(
                json!({"wal": path, "repaired": true, "kept": wal.last_seq(),
                "set_aside": aside, "errors": integrity.errors}),
            ));
        }
        "tail" => return tail(&path, &wal, a.n, a.follow),
        _ => {}
    }
    if writes && !integrity.ok {
        return Ok(Some(
            json!({"outcome": "failed", "error": "wal_corrupt", "integrity": integrity,
            "next": "sig bb verify, then sig bb repair"}),
        ));
    }

    let policy = load_policy(home, share)?;
    let (mut board, replay) = Board::from_wal(MemoryStore::new(), Some(policy), wal);
    let before = board.wal.last_seq();
    let now = Some(now_ms());
    let s = a.subject.as_str();
    let arg = |i: usize, what: &str| {
        a.positional
            .get(i)
            .cloned()
            .ok_or_else(|| format!("{what} needed; {USAGE}"))
    };

    let answer = match cmd {
        "put" => match board.put(&json_arg(a.positional.get(1), "document")?, s, now) {
            Ok(w) => json!({"doc": w.doc, "wal_seq": w.wal_seq}),
            Err(e) => refused(e),
        },
        "get" => match board.get(&arg(1, "id")?, s, now) {
            Ok(Some(d)) => json!({"doc": d}),
            Ok(None) => refused(Error::not_found(&arg(1, "id")?)),
            Err(e) => refused(e),
        },
        "update" => match board.update(
            &arg(1, "id")?,
            &json_arg(a.positional.get(2), "patch")?,
            a.rev,
            s,
            now,
        ) {
            Ok(w) => json!({"doc": w.doc, "wal_seq": w.wal_seq}),
            Err(e) => refused(e),
        },
        "delete" => match board.delete(&arg(1, "id")?, s, now) {
            Ok(Some(w)) => json!({"deleted": w.doc.id, "wal_seq": w.wal_seq}),
            Ok(None) => refused(Error::not_found(&arg(1, "id")?)),
            Err(e) => refused(e),
        },
        "list" => {
            let page = board.list(&a.filters, a.since, a.limit, s, now);
            json!({"items": page.items, "pagination": page.pagination})
        }
        "search" => json!({"items": board.search(&arg(1, "query")?, &a.filters, a.limit, s, now)}),
        "project" => {
            let doc = match board.get(&arg(1, "id")?, s, now) {
                Ok(Some(d)) => d,
                Ok(None) => return Ok(Some(refused(Error::not_found(&arg(1, "id")?)))),
                Err(e) => return Ok(Some(refused(e))),
            };
            let specs_path = data_file(home, share, "projections.yaml");
            let text = std::fs::read_to_string(&specs_path)
                .map_err(|e| format!("{}: {e}", specs_path.display()))?;
            let spec: Value = serde_yaml::from_str(&text)
                .map_err(|e| format!("{}: {e}", specs_path.display()))?;
            let specs: Vec<Projection> = serde_json::from_value(spec["projections"].clone())
                .map_err(|e| format!("{}: {e}", specs_path.display()))?;
            let rows: Vec<Value> = specs
                .iter()
                .filter_map(|p| {
                    p.apply(&doc)
                        .map(|row| json!({"projection": p.name, "row": row}))
                })
                .collect();
            let rhai = rhai_projection(&data_file(home, share, "projections.rhai"), &doc)?;
            json!({"id": doc.id, "rows": rows, "rhai": rhai, "meili": project::to_meili(&doc),
                   "kuzu": project::to_kuzu(&doc)})
        }
        "replay" => {
            json!({"wal": path, "integrity": integrity, "replay": replay, "docs": board.store.len(),
            "head": board.wal.head(), "outcome": if integrity.ok { "ok" } else { "failed" }})
        }
        "stats" => {
            let mut st = board.stats();
            st["wal_path"] = json!(path);
            st["topics"] = topics(&board.find(&[], Some(sig_blackboard::board::MAX_SCAN), s, now));
            let (docs, bytes) = (st["docs"].as_u64(), st["memory_bytes"].as_u64());
            st["avg_doc_bytes"] = json!(match (docs, bytes) {
                (Some(d), Some(b)) if d > 0 => (b as f64 / d as f64 * 100.0).round() / 100.0,
                _ => 0.0,
            });
            st
        }
        _ => return Err(USAGE.into()),
    };
    append(&path, &board.wal, before + 1)?;
    Ok(Some(answer))
}

/// Documents and the last sequence per `ns:topic` (`Blackboard.ApiService`'s
/// `build_topic_statistics/0`), over the documents the subject may read.
fn topics(docs: &[sig_blackboard::doc::Doc]) -> Value {
    let mut by: std::collections::BTreeMap<String, (u64, u64)> = Default::default();
    for d in docs {
        let e = by.entry(format!("{}:{}", d.ns, d.bb_id)).or_default();
        *e = (e.0 + 1, e.1.max(d.seq));
    }
    json!(by
        .into_iter()
        .map(|(k, (count, last_seq))| (k, json!({"count": count, "last_seq": last_seq})))
        .collect::<serde_json::Map<_, _>>())
}

/// `project(doc)` from the Rhai rules file, when there is one: a row, or `null` when the script
/// skips the document. The engine has no I/O and a bounded number of operations.
fn rhai_projection(path: &Path, doc: &sig_blackboard::Doc) -> Result<Value, String> {
    if !path.exists() {
        return Ok(Value::Null);
    }
    let mut engine = rhai::Engine::new();
    engine.set_max_operations(100_000);
    engine.on_print(|_| {});
    let ast = engine
        .compile_file(path.to_path_buf())
        .map_err(|e| format!("{}: {e}", path.display()))?;
    let arg = rhai::serde::to_dynamic(doc).map_err(|e| e.to_string())?;
    let out: rhai::Dynamic = engine
        .call_fn(&mut rhai::Scope::new(), &ast, "project", (arg,))
        .map_err(|e| format!("{}: project: {e}", path.display()))?;
    if out.is_unit() {
        return Ok(Value::Null);
    }
    rhai::serde::from_dynamic(&out).map_err(|e| format!("{}: project: {e}", path.display()))
}

fn tail(path: &Path, wal: &Wal, n: usize, follow: bool) -> Result<Option<Value>, String> {
    let lines = wal.lines_since(1);
    for l in &lines[lines.len().saturating_sub(n)..] {
        println!("{l}");
    }
    if !follow {
        return Ok(None);
    }
    let mut seen = std::fs::metadata(path).map_or(0, |m| m.len());
    let mut partial = String::new();
    loop {
        std::thread::sleep(Duration::from_millis(500));
        let len = std::fs::metadata(path).map_or(0, |m| m.len());
        if len < seen {
            seen = 0; // rewritten (repair): start again from its beginning
        }
        if len > seen {
            let mut f = std::fs::File::open(path).map_err(|e| e.to_string())?;
            std::io::Seek::seek(&mut f, std::io::SeekFrom::Start(seen))
                .map_err(|e| e.to_string())?;
            let mut chunk = String::new();
            f.read_to_string(&mut chunk).map_err(|e| e.to_string())?;
            seen = len;
            partial.push_str(&chunk);
            while let Some(i) = partial.find('\n') {
                let line: String = partial.drain(..=i).collect();
                println!("{}", line.trim_end());
            }
            std::io::stdout().flush().ok();
        }
    }
}
