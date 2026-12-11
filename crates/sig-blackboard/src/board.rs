//! `Blackboard.Core.Ets` and the `Blackboard` facade: one board instance composing a store, the
//! WAL, the bus, the message log and an optional policy. A write is authorised, then
//! committed to the WAL, then applied to the store, then published, in that order; the
//! store can always be rebuilt from the WAL ([`Board::from_wal`]).
//!
//! The clock is the caller's: every call takes `now` (Unix ms) or reuses the last one, and
//! the board never moves its clock backwards, so `updated_at` orders the updates it makes.
//!
//! port: Blackboard.Core, Blackboard.Core.Ets, Blackboard.Api, Blackboard.Server

use crate::bus::{Bus, Event, Scope};
use crate::doc::{Doc, Filter};
use crate::log::MessageLog;
use crate::policy::{Action, Effect, Policy, Resource};
use crate::project;
use crate::store::{MemoryStore, Store, DEFAULT_LIMIT};
use crate::wal::{Integrity, Op, Replay, Wal, WalEvent};
use crate::{Code, Error};
use serde::Serialize;
use serde_json::{json, Map, Value};

/// The upper bound of one listing scan (`Blackboard.ApiService`'s `@max_scan`).
pub const MAX_SCAN: usize = 100_000;
/// `bb.list`'s default page and its cap (`query_messages/1`).
pub const PAGE_DEFAULT: usize = 100;
pub const PAGE_MAX: usize = 500;

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Written {
    pub doc: Doc,
    pub wal_seq: u64,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Page {
    pub items: Vec<Doc>,
    pub pagination: Value,
}

#[derive(Debug, Clone)]
pub struct Board<S: Store = MemoryStore> {
    pub store: S,
    pub wal: Wal,
    pub bus: Bus,
    pub log: MessageLog,
    pub policy: Option<Policy>,
    clock: i64,
}

impl Default for Board<MemoryStore> {
    fn default() -> Self {
        Board::new(MemoryStore::new(), None)
    }
}

fn resource(doc: &Doc) -> Resource<'_> {
    Resource {
        ns: Some(&doc.ns),
        bb: Some(&doc.bb_id),
    }
}

impl<S: Store> Board<S> {
    pub fn new(store: S, policy: Option<Policy>) -> Self {
        Board {
            store,
            wal: Wal::new(),
            bus: Bus::new(),
            log: MessageLog::new(),
            policy,
            clock: 0,
        }
    }

    /// Rebuild a board from a WAL: the store is reset and every record is applied at its own
    /// time, so sequence numbers and insertion times come back as they were.
    pub fn from_wal(store: S, policy: Option<Policy>, wal: Wal) -> (Self, Replay) {
        let mut b = Board::new(store, policy);
        b.wal = wal;
        let replay = b.rebuild();
        (b, replay)
    }

    /// `rebuild!/2`: drop the store, replay the whole WAL into it.
    pub fn rebuild(&mut self) -> Replay {
        self.store.reset();
        let (store, clock) = (&mut self.store, &mut self.clock);
        self.wal.replay(0, None, |r| {
            // A record the store refuses was refused when it was written too.
            let _ = store.apply(r.event.op, &r.event.doc, r.ts);
            *clock = (*clock).max(r.ts);
        })
    }

    pub fn integrity(&self) -> Integrity {
        self.wal.integrity()
    }

    pub fn now(&self) -> i64 {
        self.clock
    }

    fn tick(&mut self, now: Option<i64>) -> i64 {
        self.clock = now.unwrap_or(self.clock).max(self.clock);
        self.clock
    }

    fn authorize(&self, action: Action, subject: &str, res: Resource) -> Result<(), Error> {
        match &self.policy {
            None => Ok(()),
            Some(p) => p.authorize(action, subject, res),
        }
    }

    fn may(&self, action: Action, subject: &str, doc: &Doc) -> bool {
        self.policy
            .as_ref()
            .is_none_or(|p| p.decide(action, subject, resource(doc)).effect == Effect::Allow)
    }

