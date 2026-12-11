//! The client every caller goes through, ported from `Sig.LLM.Client`: it picks the backend
//! (the context's, else the configured default), merges the configuration with the
//! context's overrides, validates it, runs the call through the backend's circuit breaker
//! (`llm_circuit_breaker_<backend>`), adds the client metadata, and shapes the interaction
//! log entry the host posts to the Blackboard when the log is enabled (prompt and answer
//! redacted on request; no key, token or secret ever in it).
//!
//! The effects belong to a [`Host`]: the clock, sending a request, reading a key's
//! environment variable, randomness and sleeping. The CLI is one host; a test or a browser
//! tab is another (the test backend needs nothing from it but the clock).
//!
//! port: Sig.LLM.Client

use crate::breaker::{llm_breaker_name, BreakerConfig, Breakers, Outcome, State};
use crate::cost::{self, Estimate};
use crate::error::Error;
use crate::http::HttpRequest;
use crate::model::{health_for, Config, Context, Health, Overrides, Response};
use crate::retry::{Decision, Policy};
use crate::spec::{Kind, Spec};
use crate::{request, response, testing};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::BTreeMap;

/// The margin a call gets over its backend's own timeout before the breaker cuts it.
pub const CALL_TIMEOUT_MARGIN_MS: u64 = 5_000;
pub const CLIENT_VERSION: &str = "1.0.0";

/// The client's configuration (`config :sig, Sig.LLM.Client`).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ClientConfig {
    #[serde(default = "test_backend")]
    pub default_backend: String,
    #[serde(default)]
    pub backends: BTreeMap<String, Overrides>,
    #[serde(default)]
    pub interaction_log: LogConfig,
    #[serde(default)]
    pub breaker: BreakerConfig,
}

fn test_backend() -> String {
    "test".into()
}

impl Default for ClientConfig {
    fn default() -> Self {
        ClientConfig {
            default_backend: test_backend(),
            backends: BTreeMap::new(),
            interaction_log: LogConfig::default(),
            breaker: BreakerConfig::default(),
        }
    }
}

/// The Blackboard interaction log (`blackboard_integration`).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LogConfig {
    #[serde(default)]
    pub enabled: bool,
    #[serde(default = "llm_interactions")]
    pub blackboard_id: String,
    #[serde(default = "yes")]
    pub log_requests: bool,
    #[serde(default = "yes")]
    pub log_responses: bool,
}

fn llm_interactions() -> String {
    "llm_interactions".into()
}
fn yes() -> bool {
    true
}

impl Default for LogConfig {
    fn default() -> Self {
        LogConfig {
            enabled: false,
            blackboard_id: llm_interactions(),
            log_requests: true,
            log_responses: true,
        }
    }
}

/// The effects a call needs.
pub trait Host {
    fn now_ms(&mut self) -> u64;
    /// Send a request (a network backend only).
    fn send(&mut self, request: &HttpRequest) -> Result<(u16, Value), Error>;
    /// The value of a key's environment variable, read at the moment of the call.
    fn key(&self, env: &str) -> Option<String>;
    /// A number in `[0, 1)`.
    fn roll(&mut self) -> f64 {
        0.5
    }
    fn sleep(&mut self, _ms: u64) {}
}

/// A finished request: the answer, its id, and the log entry when the log is enabled.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Completion {
    pub request_id: String,
    pub response: Response,
    pub attempts: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub interaction: Option<Interaction>,
}

/// What the host posts to the Blackboard: `post_message(blackboard_id, entry,
/// namespace: "llm", kind: "llm_interaction", actor, indexes)`.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Interaction {
    pub blackboard_id: String,
    pub namespace: &'static str,
    pub kind: &'static str,
    pub actor: String,
    pub entry: Value,
    pub indexes: Value,
}

pub struct Client<'a> {
    pub specs: &'a BTreeMap<String, Spec>,
    pub config: &'a ClientConfig,
}

impl<'a> Client<'a> {
    pub fn new(specs: &'a BTreeMap<String, Spec>, config: &'a ClientConfig) -> Self {
        Client { specs, config }
    }

    /// The backend a context selects, and its effective configuration.
    pub fn select(&self, ctx: &Context) -> Result<(&'a Spec, Config), Error> {
        let name = ctx
            .backend
            .clone()
            .unwrap_or_else(|| self.config.default_backend.clone());
        let spec = self
            .specs
            .get(&name)
            .ok_or_else(|| Error::with("unknown_backend", name.clone()))?;
        let overrides = self.config.backends.get(&name).cloned().unwrap_or_default();
        let cfg = Config::resolve(spec, &overrides, ctx)?;
        Ok((spec, cfg))
    }

