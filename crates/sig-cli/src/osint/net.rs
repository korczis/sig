//! The host's HTTP exchange, in layers around the real transport, each driven by a pure state
//! machine of `sig-osint` with the host's clock:
//!
//! * [`with_cache`]: a GET answered 2xx is kept ([`sig_osint::cache`], five minutes, per
//!   process), so a report that asks the same record twice makes one request;
//! * [`with_retries`]: a transient failure is tried again as the operation's retry policy
//!   says ([`sig_osint::http::RetryPolicy`]; none unless the provider declares `retries`);
//! * [`with_rate_limit`]: every attempt takes a token of its domain's bucket
//!   ([`sig_osint::rate`]) and waits when there is none; a 429 halves the domain's rate.

use super::Transport;
use sig_osint::cache::{self, Cache};
use sig_osint::http::{domain, success};
use sig_osint::rate::{Limits, RateLimiter};
use sig_osint::search::HttpRequest;
use std::sync::{Arc, Mutex};

pub type Sleep = Arc<dyn Fn(u64) + Send + Sync>;
pub type Clock = Arc<dyn Fn() -> i64 + Send + Sync>;

/// Wall-clock Unix milliseconds.
pub fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}

pub fn real_sleep() -> Sleep {
    Arc::new(|ms| std::thread::sleep(std::time::Duration::from_millis(ms)))
}

pub fn real_clock() -> Clock {
    Arc::new(now_ms)
}

/// Retry a transient failure as the request's policy says.
pub fn with_retries(inner: Transport, sleep: Sleep) -> Transport {
    Arc::new(move |req: &HttpRequest| {
        let policy = req.retry.unwrap_or(sig_osint::http::RetryPolicy::none());
        let mut attempt = 1;
        loop {
            let (status, body) = inner(req);
            match policy.next(attempt, status) {
                Some(delay) => {
                    eprintln!(
                        "sig osint: {} answered {status}, retrying in {delay}ms",
                        req.url
                    );
                    sleep(delay);
                    attempt += 1;
                }
                None => return (status, body),
            }
        }
    })
}

/// Wait for a token of the request's domain before every attempt.
pub fn with_rate_limit(
    inner: Transport,
    limiter: Arc<Mutex<RateLimiter>>,
    clock: Clock,
    sleep: Sleep,
) -> Transport {
    Arc::new(move |req: &HttpRequest| {
        let d = domain(&req.url);
        loop {
            let waited = limiter
                .lock()
                .unwrap()
                .allow(&d, Limits::default(), clock());
            match waited {
                Ok(()) => break,
                Err(delay) => sleep(delay),
            }
        }
        let (status, body) = inner(req);
        if status == 429 {
            limiter.lock().unwrap().report_rate_limit(&d, None, clock());
        }
        (status, body)
    })
}

/// Answer a repeated GET from the cache while it is fresh.
pub fn with_cache(inner: Transport, store: Arc<Mutex<Cache>>, clock: Clock) -> Transport {
    Arc::new(move |req: &HttpRequest| {
        if req.method != "GET" {
            return inner(req);
        }
        let key = cache::key(&req.method, &req.url, req.body.as_deref(), &req.headers);
        if let Some(hit) = store.lock().unwrap().get(&key, clock()) {
            let status = hit["status"].as_u64().unwrap_or(200) as u16;
            return (status, hit["body"].as_str().unwrap_or("").to_string());
        }
        let (status, body) = inner(req);
        if success(status) {
            store.lock().unwrap().put(
                &key,
                serde_json::json!({"status": status, "body": body}),
                None,
                clock(),
            );
        }
        (status, body)
    })
}

/// The real transport in its layers.
pub fn layered(raw: Transport, sleep: Sleep, clock: Clock) -> Transport {
    let limiter = Arc::new(Mutex::new(RateLimiter::default()));
    let store = Arc::new(Mutex::new(Cache::default()));
    let limited = with_rate_limit(raw, limiter, clock.clone(), sleep.clone());
    with_cache(with_retries(limited, sleep), store, clock)
}

#[cfg(test)]
mod tests {
    use super::*;
    use sig_osint::http::RetryPolicy;
    use std::sync::atomic::{AtomicI64, AtomicUsize, Ordering};

    fn request(method: &str, retry: Option<RetryPolicy>) -> HttpRequest {
        HttpRequest {
            route: "r".into(),
            method: method.into(),
            url: "https://registry.example/api".into(),
            headers: vec![],
            body: None,
            timeout_ms: 1_000,
            retry,
        }
    }

    fn counting(answers: Vec<u16>) -> (Transport, Arc<AtomicUsize>) {
        let n = Arc::new(AtomicUsize::new(0));
        let seen = n.clone();
        let t: Transport = Arc::new(move |_req: &HttpRequest| {
            let i = seen.fetch_add(1, Ordering::SeqCst);
            let status = answers[i.min(answers.len() - 1)];
            (status, format!("answer {i}"))
        });
        (t, n)
    }

