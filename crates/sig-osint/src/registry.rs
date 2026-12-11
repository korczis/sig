//! `Sig.OSINT.ProviderRegistry` and `Sig.OSINT.ProviderAdapter` as a pure state machine. The
//! clock is the caller's (`now`, Unix milliseconds) and so is every exchange: the host asks
//! the registry what to do, does it, and tells the registry what happened.
//!
//! * Entries: the registry's own fields at the top (`id`, `status`, `health_status`,
//!   `registered_at`, `last_health_check`) and the provider's under `metadata`, the unified
//!   shape the adapter gave ([`info`]).
//! * The adapter's two Elixir contracts (`Sig.OSINT.Provider`, `Sig.OSINT.Behaviour`) are one
//!   data model here ([`crate::model`]); its dispatch is [`crate::search::plan`], which
//!   answers an operation a provider does not define as the behaviour interface did
//!   (documents and relationships `[]`, an entity `not_found`).
//! * Health: a provider without a live data source is `stub` and never searched; a live one
//!   is probed with the search `test` within 5 s: `healthy` when it answers, `degraded` when
//!   it answers an error, `unhealthy` when the probe crashes. Unchecked, `unknown`.
//! * Statistics: providers by region and by category (`unknown` when a provider names
//!   none), searches and entity lookups made through the registry, and their running mean
//!   response time.
//! * Activities: what the application broadcast on PubSub's `osint_activities` topic
//!   (`search_started`, `search_completed`, `search_error`, `entity_lookup_*`,
//!   `health_check`, `registry_refreshed`) is queued here and drained by the host, which
//!   prints it as an event stream (`sig osint ... --events`).
//!
//! port: Sig.OSINT.ProviderRegistry, Sig.OSINT.ProviderAdapter

use crate::{summary, Provider, Registry};
use serde_json::{json, Value};
use std::collections::BTreeMap;

/// The probe a health check searches for, and its timeout.
pub const PROBE_QUERY: &str = "test";
pub const PROBE_TIMEOUT_MS: u64 = 5_000;

/// A provider's metadata in the adapter's unified shape: its listing ([`summary`]) plus the
/// data types it serves.
pub fn info(p: &Provider) -> Value {
    let mut v = summary(p);
    v["data_types"] = json!(p.data_types());
    v
}

#[derive(Debug, Clone)]
struct Entry {
    provider: Provider,
    health_status: String,
    last_health_check: Option<i64>,
    registered_at: i64,
}

/// What a health check asks the host to do.
#[derive(Debug, Clone, PartialEq)]
pub enum Probe {
    /// Nothing: the answer is already known (a stub).
    Known(Value),
    /// Search the provider for `query` within `timeout_ms`, then [`ProviderRegistry::health`].
    Search { query: String, timeout_ms: u64 },
}

/// How a probe or a recorded operation ended.
#[derive(Debug, Clone, PartialEq)]
pub enum Outcome {
    /// It answered, with this many results.
    Ok(usize),
    /// It answered an error.
    Error(String),
    /// It crashed.
    Crashed(String),
}

#[derive(Debug, Clone)]
pub struct ProviderRegistry {
    entries: BTreeMap<String, Entry>,
    total_searches: u64,
    total_entity_lookups: u64,
    average_response_time: f64,
    last_refresh: i64,
    activities: Vec<Value>,
}

impl ProviderRegistry {
    /// Register every provider of `registry`.
    pub fn new(registry: &Registry, now: i64) -> Self {
        let mut r = ProviderRegistry {
            entries: BTreeMap::new(),
            total_searches: 0,
            total_entity_lookups: 0,
            average_response_time: 0.0,
            last_refresh: now,
            activities: vec![],
        };
        r.register(registry, now);
        r
    }

    fn register(&mut self, registry: &Registry, now: i64) {
        self.entries = registry
            .providers
            .values()
            .map(|p| {
                (
                    p.id.clone(),
                    Entry {
                        provider: p.clone(),
                        health_status: "unknown".into(),
                        last_health_check: None,
                        registered_at: now,
                    },
                )
            })
            .collect();
        self.last_refresh = now;
    }

