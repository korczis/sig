//! The response cache of `Sig.OSINT.HTTPClient.Cache` as a pure state machine: entries with a
//! time to live, least-recently-used eviction past `max_size`, hit and miss statistics. The
//! clock is the caller's (`now`, milliseconds), so the same calls give the same cache; the
//! host keeps one per process and asks it before every GET.
//!
//! * A key is `method:url:body_hash:headers_hash`, each hash the first 8 hex digits of a
//!   SHA-256 (the Elixir key hashed `:erlang.term_to_binary/1`, which has no Rust form; the
//!   shape and the case-insensitive, sorted headers are the same). No body, no body hash.
//! * `get` of an entry past its TTL removes it and is a miss; a hit counts an access.
//! * `put` beyond `max_size` evicts the least recently accessed entries down to 80% of
//!   `max_size` (at least one entry stays).
//! * `cleanup` drops every expired entry, as the periodic sweep did.
//!
//! port: Sig.OSINT.HTTPClient.Cache

use serde::Serialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::HashMap;

/// The Elixir defaults: 1000 entries, five minutes.
pub const MAX_SIZE: usize = 1_000;
pub const DEFAULT_TTL_MS: u64 = 300_000;

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Entry {
    pub response: Value,
    pub inserted_at: i64,
    pub accessed_at: i64,
    pub ttl_ms: u64,
    pub access_count: u64,
}

impl Entry {
    fn live(&self, now: i64) -> bool {
        self.inserted_at + self.ttl_ms as i64 > now
    }
}

#[derive(Debug, Clone)]
pub struct Cache {
    pub max_size: usize,
    pub default_ttl_ms: u64,
    entries: HashMap<String, Entry>,
    total_requests: u64,
    hits: u64,
    misses: u64,
}

impl Default for Cache {
    fn default() -> Self {
        Cache::new(MAX_SIZE, DEFAULT_TTL_MS)
    }
}

fn hash8(text: &str) -> String {
    let digest = Sha256::digest(text.as_bytes());
    digest[..4].iter().map(|b| format!("{b:02x}")).collect()
}

/// The cache key of a request.
pub fn key(method: &str, url: &str, body: Option<&str>, headers: &[(String, String)]) -> String {
    let body_hash = body.map(hash8).unwrap_or_default();
    let mut h: Vec<(String, &str)> = headers
        .iter()
        .map(|(k, v)| (k.to_ascii_lowercase(), v.as_str()))
        .collect();
    h.sort();
    let headers_hash = hash8(&serde_json::to_string(&h).expect("headers serialise"));
    format!(
        "{}:{url}:{body_hash}:{headers_hash}",
        method.to_ascii_lowercase()
    )
}

impl Cache {
    pub fn new(max_size: usize, default_ttl_ms: u64) -> Self {
        Cache {
            max_size,
            default_ttl_ms,
            entries: HashMap::new(),
            total_requests: 0,
            hits: 0,
            misses: 0,
        }
    }

    /// The cached response, or `None` (a miss; an expired entry is removed).
    pub fn get(&mut self, key: &str, now: i64) -> Option<Value> {
        self.total_requests += 1;
        match self.entries.get_mut(key) {
            Some(e) if e.live(now) => {
                e.accessed_at = now;
                e.access_count += 1;
                self.hits += 1;
                Some(e.response.clone())
            }
            Some(_) => {
                self.entries.remove(key);
                self.misses += 1;
                None
            }
            None => {
                self.misses += 1;
                None
            }
        }
    }

    /// Store `response` under `key` for `ttl_ms` (the default when `None`).
    pub fn put(&mut self, key: &str, response: Value, ttl_ms: Option<u64>, now: i64) {
        self.entries.insert(
            key.to_string(),
            Entry {
                response,
                inserted_at: now,
                accessed_at: now,
                ttl_ms: ttl_ms.unwrap_or(self.default_ttl_ms),
                access_count: 0,
            },
        );
        if self.entries.len() > self.max_size {
            let target = ((self.max_size as f64 * 0.8) as usize).max(1);
            let mut by_access: Vec<(i64, String)> = self
                .entries
                .iter()
                .map(|(k, e)| (e.accessed_at, k.clone()))
                .collect();
            by_access.sort();
            let drop = self.entries.len() - target;
            for (_, k) in by_access.into_iter().take(drop) {
                self.entries.remove(&k);
            }
        }
    }