    /// The model a backend is configured with (its spec's default when not overridden).
    pub fn configured_model(&self, backend: Option<&str>) -> Option<String> {
        let name = backend.unwrap_or(&self.config.default_backend);
        let spec = self.specs.get(name)?;
        self.config
            .backends
            .get(name)
            .and_then(|o| o.model.clone())
            .or_else(|| spec.defaults.model.clone())
    }

    /// The time a call gets before the breaker counts it as failed.
    pub fn call_timeout_ms(cfg: &Config) -> u64 {
        cfg.timeout_ms + CALL_TIMEOUT_MARGIN_MS
    }

    /// One attempt, under the backend's breaker.
    fn attempt(
        &self,
        host: &mut dyn Host,
        breakers: &mut Breakers,
        prompt: &Value,
        ctx: &Context,
        opts: &testing::Options,
    ) -> Result<Response, Error> {
        let (spec, cfg) = self.select(ctx)?;
        if spec.kind == Kind::Http {
            let env = spec.auth.as_ref().map(|a| a.env.clone());
            if let Some(env) = env {
                spec.validate_key(host.key(&env).as_deref())?;
            }
        }
        let now = host.now_ms();
        let breaker = breakers.get(&llm_breaker_name(&spec.name));
        breaker.config = self.config.breaker;
        if breaker.admit(now) == crate::breaker::Admission::Reject {
            return Err(Error::new("circuit_breaker_open"));
        }
        let started = host.now_ms();
        let result = match spec.kind {
            Kind::Test => {
                let roll = host.roll();
                host.sleep(opts.latency_ms(roll));
                testing::generate(spec, &cfg, prompt, ctx, opts, roll)
            }
            Kind::Http => {
                let req = request::build(spec, &cfg, prompt, ctx)?;
                host.send(&req)
                    .and_then(|(status, body)| response::parse(spec, &cfg.model, status, &body))
            }
        };
        let after = host.now_ms();
        let elapsed = after.saturating_sub(started);
        let timed_out = elapsed > Self::call_timeout_ms(&cfg);
        let result = if timed_out {
            Err(Error::new("timeout"))
        } else {
            result
        };
        breakers.get(&llm_breaker_name(&spec.name)).record(
            if result.is_err() {
                Outcome::Failure
            } else {
                Outcome::Success
            },
            after,
        );
        result.map(|mut r| {
            r.metadata.processing_time_ms = elapsed;
            r
        })
    }

    /// `generate/2`: answer a prompt, retrying by `retry` when one is given.
    pub fn generate(
        &self,
        host: &mut dyn Host,
        breakers: &mut Breakers,
        prompt: &Value,
        ctx: &Context,
        opts: &testing::Options,
        retry: Option<&Policy>,
    ) -> Result<Completion, Error> {
        let request_id = format!(
            "{}_{:08x}",
            host.now_ms(),
            (host.roll() * u32::MAX as f64) as u32
        );
        let mut attempt = 0;
        let response = loop {
            attempt += 1;
            match self.attempt(host, breakers, prompt, ctx, opts) {
                Ok(r) => break r,
                Err(e) => match retry {
                    None => return Err(e),
                    Some(policy) => match policy.decide(attempt, &e, host.roll()) {
                        Decision::Retry { delay_ms } => host.sleep(delay_ms),
                        Decision::GiveUp(e) => return Err(e),
                    },
                },
            }
        };
        let mut response = response;
        let now = host.now_ms();
        response.metadata.client_metadata =
            Some(json!({"client_version": CLIENT_VERSION, "processed_at_ms": now}));
        let interaction = self
            .config
            .interaction_log
            .enabled
            .then(|| self.interaction(&request_id, prompt, &response, ctx, now));
        Ok(Completion {
            request_id,
            response,
            attempts: attempt,
            interaction,
        })
    }

    /// `generate_stream/2`: the whole response as its one chunk.
    pub fn generate_stream(
        &self,
        host: &mut dyn Host,
        breakers: &mut Breakers,
        prompt: &Value,
        ctx: &Context,
        opts: &testing::Options,
    ) -> Result<Vec<Response>, Error> {
        self.generate(host, breakers, prompt, ctx, opts, None)
            .map(|c| vec![c.response])
    }

