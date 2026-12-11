//! The blackboard behind one JSON request and one JSON answer: the `bb.*` operations
//! sig-core's `eval` routes here, natively and through the wasm32 C ABI, so a browser tab
//! runs a live blackboard.
//!
//! Boards are named (`"board"`, default `default`) and live as long as their [`Boards`].
//! Common fields: `now` (Unix ms; the board's clock is reused when absent) and `as` (the
//! acting subject for the policy, default `anonymous`). A refused operation answers
//! `{"ok": false, "error": <code>, "ctx": {...}}`; a malformed request is an `Err`.

use crate::board::{Board, Written};
use crate::bus::Scope;
use crate::doc::{Doc, Filter};
use crate::log::Msg;
use crate::policy::Policy;
use crate::project::{self, Projection};
use crate::store::MemoryStore;
use crate::wal::Wal;
use crate::Error;
use serde_json::{json, Value};
use std::collections::BTreeMap;

/// The `bb.*` contract; additive changes keep the major.
pub const CONTRACT: &str = "sig.blackboard/1";

/// Every operation, with what it does: the contract a caller reads from `bb.contract`.
pub const OPS: &[(&str, &str)] = &[
    ("bb.contract", "this list and the contract version"),
    ("bb.reset", "a new empty board, optionally with a policy"),
    (
        "bb.put",
        "create or replace a document (policy, WAL, store, bus)",
    ),
    ("bb.get", "a document by id"),
    (
        "bb.update",
        "CAS-guarded merge of value and indexes, rev + 1",
    ),
    ("bb.delete", "delete a document by id"),
    ("bb.match", "documents matching filters, bounded"),
    ("bb.list", "one page of documents with pagination"),
    ("bb.search", "documents whose text holds every query term"),
    (
        "bb.subscribe",
        "a subscription by topic and/or namespace pattern",
    ),
    ("bb.unsubscribe", "end a subscription"),
    (
        "bb.drain",
        "the events a subscription received, oldest first",
    ),
    ("bb.emit", "append a message to the (ns, topic) log"),
    (
        "bb.fetch",
        "messages of a (ns, topic) after a sequence, or the latest",
    ),
    ("bb.kv.write", "set a keyed value"),
    ("bb.kv.read", "read a keyed value"),
    ("bb.kv.delete", "delete a keyed value"),
    ("bb.gc", "remove expired documents and messages"),
    ("bb.wal", "the WAL as JSON lines, from a sequence"),
    ("bb.replay", "rebuild a board from WAL JSON lines"),
    ("bb.verify", "the integrity report of WAL JSON lines"),
    (
        "bb.project",
        "a document's search, graph or declared projection",
    ),
    ("bb.stats", "counts, WAL head, subscribers"),
];

#[derive(Debug, Default)]
pub struct Boards(BTreeMap<String, Board<MemoryStore>>);

impl Boards {
    pub const fn new() -> Self {
        Boards(BTreeMap::new())
    }
    pub fn board(&mut self, name: &str) -> &mut Board<MemoryStore> {
        self.0.entry(name.to_string()).or_default()
    }
    pub fn insert(&mut self, name: &str, board: Board<MemoryStore>) {
        self.0.insert(name.to_string(), board);
    }
}

fn refused(e: Error) -> Value {
    json!({"ok": false, "error": e.error, "ctx": e.ctx})
}

fn written(r: Result<Written, Error>) -> Value {
    match r {
        Ok(w) => json!({"ok": true, "doc": w.doc, "wal_seq": w.wal_seq}),
        Err(e) => refused(e),
    }
}

fn msg(m: Msg) -> Value {
    json!({"ok": true, "message": m})
}

fn need<'a>(req: &'a Value, k: &str) -> Result<&'a Value, String> {
    req.get(k).filter(|v| !v.is_null()).ok_or_else(|| {
        format!(
            "bad_request: {} needs {k}",
            req["op"].as_str().unwrap_or("?")
        )
    })
}

fn need_str<'a>(req: &'a Value, k: &str) -> Result<&'a str, String> {
    need(req, k)?
        .as_str()
        .ok_or_else(|| format!("bad_request: {k} must be a string"))
}

fn opt_usize(req: &Value, k: &str) -> Option<usize> {
    req.get(k).and_then(Value::as_u64).map(|n| n as usize)
}

