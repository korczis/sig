//! Errors by code, as the Elixir backends named them (`:invalid_api_key`,
//! `{:api_error, status, body}`, `{:network_error, reason}`), and the classifier the chat
//! surface applied to them (`SigWeb.ChatController.classify_llm_error/1`).

use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::fmt;

/// One failure: a code (the Elixir atom's name), the HTTP status when a provider answered,
/// and a detail (a message, the provider's body, the invalid value).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Error {
    pub code: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub status: Option<u16>,
    #[serde(default, skip_serializing_if = "Value::is_null")]
    pub detail: Value,
}

impl Error {
    pub fn new(code: &str) -> Self {
        Error {
            code: code.into(),
            status: None,
            detail: Value::Null,
        }
    }

    pub fn with(code: &str, detail: impl Into<Value>) -> Self {
        Error {
            detail: detail.into(),
            ..Error::new(code)
        }
    }

    pub fn status(mut self, status: u16) -> Self {
        self.status = Some(status);
        self
    }

    /// The classification of this error for a caller deciding what to tell a user.
    pub fn classify(&self) -> Classified {
        classify(self)
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}", self.code)?;
        if let Some(s) = self.status {
            write!(f, " ({s})")?;
        }
        match &self.detail {
            Value::Null => Ok(()),
            Value::String(s) => write!(f, ": {s}"),
            other => write!(f, ": {other}"),
        }
    }
}

impl std::error::Error for Error {}

/// What a failed request means to its caller: the error code it answers with, whether a
/// fallback answer may stand in for the model, and the HTTP status that code carries.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
pub struct Classified {
    pub code: &'static str,
    pub fallback: bool,
    pub http_status: u16,
}

/// Reasons for which the model cannot be reached: no usable key, a backend that is not
/// configured, an open breaker, a provider that is down, a failed connection.
const UNREACHABLE: &[&str] = &[
    "unavailable",
    "missing_api_key",
    "circuit_breaker_open",
    "service_unavailable",
    "connection_refused",
    "invalid_api_key_format",
    "unknown_backend",
    "network_error",
];

/// `classify_llm_error/1`: timeout and unreachable reasons fall back; a quota refusal and an
/// invalid request are errors the user must see; anything else is a server error that falls
/// back.
pub fn classify(e: &Error) -> Classified {
    let (code, fallback) = match e.code.as_str() {
        "timeout" => ("timeout", true),
        c if UNREACHABLE.contains(&c) => ("unavailable", true),
        "quota_exceeded" | "insufficient_quota" => ("quota_exceeded", false),
        "invalid_request" => ("invalid_request", false),
        _ => ("server_error", true),
    };
    Classified {
        code,
        fallback,
        http_status: http_status(code),
    }
}

/// The HTTP status an error code answers with (`get_status_code/1`).
pub fn http_status(code: &str) -> u16 {
    match code {
        "invalid_backend" | "invalid_request" => 400,
        "quota_exceeded" => 429,
        "timeout" => 504,
        "unavailable" => 503,
        _ => 500,
    }
}
