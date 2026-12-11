//! `Sig.OSINT.UnifiedSearch`: one input (a name, an IČO, an e-mail, ... or a structured map)
//! becomes an intelligence report. The host runs the searches; this module decides and
//! assembles.
//!
//! 1. [`input`]: a string is classified ([`crate::query::normalize`]: IČO and DIČ carry
//!    `region: CZ`); a map needs one of `name`, `ico`, `dic`, `address`, `email`, `phone`
//!    and becomes `type: structured`.
//! 2. [`select`]: a Czech input asks the providers whose region is `czech_republic`; an IČO
//!    those with the `ico_search` feature, an e-mail those with `email_search`; anything else
//!    every provider. Providers without a live data source are left out.
//! 3. The host searches them with the coordinator (`all`, the report's timeout and result
//!    cap) for [`search_value`]: the detected value, or for a structured input its most
//!    specific field (`ico`, `dic`, `email`, `phone`, `name`, `address`), since a data
//!    provider takes a text query where an Elixir module took the map.
//! 4. [`entities`] deduplicates by `ico`, else `name`, else `id`. With
//!    `include_relationships`, the host asks the provider that found an entity
//!    ([`lookups`]) for it by `ico` or `id` and keeps its `relationships`; financial data
//!    and documents were placeholders in Elixir and stay so (`null` figures, no documents).
//! 5. [`report`]: entities, relationships and documents (each deduplicated by `id`), a
//!    summary with key findings, the metadata and the network for a visualisation.
//!
//! `quick_search/1` is a report with `max_results` 10 and a 5 s timeout, cut to 10
//! entities; `investigate/1` includes everything with `max_results` 1000 and a 60 s timeout
//! ([`ReportOptions::quick`], [`ReportOptions::investigate`]). `get_available_providers/2`
//! is the `osint.providers` listing filtered by `region` and `category`.
//!
//! port: Sig.OSINT.UnifiedSearch

use crate::query::normalize;
use crate::{Provider, Registry};
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};
use std::collections::{BTreeMap, HashSet};

/// The report's options, with the Elixir defaults.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct ReportOptions {
    pub include_relationships: bool,
    pub include_financial: bool,
    pub include_documents: bool,
    pub max_results: usize,
    pub timeout_ms: u64,
}

impl Default for ReportOptions {
    fn default() -> Self {
        ReportOptions {
            include_relationships: false,
            include_financial: false,
            include_documents: false,
            max_results: 100,
            timeout_ms: 30_000,
        }
    }
}

impl ReportOptions {
    /// `quick_search/1`.
    pub fn quick() -> Self {
        ReportOptions {
            max_results: 10,
            timeout_ms: 5_000,
            ..Default::default()
        }
    }

    /// `investigate/1`.
    pub fn investigate() -> Self {
        ReportOptions {
            include_relationships: true,
            include_financial: true,
            include_documents: true,
            max_results: 1_000,
            timeout_ms: 60_000,
        }
    }
}

const FIELDS: [&str; 6] = ["name", "ico", "dic", "address", "email", "phone"];

/// The normalised query of an input, or why it cannot be searched.
pub fn input(v: &Value) -> Result<Value, String> {
    match v {
        Value::String(s) => {
            let n = normalize(s);
            let mut q = json!({"type": n.kind, "value": n.value});
            if let Some(r) = n.region {
                q["region"] = json!(r);
            }
            Ok(q)
        }
        Value::Object(m) if FIELDS.iter().any(|f| m.contains_key(*f)) => {
            let mut m = m.clone();
            m.insert("type".into(), json!("structured"));
            Ok(Value::Object(m))
        }
        Value::Object(_) => {
            Err("Invalid search input: At least one search field must be provided".into())
        }
        other => Err(format!(
            "Invalid search input: expected a string or a map, got {other}"
        )),
    }
}

fn has_feature(p: &Provider, f: &str) -> bool {
    p.features.iter().any(|x| x == f)
}

