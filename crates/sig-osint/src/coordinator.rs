//! `Sig.OSINT.Coordinator` without the processes: which providers a search asks, in which
//! phases (the strategy), and how their answers become one result. The host runs each
//! [`Phase`] (the providers in parallel, each within its own timeout, the phase within its
//! deadline), hands the answers back with [`Coordinator::record`], and asks for the next
//! phase until there is none; [`Coordinator::finish`] assembles the result.
//!
//! * Selection: `:all` is every live provider (a stub answers only when named); named
//!   providers are kept when they exist; then a `search_type` other than `all` keeps the
//!   providers whose `data_types` include it.
//! * Strategies: `all` (one phase, wait for everyone), `any` (one phase, stop at the first
//!   provider with results; the others are reported timed out), `primary_first` (the primary
//!   providers, then, only if they found nothing, the others within the time left),
//!   `prioritized` (one provider at a time by descending priority, while time is left). An
//!   unknown strategy searches as `all` and is reported as given.
//! * A provider's timeout is its `provider_timeouts` entry bounded by the phase's; one that
//!   outlives it is `timeout` with "Provider search timed out after `<ms>`ms"; one still running
//!   at the phase deadline is `timeout` with "Search timed out"; one that crashes is `error`
//!   with "Provider crashed: `<reason>`".
//! * Assembly: each provider's results capped at `max_results_per_provider`, tagged with
//!   `__provider__` in provider order, deduplicated by `id`, else `ico`, else the whole
//!   result (when `deduplicate`); the metadata basic, or full with `include_metadata`.
//!
//! Not ported: `enhanced_search`'s semantic and hybrid modes, which asked the dropped
//! Meilisearch adapter (map area `osint-search-server`); its `traditional` mode is `search`.
//! Telemetry spans are BEAM plumbing; the host records each run instead. The search result
//! was never stored (`store_search_results/1` only logged).
//!
//! port: Sig.OSINT.Coordinator

use crate::merge::ProviderResult;
use crate::{Provider, Registry};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashSet};

/// The search options (`search/2`'s keyword list) with the Elixir defaults.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Options {
    pub strategy: String,
    pub timeout_ms: u64,
    pub provider_timeouts: BTreeMap<String, u64>,
    /// `None` keeps every result (`:infinity`).
    pub max_results_per_provider: Option<usize>,
    pub normalize_results: bool,
    pub deduplicate: bool,
    pub include_metadata: bool,
    /// `all`, `entity`, `document` or `relationship`.
    pub search_type: String,
}

impl Default for Options {
    fn default() -> Self {
        Options {
            strategy: "all".into(),
            timeout_ms: 30_000,
            provider_timeouts: BTreeMap::new(),
            max_results_per_provider: Some(100),
            normalize_results: true,
            deduplicate: true,
            include_metadata: true,
            search_type: "all".into(),
        }
    }
}

/// The providers a search asks: every live one (`named` is `None`), or the named ones that
/// exist, in the order given; then those that serve `search_type`.
pub fn select(registry: &Registry, named: Option<&[String]>, search_type: &str) -> Vec<Provider> {
    let chosen: Vec<&Provider> = match named {
        None => registry.live().collect(),
        Some(ids) => ids
            .iter()
            .filter_map(|id| registry.providers.get(id))
            .collect(),
    };
    chosen
        .into_iter()
        .filter(|p| p.supports(search_type))
        .cloned()
        .collect()
}

/// One phase: these providers in parallel, each within its timeout (ms), the whole phase
/// within `timeout_ms`; with `stop_at_first_results`, the phase ends as soon as a provider
/// answers `ok` with at least one result.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Phase {
    pub providers: Vec<(String, u64)>,
    pub timeout_ms: u64,
    pub stop_at_first_results: bool,
}

/// A provider still running at the phase deadline.
pub fn timeout_result(provider: &str) -> ProviderResult {
    ProviderResult {
        provider: provider.into(),
        status: "timeout".into(),
        results: vec![],
        error: Some("Search timed out".into()),
        execution_time_ms: 0,
    }
}

/// A provider that outlived its own timeout.
pub fn provider_timeout_result(provider: &str, timeout_ms: u64) -> ProviderResult {
    ProviderResult {
        provider: provider.into(),
        status: "timeout".into(),
        results: vec![],
        error: Some(format!("Provider search timed out after {timeout_ms}ms")),
        execution_time_ms: timeout_ms,
    }
}