fn parse_policy(v: Option<&Value>) -> Result<Option<Policy>, String> {
    match v {
        None | Some(Value::Null) => Ok(None),
        Some(p) => {
            let p: Policy = serde_json::from_value(p.clone())
                .map_err(|e| format!("bad_request: policy: {e}"))?;
            p.validate().map_err(|e| format!("bad_request: {e}"))?;
            Ok(Some(p))
        }
    }
}

fn wal_text(req: &Value) -> Result<String, String> {
    match need(req, "wal")? {
        Value::String(s) => Ok(s.clone()),
        Value::Array(lines) => Ok(lines
            .iter()
            .map(|l| {
                l.as_str()
                    .map(str::to_owned)
                    .unwrap_or_else(|| project::canonical(l))
                    + "\n"
            })
            .collect()),
        _ => Err("bad_request: wal must be JSON lines (a string or an array)".into()),
    }
}

/// Evaluate one `bb.*` request against the boards.
pub fn eval(boards: &mut Boards, req: &Value) -> Result<Value, String> {
    let op = need_str(req, "op")?;
    let name = req
        .get("board")
        .and_then(Value::as_str)
        .unwrap_or("default");
    let now = req.get("now").and_then(Value::as_i64);
    let subject = req.get("as").and_then(Value::as_str).unwrap_or("anonymous");
    let filters = Filter::parse_all(req.get("filters"));
    Ok(match op {
        "bb.contract" => json!({"contract": CONTRACT,
            "ops": OPS.iter().map(|(o, d)| json!({"op": o, "does": d})).collect::<Vec<_>>()}),
        "bb.reset" => {
            let policy = parse_policy(req.get("policy"))?;
            boards.insert(name, Board::new(MemoryStore::new(), policy));
            json!({"ok": true, "board": name})
        }
        "bb.put" => written(boards.board(name).put(need(req, "doc")?, subject, now)),
        "bb.get" => match boards.board(name).get(need_str(req, "id")?, subject, now) {
            Ok(Some(d)) => json!({"ok": true, "doc": d}),
            Ok(None) => refused(Error::not_found(need_str(req, "id")?)),
            Err(e) => refused(e),
        },
        "bb.update" => {
            let pre = req.get("precondition_rev").and_then(Value::as_u64);
            written(boards.board(name).update(
                need_str(req, "id")?,
                need(req, "patch")?,
                pre,
                subject,
                now,
            ))
        }
        "bb.delete" => match boards
            .board(name)
            .delete(need_str(req, "id")?, subject, now)
        {
            Ok(Some(w)) => json!({"ok": true, "wal_seq": w.wal_seq}),
            Ok(None) => refused(Error::not_found(need_str(req, "id")?)),
            Err(e) => refused(e),
        },
        "bb.match" => {
            let items = boards
                .board(name)
                .find(&filters, opt_usize(req, "limit"), subject, now);
            json!({"ok": true, "items": items})
        }
        "bb.list" => {
            let since = req.get("since_seq").and_then(Value::as_u64);
            let page =
                boards
                    .board(name)
                    .list(&filters, since, opt_usize(req, "limit"), subject, now);
            json!({"ok": true, "items": page.items, "pagination": page.pagination})
        }
        "bb.search" => {
            let query = req.get("query").and_then(Value::as_str).unwrap_or("");
            let items =
                boards
                    .board(name)
                    .search(query, &filters, opt_usize(req, "limit"), subject, now);
            json!({"ok": true, "items": items})
        }
        "bb.subscribe" => {
            let scope = Scope {
                topic: req.get("topic").and_then(Value::as_str).map(str::to_owned),
                ns: req.get("ns").and_then(Value::as_str).map(str::to_owned),
            };
            match boards.board(name).subscribe(scope, subject) {
                Ok(sub) => json!({"ok": true, "sub": sub}),
                Err(e) => refused(e),
            }
        }
        "bb.unsubscribe" => {
            let sub = need(req, "sub")?
                .as_u64()
                .ok_or("bad_request: sub must be a number")?;
            json!({"ok": true, "was_live": boards.board(name).bus.unsubscribe(sub)})
        }
        "bb.drain" => {
            let sub = need(req, "sub")?
                .as_u64()
                .ok_or("bad_request: sub must be a number")?;
            let max = opt_usize(req, "max").unwrap_or(usize::MAX);
            match boards.board(name).bus.drain(sub, max) {
                Some(d) => json!({"ok": true, "events": d.events, "dropped": d.dropped}),
                None => refused(Error::not_found(&sub.to_string())),
            }
        }
        "bb.emit" => {
            let b = boards.board(name);
            let t = now.unwrap_or(b.now()).max(b.now());
            let ttl = req.get("ttl_ms").and_then(Value::as_i64).unwrap_or(0);
            let meta = req.get("meta").cloned().unwrap_or(Value::Null);
            let payload = req.get("payload").cloned().unwrap_or(Value::Null);
            msg(b.log.emit(
                need_str(req, "ns")?,
                need_str(req, "topic")?,
                payload,
                ttl,
                meta,
                t,
            ))
        }
        "bb.fetch" => {
            let since = req.get("since_seq").and_then(Value::as_i64);
            let (items, next) = boards.board(name).log.fetch(
                need_str(req, "ns")?,
                need_str(req, "topic")?,
                since,
                opt_usize(req, "limit"),
            );
            json!({"ok": true, "items": items, "next_seq": next})
        }
        "bb.kv.write" => {
            let b = boards.board(name);
            let t = now.unwrap_or(b.now()).max(b.now());
            msg(b
                .log
                .write(need_str(req, "key")?, need(req, "value")?.clone(), t))
        }
        "bb.kv.read" => match boards.board(name).log.read(need_str(req, "key")?) {
            Some(v) => json!({"ok": true, "value": v}),
            None => refused(Error::not_found(need_str(req, "key")?)),
        },
        "bb.kv.delete" => {
            let b = boards.board(name);
            let t = now.unwrap_or(b.now()).max(b.now());
            msg(b.log.delete(need_str(req, "key")?, t))
        }
        "bb.gc" => json!({"ok": true, "removed": boards.board(name).collect_garbage(now)}),
        "bb.wal" => {
            let b = boards.board(name);
            let from = req.get("from").and_then(Value::as_u64).unwrap_or(1);
            json!({"ok": true, "lines": b.wal.lines_since(from), "last_seq": b.wal.last_seq(), "head": b.wal.head()})
        }
        "bb.replay" => {
            let (wal, integrity) = Wal::parse(&wal_text(req)?);
            let policy = parse_policy(req.get("policy"))?;
            let (board, replay) = Board::from_wal(MemoryStore::new(), policy, wal);
            let docs = board.store_len();
            boards.insert(name, board);
            json!({"ok": integrity.ok, "integrity": integrity, "replay": replay, "docs": docs})
        }
        "bb.verify" => {
            let (_, integrity) = Wal::parse(&wal_text(req)?);
            json!({"ok": integrity.ok, "integrity": integrity})
        }
        "bb.project" => {
            let b = boards.board(name);
            let doc: Doc = match req.get("doc") {
                Some(d) if !d.is_null() => serde_json::from_value(d.clone())
                    .map_err(|e| format!("bad_request: doc: {e}"))?,
                _ => match b.get(need_str(req, "id")?, subject, now) {
                    Ok(Some(d)) => d,
                    Ok(None) => return Ok(refused(Error::not_found(need_str(req, "id")?))),
                    Err(e) => return Ok(refused(e)),
                },
            };
            let target = req.get("target").and_then(Value::as_str).unwrap_or("meili");
            let out = match target {
                "meili" => project::to_meili(&doc),
                "meili_delete" => project::to_meili_delete(&doc),
                "kuzu" => json!(project::to_kuzu(&doc)),
                "kuzu_delete" => json!(project::to_kuzu_delete(&doc)),
                "fields" => {
                    json!({"fields": project::index_fields(&doc), "tags": project::search_tags(&doc)})
                }
                "spec" => {
                    let specs: Vec<Projection> =
                        serde_json::from_value(need(req, "projections")?.clone())
                            .map_err(|e| format!("bad_request: projections: {e}"))?;
                    let rows: Vec<Value> = specs
                        .iter()
                        .filter_map(|p| {
                            p.apply(&doc)
                                .map(|row| json!({"projection": p.name, "row": row}))
                        })
                        .collect();
                    json!(rows)
                }
                other => return Err(format!("bad_request: unknown projection target {other}")),
            };
            json!({"ok": true, "target": target, "projection": out})
        }
        "bb.stats" => {
            let mut s = boards.board(name).stats();
            s["ok"] = json!(true);
            s
        }
        other => return Err(format!("bad_request: unknown op {other}")),
    })
}

impl Board<MemoryStore> {
    fn store_len(&self) -> usize {
        use crate::store::Store;
        self.store.len()
    }
}
