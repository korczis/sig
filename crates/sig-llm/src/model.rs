//! The provider-neutral model every backend shares: a request's context, a backend's
//! effective configuration, and the response with its metadata. Ported from the types and
//! callbacks of the `Sig.LLM.Protocol` behaviour (generate, validate the configuration,
//! health, model information, model listing, cost estimate); the backends implementing it
//! are data ([`crate::spec`]) driven by [`crate::request`] and [`crate::response`].
//!
//! port: Sig.LLM.Protocol

use crate::error::Error;
use crate::spec::Spec;
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

/// A request's context: the backend to ask, generation parameters and the caller's identity.
/// Every field is optional; what is absent comes from the backend's configuration.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Context {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub backend: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub max_tokens: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub temperature: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub top_p: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub top_k: Option<u64>,
    /// A system prompt in addition to any system message in the prompt.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub system: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub stop: Option<Value>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub stop_sequences: Option<Value>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tools: Option<Value>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub timeout_ms: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub agent_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub operation: Option<String>,
}

/// Configuration overrides for one backend (`config :sig, Sig.LLM.Client, backends: ...`).
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Overrides {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub max_tokens: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub temperature: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub timeout_ms: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub base_url: Option<String>,
}

/// A backend's effective configuration: its spec's defaults, the configured overrides, then
/// the request's context (`merge_context_overrides/2`: model, timeout, temperature,
/// max_tokens).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Config {
    pub backend: String,
    pub model: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub max_tokens: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub temperature: Option<f64>,
    pub timeout_ms: u64,
    pub base_url: String,
}

impl Config {
    /// Merge and validate, with the Elixir reason codes: `invalid_model`, `invalid_timeout`,
    /// `invalid_max_tokens` (zero, or above the provider's limit), `invalid_temperature`,
    /// `invalid_base_url`.
    pub fn resolve(spec: &Spec, overrides: &Overrides, ctx: &Context) -> Result<Config, Error> {
        let model = ctx
            .model
            .clone()
            .or_else(|| overrides.model.clone())
            .or_else(|| spec.defaults.model.clone())
            .unwrap_or_default();
        let cfg = Config {
            backend: spec.name.clone(),
            model,
            max_tokens: ctx
                .max_tokens
                .or(overrides.max_tokens)
                .or(spec.defaults.max_tokens),
            temperature: ctx
                .temperature
                .or(overrides.temperature)
                .or(spec.defaults.temperature),
            timeout_ms: ctx
                .timeout_ms
                .or(overrides.timeout_ms)
                .unwrap_or(spec.timeout_ms),
            base_url: overrides
                .base_url
                .clone()
                .unwrap_or_else(|| spec.base_url.clone()),
        };
        cfg.validate(spec)?;
        Ok(cfg)
    }

    fn validate(&self, spec: &Spec) -> Result<(), Error> {
        if self.model.is_empty() {
            return Err(Error::with("invalid_model", self.model.clone()));
        }
        if self.timeout_ms == 0 {
            return Err(Error::with("invalid_timeout", 0));
        }
        if let Some(t) = self.max_tokens {
            if t == 0 || spec.limits.max_tokens.is_some_and(|max| t > max) {
                return Err(Error::with("invalid_max_tokens", t));
            }
        }
        if let (Some(t), Some([lo, hi])) = (self.temperature, spec.limits.temperature) {
            if lo.is_some_and(|lo| t < lo) || hi.is_some_and(|hi| t > hi) {
                return Err(Error::with("invalid_temperature", t));
            }
        }
        if spec.kind == crate::spec::Kind::Http
            && !self.base_url.starts_with("http://")
            && !self.base_url.starts_with("https://")
        {
            return Err(Error::with(
                "invalid_base_url",
                "Base URL must start with http:// or https://",
            ));
        }
        Ok(())
    }
}

/// A generated answer with its metadata.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Response {
    pub content: String,
    pub backend: String,
    pub model: String,
    pub metadata: Metadata,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Metadata {
    pub model: String,
    pub tokens_used: u64,
    pub input_tokens: u64,
    pub output_tokens: u64,
    /// Measured by the host around the call (0 in the pure core).
    pub processing_time_ms: u64,
    /// `stop`, `length`, `content_filter`, `tool_calls`, `function_call` or `unknown`.
    pub finish_reason: String,
    /// The usage priced at the model's rate; `None` for a model without a known price.
    pub estimated_cost_usd: Option<f64>,
    pub provider_metadata: Value,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub client_metadata: Option<Value>,
}

/// A health answer: `ok`, `degraded` with issues, or `error` with a reason.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "status", rename_all = "snake_case")]
pub enum Health {
    Ok,
    Degraded { issues: Vec<String> },
    Error { reason: String },
}

/// What a backend's health check answers for an error, by its spec's `health` map: a
/// rejected key is `authentication_failed`, a rate limit is `degraded`, and so on.
pub fn health_for(spec: &Spec, result: Result<(), &Error>) -> Health {
    match result {
        Ok(()) => Health::Ok,
        Err(e) => match spec.health.get(&e.code) {
            Some(m) if m.degraded.is_some() => Health::Degraded {
                issues: vec![m.degraded.clone().unwrap_or_default()],
            },
            Some(m) if m.error.is_some() => Health::Error {
                reason: m.error.clone().unwrap_or_default(),
            },
            _ => Health::Error {
                reason: e.code.clone(),
            },
        },
    }
}

/// A model entry as the Elixir `model_info` map: name, provider, limits, prices per token.
pub fn model_info(spec: &Spec, id: &str, listed: Option<&Value>) -> Value {
    let price = spec.price(id);
    let mut m = Map::new();
    m.insert("name".into(), id.into());
    m.insert("provider".into(), spec.name.clone().into());
    let listed_u64 = |k: &str| listed.and_then(|l| l.get(k)).and_then(Value::as_u64);
    m.insert(
        "max_tokens".into(),
        listed_u64("max_tokens")
            .or(price.and_then(|p| p.max_output))
            .into(),
    );
    m.insert(
        "context_window".into(),
        listed_u64("max_input_tokens")
            .or(price.and_then(|p| p.context_window))
            .into(),
    );
    m.insert(
        "cost_per_input_token".into(),
        price.map(|p| p.input / spec.price_unit).into(),
    );
    m.insert(
        "cost_per_output_token".into(),
        price.map(|p| p.output / spec.price_unit).into(),
    );
    if let Some(name) = listed.and_then(|l| l.get("display_name")) {
        m.insert("display_name".into(), name.clone());
    }
    let vision = listed
        .and_then(|l| crate::path::first(l, "capabilities.image_input.supported"))
        .and_then(Value::as_bool)
        .unwrap_or(false);
    m.insert("supports_vision".into(), vision.into());
    let mut caps: Vec<Value> = if vision {
        vec!["vision".into()]
    } else {
        vec![]
    };
    caps.extend(spec.capabilities.iter().map(|c| Value::from(c.as_str())));
    m.insert("capabilities".into(), Value::Array(caps));
    let created = listed
        .and_then(|l| l.get("created_at"))
        .and_then(Value::as_str)
        .filter(|c| is_timestamp(c));
    m.insert("last_updated".into(), created.into());
    Value::Object(m)
}

/// An RFC 3339 timestamp's shape: `YYYY-MM-DDTHH:MM:SS...`.
fn is_timestamp(s: &str) -> bool {
    let b = s.as_bytes();
    b.len() >= 19
        && b[..4].iter().all(u8::is_ascii_digit)
        && b[4] == b'-'
        && b[7] == b'-'
        && b[10] == b'T'
        && b[13] == b':'
}