    fn commit(&mut self, op: Op, doc: Doc, now: i64) -> Result<Written, Error> {
        if doc.id.is_empty() {
            return Err(Error::invalid("missing_id"));
        }
        let key = format!("{}:{}:{}", doc.bb_id, doc.id, doc.meta.rev);
        let event = WalEvent {
            op,
            key: key.clone(),
            doc: doc.clone(),
        };
        let wal_seq = self.wal.append(event, now, None);
        let doc = if op.is_removal() {
            self.store.delete(&doc.id);
            doc
        } else {
            self.store.upsert(doc, now)?
        };
        self.bus.publish(&Event {
            topic: Bus::topic_for(&doc.bb_id),
            key: doc.id.clone(),
            op,
            doc: doc.clone(),
            wal_seq,
        });
        Ok(Written { doc, wal_seq })
    }

    /// `put/2`: create or replace a document (`Blackboard.post_message/3` and friends).
    pub fn put(
        &mut self,
        input: &Value,
        subject: &str,
        now: Option<i64>,
    ) -> Result<Written, Error> {
        let now = self.tick(now);
        let next = self.wal.last_seq() + 1;
        let doc = Doc::normalize(input, now, |bb| {
            format!(
                "msg~{}~{}{}",
                project::ids::to_slug(bb),
                crate::base36(now.max(0) as u64),
                crate::base36(next)
            )
        })?;
        self.authorize(Action::Put, subject, resource(&doc))?;
        self.commit(Op::Upsert, doc, now)
    }

    /// `get/2`: `None` when absent or expired.
    pub fn get(&mut self, id: &str, subject: &str, now: Option<i64>) -> Result<Option<Doc>, Error> {
        let now = self.tick(now);
        match self.store.read(id, now, false) {
            Some(d) => {
                self.authorize(Action::Get, subject, resource(&d))?;
                Ok(Some(d))
            }
            None => Ok(None),
        }
    }

    /// `update/3`: CAS on `precondition_rev`, the patch's `value` and `indexes` merged over
    /// the current ones (one level, as `Map.merge/2`), rev + 1.
    pub fn update(
        &mut self,
        id: &str,
        patch: &Value,
        precondition_rev: Option<u64>,
        subject: &str,
        now: Option<i64>,
    ) -> Result<Written, Error> {
        let now = self.tick(now);
        let current = self
            .store
            .read(id, now, false)
            .ok_or_else(|| Error::not_found(id))?;
        self.authorize(Action::Update, subject, resource(&current))?;
        if let Some(pre) = precondition_rev {
            if pre != current.meta.rev {
                return Err(Error::new(
                    Code::Conflict,
                    json!({"expected": current.meta.rev, "got": pre}),
                ));
            }
        }
        let patch = patch
            .as_object()
            .ok_or_else(|| Error::invalid("bad_patch"))?;
        let mut next = current.clone();
        match patch.get("value") {
            Some(Value::Object(p)) => match &mut next.value {
                Value::Object(cur) => cur.extend(p.clone()),
                cur => *cur = Value::Object(p.clone()),
            },
            Some(v) => next.value = v.clone(),
            None => {}
        }
        if let Some(Value::Object(ix)) = patch.get("indexes") {
            next.indexes.extend(ix.clone());
        }
        next.meta.rev += 1;
        next.meta.updated_at = now;
        next.meta.content_hash = project::content_hash(&next.value);
        self.commit(Op::Upsert, next, now)
    }

    /// `delete/2`: `Ok(None)` when there was nothing to delete.
    pub fn delete(
        &mut self,
        id: &str,
        subject: &str,
        now: Option<i64>,
    ) -> Result<Option<Written>, Error> {
        let now = self.tick(now);
        let Some(current) = self.store.read(id, now, false) else {
            return Ok(None);
        };
        self.authorize(Action::Delete, subject, resource(&current))?;
        self.commit(Op::Delete, current, now).map(Some)
    }

    /// `match/2` (`find_messages/2`): the store's bounded scan, shaped by the policy.
    pub fn find(
        &mut self,
        filters: &[Filter],
        limit: Option<usize>,
        subject: &str,
        now: Option<i64>,
    ) -> Vec<Doc> {
        let now = self.tick(now);
        let mut docs = self.store.matching(filters, MAX_SCAN, now);
        docs.retain(|d| self.may(Action::Get, subject, d));
        if filters.iter().any(|f| matches!(f, Filter::SinceSeq(_))) {
            docs.truncate(limit.unwrap_or(DEFAULT_LIMIT));
            docs
        } else {
            let skip = docs.len().saturating_sub(limit.unwrap_or(DEFAULT_LIMIT));
            docs.split_off(skip)
        }
    }

