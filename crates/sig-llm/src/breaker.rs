//! Circuit breakers as a pure state machine, ported from `Sig.CircuitBreaker` (a GenServer
//! per breaker) and `Sig.CircuitBreakerSupervisor` (which started one on demand, by name).
//! Time is passed in (`now`, milliseconds), so the host can persist a breaker between runs
//! and a browser tab can drive one.
//!
//! - **closed**: calls run; a failure counts, and `failure_threshold` consecutive failures
//!   open the breaker; a success starts the count again.
//! - **open**: calls are refused with `circuit_breaker_open` until `recovery_timeout_ms` has
//!   passed since the last failure; then the breaker is half-open.
//! - **half-open**: the next call is a test call: a success closes the breaker, a failure
//!   opens it again (the failure count is not reset on half-opening, so one failure
//!   suffices).
//!
//! A call fails when it panics, times out, or its result is a failure by the call's
//! classifier; the default classifier, [`failed_result`], takes every `Err` for a failure, so
//! a provider answering with errors opens the breaker as one that is down does.
//!
//! port: Sig.CircuitBreaker, Sig.CircuitBreakerSupervisor

use crate::error::Error;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::BTreeMap;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum State {
    Closed,
    Open,
    HalfOpen,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct BreakerConfig {
    #[serde(default = "threshold")]
    pub failure_threshold: u32,
    #[serde(default = "recovery")]
    pub recovery_timeout_ms: u64,
    #[serde(default = "call_timeout")]
    pub call_timeout_ms: u64,
}

fn threshold() -> u32 {
    5
}
fn recovery() -> u64 {
    60_000
}
fn call_timeout() -> u64 {
    30_000
}

impl Default for BreakerConfig {
    fn default() -> Self {
        BreakerConfig {
            failure_threshold: threshold(),
            recovery_timeout_ms: recovery(),
            call_timeout_ms: call_timeout(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Breaker {
    pub name: String,
    pub state: State,
    pub failure_count: u32,
    pub success_count: u64,
    #[serde(default)]
    pub last_failure_ms: Option<u64>,
    #[serde(default)]
    pub last_success_ms: Option<u64>,
    #[serde(default)]
    pub half_open_calls: u32,
    #[serde(default)]
    pub config: BreakerConfig,
}

/// What a breaker lets a caller do now.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Admission {
    /// Closed: run the call.
    Call,
    /// Half-open: run it as the test call.
    Test,
    /// Open: refuse with `circuit_breaker_open`.
    Reject,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Outcome {
    Success,
    Failure,
}

impl Breaker {
    pub fn new(name: &str, config: BreakerConfig) -> Self {
        Breaker {
            name: name.into(),
            state: State::Closed,
            failure_count: 0,
            success_count: 0,
            last_failure_ms: None,
            last_success_ms: None,
            half_open_calls: 0,
            config,
        }
    }

    /// The state now: an open breaker past its recovery timeout is half-open.
    pub fn state(&mut self, now: u64) -> State {
        if self.state == State::Open {
            let since = now.saturating_sub(self.last_failure_ms.unwrap_or(0));
            if since >= self.config.recovery_timeout_ms {
                self.state = State::HalfOpen;
                self.half_open_calls = 0;
            }
        }
        self.state
    }

    /// May a call run now?
    pub fn admit(&mut self, now: u64) -> Admission {
        match self.state(now) {
            State::Closed => Admission::Call,
            State::Open => Admission::Reject,
            State::HalfOpen => {
                self.half_open_calls += 1;
                Admission::Test
            }
        }
    }

    /// Record a call's outcome.
    pub fn record(&mut self, outcome: Outcome, now: u64) {
        match outcome {
            Outcome::Success => {
                self.state = State::Closed;
                self.failure_count = 0;
                self.success_count += 1;
                self.last_failure_ms = None;
                self.last_success_ms = Some(now);
                self.half_open_calls = 0;
            }
            Outcome::Failure => {
                self.failure_count += 1;
                self.last_failure_ms = Some(now);
                if self.failure_count >= self.config.failure_threshold {
                    self.state = State::Open;
                    self.half_open_calls = 0;
                }
            }
        }
    }

    /// Close the breaker and forget its failures.
    pub fn reset(&mut self) {
        self.state = State::Closed;
        self.failure_count = 0;
        self.last_failure_ms = None;
        self.half_open_calls = 0;
    }

    pub fn stats(&mut self, now: u64) -> Value {
        let state = self.state(now);
        json!({
            "name": self.name, "state": state, "failure_count": self.failure_count,
            "success_count": self.success_count, "last_failure_ms": self.last_failure_ms,
            "last_success_ms": self.last_success_ms, "config": self.config,
        })
    }

    /// Run `call` under the breaker: refused when open; otherwise its result is returned and
    /// its outcome, judged by `failure`, recorded at `now` (the host's clock after the call).
    pub fn call<T>(
        &mut self,
        now: u64,
        call: impl FnOnce() -> Result<T, Error>,
        failure: impl Fn(&Result<T, Error>) -> bool,
        after: impl FnOnce() -> u64,
    ) -> Result<T, Error> {
        if self.admit(now) == Admission::Reject {
            return Err(Error::new("circuit_breaker_open"));
        }
        let result = call();
        let outcome = if failure(&result) {
            Outcome::Failure
        } else {
            Outcome::Success
        };
        self.record(outcome, after());
        result
    }
}

/// The default classifier: every `Err` is a failure.
pub fn failed_result<T>(r: &Result<T, Error>) -> bool {
    r.is_err()
}

/// Breakers by name, each started on first use with the default configuration (the
/// dynamic supervisor's `start_child` on a lookup that found nothing).
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Breakers {
    #[serde(default)]
    pub breakers: BTreeMap<String, Breaker>,
    #[serde(default)]
    pub config: BreakerConfig,
}

impl Breakers {
    pub fn get(&mut self, name: &str) -> &mut Breaker {
        let config = self.config;
        self.breakers
            .entry(name.to_string())
            .or_insert_with(|| Breaker::new(name, config))
    }

    /// The state of a breaker; one never used is closed.
    pub fn state(&mut self, name: &str, now: u64) -> State {
        self.get(name).state(now)
    }

    /// Reset a breaker; resetting one that does not exist is fine.
    pub fn reset(&mut self, name: &str) {
        if let Some(b) = self.breakers.get_mut(name) {
            b.reset();
        }
    }
}

/// The breaker an LLM backend's calls go through (`llm_circuit_breaker_<backend>`).
pub fn llm_breaker_name(backend: &str) -> String {
    format!("llm_circuit_breaker_{backend}")
}
