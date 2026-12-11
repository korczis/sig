//! The per-domain token bucket of `Sig.OSINT.HTTPClient.RateLimiter` as a pure state
//! machine. The clock is the caller's (`now`, Unix milliseconds); the host keeps one limiter
//! per process, asks it before each request and sleeps for the delay it answers.
//!
//! * A domain starts with `burst_size` tokens (default 50) and refills `rate` tokens (default
//!   10) per whole second elapsed since its last refill, up to `burst_size`.
//! * A request takes a token; without one it is refused with the delay until the next
//!   refill: `max(1000 - since last refill, 1000 / rate)` milliseconds.
//! * `report_rate_limit` (a 429, a `Retry-After`) halves the domain's rate (at least 1) for
//!   `retry_after` seconds (default 60); the normal rate comes back at the first refill after.
//! * Per-domain statistics: requests today (reset on a new UTC day), total, first and last
//!   request. `cleanup` forgets domains idle for 24 hours.
//! * A request may name its own `rate` and `burst_size`; they replace the domain's.
//!
//! port: Sig.OSINT.HTTPClient.RateLimiter

use serde::Serialize;
use serde_json::{json, Value};
use std::collections::BTreeMap;

pub const DEFAULT_RATE: u64 = 10;
pub const BURST_SIZE: u64 = 50;
const DAY_MS: i64 = 86_400_000;

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Bucket {
    pub tokens: u64,
    pub last_refill: i64,
    pub rate: u64,
    pub burst_size: u64,
    pub adjusted_rate: Option<u64>,
    pub adjustment_until: Option<i64>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Stats {
    pub requests_today: u64,
    pub total_requests: u64,
    pub first_request: i64,
    pub last_request: i64,
}

#[derive(Debug, Clone)]
pub struct RateLimiter {
    pub default_rate: u64,
    pub burst_size: u64,
    domains: BTreeMap<String, Bucket>,
    stats: BTreeMap<String, Stats>,
}

impl Default for RateLimiter {
    fn default() -> Self {
        RateLimiter::new(DEFAULT_RATE, BURST_SIZE)
    }
}

/// A request's own limits (`rate:` and `burst_size:` options).
#[derive(Debug, Clone, Copy, Default)]
pub struct Limits {
    pub rate: Option<u64>,
    pub burst_size: Option<u64>,
}

impl RateLimiter {
    pub fn new(default_rate: u64, burst_size: u64) -> Self {
        RateLimiter {
            default_rate,
            burst_size,
            domains: BTreeMap::new(),
            stats: BTreeMap::new(),
        }
    }

    fn fresh(&self, limits: Limits, now: i64) -> Bucket {
        let burst = limits.burst_size.unwrap_or(self.burst_size);
        Bucket {
            tokens: burst,
            last_refill: now,
            rate: limits.rate.unwrap_or(self.default_rate).max(1),
            burst_size: burst,
            adjusted_rate: None,
            adjustment_until: None,
        }
    }

    fn bucket(&self, domain: &str, limits: Limits, now: i64) -> Bucket {
        match self.domains.get(domain) {
            None => self.fresh(limits, now),
            Some(b) => {
                let mut b = b.clone();
                if let Some(r) = limits.rate {
                    b.rate = r.max(1);
                }
                if let Some(s) = limits.burst_size {
                    b.burst_size = s;
                }
                b
            }
        }
    }

    fn refill(b: &mut Bucket, now: i64) {
        let elapsed = now - b.last_refill;
        if elapsed < 1_000 {
            return;
        }
        let expired = now > b.adjustment_until.unwrap_or(0);
        let rate = if b.adjustment_until.is_some_and(|u| now > u) {
            b.rate
        } else {
            b.adjusted_rate.unwrap_or(b.rate)
        };
        b.tokens = (b.tokens + (elapsed / 1_000) as u64 * rate).min(b.burst_size);
        b.last_refill = now;
        if expired {
            b.adjusted_rate = None;
            b.adjustment_until = None;
        }
    }

    /// Take a token for `domain`: `Ok(())`, or `Err(delay_ms)` until one may be free.
    pub fn allow(&mut self, domain: &str, limits: Limits, now: i64) -> Result<(), u64> {
        let mut b = self.bucket(domain, limits, now);
        Self::refill(&mut b, now);
        if b.tokens > 0 {
            b.tokens -= 1;
            self.domains.insert(domain.to_string(), b);
            let s = self.stats.entry(domain.to_string()).or_insert(Stats {
                requests_today: 0,
                total_requests: 0,
                first_request: now,
                last_request: now,
            });
            s.requests_today = if s.last_request.div_euclid(DAY_MS) != now.div_euclid(DAY_MS) {
                1
            } else {
                s.requests_today + 1
            };
            s.total_requests += 1;
            s.last_request = now;
            Ok(())
        } else {
            let rate = b.adjusted_rate.unwrap_or(b.rate).max(1);
            let delay = (1_000 - (now - b.last_refill))
                .max((1_000 / rate) as i64)
                .max(0) as u64;
            self.domains.insert(domain.to_string(), b);
            Err(delay)
        }
    }

    /// A service said it is rate limited: halve its rate for `retry_after_s` (default 60).
    pub fn report_rate_limit(&mut self, domain: &str, retry_after_s: Option<u64>, now: i64) {
        let mut b = self.bucket(domain, Limits::default(), now);
        b.adjusted_rate = Some((b.rate / 2).max(1));
        b.adjustment_until = Some(now + retry_after_s.unwrap_or(60) as i64 * 1_000);
        self.domains.insert(domain.to_string(), b);
    }

    /// The domain's bucket and statistics (a fresh bucket for an unknown domain).
    pub fn stats(&self, domain: &str, now: i64) -> Value {
        let mut v = json!(self.bucket(domain, Limits::default(), now));
        if let (Some(s), Some(m)) = (self.stats.get(domain), v.as_object_mut()) {
            for (k, x) in json!(s).as_object().unwrap() {
                m.insert(k.clone(), x.clone());
            }
        }
        v
    }

    /// Forget the domains (and statistics) idle for 24 hours; the number of domains removed.
    pub fn cleanup(&mut self, now: i64) -> usize {
        let cutoff = now - DAY_MS;
        let before = self.domains.len();
        self.domains.retain(|_, b| b.last_refill > cutoff);
        self.stats.retain(|_, s| s.last_request > cutoff);
        before - self.domains.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const T: i64 = 1_700_000_000_000;

    #[test]
    fn a_burst_then_a_delay_then_a_refill() {
        let mut r = RateLimiter::new(2, 3);
        let none = Limits::default();
        for _ in 0..3 {
            assert_eq!(r.allow("ares.gov.cz", none, T), Ok(()));
        }
        assert_eq!(r.allow("ares.gov.cz", none, T + 200), Err(800));
        assert_eq!(r.allow("justice.cz", none, T + 200), Ok(()), "per domain");
        // one whole second refills `rate` tokens
        assert_eq!(r.allow("ares.gov.cz", none, T + 1_000), Ok(()));
        assert_eq!(r.allow("ares.gov.cz", none, T + 1_000), Ok(()));
        assert_eq!(r.allow("ares.gov.cz", none, T + 1_000), Err(1_000));
        let s = r.stats("ares.gov.cz", T + 1_000);
        assert_eq!(s["total_requests"], 5);
        assert_eq!(s["requests_today"], 5);
        assert_eq!(s["tokens"], 0);
    }

    #[test]
    fn the_delay_is_at_least_one_tokens_worth() {
        let mut r = RateLimiter::new(1, 1);
        assert!(r.allow("d", Limits::default(), T).is_ok());
        assert_eq!(r.allow("d", Limits::default(), T + 999), Err(1_000));
    }

    #[test]
    fn a_request_may_bring_its_own_limits() {
        let mut r = RateLimiter::default();
        let own = Limits {
            rate: Some(5),
            burst_size: Some(1),
        };
        assert!(r.allow("d", own, T).is_ok());
        assert_eq!(r.allow("d", own, T), Err(1_000));
        assert_eq!(r.stats("d", T)["rate"], 5);
        assert_eq!(r.stats("unknown", T)["burst_size"], BURST_SIZE);
    }

    #[test]
    fn a_reported_limit_halves_the_rate_until_it_expires() {
        let mut r = RateLimiter::new(10, 10);
        for _ in 0..10 {
            r.allow("d", Limits::default(), T).unwrap();
        }
        r.report_rate_limit("d", Some(5), T);
        assert_eq!(r.stats("d", T)["adjusted_rate"], 5);
        // one second at the halved rate gives 5 tokens
        for _ in 0..5 {
            assert!(r.allow("d", Limits::default(), T + 1_000).is_ok());
        }
        assert_eq!(r.allow("d", Limits::default(), T + 1_000), Err(1_000));
        // past the adjustment, the refill uses the normal rate and clears it
        for _ in 0..10 {
            assert!(r.allow("d", Limits::default(), T + 7_000).is_ok());
        }
        assert_eq!(r.stats("d", T + 7_000)["adjusted_rate"], Value::Null);
    }

    #[test]
    fn a_new_day_resets_the_daily_count_and_idle_domains_go() {
        let mut r = RateLimiter::default();
        let day = T - T.rem_euclid(DAY_MS);
        r.allow("d", Limits::default(), day + DAY_MS - 1).unwrap();
        r.allow("d", Limits::default(), day + DAY_MS + 1).unwrap();
        assert_eq!(r.stats("d", day + DAY_MS + 1)["requests_today"], 1);
        r.allow("other", Limits::default(), day + 3 * DAY_MS)
            .unwrap();
        assert_eq!(r.cleanup(day + 3 * DAY_MS), 1);
        assert_eq!(r.stats("d", day)["total_requests"], Value::Null);
    }
}
