//! The port ledger (`sig.port.ledger/v1`, `share/port/README.md`) as the site shows it: the
//! landing's "Port to Rust" section and the `port/` page. Nothing is computed here that the
//! ledger does not hold; this only groups it (areas by wave, modules by area) and adds the
//! links a page needs.

use serde_json::{json, Value};
use std::collections::BTreeMap;

/// The view of a ledger: `totals`, `waves` (each with its `areas`, each area with its
/// `modules`), `check`, `schema` and `retired` (the frozen record's commit and decision, or
/// null). `blob` is the repository's blob URL at the built commit (`.../blob/<sha>`); a module
/// of a frozen record links to the commit whose `lib/` the record counted, since the file is
/// gone from the built one. A missing ledger (`null`) gives an empty view with `present: false`.
pub fn view(ledger: &Value, blob: &str) -> Value {
    if !ledger.is_object() {
        return json!({"present": false, "waves": [], "totals": {}, "check": {},
                      "retired": null});
    }
    let elixir_blob = match (
        ledger["retired"]["elixir_commit"].as_str(),
        blob.rsplit_once('/'),
    ) {
        (Some(commit), Some((repo_blob, _))) => format!("{repo_blob}/{commit}"),
        _ => blob.to_string(),
    };
    let mut modules: BTreeMap<&str, Vec<Value>> = BTreeMap::new();
    for m in ledger["modules"].as_array().into_iter().flatten() {
        if let Some(area) = m["area"].as_str() {
            let file = m["file"].as_str().unwrap_or("");
            let line = m["line"].as_u64().unwrap_or(1);
            let mut row = m.clone();
            row["href"] = json!(format!("{elixir_blob}/{file}#L{line}"));
            if let Some(ev) = m["evidence"].as_str() {
                let (path, at) = ev.split_once(':').unwrap_or((ev, ""));
                let anchor = if at.is_empty() {
                    String::new()
                } else {
                    format!("#L{at}")
                };
                row["evidence_href"] = json!(format!("{blob}/{path}{anchor}"));
            }
            modules.entry(area).or_default().push(row);
        }
    }
    let areas: BTreeMap<&str, Value> = ledger["areas"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|a| {
            let id = a["id"].as_str()?;
            let mut row = a.clone();
            row["modules"] = json!(modules.get(id).cloned().unwrap_or_default());
            Some((id, row))
        })
        .collect();
    let waves: Vec<Value> = ledger["waves"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|w| {
            let mut row = w.clone();
            row["areas"] = json!(w["areas"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(|id| id.as_str().and_then(|id| areas.get(id)).cloned())
                .collect::<Vec<_>>());
            row
        })
        .collect();
    json!({
        "present": true,
        "schema": ledger["schema"],
        "totals": ledger["totals"],
        "check": ledger["check"],
        "retired": ledger["retired"],
        "waves": waves,
        "statuses": ["todo", "in-progress", "ported", "dropped", "empty"],
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn areas_group_by_wave_and_modules_by_area_with_links() {
        let ledger = json!({
            "schema": "sig.port.ledger/v1",
            "totals": {"done_percent": 50.0},
            "check": {"ok": true, "failures": [], "warnings": []},
            "waves": [{"wave": 1, "title": "W", "areas": ["a", "missing"]}],
            "areas": [{"id": "a", "counts": {"modules": 1}}],
            "modules": [
                {"module": "A", "file": "lib/a.ex", "line": 3, "area": "a",
                 "evidence": "crates/x/src/lib.rs:7"},
                {"module": "B", "file": "lib/b.ex", "line": 1, "area": null}
            ]
        });
        let v = view(&ledger, "https://g/blob/s");
        assert_eq!(v["present"], true);
        let area = &v["waves"][0]["areas"][0];
        assert_eq!(v["waves"][0]["areas"].as_array().unwrap().len(), 1);
        assert_eq!(area["modules"][0]["href"], "https://g/blob/s/lib/a.ex#L3");
        assert_eq!(
            area["modules"][0]["evidence_href"],
            "https://g/blob/s/crates/x/src/lib.rs#L7"
        );
        assert_eq!(v["totals"]["done_percent"], 50.0);
    }

    #[test]
    fn a_frozen_record_links_its_modules_to_the_commit_it_counted() {
        let ledger = json!({
            "retired": {"elixir_commit": "c0ffee", "decision": "d.md"},
            "waves": [], "areas": [{"id": "a"}],
            "modules": [{"module": "A", "file": "lib/a.ex", "line": 3, "area": "a",
                         "evidence": "crates/x/src/lib.rs"}]
        });
        let v = view(&ledger, "https://g/blob/s");
        assert_eq!(v["retired"]["elixir_commit"], "c0ffee");
        let a = view(
            &json!({"waves": [{"areas": ["a"]}], "areas": ledger["areas"],
                            "modules": ledger["modules"], "retired": ledger["retired"]}),
            "https://g/blob/s",
        );
        let m = &a["waves"][0]["areas"][0]["modules"][0];
        assert_eq!(m["href"], "https://g/blob/c0ffee/lib/a.ex#L3");
        assert_eq!(m["evidence_href"], "https://g/blob/s/crates/x/src/lib.rs");
    }

    #[test]
    fn no_ledger_is_an_empty_view() {
        let v = view(&Value::Null, "b");
        assert_eq!(v["present"], false);
        assert_eq!(v["waves"], json!([]));
    }
}
