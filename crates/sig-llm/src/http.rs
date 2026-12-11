//! The HTTP seam between the pure core and the host, ported from `Sig.LLM.HTTP`: a request is
//! a value (method, URL under the backend's base URL, headers, JSON body, timeout, no
//! retries of its own), a transport sends it and answers `(status, body)`, and a failure to
//! connect is `network_error` with the transport's reason, an unreadable answer
//! `invalid_response`.
//!
//! The key is never in a request value: the auth header is [`HeaderValue::Secret`], naming
//! the environment variable the host reads when it sends. A request can be printed, logged
//! and compared in a test without leaking anything.
//!
//! port: Sig.LLM.HTTP

use crate::error::Error;
use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct HttpRequest {
    pub method: String,
    pub url: String,
    pub headers: Vec<Header>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub body: Option<Value>,
    pub timeout_ms: u64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Header {
    pub name: String,
    pub value: HeaderValue,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum HeaderValue {
    Text(String),
    /// `scheme` + the value of the environment variable `env`, resolved by the host.
    Secret {
        env: String,
        scheme: String,
    },
}

impl HttpRequest {
    /// The URL's path and query, without the base.
    pub fn path(&self) -> &str {
        match self.url.find("://") {
            Some(i) => {
                let rest = &self.url[i + 3..];
                rest.find('/').map(|j| &rest[j..]).unwrap_or("/")
            }
            None => &self.url,
        }
    }

    /// A header's text value (secret headers answer `None`).
    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers.iter().find_map(|h| match &h.value {
            HeaderValue::Text(t) if h.name.eq_ignore_ascii_case(name) => Some(t.as_str()),
            _ => None,
        })
    }

    /// The environment variable a secret header reads, if any.
    pub fn secret_env(&self) -> Option<&str> {
        self.headers.iter().find_map(|h| match &h.value {
            HeaderValue::Secret { env, .. } => Some(env.as_str()),
            _ => None,
        })
    }
}

/// `base_url` joined with `path`, one slash between them.
pub fn join(base_url: &str, path: &str) -> String {
    format!(
        "{}/{}",
        base_url.trim_end_matches('/'),
        path.trim_start_matches('/')
    )
}

/// A provider's answer: a JSON body, or the raw text when it is not JSON.
pub fn decode_body(text: &str) -> Value {
    serde_json::from_str(text).unwrap_or_else(|_| Value::String(text.to_string()))
}

/// A transport failure, by the Elixir mapping: refused connections are `connection_refused`
/// (as the local backends named them), a timed-out read is `timeout`, every other failure
/// to connect `network_error` with its reason.
pub fn transport_error(reason: &str) -> Error {
    let lower = reason.to_ascii_lowercase();
    if lower.contains("refused") {
        Error::with("connection_refused", reason)
    } else if lower.contains("timed out") || lower.contains("timeout") {
        Error::with("timeout", reason)
    } else {
        Error::with("network_error", reason)
    }
}

/// Whatever sends a request: the host's HTTP client, a recording in a test.
pub trait Transport {
    /// `(status, body)` for any answer the provider gave, an error when none arrived.
    fn send(&mut self, request: &HttpRequest) -> Result<(u16, Value), Error>;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn joins_paths_and_maps_failures() {
        assert_eq!(
            join("https://api.example/v1/", "/models"),
            "https://api.example/v1/models"
        );
        assert_eq!(decode_body("{\"a\":1}")["a"], 1);
        assert_eq!(decode_body("plain"), Value::String("plain".into()));
        assert_eq!(
            transport_error("Connection refused (os error 61)").code,
            "connection_refused"
        );
        assert_eq!(transport_error("operation timed out").code, "timeout");
        assert_eq!(transport_error("dns failure").code, "network_error");
    }
}
