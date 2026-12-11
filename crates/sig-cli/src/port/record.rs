//! The port's record after the retirement of the Elixir application (`.ai/repo/adrs/0005`):
//! `share/port/ledger.json`, the last ledger `sig port status` derived from `lib/`, frozen by
//! `sig port freeze` with the commit whose `lib/` it counted and the browser routes of the
//! retired router. Its numbers are data now; what is still derived on every run is the
//! evidence:
//!
//! * every module the record calls `ported` must still be claimed by a port marker over Rust
//!   code in its area's evidence crate (deleting the Rust port fails the check);
//! * a marker must not claim a dropped module, sit in another crate than its module's area
//!   targets, or sit in a file without Rust code;
//! * no Elixir source may come back (`<elixir>/**/*.ex`, `mix.exs`);
//! * the record must add up: its modules' lines per status are its totals and each area's
//!   counts, and it is 100 % done (the condition of the retirement).
//!
//! The output is the record with the markers, the module evidence and the check of this run.

use super::{glob, markers};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::path::Path;

/// Where the record lives, relative to the repository root.
pub const RECORD: &str = "share/port/ledger.json";

/// The schema the record keeps (`sig.port.ledger/v1`, with `retired` and `routes`).
pub const SCHEMA: &str = "sig.port.ledger/v1";

/// The record at `file`, checked for its schema and its `retired` section.
pub fn read(file: &Path) -> Result<Value, String> {
    let text = std::fs::read_to_string(file).map_err(|e| format!("{}: {e}", file.display()))?;
    let v: Value = serde_json::from_str(&text).map_err(|e| format!("{}: {e}", file.display()))?;
    if v["schema"] != SCHEMA {
        return Err(format!(
            "{}: schema {}, expected {SCHEMA:?}",
            file.display(),
            v["schema"]
        ));
    }
    if !v["retired"]["elixir_commit"].is_string() {
        return Err(format!(
            "{}: no retired.elixir_commit (not a frozen record)",
            file.display()
        ));
    }
    Ok(v)
}

/// The crate whose sources must carry the markers of a target (`sig.port.map/v1` targets):
/// a `crate` or `static-site` target's crate, a `cli` target's crate or `sig-cli`; none for a
/// drop.
pub fn evidence_crate(target: &Value) -> Option<String> {
    match target["kind"].as_str() {
        Some("cli") => Some(target["crate"].as_str().unwrap_or("sig-cli").to_string()),
        Some("crate") | Some("static-site") => target["crate"].as_str().map(Into::into),
        _ => None,
    }
}

fn str_of<'a>(v: &'a Value, k: &str) -> &'a str {
    v[k].as_str().unwrap_or_default()
}

/// Every `.ex` file under `<root>/<elixir>` and a `mix.exs` at the root.
fn elixir_sources(root: &Path, elixir: &str) -> Vec<String> {
    let mut found = vec![];
    markers::walk(root, &root.join(elixir), &mut found);
    let mut out: Vec<String> = found
        .iter()
        .map(|p| markers::rel(p))
        .filter(|p| p.ends_with(".ex"))
        .collect();
    if root.join("mix.exs").is_file() {
        out.push("mix.exs".into());
    }
    out
}

