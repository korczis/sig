//! SIG's OSINT core. No I/O: the same natively and in wasm32 (through `sig-core`'s `eval`).
//!
//! A provider is data (`share/osint/providers/<id>.yaml`, [`model::Provider`]); a live one
//! declares how a query becomes a request ([`search::plan`]) and how the response becomes
//! entities ([`search::parse`]), in the mapping language of [`expr`]. The host makes the
//! HTTP exchange between the two and merges the providers' answers with [`merge::merge`].
//! [`query::normalize`] classifies a query (IČO with its check digit, DIČ, name, ...).

pub mod expr;
pub mod markup;
pub mod merge;
pub mod model;
pub mod query;
pub mod search;

pub use model::Provider;

use serde_json::{json, Value};
use std::collections::BTreeMap;

/// Every provider definition, embedded at build time from `share/osint/providers/`.
pub const EMBEDDED: &str = include_str!(concat!(env!("OUT_DIR"), "/providers.json"));

/// Providers by id.
#[derive(Debug, Clone, Default)]
pub struct Registry {
    pub providers: BTreeMap<String, Provider>,
}

impl Registry {
    /// The registry embedded in this build.
    pub fn embedded() -> Registry {
        Registry::from_json(EMBEDDED).expect("the embedded providers are valid")
    }

    /// From a JSON array of provider definitions; a duplicate id is an error.
    pub fn from_json(text: &str) -> Result<Registry, String> {
        let list: Vec<Value> = serde_json::from_str(text).map_err(|e| e.to_string())?;
        Registry::from_values(list)
    }

    pub fn from_values(list: Vec<Value>) -> Result<Registry, String> {
        let mut providers = BTreeMap::new();
        for v in list {
            let id = v
                .get("id")
                .and_then(Value::as_str)
                .unwrap_or("?")
                .to_string();
            let p: Provider =
                serde_json::from_value(v).map_err(|e| format!("provider {id}: {e}"))?;
            if providers.insert(p.id.clone(), p).is_some() {
                return Err(format!("duplicate provider id: {id}"));
            }
        }
        Ok(Registry { providers })
    }

    pub fn get(&self, id: &str) -> Result<&Provider, String> {
        self.providers
            .get(id)
            .ok_or_else(|| format!("unknown provider: {id}"))
    }

    /// Providers with a live data source: the default fan-out (stubs answer only when named).
    pub fn live(&self) -> impl Iterator<Item = &Provider> {
        self.providers.values().filter(|p| p.live)
    }
}

/// A provider's metadata for a listing (no search definition, no prose).
pub fn summary(p: &Provider) -> Value {
    let mut v = serde_json::to_value(p).expect("a provider serialises");
    let m = v.as_object_mut().unwrap();
    m.remove("doc");
    for op in model::OPERATIONS {
        m.remove(op);
    }
    m.insert(
        "operations".into(),
        json!(model::OPERATIONS
            .iter()
            .filter(|op| p.operation(op).ok().flatten().is_some())
            .collect::<Vec<_>>()),
    );
    m.insert("env".into(), json!(p.env_names()));
    v
}

fn options(req: &Value) -> search::Options {
    search::Options {
        max_results: req.get("max_results").and_then(Value::as_u64),
        env: req
            .get("env")
            .and_then(Value::as_object)
            .map(|m| {
                m.iter()
                    .filter_map(|(k, v)| v.as_str().map(|s| (k.clone(), s.to_string())))
                    .collect()
            })
            .unwrap_or_default(),
    }
}

/// The operation a plan or parse is for (`search` when absent).
fn operation(req: &Value) -> &str {
    req.get("operation")
        .and_then(Value::as_str)
        .unwrap_or("search")
}

fn str_field<'a>(req: &'a Value, k: &str) -> Result<&'a str, String> {
    req.get(k)
        .and_then(Value::as_str)
        .ok_or_else(|| format!("bad_request: {k} is required"))
}

/// The `osint.*` operations of `sig-core`'s `eval`. A request may carry its own
/// `providers` (a list of definitions) instead of the embedded registry.
///
/// * `osint.providers` (`live`, `country`, `feature`: filters) -> `{count, providers}`
/// * `osint.normalize` (`query`) -> the classification
/// * `osint.plan` (`provider`, `operation`, `query`, `max_results`, `env`) -> the request
/// * `osint.parse` (`provider`, `operation`, `query`, `status`, `body`, ...) ->
///   `{ok, results | error}`; `operation` is `search` (default), `entity`, `relationships`
///   or `documents`
/// * `osint.merge` (`answers`, `max_per_provider`, `strategy`) -> the merged search
pub fn eval(req: &Value) -> Result<Value, String> {
    let op = str_field(req, "op")?;
    let registry = || match req.get("providers") {
        Some(Value::Array(list)) => Registry::from_values(list.clone()),
        _ => Ok(Registry::embedded()),
    };
    Ok(match op {
        "osint.providers" => {
            let reg = registry()?;
            let live = req.get("live").and_then(Value::as_bool);
            let country = req.get("country").and_then(Value::as_str);
            let feature = req.get("feature").and_then(Value::as_str);
            let list: Vec<Value> = reg
                .providers
                .values()
                .filter(|p| live.is_none_or(|l| p.live == l))
                .filter(|p| country.is_none_or(|c| p.country.eq_ignore_ascii_case(c)))
                .filter(|p| feature.is_none_or(|f| p.features.iter().any(|x| x == f)))
                .map(summary)
                .collect();
            json!({"count": list.len(), "providers": list})
        }
        "osint.normalize" => json!(query::normalize(str_field(req, "query")?)),
        "osint.plan" => {
            let reg = registry()?;
            let p = reg.get(str_field(req, "provider")?)?;
            json!(search::plan(
                p,
                operation(req),
                str_field(req, "query")?,
                &options(req)
            ))
        }
        "osint.parse" => {
            let reg = registry()?;
            let p = reg.get(str_field(req, "provider")?)?;
            let status = req.get("status").and_then(Value::as_u64).unwrap_or(200) as u16;
            match search::parse(
                p,
                operation(req),
                str_field(req, "query")?,
                &options(req),
                status,
                str_field(req, "body")?,
            ) {
                Ok(results) => json!({"ok": true, "results": results}),
                Err(error) => json!({"ok": false, "error": error}),
            }
        }
        "osint.merge" => {
            let answers: Vec<merge::ProviderResult> =
                serde_json::from_value(req.get("answers").cloned().unwrap_or(json!([])))
                    .map_err(|e| format!("bad_request: answers: {e}"))?;
            let max = req
                .get("max_per_provider")
                .and_then(Value::as_u64)
                .map(|n| n as usize);
            let strategy = req.get("strategy").and_then(Value::as_str).unwrap_or("all");
            let elapsed = req
                .get("execution_time_ms")
                .and_then(Value::as_u64)
                .unwrap_or(0);
            merge::merge(answers, max, strategy, elapsed)
        }
        other => return Err(format!("bad_request: unknown op {other}")),
    })
}
