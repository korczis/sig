//! The test backend, ported from `Sig.LLM.Impl.TestBackend`: answers in-core, never over a
//! network, so tests, CI and a browser tab can drive the whole client. Its data is
//! `share/llm/backends/test.yaml`; a call's [`Options`] replace parts of it.
//!
//! - the answer is `responses[prompt]` (a conversation by its last message), else the
//!   default response; a configured `{"error": code}` fails with that code, a number or a
//!   boolean is turned into text, anything else is refused (`invalid_response`);
//! - tokens are one per four bytes (at least one);
//! - an answer longer than `max_tokens * 4` bytes is cut on a character boundary and
//!   finishes with `length`;
//! - random errors at `error_rate`, decided by the caller's `roll` in `[0, 1)`: `timeout`,
//!   `econnrefused`, `rate_limit_exceeded` or `api_error` 500;
//! - latency is the host's to simulate (`latency_ms` tells it how long).
//!
//! port: Sig.LLM.Impl.TestBackend

use crate::error::Error;
use crate::model::{Config, Context, Health, Metadata, Response};
use crate::spec::Spec;
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Options {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub responses: Option<BTreeMap<String, Value>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub default_response: Option<String>,
    #[serde(default)]
    pub error_rate: f64,
    #[serde(default)]
    pub simulate_latency: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub latency_range: Option<[u64; 2]>,
    /// `ok`, `degraded:<issue>` or `error:<reason>`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub health: Option<String>,
}

impl Options {
    /// `validate_test_specific_config/1`.
    pub fn validate(&self) -> Result<(), Error> {
        if !(0.0..=1.0).contains(&self.error_rate) {
            return Err(Error::with("invalid_error_rate", self.error_rate));
        }
        if self.simulate_latency {
            match self.latency_range {
                Some([lo, hi]) if hi >= lo => {}
                other => return Err(Error::with("invalid_latency_config", json!(other))),
            }
        }
        Ok(())
    }

    /// How long the host should wait before answering, given a roll in `[0, 1)`.
    pub fn latency_ms(&self, roll: f64) -> u64 {
        match (self.simulate_latency, self.latency_range) {
            (true, Some([lo, hi])) => {
                lo + ((hi - lo + 1) as f64 * roll.clamp(0.0, 0.999_999)) as u64
            }
            _ => 0,
        }
    }
}

/// The text a prompt is answered by: itself, or a conversation's last message.
pub fn prompt_text(prompt: &Value) -> String {
    match prompt {
        Value::String(s) => s.clone(),
        Value::Array(items) if !items.is_empty() => match items.last() {
            Some(Value::Object(o)) if o.get("content").is_some_and(Value::is_string) => {
                o["content"].as_str().unwrap_or_default().to_string()
            }
            Some(last) => prompt_text(last),
            None => String::new(),
        },
        other => other.to_string(),
    }
}

fn tokens(text: &str) -> u64 {
    (text.len() as u64 / 4).max(1)
}

fn cut(content: &str, max_tokens: Option<u64>) -> (String, &'static str) {
    match max_tokens {
        Some(m) if content.len() as u64 > m * 4 => {
            let mut limit = (m * 4) as usize;
            while !content.is_char_boundary(limit) {
                limit -= 1;
            }
            (content[..limit].to_string(), "length")
        }
        _ => (content.to_string(), "stop"),
    }
}

/// Answer a prompt.
pub fn generate(
    spec: &Spec,
    cfg: &Config,
    prompt: &Value,
    ctx: &Context,
    opts: &Options,
    roll: f64,
) -> Result<Response, Error> {
    opts.validate()?;
    let ts = spec
        .test
        .as_ref()
        .ok_or_else(|| Error::with("invalid_backend_type", spec.name.clone()))?;
    if opts.error_rate > 0.0 && roll < opts.error_rate {
        let errors = [
            Error::new("timeout"),
            Error::new("econnrefused"),
            Error::new("rate_limit_exceeded"),
            Error::with("api_error", "Simulated error").status(500),
        ];
        let i = ((roll / opts.error_rate) * errors.len() as f64) as usize;
        return Err(errors[i.min(errors.len() - 1)].clone());
    }
    let responses = opts.responses.as_ref().unwrap_or(&ts.responses);
    let text = prompt_text(prompt);
    let full = match responses.get(&text) {
        None => opts
            .default_response
            .clone()
            .unwrap_or_else(|| ts.default_response.clone()),
        Some(Value::String(s)) => s.clone(),
        Some(Value::Object(o)) if o.contains_key("error") => {
            let code = o["error"].as_str().unwrap_or("error");
            return Err(Error::new(code));
        }
        Some(v @ (Value::Number(_) | Value::Bool(_))) => v.to_string(),
        Some(other) => return Err(Error::with("invalid_response", other.clone())),
    };
    let (content, finish) = cut(&full, ctx.max_tokens.or(cfg.max_tokens));
    let input = tokens(&text);
    let output = tokens(&content);
    Ok(Response {
        content,
        backend: spec.name.clone(),
        model: cfg.model.clone(),
        metadata: Metadata {
            model: cfg.model.clone(),
            tokens_used: input + output,
            input_tokens: input,
            output_tokens: output,
            processing_time_ms: 0,
            finish_reason: finish.into(),
            estimated_cost_usd: Some(0.0),
            provider_metadata: json!({"test_backend": true,
                "simulation_config": {"simulate_latency": opts.simulate_latency, "error_rate": opts.error_rate}}),
            client_metadata: None,
        },
    })
}

/// The health the configuration names.
pub fn health(spec: &Spec, opts: &Options) -> Health {
    let raw = opts
        .health
        .clone()
        .or_else(|| spec.test.as_ref().map(|t| t.health.clone()))
        .unwrap_or_else(|| "ok".into());
    match raw.split_once(':') {
        Some(("degraded", issue)) => Health::Degraded {
            issues: vec![issue.to_string()],
        },
        Some(("error", reason)) => Health::Error {
            reason: reason.to_string(),
        },
        _ => Health::Ok,
    }
}

/// The models the test backend lists.
pub fn models(spec: &Spec) -> Vec<Value> {
    spec.test
        .as_ref()
        .map(|t| {
            t.models
                .iter()
                .map(|m| {
                    let mut o: Map<String, Value> = m.as_object().cloned().unwrap_or_default();
                    o.insert("provider".into(), spec.name.clone().into());
                    o.insert("cost_per_input_token".into(), 0.0.into());
                    o.insert("cost_per_output_token".into(), 0.0.into());
                    Value::Object(o)
                })
                .collect()
        })
        .unwrap_or_default()
}