    /// The log entry of an interaction (`log_to_blackboard/5`).
    pub fn interaction(
        &self,
        request_id: &str,
        prompt: &Value,
        response: &Response,
        ctx: &Context,
        now: u64,
    ) -> Interaction {
        let log = &self.config.interaction_log;
        let mut context = serde_json::to_value(ctx).unwrap_or_default();
        if let Some(o) = context.as_object_mut() {
            for k in ["api_key", "token", "secret"] {
                o.remove(k);
            }
            if let Some(t) = o.get("timeout_ms").and_then(Value::as_u64) {
                if t >= 1_000_000 {
                    o.insert("timeout_ms".into(), "[large_timeout]".into());
                }
            }
        }
        let entry = json!({
            "request_id": request_id,
            "request": {
                "prompt": if log.log_requests { prompt.clone() } else { "[redacted]".into() },
                "context": context,
            },
            "response": {
                "content": if log.log_responses { response.content.clone().into() } else { Value::from("[redacted]") },
                "tokens_used": response.metadata.tokens_used,
                "model": response.metadata.model,
            },
            "timing": {"duration_ms": response.metadata.processing_time_ms, "timestamp_ms": now},
            "cost": {"estimated_usd": response.metadata.estimated_cost_usd.unwrap_or(0.0)},
        });
        Interaction {
            blackboard_id: log.blackboard_id.clone(),
            namespace: "llm",
            kind: "llm_interaction",
            actor: ctx.agent_id.clone().unwrap_or_else(|| "llm_client".into()),
            entry,
            indexes: json!({"request_id": request_id, "agent_id": ctx.agent_id,
                "backend": ctx.backend, "model": response.metadata.model}),
        }
    }

    /// `estimate_cost/2`.
    pub fn estimate_cost(&self, prompt: &Value, ctx: &Context) -> Result<Estimate, Error> {
        let (spec, cfg) = self.select(ctx)?;
        Ok(cost::estimate(spec, &cfg.model, prompt, ctx))
    }

    /// `health_check/1`: a network backend asks its models listing, which costs no tokens.
    pub fn health_check(
        &self,
        host: &mut dyn Host,
        backend: Option<&str>,
    ) -> Result<Health, Error> {
        let ctx = Context {
            backend: backend.map(String::from),
            ..Default::default()
        };
        let (spec, cfg) = self.select(&ctx)?;
        match spec.kind {
            Kind::Test => Ok(testing::health(spec, &testing::Options::default())),
            Kind::Http => {
                let checked = self.list_http(host, spec, &cfg).map(|_| ());
                Ok(health_for(spec, checked.as_ref().map(|_| ())))
            }
        }
    }

    /// `list_models/1`.
    pub fn list_models(
        &self,
        host: &mut dyn Host,
        backend: Option<&str>,
    ) -> Result<Vec<Value>, Error> {
        let ctx = Context {
            backend: backend.map(String::from),
            ..Default::default()
        };
        let (spec, cfg) = self.select(&ctx)?;
        match spec.kind {
            Kind::Test => Ok(testing::models(spec)),
            Kind::Http => self.list_http(host, spec, &cfg),
        }
    }

    /// `get_model_info/1`: the configured model's entry from the provider, or from the
    /// spec's price table when the provider has no per-model endpoint.
    pub fn get_model_info(&self, host: &mut dyn Host, ctx: &Context) -> Result<Value, Error> {
        let (spec, cfg) = self.select(ctx)?;
        if spec.kind == Kind::Test {
            let mut info = testing::models(spec).into_iter().next().unwrap_or_default();
            info["name"] = cfg.model.clone().into();
            return Ok(info);
        }
        if let Some(env) = spec.auth.as_ref().map(|a| a.env.clone()) {
            spec.validate_key(host.key(&env).as_deref())?;
        }
        let Some(req) = request::model_info_request(spec, &cfg) else {
            return Ok(crate::model::model_info(spec, &cfg.model, None));
        };
        let (status, body) = host.send(&req)?;
        if !(200..300).contains(&status) {
            return Err(response::error(spec, status, &body));
        }
        if body.get("id").is_none() {
            return Err(Error::with("unexpected_response_format", body));
        }
        Ok(crate::model::model_info(spec, &cfg.model, Some(&body)))
    }

    fn list_http(
        &self,
        host: &mut dyn Host,
        spec: &Spec,
        cfg: &Config,
    ) -> Result<Vec<Value>, Error> {
        if let Some(env) = spec.auth.as_ref().map(|a| a.env.clone()) {
            spec.validate_key(host.key(&env).as_deref())?;
        }
        let req = request::models_request(spec, cfg)
            .ok_or_else(|| Error::with("unsupported_operation", "list_models"))?;
        let (status, body) = host.send(&req)?;
        if !(200..300).contains(&status) {
            return Err(response::error(spec, status, &body));
        }
        response::model_ids(spec, &body)
    }

    /// `circuit_breaker_state/1`.
    pub fn circuit_breaker_state(
        &self,
        breakers: &mut Breakers,
        backend: Option<&str>,
        now: u64,
    ) -> State {
        let name = backend.unwrap_or(&self.config.default_backend);
        breakers.state(&llm_breaker_name(name), now)
    }
}
