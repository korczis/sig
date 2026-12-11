//! Retry policies as data (`share/llm/retry.yaml`), from the configurations and the
//! decisions of the Elixir `Sig.LLM.Backend.RetryLogic` (`retryable_error?/2`,
//! `calculate_delay/2`, the give-up rule of `do_retry/3`). That module was reached by no
//! running code in the Elixir application; here the host applies it to `sig llm complete`.
//! Randomness is passed in (`jitter` in `[0, 1)`), so the decisions are reproducible.

use crate::error::Error;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

pub const POLICIES: &str = include_str!("../../../share/llm/retry.yaml");

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Policy {
    pub max_retries: u32,
    pub initial_delay_ms: u64,
    pub backoff_factor: f64,
    pub max_delay_ms: u64,
    pub jitter_factor: f64,
    pub retryable: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Policies {
    pub default_policy: String,
    pub policies: BTreeMap<String, Policy>,
}

impl Policies {
    pub fn builtin() -> Policies {
        serde_yaml::from_str(POLICIES).expect("share/llm/retry.yaml")
    }

    /// A named policy, the default one for `None`.
    pub fn get(&self, name: Option<&str>) -> Result<&Policy, Error> {
        let name = name.unwrap_or(&self.default_policy);
        self.policies
            .get(name)
            .ok_or_else(|| Error::with("unknown_retry_policy", name))
    }
}

impl Policy {
    /// Is this error worth another attempt? A listed code matches; `api_error:5` matches
    /// an `api_error` with a 5xx status.
    pub fn retryable(&self, e: &Error) -> bool {
        self.retryable.iter().any(|r| match r.split_once(':') {
            Some((code, prefix)) => {
                e.code == code
                    && e.status
                        .zip(prefix.parse::<u16>().ok())
                        .is_some_and(|(s, p)| s / 100 == p)
            }
            None => e.code == *r,
        })
    }

    /// The delay before the attempt after `attempt` (1-based): exponential, capped, with a
    /// jitter of `jitter_factor` of it centred on zero.
    pub fn delay(&self, attempt: u32, jitter: f64) -> u64 {
        let base = self.initial_delay_ms as f64
            * self.backoff_factor.powi(attempt.saturating_sub(1) as i32);
        let capped = base.min(self.max_delay_ms as f64);
        let range = capped * self.jitter_factor;
        let j = jitter.clamp(0.0, 1.0) * range - range / 2.0;
        (capped + j).round().max(0.0) as u64
    }

    /// What to do after attempt `attempt` failed with `e`.
    pub fn decide(&self, attempt: u32, e: &Error, jitter: f64) -> Decision {
        if attempt <= self.max_retries && self.retryable(e) {
            Decision::Retry {
                delay_ms: self.delay(attempt, jitter),
            }
        } else if attempt > self.max_retries {
            Decision::GiveUp(Error::with(
                "max_retries_exceeded",
                serde_json::to_value(e).unwrap_or_default(),
            ))
        } else {
            Decision::GiveUp(e.clone())
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(tag = "decision", rename_all = "snake_case")]
pub enum Decision {
    Retry { delay_ms: u64 },
    GiveUp(Error),
}
