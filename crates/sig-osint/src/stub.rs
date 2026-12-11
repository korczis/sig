//! The provider stub, as `Sig.OSINT.ProviderGenerator` defined it: a provider without a live
//! data source. A stub says so (`live: false`) and defines no operation, so every search
//! answers no results, an entity lookup `not_found`, and documents and relationships no
//! results ([`crate::search::plan`]); it never invents a record.
//!
//! [`new_stub`] is the generator's `new/1`: a new provider's definition from its metadata,
//! refused while a [`REQUIRED_FIELDS`] key is missing; its `doc` is the generator's
//! moduledoc (name, country, description, features). [`stub_problems`] is the stub contract
//! that `mix osint.validate_providers` checked by calling the stub. The host writes the
//! definition as `share/osint/providers/<id>.yaml` (`sig osint generate --new`) and
//! regenerates the stubs that still come from Elixir sources (`sig osint generate`).
//!
//! port: Sig.OSINT.ProviderGenerator

use crate::model::OPERATIONS;
use serde_json::{json, Value};

/// The metadata a new stub needs.
pub const REQUIRED_FIELDS: [&str; 7] = [
    "id",
    "name",
    "country",
    "primary",
    "priority",
    "reliability",
    "features",
];

fn feature_description(f: &str) -> String {
    if f == "entity_search" {
        "Search for entities by name, identifier, or other criteria".into()
    } else {
        format!("Provides {f} data")
    }
}

fn text(v: &Value) -> String {
    v.as_str().map_or_else(|| v.to_string(), str::to_string)
}

/// The definition of a new stub: the required fields in their order, then the others by
/// name, then `live: false` and the `doc`; or the required fields `info` lacks.
pub fn new_stub(info: &Value) -> Result<Vec<(String, Value)>, Vec<String>> {
    let Some(m) = info.as_object() else {
        return Err(REQUIRED_FIELDS.iter().map(|f| f.to_string()).collect());
    };
    let missing: Vec<String> = REQUIRED_FIELDS
        .iter()
        .filter(|f| !m.contains_key(**f))
        .map(|f| f.to_string())
        .collect();
    if !missing.is_empty() {
        return Err(missing);
    }
    let mut out: Vec<(String, Value)> = REQUIRED_FIELDS
        .iter()
        .map(|f| (f.to_string(), m[*f].clone()))
        .collect();
    let mut rest: Vec<&String> = m
        .keys()
        .filter(|k| !REQUIRED_FIELDS.contains(&k.as_str()) && *k != "live" && *k != "doc")
        .collect();
    rest.sort();
    out.extend(rest.into_iter().map(|k| (k.clone(), m[k].clone())));
    let name = text(&m["name"]);
    let description = m
        .get("description")
        .map(text)
        .unwrap_or_else(|| format!("Provider for accessing {name} data."));
    let features: Vec<String> = m["features"]
        .as_array()
        .map(|fs| {
            fs.iter()
                .map(|f| format!("* `{}` - {}", text(f), feature_description(&text(f))))
                .collect()
        })
        .unwrap_or_default();
    let doc = format!(
        "OSINT provider for {name} ({}).\n\n{description}\n\n## Features\n\n{}",
        text(&m["country"]),
        features.join("\n")
    );
    out.push(("live".into(), json!(false)));
    out.push(("doc".into(), json!(doc.trim_end())));
    Ok(out)
}

/// What breaks the stub contract in a provider definition: a stub must say `live: false`
/// and define no operation.
pub fn stub_problems(v: &Value) -> Vec<String> {
    let mut p = vec![];
    if v.get("live") != Some(&json!(false)) {
        p.push(format!(
            "stub_not_marked_live_false: {}",
            v.get("live").unwrap_or(&Value::Null)
        ));
    }
    for op in OPERATIONS {
        if v.get(op).is_some_and(|x| !x.is_null()) {
            p.push(format!("stub_contract: {op} is defined"));
        }
    }
    p
}

#[cfg(test)]
mod tests {
    use super::*;

    // test/sig/osint/providers/provider_generator_test.exs: `new/1`
    #[test]
    fn a_new_stub_from_its_definition() {
        let info = json!({"id": "czech_trade_inspection", "name": "ČOI", "country": "CZ",
            "primary": false, "priority": 5, "reliability": 0.8,
            "features": ["entity_search", "inspections"], "category": "regulatory",
            "live": true});
        let stub = new_stub(&info).unwrap();
        let keys: Vec<&str> = stub.iter().map(|(k, _)| k.as_str()).collect();
        assert_eq!(
            keys,
            [
                "id",
                "name",
                "country",
                "primary",
                "priority",
                "reliability",
                "features",
                "category",
                "live",
                "doc"
            ]
        );
        let v: serde_json::Map<String, Value> = stub.into_iter().collect();
        assert_eq!(
            v["live"], false,
            "a stub is never live, whatever it was given"
        );
        assert_eq!(
            v["doc"],
            "OSINT provider for ČOI (CZ).\n\nProvider for accessing ČOI data.\n\n## Features\n\n\
             * `entity_search` - Search for entities by name, identifier, or other criteria\n\
             * `inspections` - Provides inspections data"
        );
        assert!(stub_problems(&Value::Object(v)).is_empty());
    }

    #[test]
    fn refuses_a_definition_without_the_required_fields() {
        assert_eq!(
            new_stub(&json!({"id": "x", "name": "X"})).unwrap_err(),
            ["country", "primary", "priority", "reliability", "features"]
        );
        assert_eq!(new_stub(&json!("x")).unwrap_err().len(), 7);
    }

    #[test]
    fn the_stub_contract() {
        assert_eq!(
            stub_problems(&json!({"live": true, "search": {}})),
            [
                "stub_not_marked_live_false: true",
                "stub_contract: search is defined"
            ]
        );
        assert_eq!(
            stub_problems(&json!({"entity": {}})),
            [
                "stub_not_marked_live_false: null",
                "stub_contract: entity is defined"
            ]
        );
    }
}