    /// One page (`Blackboard.ApiService.page/3`): oldest first; with `since_seq` the first
    /// `limit` after it, otherwise the latest `limit`; `total_count` counts every match.
    pub fn list(
        &mut self,
        filters: &[Filter],
        since_seq: Option<u64>,
        limit: Option<usize>,
        subject: &str,
        now: Option<i64>,
    ) -> Page {
        let limit = limit.unwrap_or(PAGE_DEFAULT).min(PAGE_MAX);
        let all = self.find(filters, Some(MAX_SCAN), subject, now);
        let total = all.len();
        let after: Vec<Doc> = match since_seq {
            Some(s) => all.into_iter().filter(|d| d.seq > s).collect(),
            None => all,
        };
        let after_len = after.len();
        let items: Vec<Doc> = match since_seq {
            Some(_) => after.into_iter().take(limit).collect(),
            None => {
                let skip = after_len.saturating_sub(limit);
                after.into_iter().skip(skip).collect()
            }
        };
        let next_seq = items
            .iter()
            .map(|d| d.seq)
            .max()
            .map_or(since_seq.unwrap_or(0) + 1, |m| m + 1);
        Page {
            pagination: json!({"next_seq": next_seq, "total_count": total,
                               "has_more": after_len > items.len(), "limit": limit}),
            items,
        }
    }

    /// Every live document matching the filters whose search text holds every term, most
    /// occurrences first, then oldest first.
    pub fn search(
        &mut self,
        query: &str,
        filters: &[Filter],
        limit: Option<usize>,
        subject: &str,
        now: Option<i64>,
    ) -> Vec<Doc> {
        let mut hits: Vec<(usize, usize, Doc)> = self
            .find(filters, Some(MAX_SCAN), subject, now)
            .into_iter()
            .enumerate()
            .filter_map(|(i, d)| project::score(&d, query).map(|s| (s, i, d)))
            .collect();
        hits.sort_by(|a, b| b.0.cmp(&a.0).then(a.1.cmp(&b.1)));
        hits.into_iter()
            .take(limit.unwrap_or(DEFAULT_LIMIT))
            .map(|(_, _, d)| d)
            .collect()
    }

    /// `subscribe/2`: a subscription reference whose inbox receives matching events.
    pub fn subscribe(&mut self, scope: Scope, subject: &str) -> Result<u64, Error> {
        self.authorize(
            Action::Subscribe,
            subject,
            Resource {
                ns: scope.ns.as_deref(),
                bb: scope.topic.as_deref(),
            },
        )?;
        Ok(self.bus.subscribe(scope))
    }

    /// Garbage collection: expired documents leave the store (each published as `expire`)
    /// and expired messages leave the log; returns how many were removed.
    pub fn collect_garbage(&mut self, now: Option<i64>) -> usize {
        let now = self.tick(now);
        let ids = self.store.expired_ids(now);
        for id in &ids {
            if let Some(doc) = self.store.read(id, now, true) {
                self.store.delete(id);
                self.bus.publish(&Event {
                    topic: Bus::topic_for(&doc.bb_id),
                    key: doc.id.clone(),
                    op: Op::Expire,
                    doc,
                    wal_seq: 0,
                });
            }
        }
        ids.len() + self.log.collect(now)
    }

    /// `stats/0` and `describe/0` together.
    pub fn stats(&self) -> Value {
        let mut s = self.store.stats(self.clock);
        let extra: Map<String, Value> = [
            (
                "engine".to_string(),
                json!(format!("{}+wal", self.store.engine())),
            ),
            (
                "wal".to_string(),
                json!({"last_seq": self.wal.last_seq(), "head": self.wal.head()}),
            ),
            ("subscribers".to_string(), json!(self.bus.subscribers())),
            ("messages".to_string(), json!(self.log.len())),
            (
                "policy".to_string(),
                json!(self.policy.as_ref().map(|p| p.rules.len())),
            ),
            ("now".to_string(), json!(self.clock)),
        ]
        .into_iter()
        .collect();
        if let Value::Object(o) = &mut s {
            o.extend(extra);
        }
        s
    }
}
