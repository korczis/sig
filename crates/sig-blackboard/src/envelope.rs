//! `Blackboard.Envelope`: the wrapper every message carries (ADR-0010). Times are Unix
//! milliseconds supplied by the caller; `ttl` is in seconds from `created_at`.
//!
//! port: Blackboard.Envelope

use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Envelope {
    pub id: String,
    pub blackboard_id: String,
    pub meta: Map<String, Value>,
    pub value: Value,
}

impl Envelope {
    /// `Envelope.new/4`: the parts as given.
    pub fn new(id: &str, blackboard_id: &str, meta: Map<String, Value>, value: Value) -> Self {
        Envelope {
            id: id.into(),
            blackboard_id: blackboard_id.into(),
            meta,
            value,
        }
    }

    /// `Envelope.create/4`: revision 1, created and updated now, then `meta` merged over.
    pub fn create(id: &str, blackboard_id: &str, value: Value, meta: Value, now: i64) -> Self {
        let mut m = Map::new();
        m.insert("revision".into(), json!(1));
        m.insert("created_at".into(), json!(now));
        m.insert("updated_at".into(), json!(now));
        if let Value::Object(custom) = meta {
            m.extend(custom);
        }
        Envelope::new(id, blackboard_id, m, value)
    }

    /// `update_value/2`: the new value, revision + 1 (1 when absent), updated now.
    pub fn update_value(&self, value: Value, now: i64) -> Self {
        let mut next = self.clone();
        let rev = self.meta.get("revision").and_then(Value::as_u64);
        next.meta
            .insert("revision".into(), json!(rev.map_or(1, |r| r + 1)));
        next.meta.insert("updated_at".into(), json!(now));
        next.value = value;
        next
    }

    /// `update_meta/2`: merged over the current meta; the revision is untouched.
    pub fn update_meta(&self, meta: Map<String, Value>) -> Self {
        let mut next = self.clone();
        next.meta.extend(meta);
        next
    }

    /// `expired?/1`: an integer `ttl` (seconds) past `created_at`. No ttl, never expired.
    pub fn expired(&self, now: i64) -> bool {
        match (
            self.meta.get("ttl").and_then(Value::as_i64),
            self.meta.get("created_at").and_then(Value::as_i64),
        ) {
            (Some(ttl), Some(created)) => created + ttl * 1000 < now,
            _ => false,
        }
    }

    /// `address/1`: `/blackboards/{blackboard_id}/messages/{id}`.
    pub fn address(&self) -> String {
        format!("/blackboards/{}/messages/{}", self.blackboard_id, self.id)
    }

    /// `tags/1`: the meta's tag list, or none.
    pub fn tags(&self) -> Vec<String> {
        match self.meta.get("tags") {
            Some(Value::Array(a)) => a
                .iter()
                .filter_map(|t| t.as_str().map(str::to_owned))
                .collect(),
            _ => vec![],
        }
    }

    /// `add_tags/2`: current tags then the new ones, duplicates dropped, order kept.
    pub fn add_tags(&self, tags: &[&str]) -> Self {
        let mut all = self.tags();
        for t in tags {
            if !all.iter().any(|x| x == t) {
                all.push((*t).to_string());
            }
        }
        let mut m = Map::new();
        m.insert("tags".into(), json!(all));
        self.update_meta(m)
    }

    /// `validate/1` on a typed envelope.
    pub fn validate(&self) -> Result<(), &'static str> {
        validate(&serde_json::to_value(self).unwrap_or(Value::Null))
    }
}

/// `validate/1` on any JSON term, with the Elixir reason codes: `invalid_envelope`,
/// `missing_id`/`empty_id`/`invalid_id`, the same three for `blackboard_id`, `invalid_meta`.
pub fn validate(v: &Value) -> Result<(), &'static str> {
    // Not the struct (all four keys, null allowed): `validate(_)`.
    let o = match v.as_object() {
        Some(o)
            if ["id", "blackboard_id", "meta", "value"]
                .iter()
                .all(|k| o.contains_key(*k)) =>
        {
            o
        }
        _ => return Err("invalid_envelope"),
    };
    let field = |k: &str, missing, empty, invalid| match o.get(k) {
        None | Some(Value::Null) => Err(missing),
        Some(Value::String(s)) if s.is_empty() => Err(empty),
        Some(Value::String(_)) => Ok(()),
        Some(_) => Err(invalid),
    };
    field("id", "missing_id", "empty_id", "invalid_id")?;
    field(
        "blackboard_id",
        "missing_blackboard_id",
        "empty_blackboard_id",
        "invalid_blackboard_id",
    )?;
    match o.get("meta") {
        Some(Value::Object(_)) => Ok(()),
        _ => Err("invalid_meta"),
    }
}
