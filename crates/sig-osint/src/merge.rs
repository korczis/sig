//! A provider's answer as the host observed it, and the merge of several answers (the
//! `osint.merge` operation): [`crate::coordinator::assemble`] with the default options.

use serde::{Deserialize, Serialize};
use serde_json::Value;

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

/// The merged search: results across providers and the metadata of the run, as
/// [`crate::coordinator::assemble`] builds it with `strategy` and the per-provider cap (no cap
/// when `None`) and the other options at their defaults.
pub fn merge(
    answers: Vec<ProviderResult>,
    max_per_provider: Option<usize>,
    strategy: &str,
    execution_time_ms: u64,
) -> Value {
    let opts = crate::coordinator::Options {
        strategy: strategy.into(),
        max_results_per_provider: max_per_provider,
        ..Default::default()
    };
    crate::coordinator::assemble(answers, &opts, execution_time_ms)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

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