    fn entry(e: &Entry) -> Value {
        json!({"id": e.provider.id, "metadata": info(&e.provider), "status": "active",
               "health_status": e.health_status, "registered_at": e.registered_at,
               "last_health_check": e.last_health_check})
    }

    pub fn list(&self) -> Vec<Value> {
        self.entries.values().map(Self::entry).collect()
    }

    pub fn get(&self, id: &str) -> Result<Value, String> {
        self.entries
            .get(id)
            .map(Self::entry)
            .ok_or_else(|| "not_found".into())
    }

    /// The providers whose metadata names `region`.
    pub fn by_region(&self, region: &str) -> Vec<&Provider> {
        self.entries
            .values()
            .map(|e| &e.provider)
            .filter(|p| p.region.as_deref() == Some(region))
            .collect()
    }

    /// The providers whose metadata names `category`.
    pub fn by_category(&self, category: &str) -> Vec<&Provider> {
        self.entries
            .values()
            .map(|e| &e.provider)
            .filter(|p| p.category.as_deref() == Some(category))
            .collect()
    }

    pub fn provider(&self, id: &str) -> Result<&Provider, String> {
        self.entries
            .get(id)
            .map(|e| &e.provider)
            .ok_or_else(|| "provider_not_found".into())
    }

    fn emit(&mut self, mut activity: Value, now: i64) {
        activity["timestamp"] = json!(now);
        self.activities.push(activity);
    }

    /// A search through the registry starts: the provider must be registered.
    pub fn search_started(&mut self, id: &str, query: &str, now: i64) -> Result<(), String> {
        self.provider(id)?;
        self.emit(
            json!({"type": "search_started", "provider": id, "query": query}),
            now,
        );
        Ok(())
    }

    /// It ended after `duration_ms`.
    pub fn search_ended(
        &mut self,
        id: &str,
        query: &str,
        outcome: &Outcome,
        duration_ms: f64,
        now: i64,
    ) {
        match outcome {
            Outcome::Crashed(e) => self.emit(
                json!({"type": "search_error", "provider": id, "query": query, "error": e}),
                now,
            ),
            _ => {
                let n = self.total_searches as f64;
                self.total_searches += 1;
                self.average_response_time =
                    (self.average_response_time * n + duration_ms) / (n + 1.0);
                let (status, count) = match outcome {
                    Outcome::Ok(c) => ("ok", *c),
                    _ => ("error", 0),
                };
                self.emit(
                    json!({"type": "search_completed", "provider": id, "query": query,
                           "result_count": count, "duration_ms": duration_ms,
                           "status": status}),
                    now,
                );
            }
        }
    }

    /// An entity lookup through the registry starts.
    pub fn lookup_started(&mut self, id: &str, entity_id: &str, now: i64) -> Result<(), String> {
        self.provider(id)?;
        self.emit(
            json!({"type": "entity_lookup_started", "provider": id, "entity_id": entity_id}),
            now,
        );
        Ok(())
    }

    /// It ended after `duration_ms`.
    pub fn lookup_ended(
        &mut self,
        id: &str,
        entity_id: &str,
        outcome: &Outcome,
        duration_ms: f64,
        now: i64,
    ) {
        match outcome {
            Outcome::Crashed(e) => self.emit(
                json!({"type": "entity_lookup_error", "provider": id, "entity_id": entity_id,
                       "error": e}),
                now,
            ),
            _ => {
                let ops = (self.total_searches + self.total_entity_lookups) as f64;
                self.total_entity_lookups += 1;
                self.average_response_time =
                    (self.average_response_time * ops + duration_ms) / (ops + 1.0);
                let status = if matches!(outcome, Outcome::Ok(_)) {
                    "ok"
                } else {
                    "error"
                };
                self.emit(
                    json!({"type": "entity_lookup_completed", "provider": id,
                           "entity_id": entity_id, "duration_ms": duration_ms,
                           "status": status}),
                    now,
                );
            }
        }
    }

