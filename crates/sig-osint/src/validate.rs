//! The provider contract over the provider files (`share/osint/providers/<id>.yaml`), as
//! `mix osint.validate_providers` checked it over the Elixir modules. The host reads the
//! files and adds what needs the file system (an unreadable file, a stale generated stub);
//! `sig osint validate [--strict] [--provider ID]` reports.
//!
//! Errors, per provider:
//! * `id_mismatch`: the `id` is not the file name;
//! * `missing: <key>` or `invalid: <key> = <value>` for the metadata the registry relies on:
//!   `id`, `name`, `country` (non-empty strings), `primary` (boolean), `priority`
//!   (integer), `reliability` (0..1), `features` (list), `live` (boolean);
//! * `invalid_definition: <reason>`: the file is not a provider definition (a route, an
//!   expression or an operation that does not parse);
//! * `live_without_search`: a live provider with no `search` would answer nothing;
//! * a stub (`live: false`, or a generated file) that breaks the stub contract
//!   ([`crate::stub::stub_problems`]);
//! * `duplicate_id: <id>` when two definitions share an id.
//!
//! The Elixir check for fabricated results (`mock_search_results`, a loop over
//! `max_results`) has no counterpart: a data provider can only map a response.

use crate::model::Provider;
use crate::stub::stub_problems;
use serde::Serialize;
use serde_json::Value;
use std::collections::BTreeMap;

/// One provider file, read.
#[derive(Debug, Clone)]
pub struct File {
    /// The file name without `.yaml`.
    pub stem: String,
    pub value: Value,
    /// Whether the file starts with the generator's marker.
    pub generated: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct Report {
    pub providers: usize,
    pub stubs: usize,
    pub errors: Vec<(String, String)>,
    pub warnings: Vec<(String, String)>,
}

fn non_empty_string(v: &Value) -> bool {
    v.as_str().is_some_and(|s| !s.is_empty())
}

fn share(v: &Value) -> bool {
    v.as_f64().is_some_and(|x| (0.0..=1.0).contains(&x))
}

type Check = fn(&Value) -> bool;

const CHECKS: [(&str, Check); 8] = [
    ("id", non_empty_string),
    ("name", non_empty_string),
    ("country", non_empty_string),
    ("primary", Value::is_boolean),
    ("priority", Value::is_i64),
    ("reliability", share),
    ("features", Value::is_array),
    ("live", Value::is_boolean),
];

/// Whether a file is a stub: generated, or not live.
pub fn is_stub(f: &File) -> bool {
    f.generated || f.value.get("live") != Some(&Value::Bool(true))
}

/// The problems of one provider file.
pub fn check(f: &File) -> Vec<String> {
    let v = &f.value;
    let mut p = vec![];
    if v.get("id").and_then(Value::as_str) != Some(f.stem.as_str()) {
        p.push("id_mismatch".to_string());
    }
    for (key, valid) in CHECKS {
        match v.get(key) {
            None => p.push(format!("missing: {key}")),
            Some(x) if !valid(x) => p.push(format!("invalid: {key} = {x}")),
            _ => {}
        }
    }
    match serde_json::from_value::<Provider>(v.clone()) {
        Err(e) => p.push(format!("invalid_definition: {e}")),
        Ok(provider) => {
            if provider.live && provider.search.is_none() {
                p.push("live_without_search".into());
            }
        }
    }
    if is_stub(f) {
        p.extend(stub_problems(v));
    }
    p
}

/// The contract report of `files`, limited to the provider `only` (an id or file name)
/// when given; duplicate ids are judged over every file.
pub fn validate(files: &[File], only: Option<&str>) -> Report {
    let selected: Vec<&File> = files
        .iter()
        .filter(|f| {
            only.is_none_or(|o| f.stem == o || f.value.get("id").and_then(Value::as_str) == Some(o))
        })
        .collect();
    let mut by_id: BTreeMap<String, usize> = BTreeMap::new();
    for f in files {
        if let Some(id) = f.value.get("id").and_then(Value::as_str) {
            *by_id.entry(id.to_string()).or_default() += 1;
        }
    }
    let mut r = Report {
        providers: selected.len(),
        stubs: selected.iter().filter(|f| is_stub(f)).count(),
        ..Default::default()
    };
    for f in selected {
        for problem in check(f) {
            r.errors.push((f.stem.clone(), problem));
        }
        if let Some(id) = f.value.get("id").and_then(Value::as_str) {
            if by_id[id] > 1 {
                r.errors
                    .push((f.stem.clone(), format!("duplicate_id: {id}")));
            }
        }
    }
    r
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn meta(id: &str) -> Value {
        json!({"id": id, "name": "Fixture", "country": "CZ", "primary": false,
               "priority": 5, "reliability": 0.5, "features": ["entity_search"],
               "live": false})
    }

    fn file(stem: &str, value: Value, generated: bool) -> File {
        File {
            stem: stem.into(),
            value,
            generated,
        }
    }

    // test/mix/tasks/osint_validate_providers_test.exs, over data
    #[test]
    fn judges_every_kind_of_provider() {
        let mut live = meta("live");
        live["live"] = json!(true);
        let mut inventing = meta("inventing");
        inventing["search"] = json!({"routes": [{"id": "all", "result": "empty"}]});
        let mut hand = meta("hand_written");
        hand.as_object_mut().unwrap().remove("priority");
        hand["reliability"] = json!(2.0);
        let mut real = meta("real");
        real["live"] = json!(true);
        real["search"] = json!({"routes": [{"id": "all", "result": "empty"}]});
        let mut broken = meta("broken");
        broken["live"] = json!(true);
        broken["search"] = json!({"routes": "nope"});
        let files = vec![
            file("good", meta("good"), true),
            file("live", live, true),
            file("inventing", inventing, true),
            file("hand_written", hand, false),
            file("real", real, false),
            file("broken", broken, false),
            file("dup_a", meta("dup"), true),
            file("dup_b", meta("dup"), true),
            file("renamed", meta("other"), false),
        ];
        let r = validate(&files, None);
        assert_eq!(r.providers, 9);
        assert_eq!(r.stubs, 7);
        let of = |stem: &str| -> Vec<String> {
            r.errors
                .iter()
                .filter(|(s, _)| s == stem)
                .map(|(_, p)| p.clone())
                .collect()
        };
        assert!(of("good").is_empty() && of("real").is_empty());
        assert_eq!(
            of("live"),
            ["live_without_search", "stub_not_marked_live_false: true"]
        );
        assert_eq!(of("inventing"), ["stub_contract: search is defined"]);
        assert_eq!(
            of("hand_written"),
            ["missing: priority", "invalid: reliability = 2.0"]
        );
        assert!(
            of("broken")[0].starts_with("invalid_definition:"),
            "{:?}",
            of("broken")
        );
        assert_eq!(of("dup_a"), ["id_mismatch", "duplicate_id: dup"]);
        assert_eq!(of("renamed"), ["id_mismatch"]);

        let one = validate(&files, Some("real"));
        assert_eq!((one.providers, one.errors.len()), (1, 0));
        assert_eq!(validate(&files, Some("dup")).providers, 2, "by id as well");
    }
}
