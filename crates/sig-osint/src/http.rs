//! What `Sig.OSINT.HTTPClient` decided around each exchange, without the exchange: which
//! answers are retried and after how long, how a URL gets its query parameters, and how a
//! body is decoded. The host (`sig osint`) makes the requests and asks this module.
//!
//! * A request is retried after a transport failure (status 0), a 5xx, a 408 or a 429, at
//!   most `retries` times, `delay_ms` apart (a fixed delay, as the Elixir client slept).
//!   Any other 4xx is the server's answer and is returned at once.
//! * A provider's operation says how many retries it wants (`retries`, default 0, as the
//!   providers that called the client with `retries: 0` did); the client's own default,
//!   [`RetryPolicy::default`], is 3 retries 1000 ms apart.
//! * `build_url` appends `application/x-www-form-urlencoded` parameters, sorted by name
//!   (an Elixir map's order), and leaves a URL without parameters alone.
//! * A body is JSON when decoding is on and the content type says JSON and it parses;
//!   otherwise it stays text.
//!
//! port: Sig.OSINT.HTTPClient

use crate::search::encode_form;
use serde::{Deserialize, Serialize};
use serde_json::Value;

/// How often and how far apart a failed exchange is tried again.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct RetryPolicy {
    pub retries: u32,
    pub delay_ms: u64,
}

impl Default for RetryPolicy {
    /// The Elixir client's defaults: 3 retries, 1000 ms apart.
    fn default() -> Self {
        RetryPolicy {
            retries: 3,
            delay_ms: 1_000,
        }
    }
}

impl RetryPolicy {
    /// No retry: one attempt.
    pub fn none() -> Self {
        RetryPolicy {
            retries: 0,
            delay_ms: 0,
        }
    }

    /// After attempt number `attempt` (1 for the first) answered `status`, the delay before
    /// the next attempt, or `None` when the answer stands.
    pub fn next(&self, attempt: u32, status: u16) -> Option<u64> {
        (retryable(status) && attempt <= self.retries).then_some(self.delay_ms)
    }
}

/// Whether an answer is worth another attempt: a transport failure (status 0), a request
/// timeout (408), a rate limit (429) or a server error (5xx).
pub fn retryable(status: u16) -> bool {
    status == 0 || status == 408 || status == 429 || status >= 500
}

/// Whether `status` is a success (2xx).
pub fn success(status: u16) -> bool {
    (200..300).contains(&status)
}

/// `base` with `params` as its query string, sorted by name; `base` itself without any.
pub fn build_url(base: &str, params: &[(String, String)]) -> String {
    if params.is_empty() {
        return base.to_string();
    }
    let mut sorted: Vec<&(String, String)> = params.iter().collect();
    sorted.sort();
    let query: Vec<String> = sorted
        .iter()
        .map(|(k, v)| format!("{}={}", encode_form(k), encode_form(v)))
        .collect();
    format!("{base}?{}", query.join("&"))
}

/// Whether a content type names JSON (`application/json`, `text/json`, any parameters).
pub fn is_json(content_type: &str) -> bool {
    let ct = content_type.to_ascii_lowercase();
    ct.contains("application/json") || ct.contains("text/json")
}

/// The body as the client returned it: decoded JSON when `decode_json` is on, the content
/// type says JSON and it parses; the text otherwise.
pub fn decode_body(body: &str, content_type: &str, decode_json: bool) -> Value {
    if decode_json && is_json(content_type) {
        if let Ok(v) = serde_json::from_str(body) {
            return v;
        }
    }
    Value::String(body.to_string())
}

/// The host of a URL (`https://ares.gov.cz/x` -> `ares.gov.cz`): the key the rate limiter
/// counts by.
pub fn domain(url: &str) -> String {
    let rest = url.split_once("://").map_or(url, |(_, r)| r);
    let host = rest.split(['/', '?', '#']).next().unwrap_or("");
    let host = host.rsplit_once('@').map_or(host, |(_, h)| h);
    host.split(':').next().unwrap_or("").to_ascii_lowercase()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    // test/sig/osint/http_client_test.exs, "retries a 408, a 429 and a 5xx" and
    // "returns a 4xx ... without retrying it"
    #[test]
    fn retries_transient_answers_only() {
        let p = RetryPolicy {
            retries: 2,
            delay_ms: 0,
        };
        for status in [408, 429, 500, 503, 0] {
            assert_eq!(p.next(1, status), Some(0));
            assert_eq!(p.next(2, status), Some(0));
            assert_eq!(p.next(3, status), None, "three attempts in all");
        }
        for status in [200, 204, 400, 404] {
            assert_eq!(p.next(1, status), None);
        }
        assert_eq!(RetryPolicy::none().next(1, 0), None);
        assert_eq!(RetryPolicy::default().next(3, 503), Some(1_000));
        assert!(success(204) && !success(301));
    }

    // "build_url/2"
    #[test]
    fn builds_urls() {
        let url = "https://registry.example/api/entities";
        let p = |v: &[(&str, &str)]| {
            v.iter()
                .map(|(a, b)| (a.to_string(), b.to_string()))
                .collect::<Vec<_>>()
        };
        assert_eq!(build_url(url, &p(&[("q", "a b")])), format!("{url}?q=a+b"));
        assert_eq!(build_url(url, &[]), url);
        assert_eq!(
            build_url(url, &p(&[("z", "1"), ("ico", "12345678")])),
            format!("{url}?ico=12345678&z=1")
        );
    }

    // "returns the decoded JSON body", "keeps the raw body when decode_json is false",
    // "keeps a body that is not JSON", "keeps an invalid JSON body as text"
    #[test]
    fn decodes_bodies() {
        let j = "application/json; charset=utf-8";
        assert_eq!(decode_body(r#"{"a":1}"#, j, true), json!({"a": 1}));
        assert_eq!(decode_body(r#"{"a":1}"#, j, false), json!(r#"{"a":1}"#));
        assert_eq!(
            decode_body("<p>hello</p>", "text/html", true),
            json!("<p>hello</p>")
        );
        assert_eq!(decode_body("{not json", j, true), json!("{not json"));
        assert!(is_json("TEXT/JSON"));
    }

    #[test]
    fn reads_the_domain() {
        assert_eq!(domain("https://ares.gov.cz/x?y=1"), "ares.gov.cz");
        assert_eq!(domain("http://u:p@Example.org:8080/"), "example.org");
        assert_eq!(domain("justice.cz"), "justice.cz");
    }
}
