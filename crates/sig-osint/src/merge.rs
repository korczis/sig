//! What `Sig.OSINT.Coordinator` does with the providers' answers: cap each provider's
//! results, tag every result with its provider, deduplicate by `id`, else `ico`, else the
//! whole result (the first one wins), and count successes and failures.

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashSet;

/// One provider's answer, as the host observed it.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ProviderResult {
    pub provider: String,
    /// `ok`, `error` or `timeout`.
    pub status: String,
    #[serde(default)]
    pub results: Vec<Value>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    #[serde(default)]
    pub execution_time_ms: u64,
}

/// The merged search: results across providers and the metadata of the run.
pub fn merge(
    mut answers: Vec<ProviderResult>,
    max_per_provider: Option<usize>,
    strategy: &str,
    execution_time_ms: u64,
) -> Value {
    // The coordinator's provider map iterates in key order.
    answers.sort_by(|a, b| a.provider.cmp(&b.provider));
    for a in &mut answers {
        if let Some(max) = max_per_provider {
            a.results.truncate(max);
        }
    }
    let mut seen = HashSet::new();
    let mut results = vec![];
    for a in &answers {
        for r in &a.results {
            let key = r
                .get("id")
                .filter(|v| !v.is_null())
                .or_else(|| r.get("ico").filter(|v| !v.is_null()))
                .unwrap_or(r)
                .to_string();
            if seen.insert(key) {
                let mut tagged = r.clone();
                if let Value::Object(m) = &mut tagged {
                    m.insert("__provider__".into(), json!(a.provider));
                }
                results.push(tagged);
            }
        }
    }
    let total: usize = answers.iter().map(|a| a.results.len()).sum();
    let ok = answers.iter().filter(|a| a.status == "ok").count();
    let providers: serde_json::Map<String, Value> = answers
        .iter()
        .map(|a| {
            (
                a.provider.clone(),
                json!({"status": a.status, "count": a.results.len(), "error": a.error,
                       "execution_time_ms": a.execution_time_ms, "results": a.results}),
            )
        })
        .collect();
    json!({
        "results": results,
        "metadata": {
            "execution_time_ms": execution_time_ms,
            "total_results": total,
            "provider_count": answers.len(),
            "providers_successful": ok,
            "providers_failed": answers.len() - ok,
            "strategy": strategy,
            "deduplicated": true,
        },
        "providers": providers,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn answer(p: &str, status: &str, results: Vec<Value>) -> ProviderResult {
        ProviderResult {
            provider: p.into(),
            status: status.into(),
            results,
            error: None,
            execution_time_ms: 1,
        }
    }

    #[test]
    fn dedups_by_id_then_ico_and_counts() {
        let merged = merge(
            vec![
                answer("res", "ok", vec![json!({"id": "1", "src": "res"})]),
                answer(
                    "ares",
                    "ok",
                    vec![
                        json!({"id": "1", "src": "ares"}),
                        json!({"ico": "2"}),
                        json!({"x": 1}),
                        json!({"x": 1}),
                    ],
                ),
                answer("dph", "error", vec![]),
            ],
            Some(3),
            "all",
            7,
        );
        let r = merged["results"].as_array().unwrap();
        assert_eq!(r.len(), 3);
        assert_eq!(r[0]["src"], "ares");
        assert_eq!(r[0]["__provider__"], "ares");
        assert_eq!(merged["metadata"]["total_results"], 4);
        assert_eq!(merged["metadata"]["providers_failed"], 1);
        assert_eq!(merged["providers"]["ares"]["count"], 3);
    }
}
