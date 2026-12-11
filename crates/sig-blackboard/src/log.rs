//! The message log of `Blackboard.Storage.Ets` (`emit/1`, `fetch/3`, garbage collection)
//! and the keyed values of `Sig.Blackboard` over it (`post`/`write`, `read`, `delete`).
//!
//! A message is appended under `(ns, topic)` with the next sequence number of that pair; the
//! newest [`HOT_LIMIT`] per pair are also kept in a hot cache. `fetch` with `since_seq` reads
//! the log after it, otherwise the latest from the hot cache; `limit` defaults to 100 and is
//! capped at [`FETCH_MAX`]. A message with `ttl_ms > 0` expires `ttl_ms` after insertion and
//! leaves log and cache at the next collection.
//!
//! Keyed values are one topic per key in the [`KEYED_NS`] namespace: the latest message is the
//! value, a `null` tombstone deletes it.
//!
//! port: Sig.Blackboard

use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{BTreeMap, VecDeque};

pub const HOT_LIMIT: usize = 200;
pub const FETCH_MAX: usize = 500;
pub const FETCH_DEFAULT: usize = 100;
pub const KEYED_NS: &str = "sig:blackboard";

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Msg {
    pub id: String,
    pub ns: String,
    pub topic: String,
    pub seq: u64,
    pub inserted_at: i64,
    pub ttl_ms: i64,
    pub meta: Value,
    pub payload: Value,
}

impl Msg {
    pub fn expired(&self, now: i64) -> bool {
        self.ttl_ms > 0 && self.inserted_at + self.ttl_ms < now
    }
}

type Key = (String, String);

#[derive(Debug, Clone, Default)]
pub struct MessageLog {
    log: BTreeMap<(String, String, u64), Msg>,
    seqs: BTreeMap<Key, u64>,
    hot: BTreeMap<Key, VecDeque<Msg>>,
    ids: u64,
}

impl MessageLog {
    pub fn new() -> Self {
        Self::default()
    }

    /// `emit/1`.
    pub fn emit(
        &mut self,
        ns: &str,
        topic: &str,
        payload: Value,
        ttl_ms: i64,
        meta: Value,
        now: i64,
    ) -> Msg {
        let key = (ns.to_string(), topic.to_string());
        let seq = self.seqs.entry(key.clone()).or_insert(0);
        *seq += 1;
        self.ids += 1;
        let msg = Msg {
            id: format!(
                "m{}{}",
                crate::base36(now.max(0) as u64),
                crate::base36(self.ids)
            ),
            ns: key.0.clone(),
            topic: key.1.clone(),
            seq: *seq,
            inserted_at: now,
            ttl_ms: ttl_ms.max(0),
            meta: if meta.is_null() {
                Value::Object(Default::default())
            } else {
                meta
            },
            payload,
        };
        self.log
            .insert((key.0.clone(), key.1.clone(), msg.seq), msg.clone());
        let hot = self.hot.entry(key).or_default();
        hot.push_back(msg.clone());
        while hot.len() > HOT_LIMIT {
            hot.pop_front();
        }
        msg
    }

    /// `fetch/3`: `(items, next_seq)`, `next_seq` being one past the pair's last sequence.
    pub fn fetch(
        &self,
        ns: &str,
        topic: &str,
        since_seq: Option<i64>,
        limit: Option<usize>,
    ) -> (Vec<Msg>, u64) {
        let limit = limit.unwrap_or(FETCH_DEFAULT).min(FETCH_MAX);
        let key = (ns.to_string(), topic.to_string());
        let next = self.seqs.get(&key).copied().unwrap_or(0) + 1;
        let items = match since_seq {
            Some(since) if since >= 0 => self
                .log
                .range((key.0.clone(), key.1.clone(), since as u64 + 1)..)
                .take_while(|((n, t, _), _)| *n == key.0 && *t == key.1)
                .map(|(_, m)| m.clone())
                .take(limit)
                .collect(),
            _ => {
                let hot = self.hot.get(&key).cloned().unwrap_or_default();
                let skip = hot.len().saturating_sub(limit);
                hot.into_iter().skip(skip).collect()
            }
        };
        (items, next)
    }

    /// Every message in a namespace, by topic then sequence.
    pub fn list_ns(&self, ns: &str) -> Vec<Msg> {
        self.log
            .iter()
            .filter(|((n, _, _), _)| n == ns)
            .map(|(_, m)| m.clone())
            .collect()
    }

    /// Remove expired messages from log and hot cache; returns how many left the log.
    pub fn collect(&mut self, now: i64) -> usize {
        let before = self.log.len();
        self.log.retain(|_, m| !m.expired(now));
        for q in self.hot.values_mut() {
            q.retain(|m| !m.expired(now));
        }
        before - self.log.len()
    }

    pub fn len(&self) -> usize {
        self.log.len()
    }

    pub fn is_empty(&self) -> bool {
        self.log.is_empty()
    }

    /// `Sig.Blackboard.post/2`: the latest value written under `key` is its value.
    pub fn write(&mut self, key: &str, value: Value, now: i64) -> Msg {
        self.emit(KEYED_NS, key, value, 0, Value::Null, now)
    }

    /// `Sig.Blackboard.read/1`: the latest value, unless never written or deleted.
    pub fn read(&self, key: &str) -> Option<Value> {
        let (items, _) = self.fetch(KEYED_NS, key, None, Some(1));
        items
            .into_iter()
            .next()
            .map(|m| m.payload)
            .filter(|v| !v.is_null())
    }

    /// `Sig.Blackboard.delete/1`: a `null` tombstone.
    pub fn delete(&mut self, key: &str, now: i64) -> Msg {
        self.write(key, Value::Null, now)
    }
}
