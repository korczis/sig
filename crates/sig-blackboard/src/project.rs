//! The Blackboard's protocols, which had contracts and no implementation in Elixir:
//!
//! * `Encodable`: [`canonical`] JSON (sorted keys, no whitespace), [`content_hash`] over it,
//!   [`decode`] back. Equal values give byte-identical output.
//! * `Searchable`: [`index_fields`] (a flat map of scalars) and [`search_tags`], and the
//!   in-core text [`score`] behind `bb.search`.
//! * `Projectable`: [`to_meili`], [`to_meili_delete`], [`to_kuzu`], [`to_kuzu_delete`]: the
//!   deterministic shapes a search index or a property graph sink would apply. Plus
//!   [`Projection`], a projection declared as data (filters and field paths), the form the
//!   repository's `share/blackboard/projections.yaml` uses.
//! * `Identifiable`: [`ids`], the hierarchical, slug and surrogate id forms.
//!
//! port: Blackboard.Encodable, Blackboard.Searchable
//! port: Blackboard.Projectable, Blackboard.Identifiable

use crate::doc::{Doc, Filter};
use crate::{sha256_hex, Error};
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;

/// Canonical JSON: object keys sorted at every depth, no insignificant whitespace.
pub fn canonical(v: &Value) -> String {
    let mut out = String::new();
    write_canonical(v, &mut out);
    out
}

fn write_canonical(v: &Value, out: &mut String) {
    match v {
        Value::Object(o) => {
            let mut keys: Vec<&String> = o.keys().collect();
            keys.sort();
            out.push('{');
            for (i, k) in keys.iter().enumerate() {
                if i > 0 {
                    out.push(',');
                }
                out.push_str(&Value::String((*k).clone()).to_string());
                out.push(':');
                write_canonical(&o[*k], out);
            }
            out.push('}');
        }
        Value::Array(a) => {
            out.push('[');
            for (i, x) in a.iter().enumerate() {
                if i > 0 {
                    out.push(',');
                }
                write_canonical(x, out);
            }
            out.push(']');
        }
        other => out.push_str(&other.to_string()),
    }
}

/// SHA-256 (hex) of the canonical JSON.
pub fn content_hash(v: &Value) -> String {
    sha256_hex(canonical(v).as_bytes())
}

pub fn decode(bytes: &str) -> Result<Value, Error> {
    serde_json::from_str(bytes).map_err(|e| {
        Error::new(
            crate::Code::Invalid,
            json!({"reason": "bad_json", "detail": e.to_string()}),
        )
    })
}

fn scalar(v: &Value) -> bool {
    matches!(v, Value::String(_) | Value::Number(_) | Value::Bool(_))
}

/// Scalars only: the envelope's fields, then the document's scalar indexes (non-scalars are
/// left out), keys sorted.
pub fn index_fields(doc: &Doc) -> Map<String, Value> {
    let mut f = Map::new();
    f.insert("id".into(), json!(doc.id));
    f.insert("bb_id".into(), json!(doc.bb_id));
    f.insert("ns".into(), json!(doc.ns));
    f.insert("kind".into(), json!(doc.kind));
    f.insert("rev".into(), json!(doc.meta.rev));
    f.insert("created_at".into(), json!(doc.meta.created_at));
    f.insert("updated_at".into(), json!(doc.meta.updated_at));
    for (k, v) in doc.indexes.iter().filter(|(_, v)| scalar(v)) {
        f.entry(k.clone()).or_insert_with(|| v.clone());
    }
    f
}

/// The document's tags, sorted, without duplicates.
pub fn search_tags(doc: &Doc) -> Vec<String> {
    let mut t = doc.meta.tags.clone();
    t.sort();
    t.dedup();
    t
}

fn leaves(v: &Value, out: &mut Vec<String>) {
    match v {
        Value::String(s) => out.push(s.clone()),
        Value::Number(n) => out.push(n.to_string()),
        Value::Bool(b) => out.push(b.to_string()),
        Value::Array(a) => a.iter().for_each(|x| leaves(x, out)),
        Value::Object(o) => o.values().for_each(|x| leaves(x, out)),
        Value::Null => {}
    }
}

/// Everything a search reads: id, board, ns, kind, tags, index scalars and every scalar leaf
/// of the value, lowercased.
pub fn search_text(doc: &Doc) -> String {
    let mut parts = vec![
        doc.id.clone(),
        doc.bb_id.clone(),
        doc.ns.clone(),
        doc.kind.clone(),
    ];
    parts.extend(doc.meta.tags.iter().cloned());
    leaves(&Value::Object(doc.indexes.clone()), &mut parts);
    leaves(&doc.value, &mut parts);
    parts.join("\n").to_lowercase()
}