/// The providers a query asks (live ones only).
pub fn select(registry: &Registry, query: &Value) -> Vec<Provider> {
    let all = registry.providers.values();
    let chosen: Vec<&Provider> = if query["region"] == "CZ" {
        all.filter(|p| p.region.as_deref() == Some("czech_republic"))
            .collect()
    } else if query["type"] == "ico" {
        all.filter(|p| has_feature(p, "ico_search")).collect()
    } else if query["type"] == "email" {
        all.filter(|p| has_feature(p, "email_search")).collect()
    } else {
        all.collect()
    };
    chosen.into_iter().filter(|p| p.live).cloned().collect()
}

/// The text the providers are searched for.
pub fn search_value(query: &Value) -> String {
    if let Some(v) = query.get("value").and_then(Value::as_str) {
        return v.to_string();
    }
    ["ico", "dic", "email", "phone", "name", "address"]
        .iter()
        .find_map(|f| query.get(*f).and_then(Value::as_str))
        .unwrap_or("")
        .to_string()
}

fn first<'a>(v: &'a Value, keys: &[&str]) -> Option<&'a Value> {
    keys.iter()
        .find_map(|k| v.get(*k).filter(|x| !x.is_null() && *x != &json!(false)))
}

/// The coordinator's results, deduplicated by `ico`, else `name`, else `id`.
pub fn entities(results: &[Value]) -> Vec<Value> {
    let mut seen = HashSet::new();
    results
        .iter()
        .filter(|e| {
            seen.insert(
                first(e, &["ico", "name", "id"])
                    .unwrap_or(&Value::Null)
                    .to_string(),
            )
        })
        .cloned()
        .collect()
}

/// The entity lookups that give relationships: `(entity index, provider, entity id)` for
/// every entity with an `ico` or `id` and the provider that found it (`__provider__`).
pub fn lookups(entities: &[Value]) -> Vec<(usize, String, String)> {
    entities
        .iter()
        .enumerate()
        .filter_map(|(i, e)| {
            let id = first(e, &["ico", "id"])?;
            let id = id
                .as_str()
                .map(str::to_string)
                .unwrap_or_else(|| id.to_string());
            let p = e.get("__provider__")?.as_str()?;
            Some((i, p.to_string(), id))
        })
        .collect()
}

/// The entities enriched as the options ask: `relationships` holds, per entity index, the
/// relationships its lookup gave (an entity whose lookup failed is absent and keeps none;
/// one without a lookup gets `[]`).
pub fn enrich(
    mut entities: Vec<Value>,
    relationships: &BTreeMap<usize, Vec<Value>>,
    failed: &HashSet<usize>,
    opts: &ReportOptions,
) -> Vec<Value> {
    for (i, e) in entities.iter_mut().enumerate() {
        let Value::Object(m) = e else { continue };
        if opts.include_relationships && !failed.contains(&i) {
            let rels = relationships.get(&i).cloned().unwrap_or_default();
            m.insert("relationships".into(), json!(rels));
        }
        if opts.include_financial {
            m.insert(
                "financial".into(),
                json!({"revenue": null, "employees": null, "credit_rating": null}),
            );
        }
        if opts.include_documents {
            m.insert("documents".into(), json!([]));
        }
    }
    entities
}

fn list<'a>(e: &'a Value, key: &str) -> &'a [Value] {
    e.get(key)
        .and_then(Value::as_array)
        .map_or(&[], Vec::as_slice)
}

fn unique_by_id(items: Vec<Value>) -> Vec<Value> {
    let mut seen = HashSet::new();
    items
        .into_iter()
        .filter(|x| seen.insert(x.get("id").unwrap_or(&Value::Null).to_string()))
        .collect()
}

fn label(v: Option<&Value>) -> String {
    match v {
        None | Some(Value::Null) => "unknown".into(),
        Some(Value::String(s)) => s.clone(),
        Some(other) => other.to_string(),
    }
}

fn frequencies<'a>(items: impl Iterator<Item = &'a Value>, key: &str) -> BTreeMap<String, usize> {
    let mut f = BTreeMap::new();
    for x in items {
        *f.entry(label(x.get(key))).or_default() += 1;
    }
    f
}

