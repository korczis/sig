//! The stored document (`Blackboard.Types.document`) and the in-core filters
//! (`Blackboard.Types.filter`), as `Blackboard.Core.Ets` normalises and
//! `Blackboard.Storage.Ets` matches them.
//!
//! port: Blackboard.Types

use crate::{project, Error};
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};

fn is_zero_u64(n: &u64) -> bool {
    *n == 0
}
fn is_zero_i64(n: &i64) -> bool {
    *n == 0
}
fn system_provenance() -> Value {
    json!({"origin": "core.ets", "actor": "system"})
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Meta {
    /// Monotonic revision, the CAS fence: 0 when written, + 1 on every update.
    #[serde(default)]
    pub rev: u64,
    #[serde(default)]
    pub created_at: i64,
    #[serde(default)]
    pub updated_at: i64,
    /// Absolute expiry, Unix seconds: expired once the clock is past it.
    #[serde(default)]
    pub ttl: Option<i64>,
    #[serde(default)]
    pub tags: Vec<String>,
    #[serde(default = "system_provenance")]
    pub provenance: Value,
    /// SHA-256 of the value's canonical JSON ([`project::content_hash`]).
    #[serde(default)]
    pub content_hash: String,
    /// Any other meta the writer gave (schema, version, ...), kept as given.
    #[serde(flatten)]
    pub extra: Map<String, Value>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Ref {
    pub rel: String,
    pub id: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Doc {
    pub id: String,
    pub bb_id: String,
    pub ns: String,
    pub kind: String,
    pub meta: Meta,
    pub value: Value,
    #[serde(default)]
    pub indexes: Map<String, Value>,
    #[serde(default)]
    pub refs: Vec<Ref>,
    /// Sequence number within `(ns, bb_id)`, given by the store when first stored.
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    pub seq: u64,
    /// When the store first stored it, Unix milliseconds.
    #[serde(default, skip_serializing_if = "is_zero_i64")]
    pub inserted_at: i64,
}

pub const DEFAULT_BB: &str = "bb~default~board";

impl Doc {
    /// `Blackboard.Core.Ets.normalize_doc/2`: a written map becomes a document. A non-map is
    /// `bad_document`, a map without `value` is `missing_value`. Defaults: a generated id, board
    /// `bb~default~board`, ns `default`, kind `message`, rev 0, created now; meta given with the
    /// document is kept (null entries dropped); `updated_at` is always now.
    pub fn normalize(
        input: &Value,
        now: i64,
        gen_id: impl FnOnce(&str) -> String,
    ) -> Result<Doc, Error> {
        let Some(map) = input.as_object() else {
            return Err(Error::invalid("bad_document"));
        };
        if !map.contains_key("value") {
            let keys: Vec<&String> = map.keys().collect();
            return Err(Error::new(
                crate::Code::Invalid,
                json!({"reason": "missing_value", "keys": keys}),
            ));
        }
        let text = |k: &str, d: &str| map.get(k).and_then(Value::as_str).unwrap_or(d).to_string();
        let bb_id = text("bb_id", DEFAULT_BB);
        let id = match map.get("id") {
            Some(Value::String(s)) => s.clone(),
            Some(Value::Null) | None => gen_id(&bb_id),
            Some(_) => return Err(Error::invalid("bad_id")),
        };
        let get = |k: &str, d: Value| match map.get(k) {
            Some(v) if !v.is_null() => v.clone(),
            _ => d,
        };
        let value = map.get("value").cloned().unwrap_or(Value::Null);
        let mut meta = Map::new();
        meta.insert("rev".into(), get("rev", json!(0)));
        meta.insert("created_at".into(), get("created_at", json!(now)));
        meta.insert("ttl".into(), get("ttl", Value::Null));
        meta.insert("tags".into(), get("tags", json!([])));
        meta.insert("provenance".into(), get("provenance", system_provenance()));
        meta.insert(
            "content_hash".into(),
            get("content_hash", json!(project::content_hash(&value))),
        );
        if let Some(Value::Object(given)) = map.get("meta") {
            meta.extend(
                given
                    .iter()
                    .filter(|(_, v)| !v.is_null())
                    .map(|(k, v)| (k.clone(), v.clone())),
            );
        }
        meta.insert("updated_at".into(), json!(now));
        let meta: Meta = serde_json::from_value(Value::Object(meta)).map_err(|e| {
            Error::new(
                crate::Code::Invalid,
                json!({"reason": "bad_meta", "detail": e.to_string()}),
            )
        })?;
        let indexes = match map.get("indexes") {
            Some(Value::Object(o)) => o.clone(),
            None | Some(Value::Null) => Map::new(),
            Some(_) => return Err(Error::invalid("bad_indexes")),
        };
        let refs = match map.get("refs") {
            None | Some(Value::Null) => vec![],
            Some(r) => serde_json::from_value(r.clone()).map_err(|_| Error::invalid("bad_refs"))?,
        };
        Ok(Doc {
            id,
            bb_id,
            ns: text("ns", "default"),
            kind: text("kind", "message"),
            meta,
            value,
            indexes,
            refs,
            seq: 0,
            inserted_at: 0,
        })
    }

    /// A document as `Blackboard.Storage.Ets.upsert/2` accepts it: any map with a non-empty
    /// string `id`; everything else gets the storage defaults (ns and board `default`).
    pub fn from_stored(v: &Value) -> Result<Doc, Error> {
        let missing = || Error::invalid("missing_id");
        let o = v.as_object().ok_or_else(missing)?;
        match o.get("id") {
            Some(Value::String(s)) if !s.is_empty() => {}
            _ => return Err(missing()),
        }
        let mut full = Map::new();
        full.insert("bb_id".into(), json!("default"));
        full.insert("ns".into(), json!("default"));
        full.insert("kind".into(), json!("message"));
        full.insert("value".into(), Value::Null);
        full.insert("meta".into(), json!({}));
        full.extend(o.iter().map(|(k, v)| (k.clone(), v.clone())));
        serde_json::from_value(Value::Object(full)).map_err(|e| {
            Error::new(
                crate::Code::Invalid,
                json!({"reason": "bad_document", "detail": e.to_string()}),
            )
        })
    }

    /// Expired once the clock (seconds) is past an integer `meta.ttl`.
    pub fn expired(&self, now: i64) -> bool {
        self.meta.ttl.is_some_and(|ttl| now.div_euclid(1000) > ttl)
    }

    /// An index value by key (keys compare as strings).
    pub fn index(&self, key: &str) -> Option<&Value> {
        self.indexes.get(key)
    }
}

/// `Blackboard.Types.filter`, plus `bb_id` (alias `topic`) and `since_seq`. In JSON each is a
/// one-key object: `{"ns": "chat"}`, `{"kind": "task"}`, `{"bb_id": "b"}`, `{"topic": "b"}`,
/// `{"tags_in": ["a"]}`, `{"index": ["author", "alice"]}`, `{"index_in": ["status", ["a", "b"]]}`,
/// `{"since_seq": 2}`. Unknown filters are ignored, as the ETS store ignores them.
#[derive(Debug, Clone, PartialEq)]
pub enum Filter {
    Ns(String),
    Kind(String),
    BbId(String),
    TagsIn(Vec<String>),
    Index(String, Value),
    IndexIn(String, Vec<Value>),
    /// `None` when the given bound is not an integer: nothing matches it.
    SinceSeq(Option<i64>),
    Unknown,
}

/// Values compare as Elixir's `==` does: numbers by value (1 == 1.0), the rest structurally.
pub fn same(a: &Value, b: &Value) -> bool {
    match (a.as_f64(), b.as_f64()) {
        (Some(x), Some(y)) if a.is_number() && b.is_number() => x == y,
        _ => a == b,
    }
}

impl Filter {
    pub fn parse(v: &Value) -> Filter {
        let Some((k, x)) =
            v.as_object()
                .and_then(|o| if o.len() == 1 { o.iter().next() } else { None })
        else {
            return Filter::Unknown;
        };
        let s = || x.as_str().map(str::to_owned);
        let pair = || match x.as_array().map(Vec::as_slice) {
            Some([key, value]) => key.as_str().map(|key| (key.to_string(), value.clone())),
            _ => None,
        };
        match k.as_str() {
            "ns" => s().map_or(Filter::Unknown, Filter::Ns),
            "kind" => s().map_or(Filter::Unknown, Filter::Kind),
            "bb_id" | "topic" => s().map_or(Filter::Unknown, Filter::BbId),
            "tags_in" => match x.as_array() {
                Some(a) => Filter::TagsIn(
                    a.iter()
                        .filter_map(|t| t.as_str().map(str::to_owned))
                        .collect(),
                ),
                None => Filter::Unknown,
            },
            "index" => pair().map_or(Filter::Unknown, |(key, value)| Filter::Index(key, value)),
            "index_in" => match pair() {
                Some((key, Value::Array(values))) => Filter::IndexIn(key, values),
                _ => Filter::Unknown,
            },
            "since_seq" => Filter::SinceSeq(x.as_i64()),
            _ => Filter::Unknown,
        }
    }

    /// A JSON array of filters (anything else: no filters).
    pub fn parse_all(v: Option<&Value>) -> Vec<Filter> {
        v.and_then(Value::as_array)
            .map(|a| a.iter().map(Filter::parse).collect())
            .unwrap_or_default()
    }

    pub fn matches(&self, doc: &Doc) -> bool {
        match self {
            Filter::Ns(ns) => &doc.ns == ns,
            Filter::Kind(kind) => &doc.kind == kind,
            Filter::BbId(bb) => &doc.bb_id == bb,
            Filter::TagsIn(tags) => doc.meta.tags.iter().any(|t| tags.contains(t)),
            Filter::Index(key, value) => doc.index(key).is_some_and(|v| same(v, value)),
            Filter::IndexIn(key, values) => doc
                .index(key)
                .is_some_and(|v| values.iter().any(|x| same(v, x))),
            Filter::SinceSeq(Some(n)) => (doc.seq as i64) > *n,
            Filter::SinceSeq(None) => false,
            Filter::Unknown => true,
        }
    }
}
