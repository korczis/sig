//! The `Blackboard.Storage` contract and its in-memory implementation, with the semantics of
//! `Blackboard.Storage.Ets`'s document store: documents kept whole by `id`; a new document
//! gets the next sequence number within its `(ns, bb_id)` and its insertion time, an update
//! keeps both; reads and scans skip expired documents; a scan is oldest first and bounded.
//!
//! The store is a derived view: [`crate::Board`] writes the WAL first and rebuilds the store
//! from it on replay.
//!
//! port: Blackboard.Storage, Blackboard.Storage.Ets

use crate::doc::{Doc, Filter};
use crate::wal::Op;
use crate::Error;
use serde_json::{json, Value};
use std::collections::BTreeMap;

/// The default bound of one scan, as the ETS store's `match/2`.
pub const DEFAULT_LIMIT: usize = 100;

pub trait Store {
    /// The document, unless absent, or expired and `include_expired` is false.
    fn read(&self, id: &str, now: i64, include_expired: bool) -> Option<Doc>;
    /// Insert or replace; returns the document as stored (with `seq` and `inserted_at`).
    /// An empty id is refused (`invalid`, `missing_id`).
    fn upsert(&mut self, doc: Doc, now: i64) -> Result<Doc, Error>;
    /// Whether there was a document to delete.
    fn delete(&mut self, id: &str) -> bool;
    /// Every live document, oldest first (`inserted_at`, then `seq`, then insertion order).
    fn scan(&self, now: i64) -> Vec<Doc>;
    /// Ids of stored documents whose TTL has passed.
    fn expired_ids(&self, now: i64) -> Vec<String>;
    /// Drop every document and sequence counter (the empty snapshot).
    fn reset(&mut self);
    /// Stored documents, expired ones included.
    fn len(&self) -> usize;
    fn is_empty(&self) -> bool {
        self.len() == 0
    }
    fn engine(&self) -> &'static str;

    /// `match/2`: every filter must hold. With `since_seq` the first `limit` after it,
    /// otherwise the latest `limit`, oldest first either way.
    fn matching(&self, filters: &[Filter], limit: usize, now: i64) -> Vec<Doc> {
        let docs: Vec<Doc> = self
            .scan(now)
            .into_iter()
            .filter(|d| filters.iter().all(|f| f.matches(d)))
            .collect();
        if filters.iter().any(|f| matches!(f, Filter::SinceSeq(_))) {
            docs.into_iter().take(limit).collect()
        } else {
            let skip = docs.len().saturating_sub(limit);
            docs.into_iter().skip(skip).collect()
        }
    }

    /// `apply_event/2`: one WAL event, in WAL order, at the event's time. Upserts are
    /// idempotent; deleting an absent document is not an error.
    fn apply(&mut self, op: Op, doc: &Doc, ts: i64) -> Result<(), Error> {
        if op.is_removal() {
            self.delete(&doc.id);
            Ok(())
        } else {
            self.upsert(doc.clone(), ts).map(|_| ())
        }
    }

    /// `stats/0`: document count and an estimate of the bytes held (serialised size).
    fn stats(&self, now: i64) -> Value {
        let bytes: usize = self
            .scan(now)
            .iter()
            .map(|d| serde_json::to_vec(d).map_or(0, |b| b.len()))
            .sum();
        json!({"docs": self.len(), "memory_bytes": bytes, "engine": self.engine()})
    }
}

#[derive(Debug, Clone, Default)]
pub struct MemoryStore {
    /// id -> (insertion order, document)
    docs: BTreeMap<String, (u64, Doc)>,
    /// (ns, bb_id) -> last sequence number
    seqs: BTreeMap<(String, String), u64>,
    order: u64,
}

impl MemoryStore {
    pub fn new() -> Self {
        Self::default()
    }

    /// Store a JSON map as `Blackboard.Storage.Ets.upsert/2` does: any map with an id.
    pub fn upsert_value(&mut self, v: &Value, now: i64) -> Result<Doc, Error> {
        let doc = Doc::from_stored(v)?;
        self.upsert(doc, now)
    }
}

impl Store for MemoryStore {
    fn read(&self, id: &str, now: i64, include_expired: bool) -> Option<Doc> {
        let (_, d) = self.docs.get(id)?;
        (include_expired || !d.expired(now)).then(|| d.clone())
    }

    fn upsert(&mut self, mut doc: Doc, now: i64) -> Result<Doc, Error> {
        if doc.id.is_empty() {
            return Err(Error::invalid("missing_id"));
        }
        let order = match self.docs.get(&doc.id) {
            Some((order, old)) => {
                doc.seq = old.seq;
                doc.inserted_at = old.inserted_at;
                *order
            }
            None => {
                let seq = self
                    .seqs
                    .entry((doc.ns.clone(), doc.bb_id.clone()))
                    .or_insert(0);
                *seq += 1;
                doc.seq = *seq;
                doc.inserted_at = now;
                self.order += 1;
                self.order
            }
        };
        self.docs.insert(doc.id.clone(), (order, doc.clone()));
        Ok(doc)
    }

    fn delete(&mut self, id: &str) -> bool {
        self.docs.remove(id).is_some()
    }

    fn scan(&self, now: i64) -> Vec<Doc> {
        let mut live: Vec<&(u64, Doc)> = self
            .docs
            .values()
            .filter(|(_, d)| !d.expired(now))
            .collect();
        live.sort_by_key(|(order, d)| (d.inserted_at, d.seq, *order));
        live.into_iter().map(|(_, d)| d.clone()).collect()
    }

    fn expired_ids(&self, now: i64) -> Vec<String> {
        self.docs
            .values()
            .filter(|(_, d)| d.expired(now))
            .map(|(_, d)| d.id.clone())
            .collect()
    }

    fn reset(&mut self) {
        self.docs.clear();
        self.seqs.clear();
    }

    fn len(&self) -> usize {
        self.docs.len()
    }

    fn engine(&self) -> &'static str {
        "memory"
    }
}