    fn recorder() -> (Sleep, Arc<Mutex<Vec<u64>>>) {
        let slept = Arc::new(Mutex::new(vec![]));
        let log = slept.clone();
        (Arc::new(move |ms| log.lock().unwrap().push(ms)), slept)
    }

    // test/sig/osint/http_client_test.exs: retries, the first success, giving up
    #[test]
    fn retries_as_the_policy_says() {
        let (sleep, slept) = recorder();
        let policy = Some(RetryPolicy {
            retries: 3,
            delay_ms: 7,
        });
        let (t, n) = counting(vec![0, 0, 200]);
        let (status, body) = with_retries(t, sleep.clone())(&request("GET", policy));
        assert_eq!((status, body.as_str()), (200, "answer 2"));
        assert_eq!(n.load(Ordering::SeqCst), 3);
        assert_eq!(*slept.lock().unwrap(), [7, 7]);

        let (t, n) = counting(vec![503]);
        let policy = Some(RetryPolicy {
            retries: 2,
            delay_ms: 0,
        });
        assert_eq!(
            with_retries(t, sleep.clone())(&request("GET", policy)).0,
            503
        );
        assert_eq!(n.load(Ordering::SeqCst), 3, "gives up after the last retry");

        let (t, n) = counting(vec![404]);
        assert_eq!(
            with_retries(t, sleep.clone())(&request("GET", policy)).0,
            404
        );
        assert_eq!(n.load(Ordering::SeqCst), 1, "a 4xx is an answer");

        let (t, n) = counting(vec![0]);
        assert_eq!(with_retries(t, sleep)(&request("GET", None)).0, 0);
        assert_eq!(n.load(Ordering::SeqCst), 1, "no policy, one attempt");
    }

    #[test]
    fn waits_for_a_token_and_slows_down_after_a_429() {
        let clock_ms = Arc::new(AtomicI64::new(1_700_000_000_000));
        let c = clock_ms.clone();
        let clock: Clock = Arc::new(move || c.load(Ordering::SeqCst));
        let slept = Arc::new(Mutex::new(vec![]));
        let (log, c) = (slept.clone(), clock_ms.clone());
        let sleep: Sleep = Arc::new(move |ms| {
            log.lock().unwrap().push(ms);
            c.fetch_add(ms as i64, Ordering::SeqCst);
        });
        let limiter = Arc::new(Mutex::new(RateLimiter::new(1, 1)));
        let (t, n) = counting(vec![200, 429, 200]);
        let limited = with_rate_limit(t, limiter.clone(), clock, sleep);
        assert_eq!(limited(&request("GET", None)).0, 200);
        assert_eq!(limited(&request("GET", None)).0, 429);
        assert_eq!(*slept.lock().unwrap(), [1_000], "the second request waited");
        assert_eq!(n.load(Ordering::SeqCst), 2);
        let now = clock_ms.load(Ordering::SeqCst);
        assert_eq!(
            limiter.lock().unwrap().stats("registry.example", now)["adjusted_rate"],
            1
        );
    }

    #[test]
    fn caches_successful_gets_only() {
        let clock: Clock = Arc::new(|| 1_000);
        let store = Arc::new(Mutex::new(Cache::default()));
        let (t, n) = counting(vec![200, 200, 500, 500]);
        let cached = with_cache(t, store.clone(), clock);
        let get = request("GET", None);
        assert_eq!(cached(&get).1, "answer 0");
        assert_eq!(cached(&get).1, "answer 0", "the second GET is a hit");
        assert_eq!(n.load(Ordering::SeqCst), 1);
        cached(&request("POST", None));
        assert_eq!(n.load(Ordering::SeqCst), 2, "a POST is never cached");
        assert_eq!(store.lock().unwrap().stats()["cache_hits"], 1);
        let mut other = request("GET", None);
        other.url.push_str("/x");
        assert_eq!(cached(&other).0, 500);
        assert_eq!(cached(&other).0, 500, "a failure is asked again");
        assert_eq!(n.load(Ordering::SeqCst), 4);
    }

    #[test]
    fn the_layers_compose() {
        let (sleep, _) = recorder();
        let (t, n) = counting(vec![0, 200]);
        let all = layered(t, sleep, Arc::new(|| 5));
        let policy = Some(RetryPolicy {
            retries: 1,
            delay_ms: 0,
        });
        assert_eq!(all(&request("GET", policy)).0, 200);
        assert_eq!(all(&request("GET", policy)).0, 200);
        assert_eq!(n.load(Ordering::SeqCst), 2, "retried once, then cached");
        assert!(now_ms() > 0);
    }
}