    /// What checking `id`'s health takes. A stub's health is known at once (and recorded).
    pub fn probe(&mut self, id: &str, now: i64) -> Result<Probe, String> {
        if self.provider(id)?.live {
            Ok(Probe::Search {
                query: PROBE_QUERY.into(),
                timeout_ms: PROBE_TIMEOUT_MS,
            })
        } else {
            let h = json!({"status": "stub", "response_time_ms": null, "last_checked": now,
                           "message": "Provider has no live data source"});
            self.checked(id, h.clone(), now);
            Ok(Probe::Known(h))
        }
    }

    /// The health of `id` from its probe's outcome after `response_ms`; recorded.
    pub fn health(&mut self, id: &str, outcome: &Outcome, response_ms: f64, now: i64) -> Value {
        let (status, message) = match outcome {
            Outcome::Ok(_) => ("healthy", "Provider responding normally".to_string()),
            Outcome::Error(e) => ("degraded", format!("Provider returned error: {e}")),
            Outcome::Crashed(e) => ("unhealthy", format!("Provider health check failed: {e}")),
        };
        let h = json!({"status": status, "response_time_ms": response_ms, "last_checked": now,
                       "message": message});
        self.checked(id, h.clone(), now);
        h
    }

    fn checked(&mut self, id: &str, health: Value, now: i64) {
        if let Some(e) = self.entries.get_mut(id) {
            e.health_status = health["status"].as_str().unwrap_or("unknown").into();
            e.last_health_check = Some(now);
        }
        self.emit(
            json!({"type": "health_check", "provider": id, "health_status": health}),
            now,
        );
    }

    /// Every provider's last known health.
    pub fn health_status(&self) -> Value {
        let m: serde_json::Map<String, Value> = self
            .entries
            .iter()
            .map(|(id, e)| {
                (
                    id.clone(),
                    json!({"status": e.health_status, "last_check": e.last_health_check}),
                )
            })
            .collect();
        Value::Object(m)
    }

    pub fn statistics(&self) -> Value {
        let mut by_region: BTreeMap<String, usize> = BTreeMap::new();
        let mut by_category: BTreeMap<String, usize> = BTreeMap::new();
        for e in self.entries.values() {
            let p = &e.provider;
            *by_region
                .entry(p.region.clone().unwrap_or_else(|| "unknown".into()))
                .or_default() += 1;
            *by_category
                .entry(p.category.clone().unwrap_or_else(|| "unknown".into()))
                .or_default() += 1;
        }
        json!({"total_providers": self.entries.len(), "providers_by_region": by_region,
               "providers_by_category": by_category, "last_refresh": self.last_refresh,
               "total_searches": self.total_searches,
               "total_entity_lookups": self.total_entity_lookups,
               "average_response_time": self.average_response_time})
    }

    /// Register `registry` again (a provider added or removed as a file).
    pub fn refresh(&mut self, registry: &Registry, now: i64) {
        self.register(registry, now);
        let n = self.entries.len();
        self.emit(
            json!({"type": "registry_refreshed", "provider_count": n}),
            now,
        );
    }