/// The record re-judged against the repository at `root`: markers and evidence of this tree,
/// and the check.
pub fn status(root: &Path, file: &Path) -> Result<Value, String> {
    let mut rec = read(file)?;
    let elixir = rec["sources"]["elixir"]
        .as_str()
        .unwrap_or("lib")
        .to_string();
    let rust = rec["sources"]["rust"]
        .as_str()
        .unwrap_or("crates")
        .to_string();
    let areas: BTreeMap<String, Value> = rec["areas"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|a| (str_of(a, "id").to_string(), a.clone()))
        .collect();
    let names: Vec<String> = rec["modules"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|m| str_of(m, "module").to_string())
        .collect();
    let refs: Vec<&str> = names.iter().map(String::as_str).collect();
    let found = markers::scan(root, &rust, &refs);

    let mut failures: Vec<String> = vec![];
    let mut warnings: Vec<String> = vec![];
    for f in elixir_sources(root, &elixir) {
        failures.push(format!(
            "{f}: Elixir source after the retirement; the application is retired (ADR 0005)"
        ));
    }

    // Each module: its evidence now, and what the markers claim about it.
    let mut sums: BTreeMap<String, [u64; 4]> = BTreeMap::new();
    let mut total = [0u64; 4];
    for m in rec["modules"].as_array_mut().into_iter().flatten() {
        let name = str_of(m, "module").to_string();
        let area_id = str_of(m, "area").to_string();
        let status = str_of(m, "status").to_string();
        let lines = m["lines"].as_u64().unwrap_or(0);
        let Some(area) = areas.get(&area_id) else {
            failures.push(format!("{name}: its area {area_id:?} is not in the record"));
            continue;
        };
        let target = &area["target"];
        let wanted = evidence_crate(target);
        let claims: Vec<&markers::Marker> = found
            .iter()
            .filter(|k| glob::module(&k.glob, &name))
            .collect();
        for k in &claims {
            match &wanted {
                None => failures.push(format!(
                    "{}:{}: marks {name} as ported, but area {area_id} drops it",
                    k.file, k.line
                )),
                Some(c) if c != &k.krate => failures.push(format!(
                    "{}:{}: ports {name} into crate {}, but area {area_id} targets {}",
                    k.file,
                    k.line,
                    k.krate,
                    str_of(area, "target_label")
                )),
                _ => {}
            }
        }
        let evidence = claims
            .iter()
            .find(|k| k.has_code && wanted.as_deref() == Some(k.krate.as_str()));
        match (status.as_str(), evidence) {
            ("ported", Some(k)) => m["evidence"] = json!(k.file),
            ("ported", None) => {
                failures.push(format!(
                    "{name}: ported by the record (area {area_id}), but no marker over Rust \
                     code in crate {} claims it",
                    wanted.as_deref().unwrap_or("?")
                ));
                if let Some(o) = m.as_object_mut() {
                    o.remove("evidence");
                }
            }
            _ => {}
        }
        let slot = match status.as_str() {
            "ported" => 1,
            "dropped" => 2,
            _ => 3,
        };
        for acc in [sums.entry(area_id).or_insert([0; 4]), &mut total] {
            acc[0] += 1;
            acc[slot] += lines;
        }
    }
    for k in &found {
        if !k.has_code {
            failures.push(format!(
                "{}:{}: claims `port: {}` but the file holds no Rust item",
                k.file, k.line, k.glob
            ));
        }
        if k.matches == 0 {
            warnings.push(format!(
                "{}:{}: `port: {}` matches no module of the record (a typo)",
                k.file, k.line, k.glob
            ));
        }
    }

    // The record adds up and is done.
    let t = &rec["totals"];
    let n = |v: &Value, k: &str| v[k]["lines"].as_u64().unwrap_or(0);
    if (t["modules"].as_u64(), n(t, "ported"), n(t, "dropped"))
        != (Some(total[0]), total[1], total[2])
        || total[3] > 0
    {
        failures.push(format!(
            "the record's totals are not its modules': {} modules, {} ported and {} dropped \
             lines, {} lines in another status",
            total[0], total[1], total[2], total[3]
        ));
    }
    if t["done_percent"].as_f64() != Some(100.0) {
        failures.push(format!(
            "the record is {}% done; the retirement needs every area ported or dropped",
            t["done_percent"]
        ));
    }
    for (id, a) in &areas {
        let s = sums.get(id).copied().unwrap_or([0; 4]);
        let c = &a["counts"];
        if c["modules"].as_u64() != Some(s[0]) || c["lines"].as_u64() != Some(s[1] + s[2] + s[3]) {
            failures.push(format!(
                "area {id}: the record's counts are not its modules' ({} modules, {} lines)",
                s[0],
                s[1] + s[2] + s[3]
            ));
        }
    }

    rec["sources"] = json!({"record": RECORD, "elixir": elixir, "rust": rust});
    rec["markers"] = serde_json::to_value(&found).map_err(|e| e.to_string())?;
    rec["check"] = json!({"ok": failures.is_empty(), "failures": failures, "warnings": warnings});
    Ok(rec)
}