/// The intelligence report. `providers_queried` is the coordinator's provider count; the
/// host adds `metadata.timestamp`.
pub fn report(
    query: &Value,
    entities: Vec<Value>,
    providers_queried: usize,
    execution_time_ms: u64,
    opts: &ReportOptions,
) -> Value {
    let relationships = unique_by_id(
        entities
            .iter()
            .flat_map(|e| list(e, "relationships").to_vec())
            .collect(),
    );
    let documents = unique_by_id(
        entities
            .iter()
            .flat_map(|e| list(e, "documents").to_vec())
            .collect(),
    );
    let mut findings = vec![];
    if relationships.len() > 5 {
        findings.push(format!(
            "Complex relationship network identified ({} connections)",
            relationships.len()
        ));
    }
    if entities.len() > 10 {
        findings.push(format!(
            "Large number of related entities found ({})",
            entities.len()
        ));
    }
    let nodes: Vec<Value> = entities
        .iter()
        .map(|e| {
            let size = 10 + (list(e, "relationships").len() * 2).min(20);
            let color = match e.get("type").and_then(Value::as_str) {
                Some("company") => "#2E86C1",
                Some("person") => "#28B463",
                Some("government") => "#F39C12",
                _ => "#85929E",
            };
            json!({"id": first(e, &["ico", "id"]), "label": e.get("name"),
                   "type": e.get("type").cloned().unwrap_or(json!("unknown")),
                   "size": size, "color": color})
        })
        .collect();
    let edges: Vec<Value> = relationships
        .iter()
        .map(|r| {
            let label = match r.get("relationship_type").and_then(Value::as_str) {
                Some("ownership") => "owns",
                Some("management") => "manages",
                Some("subsidiary") => "subsidiary of",
                _ => "related to",
            };
            json!({"from": r.get("from_entity"), "to": r.get("to_entity"),
                   "type": r.get("relationship_type"),
                   "weight": r.get("strength").cloned().unwrap_or(json!(1.0)),
                   "label": label})
        })
        .collect();
    let n = nodes.len();
    let density = if n > 1 {
        edges.len() as f64 / (n * (n - 1)) as f64 * 2.0
    } else {
        0.0
    };
    let mut options = Map::new();
    if let Value::Object(m) = json!(opts) {
        options = m;
    }
    json!({
        "query": query,
        "summary": {
            "total_entities": entities.len(),
            "entity_types": frequencies(entities.iter(), "type"),
            "total_relationships": relationships.len(),
            "relationship_types": frequencies(relationships.iter(), "relationship_type"),
            "key_findings": findings,
        },
        "metadata": {
            "execution_time_ms": execution_time_ms,
            "total_entities": entities.len(),
            "total_relationships": relationships.len(),
            "total_documents": documents.len(),
            "providers_queried": providers_queried,
            "search_options": options,
        },
        "visualization_data": {
            "nodes": nodes,
            "edges": edges,
            "layout": "force-directed",
            "metrics": {"node_count": n, "edge_count": edges.len(), "density": density},
        },
        "entities": entities,
        "relationships": relationships,
        "documents": documents,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn registry() -> Registry {
        Registry::from_values(vec![
            json!({"id": "czech", "name": "Czech", "country": "CZ", "live": true,
                   "region": "czech_republic", "features": ["ico_search", "email_search"]}),
            json!({"id": "czech_stub", "name": "Stub", "country": "CZ",
                   "region": "czech_republic"}),
            json!({"id": "world", "name": "World", "country": "US", "live": true}),
        ])
        .unwrap()
    }

    fn ids(ps: Vec<Provider>) -> Vec<String> {
        ps.into_iter().map(|p| p.id).collect()
    }

    // test/sig/osint/unified_search_test.exs
    #[test]
    fn detects_inputs_and_selects_providers() {
        let reg = registry();
        let ico = input(&json!("27074358")).unwrap();
        assert_eq!(
            ico,
            json!({"type": "ico", "value": "27074358", "region": "CZ"})
        );
        assert_eq!(ids(select(&reg, &ico)), ["czech"], "a stub is left out");
        let email = input(&json!("someone@example.com")).unwrap();
        assert_eq!(ids(select(&reg, &email)), ["czech"]);
        let name = input(&json!("Example")).unwrap();
        assert_eq!(ids(select(&reg, &name)), ["czech", "world"]);
        let s = input(&json!({"name": "Example", "ico": "27074358"})).unwrap();
        assert_eq!(s["type"], "structured");
        assert_eq!(search_value(&s), "27074358");
        assert_eq!(search_value(&name), "Example");
        assert_eq!(
            input(&json!({"color": "blue"})).unwrap_err(),
            "Invalid search input: At least one search field must be provided"
        );
        assert!(input(&json!(1)).is_err());
    }

    fn found() -> Vec<Value> {
        vec![
            json!({"ico": "27074358", "name": "Example a.s.", "type": "company",
                   "__provider__": "czech"}),
            json!({"ico": "27074358", "name": "Example a.s.", "type": "company",
                   "__provider__": "czech"}),
            json!({"id": "person_1", "name": "Jan Novák", "type": "person",
                   "__provider__": "czech"}),
        ]
    }

    fn relationships() -> Vec<Value> {
        (1..=6)
            .map(|n| {
                let kind = ["ownership", "management", "other"][n % 3];
                json!({"id": format!("rel_{n}"), "from_entity": "27074358",
                       "to_entity": format!("person_{n}"),
                       "relationship_type": kind,
                       "strength": 0.5})
            })
            .collect()
    }

    #[test]
    fn an_ico_report_with_everything_included() {
        let es = entities(&found());
        assert_eq!(es.len(), 2);
        let lk = lookups(&es);
        assert_eq!(
            lk,
            vec![
                (0, "czech".to_string(), "27074358".to_string()),
                (1, "czech".to_string(), "person_1".to_string())
            ]
        );
        let opts = ReportOptions {
            include_relationships: true,
            include_financial: true,
            include_documents: true,
            ..Default::default()
        };
        let rels = BTreeMap::from([(0, relationships())]);
        let failed = HashSet::from([1]); // the person's lookup answered not_found
        let es = enrich(es, &rels, &failed, &opts);
        assert!(es[1].get("relationships").is_none());
        let q = input(&json!("27074358")).unwrap();
        let r = report(&q, es, 1, 5, &opts);
        let company = &r["entities"][0];
        assert_eq!(
            company["financial"],
            json!({"revenue": null, "employees": null, "credit_rating": null})
        );
        assert_eq!(company["documents"], json!([]));
        assert_eq!(company["relationships"].as_array().unwrap().len(), 6);
        assert_eq!(r["metadata"]["total_relationships"], 6);
        assert_eq!(r["metadata"]["providers_queried"], 1);
        assert_eq!(r["metadata"]["search_options"]["include_financial"], true);
        assert_eq!(
            r["summary"]["relationship_types"],
            json!({"ownership": 2, "management": 2, "other": 2})
        );
        assert_eq!(
            r["summary"]["key_findings"],
            json!(["Complex relationship network identified (6 connections)"])
        );
        let nodes = r["visualization_data"]["nodes"].as_array().unwrap();
        assert_eq!(
            (nodes[0]["size"].clone(), nodes[0]["color"].clone()),
            (json!(22), json!("#2E86C1"))
        );
        assert_eq!(
            (nodes[1]["size"].clone(), nodes[1]["color"].clone()),
            (json!(10), json!("#28B463"))
        );
        let edges = r["visualization_data"]["edges"].as_array().unwrap();
        assert_eq!(edges.len(), 6);
        assert_eq!(edges[0]["label"], "manages");
        assert_eq!(r["visualization_data"]["metrics"]["density"], 6.0);
    }

    #[test]
    fn without_enrichment_and_with_many_entities() {
        let es = enrich(
            entities(&found()),
            &BTreeMap::new(),
            &HashSet::new(),
            &ReportOptions::default(),
        );
        assert!(es.iter().all(|e| e.get("financial").is_none()));
        let r = report(&json!({}), es, 1, 0, &ReportOptions::default());
        assert_eq!(r["relationships"], json!([]));
        assert_eq!(r["summary"]["key_findings"], json!([]));
        let many: Vec<Value> = (1..=11)
            .map(|n| {
                json!({"id": format!("company_{n}"), "name": format!("Company {n}"),
                            "type": "company"})
            })
            .collect();
        let r = report(&json!({}), entities(&many), 1, 0, &ReportOptions::default());
        assert_eq!(
            r["summary"]["key_findings"],
            json!(["Large number of related entities found (11)"])
        );
        assert_eq!(r["summary"]["entity_types"]["company"], 11);
        assert_eq!(ReportOptions::quick().max_results, 10);
        assert!(ReportOptions::investigate().include_documents);
    }
}