    pub fn delete(&mut self, key: &str) {
        self.entries.remove(key);
    }

    pub fn clear(&mut self) {
        self.entries.clear();
    }

    /// Remove every expired entry; the number removed.
    pub fn cleanup(&mut self, now: i64) -> usize {
        let before = self.entries.len();
        self.entries.retain(|_, e| e.live(now));
        before - self.entries.len()
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    /// `size`, `max_size`, `hit_rate`, `total_requests`, `cache_hits`, `cache_misses`.
    pub fn stats(&self) -> Value {
        let rate = if self.total_requests > 0 {
            self.hits as f64 / self.total_requests as f64
        } else {
            0.0
        };
        json!({"size": self.entries.len(), "max_size": self.max_size, "hit_rate": rate,
               "total_requests": self.total_requests, "cache_hits": self.hits,
               "cache_misses": self.misses})
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_have_the_elixir_shape() {
        let k = key("GET", "https://ares.gov.cz/api/companies", None, &[]);
        assert!(
            k.starts_with("get:https://ares.gov.cz/api/companies::"),
            "{k}"
        );
        assert_eq!(k.rsplit(':').next().unwrap().len(), 8);
        let a = key(
            "post",
            "https://justice.cz/search",
            Some("q=test"),
            &[("X-Api-Key".into(), "key".into())],
        );
        let b = key(
            "post",
            "https://justice.cz/search",
            Some("q=test"),
            &[("x-api-key".into(), "key".into())],
        );
        assert_eq!(a, b, "header names are case-insensitive");
        assert_ne!(
            a,
            key("post", "https://justice.cz/search", Some("q=x"), &[])
        );
    }

    #[test]
    fn hits_misses_and_ttl() {
        let mut c = Cache::default();
        assert_eq!(c.get("k", 0), None);
        c.put("k", json!({"status": 200}), None, 0);
        assert_eq!(c.get("k", 1_000), Some(json!({"status": 200})));
        c.put("short", json!(1), Some(10), 0);
        assert_eq!(c.get("short", 10), None, "expired at inserted_at + ttl");
        assert_eq!(c.len(), 1, "the expired entry was removed");
        let s = c.stats();
        assert_eq!(
            (s["total_requests"].clone(), s["cache_hits"].clone()),
            (json!(3), json!(1))
        );
        assert!((s["hit_rate"].as_f64().unwrap() - 1.0 / 3.0).abs() < 1e-9);
        assert_eq!(Cache::default().stats()["hit_rate"], json!(0.0));
        c.delete("k");
        assert!(c.is_empty());
    }

    #[test]
    fn evicts_the_least_recently_used_to_80_percent() {
        let mut c = Cache::new(5, 1_000_000);
        for i in 0..5 {
            c.put(&format!("k{i}"), json!(i), None, i);
        }
        c.get("k0", 100); // k0 is now the most recent
        c.put("k5", json!(5), None, 101);
        assert_eq!(c.len(), 4);
        for gone in ["k1", "k2"] {
            assert_eq!(c.get(gone, 102), None);
        }
        for kept in ["k0", "k3", "k4", "k5"] {
            assert!(c.get(kept, 102).is_some(), "{kept}");
        }
        let mut one = Cache::new(1, 1_000);
        one.put("a", json!(1), None, 0);
        one.put("b", json!(2), None, 1);
        assert_eq!(one.len(), 1, "at least one entry stays");
    }

    #[test]
    fn cleanup_and_clear() {
        let mut c = Cache::new(10, 100);
        c.put("a", json!(1), None, 0);
        c.put("b", json!(2), Some(1_000), 0);
        assert_eq!(c.cleanup(500), 1);
        assert_eq!(c.len(), 1);
        c.clear();
        assert!(c.is_empty());
    }
}