/// `Some(occurrences)` when every whitespace-separated term of `query` occurs in the
/// document's search text (case-insensitive); an empty query matches with score 0.
pub fn score(doc: &Doc, query: &str) -> Option<usize> {
    let text = search_text(doc);
    let mut total = 0;
    for term in query.split_whitespace().map(str::to_lowercase) {
        let n = text.matches(term.as_str()).count();
        if n == 0 {
            return None;
        }
        total += n;
    }
    Some(total)
}

fn meili_safe(s: &str) -> String {
    s.chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                c
            } else {
                '_'
            }
        })
        .collect()
}

/// The search index a document belongs to: `bb_` and its namespace, made index-safe.
pub fn meili_index(doc: &Doc) -> String {
    format!("bb_{}", meili_safe(&doc.ns).to_lowercase())
}

/// A search-index upsert: index, primary key (the id made key-safe) and a flat document
/// (index fields, tags and the value's text).
pub fn to_meili(doc: &Doc) -> Value {
    let mut d = index_fields(doc);
    d.insert("tags".into(), json!(search_tags(doc)));
    let mut text = vec![];
    leaves(&doc.value, &mut text);
    d.insert("text".into(), json!(text.join(" ")));
    json!({"index": meili_index(doc), "id": meili_safe(&doc.id), "doc": d})
}

pub fn to_meili_delete(doc: &Doc) -> Value {
    json!({"index": meili_index(doc), "id": meili_safe(&doc.id)})
}

/// Graph upserts: the board and document nodes, the document's `ON_BOARD` edge, one edge per
/// reference (labelled by its relation, uppercased).
pub fn to_kuzu(doc: &Doc) -> Vec<Value> {
    let mut ops = vec![
        json!(["node_upsert", "Board", doc.bb_id, {}]),
        json!(["node_upsert", "Document", doc.id,
               {"ns": doc.ns, "kind": doc.kind, "rev": doc.meta.rev, "tags": search_tags(doc)}]),
        json!(["edge_upsert", "ON_BOARD", doc.id, doc.bb_id, {}]),
    ];
    ops.extend(
        doc.refs
            .iter()
            .map(|r| json!(["edge_upsert", r.rel.to_uppercase(), doc.id, r.id, {}])),
    );
    ops
}

/// What [`to_kuzu`] created for the document, removed: edges first, then the node.
pub fn to_kuzu_delete(doc: &Doc) -> Vec<Value> {
    let mut ops: Vec<Value> = doc
        .refs
        .iter()
        .map(|r| json!(["edge_delete", r.rel.to_uppercase(), doc.id, r.id]))
        .collect();
    ops.push(json!(["edge_delete", "ON_BOARD", doc.id, doc.bb_id]));
    ops.push(json!(["node_delete", "Document", doc.id]));
    ops
}

/// A dotted path into the document's JSON (`value.title`, `meta.tags`, `indexes.author`).
pub fn path<'a>(v: &'a Value, dotted: &str) -> Option<&'a Value> {
    dotted.split('.').try_fold(v, |cur, seg| match cur {
        Value::Object(o) => o.get(seg),
        Value::Array(a) => seg.parse::<usize>().ok().and_then(|i| a.get(i)),
        _ => None,
    })
}

/// A projection as data: when every filter holds, the document projects to one row whose
/// fields are read by path (a missing path gives `null`).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Projection {
    pub name: String,
    #[serde(default)]
    pub when: Vec<Value>,
    pub fields: BTreeMap<String, String>,
}

impl Projection {
    pub fn apply(&self, doc: &Doc) -> Option<Value> {
        let filters: Vec<Filter> = self.when.iter().map(Filter::parse).collect();
        if !filters.iter().all(|f| f.matches(doc)) {
            return None;
        }
        let v = serde_json::to_value(doc).ok()?;
        let row: Map<String, Value> = self
            .fields
            .iter()
            .map(|(k, p)| (k.clone(), path(&v, p).cloned().unwrap_or(Value::Null)))
            .collect();
        Some(Value::Object(row))
    }
}

/// `Blackboard.Identifiable` and the id forms of `Blackboard.Types`: hierarchical
/// (`bb:acme:chat`), slug (`bb~acme~chat`, REST-safe, the emitted form) and surrogate
/// (`bb_ulid_…`, `msg_ulid_…`, opaque). Hierarchical and slug map 1:1.
pub mod ids {
    pub fn is_surrogate(id: &str) -> bool {
        id.starts_with("bb_ulid_") || id.starts_with("msg_ulid_")
    }
    /// The slug form; a surrogate or a slug is returned as it is.
    pub fn to_slug(id: &str) -> String {
        if is_surrogate(id) {
            id.to_string()
        } else {
            id.replace(':', "~")
        }
    }
    /// The hierarchical form; a surrogate or a hierarchical id is returned as it is.
    pub fn to_hier(id: &str) -> String {
        if is_surrogate(id) {
            id.to_string()
        } else {
            id.replace('~', ":")
        }
    }
}
