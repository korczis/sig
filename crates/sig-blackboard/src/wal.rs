//! The write-ahead log (`Blackboard.Wal`, `Blackboard.Wal.Memory`): the source of truth for
//! committed mutations. Append-only, strictly increasing sequence numbers from 1, replay in
//! order over an inclusive window, and integrity: every record carries `sum`, the SHA-256 of
//! the previous record's sum and its own canonical body, so an edited, reordered, dropped or
//! torn record is found by [`Wal::integrity`] and [`Wal::parse`].
//!
//! The serialised form is JSON Lines, one canonical record per line: the host appends lines
//! to a file, the browser keeps them in memory, both replay the same way.
//!
//! port: Blackboard.Wal, Blackboard.Wal.Memory

use crate::doc::Doc;
use crate::project::canonical;
use crate::sha256_hex;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::BTreeMap;

/// The chain's start: the `prev` of record 1.
pub const GENESIS: &str = "genesis";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Op {
    Upsert,
    Create,
    Update,
    Delete,
    Expire,
}

impl Op {
    pub fn is_removal(self) -> bool {
        matches!(self, Op::Delete | Op::Expire)
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WalEvent {
    pub op: Op,
    /// `{bb_id}:{id}:{rev}`, the event's identity for downstream de-duplication.
    pub key: String,
    pub doc: Doc,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WalRecord {
    pub seq: u64,
    /// When it was committed (Unix ms): the time a replay applies it at.
    pub ts: i64,
    pub event: WalEvent,
    /// The caller's idempotency key, when one was given.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub idempotency_key: Option<String>,
    pub sum: String,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Replay {
    pub from: u64,
    pub to: u64,
    pub count: u64,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Integrity {
    pub ok: bool,
    pub last_good_seq: u64,
    pub errors: Vec<Value>,
}

#[derive(Debug, Clone, Default)]
pub struct Wal {
    records: Vec<WalRecord>,
    /// Explicit idempotency keys -> the seq they were first committed at.
    idempotency: BTreeMap<String, u64>,
}

fn checksum(prev: &str, seq: u64, ts: i64, event: &WalEvent, key: Option<&str>) -> String {
    let mut body = json!({"seq": seq, "ts": ts, "event": event});
    if let Some(k) = key {
        body["idempotency_key"] = json!(k);
    }
    sha256_hex(format!("{prev}\n{}", canonical(&body)).as_bytes())
}

impl Wal {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn last_seq(&self) -> u64 {
        self.records.last().map_or(0, |r| r.seq)
    }

    /// The last record's sum, or [`GENESIS`].
    pub fn head(&self) -> &str {
        self.records.last().map_or(GENESIS, |r| r.sum.as_str())
    }

    pub fn records(&self) -> &[WalRecord] {
        &self.records
    }

    /// Append one event; returns its seq. With an idempotency key already committed, nothing
    /// is appended and the original seq is returned.
    pub fn append(&mut self, event: WalEvent, ts: i64, idempotency_key: Option<&str>) -> u64 {
        if let Some(seq) = idempotency_key.and_then(|k| self.idempotency.get(k)) {
            return *seq;
        }
        let seq = self.last_seq() + 1;
        let sum = checksum(self.head(), seq, ts, &event, idempotency_key);
        self.records.push(WalRecord {
            seq,
            ts,
            event,
            idempotency_key: idempotency_key.map(str::to_owned),
            sum,
        });
        if let Some(k) = idempotency_key {
            self.idempotency.insert(k.to_string(), seq);
        }
        seq
    }

    /// `replay/4`: every record with `from <= seq <= min(to, last)`, in order, once. A window
    /// that starts past the end replays nothing and reports `to == from`.
    pub fn replay(
        &self,
        from: u64,
        to: Option<u64>,
        mut handler: impl FnMut(&WalRecord),
    ) -> Replay {
        let last = self.last_seq();
        let end = to.map_or(last, |t| t.min(last));
        if from > end {
            return Replay {
                from,
                to: from,
                count: 0,
            };
        }
        let mut count = 0;
        for r in self
            .records
            .iter()
            .filter(|r| r.seq >= from && r.seq <= end)
        {
            handler(r);
            count += 1;
        }
        Replay {
            from,
            to: end,
            count,
        }
    }

    /// `integrity_check/1`: recompute the chain.
    pub fn integrity(&self) -> Integrity {
        let mut prev = GENESIS.to_string();
        let mut last_good = 0;
        let mut errors = vec![];
        for (i, r) in self.records.iter().enumerate() {
            if r.seq != i as u64 + 1 {
                errors.push(json!({"seq": r.seq, "reason": "sequence_gap", "expected": i + 1}));
                break;
            }
            if checksum(&prev, r.seq, r.ts, &r.event, r.idempotency_key.as_deref()) != r.sum {
                errors.push(json!({"seq": r.seq, "reason": "checksum_mismatch"}));
                break;
            }
            prev = r.sum.clone();
            last_good = r.seq;
        }
        Integrity {
            ok: errors.is_empty(),
            last_good_seq: last_good,
            errors,
        }
    }

    /// `snapshot/2`: the cutover is the last committed seq.
    pub fn snapshot(&self) -> Value {
        json!({
            "cutover_seq": self.last_seq(),
            "created_at": self.records.last().map_or(0, |r| r.ts),
            "bytes": self.to_jsonl().len(),
        })
    }

    /// `describe/0`.
    pub fn describe(&self, path: &str) -> Value {
        json!({"engine": "jsonl", "path": path, "segment_bytes": 0,
               "last_seq": self.last_seq(), "head": self.head()})
    }

    /// One record as its canonical JSON line (no newline).
    pub fn line(record: &WalRecord) -> String {
        canonical(&serde_json::to_value(record).unwrap_or(Value::Null))
    }

    pub fn lines_since(&self, from: u64) -> Vec<String> {
        self.records
            .iter()
            .filter(|r| r.seq >= from)
            .map(Wal::line)
            .collect()
    }

    pub fn to_jsonl(&self) -> String {
        self.records.iter().map(|r| Wal::line(r) + "\n").collect()
    }

    /// Read JSON Lines back. The log is kept up to the first record that does not parse, is
    /// out of sequence or fails its checksum; the report names it. Blank lines are skipped.
    pub fn parse(text: &str) -> (Wal, Integrity) {
        let mut wal = Wal::new();
        let mut errors = vec![];
        for (n, line) in text
            .lines()
            .enumerate()
            .filter(|(_, l)| !l.trim().is_empty())
        {
            let record: WalRecord = match serde_json::from_str(line) {
                Ok(r) => r,
                Err(e) => {
                    errors.push(
                        json!({"line": n + 1, "reason": "unparsable", "detail": e.to_string()}),
                    );
                    break;
                }
            };
            let expected = wal.last_seq() + 1;
            if record.seq != expected {
                errors.push(json!({"line": n + 1, "seq": record.seq, "reason": "sequence_gap", "expected": expected}));
                break;
            }
            let key = record.idempotency_key.as_deref();
            if checksum(wal.head(), record.seq, record.ts, &record.event, key) != record.sum {
                errors
                    .push(json!({"line": n + 1, "seq": record.seq, "reason": "checksum_mismatch"}));
                break;
            }
            if let Some(k) = &record.idempotency_key {
                wal.idempotency.insert(k.clone(), record.seq);
            }
            wal.records.push(record);
        }
        let report = Integrity {
            ok: errors.is_empty(),
            last_good_seq: wal.last_seq(),
            errors,
        };
        (wal, report)
    }
}