    /// The activities queued since the last drain, oldest first.
    pub fn drain(&mut self) -> Vec<Value> {
        std::mem::take(&mut self.activities)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn registry() -> Registry {
        Registry::from_values(vec![
            json!({"id": "live", "name": "Live", "country": "CZ", "live": true,
                   "region": "czech_republic", "category": "business",
                   "search": {"routes": [{"id": "all", "result": "empty"}]}}),
            json!({"id": "no_region", "name": "No region", "country": "CZ"}),
            json!({"id": "stub", "name": "Stub", "country": "CZ", "live": false,
                   "data_types": ["entity"]}),
        ])
        .unwrap()
    }

    // test/sig/osint/provider_registry_test.exs
    #[test]
    fn counts_a_provider_without_region_or_category_as_unknown() {
        let r = ProviderRegistry::new(&registry(), 1);
        let s = r.statistics();
        assert_eq!(s["total_providers"], 3);
        assert_eq!(s["providers_by_region"]["unknown"], 2);
        assert_eq!(s["providers_by_category"]["unknown"], 2);
        assert_eq!(s["providers_by_region"]["czech_republic"], 1);
        assert_eq!(r.by_region("czech_republic").len(), 1);
        assert_eq!(r.by_category("business")[0].id, "live");
        assert_eq!(r.get("nope"), Err("not_found".into()));
        let e = r.get("stub").unwrap();
        assert_eq!(e["metadata"]["data_types"], json!(["entity"]));
        assert_eq!(e["health_status"], "unknown");
        assert_eq!(
            r.get("live").unwrap()["metadata"]["data_types"],
            json!(["entity", "document", "relationship"])
        );
        assert_eq!(r.list().len(), 3);
    }

    #[test]
    fn keeps_search_lookup_and_health_statistics() {
        let mut r = ProviderRegistry::new(&registry(), 1);
        r.search_started("live", "query", 2).unwrap();
        r.search_ended("live", "query", &Outcome::Ok(0), 4.0, 3);
        r.lookup_started("live", "1", 4).unwrap();
        r.lookup_ended("live", "1", &Outcome::Error("not_found".into()), 2.0, 5);
        assert_eq!(
            r.probe("live", 6).unwrap(),
            Probe::Search {
                query: "test".into(),
                timeout_ms: 5_000
            }
        );
        let h = r.health("live", &Outcome::Ok(0), 1.5, 7);
        assert_eq!(h["status"], "healthy");
        let s = r.statistics();
        assert_eq!(
            (
                s["total_searches"].clone(),
                s["total_entity_lookups"].clone()
            ),
            (json!(1), json!(1))
        );
        assert_eq!(s["average_response_time"], 3.0);
        assert!(r.search_started("nope", "q", 8).is_err());
        let kinds: Vec<String> = r
            .drain()
            .iter()
            .map(|a| a["type"].as_str().unwrap().to_string())
            .collect();
        assert_eq!(
            kinds,
            [
                "search_started",
                "search_completed",
                "entity_lookup_started",
                "entity_lookup_completed",
                "health_check"
            ]
        );
        assert!(r.drain().is_empty());
        assert_eq!(
            r.health("live", &Outcome::Error("x".into()), 1.0, 9)["message"],
            "Provider returned error: x"
        );
        assert_eq!(
            r.health("live", &Outcome::Crashed("boom".into()), 1.0, 9)["status"],
            "unhealthy"
        );
        r.search_ended("live", "q", &Outcome::Crashed("boom".into()), 1.0, 10);
        assert_eq!(
            r.statistics()["total_searches"],
            1,
            "a crash is not counted"
        );
        r.lookup_ended("live", "1", &Outcome::Crashed("boom".into()), 1.0, 10);
        let last = r.drain();
        assert_eq!(last.last().unwrap()["type"], "entity_lookup_error");
    }

    #[test]
    fn reports_a_stub_without_searching_it() {
        let mut r = ProviderRegistry::new(&registry(), 1);
        let Probe::Known(h) = r.probe("stub", 2).unwrap() else {
            panic!("a stub is not probed")
        };
        assert_eq!(h["status"], "stub");
        assert_eq!(h["response_time_ms"], Value::Null);
        assert_eq!(h["message"], "Provider has no live data source");
        let all = r.health_status();
        assert_eq!(all["stub"]["status"], "stub");
        assert_eq!(all["no_region"]["status"], "unknown");
        assert_eq!(r.statistics()["total_searches"], 0);
        assert!(r.probe("nope", 2).is_err());
    }

    #[test]
    fn a_refresh_is_announced() {
        let mut r = ProviderRegistry::new(&registry(), 1);
        r.refresh(&registry(), 5);
        let a = r.drain();
        assert_eq!(a[0]["type"], "registry_refreshed");
        assert_eq!(a[0]["provider_count"], 3);
        assert_eq!(r.statistics()["last_refresh"], 5);
    }
}