/// A provider whose search crashed.
pub fn crash_result(provider: &str, reason: &str) -> ProviderResult {
    ProviderResult {
        provider: provider.into(),
        status: "error".into(),
        results: vec![],
        error: Some(format!("Provider crashed: {reason}")),
        execution_time_ms: 0,
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Strategy {
    All,
    Any,
    PrimaryFirst,
    Prioritized,
}

/// One search's progress through its strategy.
#[derive(Debug, Clone)]
pub struct Coordinator {
    opts: Options,
    strategy: Strategy,
    providers: Vec<Provider>,
    stage: usize,
    pending: Vec<String>,
    answers: BTreeMap<String, ProviderResult>,
}

impl Coordinator {
    pub fn new(providers: Vec<Provider>, opts: Options) -> Self {
        let strategy = match opts.strategy.as_str() {
            "any" => Strategy::Any,
            "primary_first" => Strategy::PrimaryFirst,
            "prioritized" => Strategy::Prioritized,
            _ => Strategy::All,
        };
        let mut providers = providers;
        if strategy == Strategy::Prioritized {
            // a stable sort, as Enum.sort_by/3 is
            providers.sort_by(|a, b| b.priority.cmp(&a.priority));
        }
        Coordinator {
            opts,
            strategy,
            providers,
            stage: 0,
            pending: vec![],
            answers: BTreeMap::new(),
        }
    }

    pub fn options(&self) -> &Options {
        &self.opts
    }

    fn phase(&mut self, list: Vec<&Provider>, timeout_ms: u64, stop: bool) -> Phase {
        let providers: Vec<(String, u64)> = list
            .iter()
            .map(|p| {
                let own = self
                    .opts
                    .provider_timeouts
                    .get(&p.id)
                    .copied()
                    .unwrap_or(timeout_ms);
                (p.id.clone(), own.min(timeout_ms))
            })
            .collect();
        self.pending = providers.iter().map(|(id, _)| id.clone()).collect();
        Phase {
            providers,
            timeout_ms,
            stop_at_first_results: stop,
        }
    }

    fn total(&self) -> usize {
        self.answers.values().map(|a| a.results.len()).sum()
    }

    /// The next phase to run, `elapsed_ms` into the search; `None` when the search is done.
    pub fn next(&mut self, elapsed_ms: u64) -> Option<Phase> {
        let global = self.opts.timeout_ms;
        let stage = self.stage;
        self.stage += 1;
        let all: Vec<Provider> = self.providers.clone();
        match self.strategy {
            Strategy::All | Strategy::Any if stage == 0 => {
                let stop = self.strategy == Strategy::Any;
                Some(self.phase(all.iter().collect(), global, stop))
            }
            Strategy::PrimaryFirst if stage == 0 => {
                let primary = all.iter().filter(|p| p.primary).collect();
                Some(self.phase(primary, global, false))
            }
            Strategy::PrimaryFirst if stage == 1 && self.total() == 0 => {
                // The time left; Elixir's elapsed_time/1 read a start time it never set and so
                // gave the fallback the whole timeout again.
                let left = global.saturating_sub(elapsed_ms);
                let secondary = all.iter().filter(|p| !p.primary).collect();
                Some(self.phase(secondary, left, false))
            }
            Strategy::Prioritized if stage < all.len() && elapsed_ms <= global => {
                let left = global - elapsed_ms;
                Some(self.phase(vec![&all[stage]], left, false))
            }
            _ => None,
        }
    }

    /// The answers of the phase just run. A provider of the phase that did not answer is
    /// reported as still running at the deadline.
    pub fn record(&mut self, answers: Vec<ProviderResult>) {
        let max = self.opts.max_results_per_provider;
        for mut a in answers {
            if let Some(m) = max {
                a.results.truncate(m);
            }
            self.answers.insert(a.provider.clone(), a);
        }
        for id in std::mem::take(&mut self.pending) {
            self.answers
                .entry(id.clone())
                .or_insert_with(|| timeout_result(&id));
        }
    }

    /// The search result, `elapsed_ms` after it started (the host adds `query` and
    /// `metadata.timestamp`).
    pub fn finish(self, elapsed_ms: u64) -> Value {
        assemble(self.answers.into_values().collect(), &self.opts, elapsed_ms)
    }
}

/// The search result from the providers' answers: results, metadata and per-provider map.
pub fn assemble(mut answers: Vec<ProviderResult>, opts: &Options, elapsed_ms: u64) -> Value {
    answers.sort_by(|a, b| a.provider.cmp(&b.provider));
    for a in &mut answers {
        if let Some(m) = opts.max_results_per_provider {
            a.results.truncate(m);
        }
    }
    let tagged = answers.iter().flat_map(|a| {
        a.results.iter().map(move |r| {
            let mut t = r.clone();
            if let Value::Object(m) = &mut t {
                m.insert("__provider__".into(), json!(a.provider));
            }
            t
        })
    });
    let results: Vec<Value> = if opts.deduplicate {
        let mut seen = HashSet::new();
        tagged
            .filter(|r| {
                let key = r
                    .get("id")
                    .filter(|v| !v.is_null())
                    .or_else(|| r.get("ico").filter(|v| !v.is_null()))
                    .unwrap_or(r)
                    .to_string();
                seen.insert(key)
            })
            .collect()
    } else {
        tagged.collect()
    };
    let total: usize = answers.iter().map(|a| a.results.len()).sum();
    let mut metadata = json!({"execution_time_ms": elapsed_ms, "total_results": total});
    if opts.include_metadata {
        let ok = answers.iter().filter(|a| a.status == "ok").count();
        let m = metadata.as_object_mut().unwrap();
        for (k, v) in [
            ("total_execution_time_ms", json!(elapsed_ms)),
            ("provider_count", json!(answers.len())),
            ("providers_contacted", json!(answers.len())),
            ("providers_successful", json!(ok)),
            ("providers_failed", json!(answers.len() - ok)),
            ("strategy", json!(opts.strategy)),
            ("search_type", json!(opts.search_type)),
            ("normalized", json!(opts.normalize_results)),
            ("deduplicated", json!(opts.deduplicate)),
        ] {
            m.insert(k.into(), v);
        }
    }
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
    json!({"results": results, "metadata": metadata, "providers": providers})
}

#[cfg(test)]
mod tests {
    use super::*;

    fn provider(id: &str, primary: bool, priority: i64, types: &[&str]) -> Provider {
        serde_json::from_value(json!({"id": id, "name": id, "country": "CZ", "live": true,
            "primary": primary, "priority": priority, "data_types": types}))
        .unwrap()
    }

    #[test]
    fn options_default_as_in_elixir() {
        let o: Options = serde_json::from_value(json!({"strategy": "any"})).unwrap();
        assert_eq!(o.strategy, "any");
        assert_eq!(o.timeout_ms, 30_000);
        assert_eq!(o.max_results_per_provider, Some(100));
        assert!(o.normalize_results && o.deduplicate && o.include_metadata);
    }

    #[test]
    fn prioritized_runs_one_provider_at_a_time_while_time_is_left() {
        let ps = vec![
            provider("low", false, 1, &["entity"]),
            provider("high", false, 9, &["entity"]),
        ];
        let mut c = Coordinator::new(
            ps,
            Options {
                strategy: "prioritized".into(),
                timeout_ms: 100,
                ..Options::default()
            },
        );
        let first = c.next(0).unwrap();
        assert_eq!(first.providers, vec![("high".to_string(), 100)]);
        c.record(vec![]);
        let second = c.next(40).unwrap();
        assert_eq!(second.providers, vec![("low".to_string(), 60)]);
        c.record(vec![]);
        assert_eq!(c.next(50), None);
        let out = c.finish(50);
        assert_eq!(out["providers"]["high"]["status"], "timeout");
        assert_eq!(out["providers"]["high"]["error"], "Search timed out");
    }

    #[test]
    fn prioritized_stops_past_the_deadline() {
        let ps = vec![provider("a", false, 2, &[]), provider("b", false, 1, &[])];
        let mut c = Coordinator::new(
            ps,
            Options {
                strategy: "prioritized".into(),
                timeout_ms: 10,
                ..Options::default()
            },
        );
        assert!(c.next(0).is_some());
        c.record(vec![]);
        assert_eq!(c.next(11), None, "the second provider is never asked");
        assert_eq!(c.finish(11)["metadata"]["provider_count"], 1);
    }

    #[test]
    fn provider_timeouts_are_bounded_by_the_phase() {
        let ps = vec![provider("a", false, 1, &[]), provider("b", false, 1, &[])];
        let mut opts = Options {
            timeout_ms: 100,
            ..Options::default()
        };
        opts.provider_timeouts.insert("a".into(), 50);
        opts.provider_timeouts.insert("b".into(), 5_000);
        let mut c = Coordinator::new(ps, opts);
        let p = c.next(0).unwrap();
        assert_eq!(
            p.providers,
            vec![("a".to_string(), 50), ("b".to_string(), 100)]
        );
        assert!(!p.stop_at_first_results);
        assert_eq!(
            provider_timeout_result("a", 50).error.unwrap(),
            "Provider search timed out after 50ms"
        );
        assert_eq!(crash_result("a", "x").error.unwrap(), "Provider crashed: x");
    }
}
