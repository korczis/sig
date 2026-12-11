//! The event bus (`Blackboard.Bus`): every committed mutation is published once, after the
//! WAL and the store, as `Blackboard.Types.event` (`topic`, `key`, `op`, `doc`, `wal_seq`).
//!
//! A subscription names a topic pattern, a namespace pattern, both or neither (globs, see
//! [`crate::glob`]; a plain name is an exact match). Delivery is per-subscriber FIFO in publish
//! order, into an inbox the subscriber drains; an inbox keeps the newest [`INBOX_CAP`]
//! events and counts what it dropped. The topic of a board is its id, as the application's
//! PubSub adapter derived it (`topic_for: fn scope -> scope end`).
//!
//! port: Blackboard.Bus

use crate::doc::Doc;
use crate::glob;
use crate::wal::Op;
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, VecDeque};

pub const INBOX_CAP: usize = 1000;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Event {
    pub topic: String,
    pub key: String,
    pub op: Op,
    pub doc: Doc,
    /// 0 for events that are not WAL records (TTL expiry).
    pub wal_seq: u64,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Scope {
    #[serde(default)]
    pub topic: Option<String>,
    #[serde(default)]
    pub ns: Option<String>,
}

impl Scope {
    pub fn topic(t: &str) -> Self {
        Scope {
            topic: Some(t.into()),
            ns: None,
        }
    }
    pub fn ns(n: &str) -> Self {
        Scope {
            topic: None,
            ns: Some(n.into()),
        }
    }
    pub fn matches(&self, ev: &Event) -> bool {
        self.topic.as_deref().is_none_or(|p| glob(p, &ev.topic))
            && self.ns.as_deref().is_none_or(|p| glob(p, &ev.doc.ns))
    }
}

#[derive(Debug, Clone)]
struct Sub {
    scope: Scope,
    inbox: VecDeque<Event>,
    dropped: u64,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Drained {
    pub events: Vec<Event>,
    pub dropped: u64,
}

#[derive(Debug, Clone, Default)]
pub struct Bus {
    next: u64,
    subs: BTreeMap<u64, Sub>,
}

impl Bus {
    pub fn new() -> Self {
        Self::default()
    }

    /// `topic_for/1`: a board's topic is its id.
    pub fn topic_for(scope: &str) -> String {
        scope.to_string()
    }

    /// A new subscription reference (never reused).
    pub fn subscribe(&mut self, scope: Scope) -> u64 {
        self.next += 1;
        self.subs.insert(
            self.next,
            Sub {
                scope,
                inbox: VecDeque::new(),
                dropped: 0,
            },
        );
        self.next
    }

    /// Idempotent: whether the reference was live.
    pub fn unsubscribe(&mut self, sub: u64) -> bool {
        self.subs.remove(&sub).is_some()
    }

    /// Deliver to every matching subscription, in subscription order; returns how many.
    pub fn publish(&mut self, ev: &Event) -> usize {
        let mut delivered = 0;
        for s in self.subs.values_mut().filter(|s| s.scope.matches(ev)) {
            if s.inbox.len() == INBOX_CAP {
                s.inbox.pop_front();
                s.dropped += 1;
            }
            s.inbox.push_back(ev.clone());
            delivered += 1;
        }
        delivered
    }

    /// Up to `max` events, oldest first, and the drop count since the last drain; `None` for
    /// an unknown reference.
    pub fn drain(&mut self, sub: u64, max: usize) -> Option<Drained> {
        let s = self.subs.get_mut(&sub)?;
        let n = max.min(s.inbox.len());
        let events = s.inbox.drain(..n).collect();
        let dropped = std::mem::take(&mut s.dropped);
        Some(Drained { events, dropped })
    }

    pub fn subscribers(&self) -> usize {
        self.subs.len()
    }
}
