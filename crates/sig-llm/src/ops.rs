//! The `llm.*` operations behind sig-core's `eval(json)`: the pure parts of LLM access as one
//! JSON surface, natively and in wasm32, so the Pages site can build a request, read a
//! recorded answer, drive a breaker or ask the test backend in a browser tab. No operation
//! touches a network or a key.

use crate::breaker::{Admission, Breaker, BreakerConfig, Outcome};
use crate::client::{Client, ClientConfig, Host};
use crate::error::Error;
use crate::http::HttpRequest;
use crate::model::{Config, Context, Overrides};
use crate::retry::Policies;
use crate::spec::{builtin, Kind, Spec};
use crate::{breaker, cost, request, response, testing};
use serde_json::{json, Value};

pub const CONTRACT: &str = "sig.llm/1";

/// Every operation, with what it answers.
pub const OPS: &[(&str, &str)] = &[
    ("llm.contract", "this list and the contract version"),
    (
        "llm.backends",
        "the built-in backends (no templates, no keys)",
    ),
    (
        "llm.request",
        "the HTTP request a backend sends for a prompt (the key stays a secret reference)",
    ),
    (
        "llm.parse",
        "a provider's (status, body) read as a response or a classified error",
    ),
    ("llm.complete", "an answer from the test backend, in-core"),
    ("llm.classify", "an error's code, fallback and HTTP status"),
    (
        "llm.breaker",
        "a circuit breaker driven through events, with its state after each",
    ),
    (
        "llm.retry",
        "a retry policy's decision for a failed attempt",
    ),
    ("llm.cost", "the cost estimate of a prompt"),
];

fn field<T: serde::de::DeserializeOwned + Default>(req: &Value, key: &str) -> Result<T, String> {
    match req.get(key) {
        None | Some(Value::Null) => Ok(T::default()),
        Some(v) => {
            serde_json::from_value(v.clone()).map_err(|e| format!("bad_request: {key}: {e}"))
        }
    }
}

fn spec(req: &Value) -> Result<Spec, String> {
    match req.get("spec") {
        Some(s) => serde_json::from_value(s.clone()).map_err(|e| format!("bad_request: spec: {e}")),
        None => {
            let name = req.get("backend").and_then(Value::as_str).unwrap_or("test");
            builtin()
                .remove(name)
                .ok_or_else(|| format!("unknown_backend: {name}"))
        }
    }
}

fn err(e: Error) -> Value {
    json!({"ok": false, "error": e, "classified": e.classify()})
}

struct Clockless {
    roll: f64,
}

impl Host for Clockless {
    fn now_ms(&mut self) -> u64 {
        0
    }
    fn send(&mut self, _: &HttpRequest) -> Result<(u16, Value), Error> {
        Err(Error::with(
            "unsupported_operation",
            "network backends run in the host",
        ))
    }
    fn key(&self, _: &str) -> Option<String> {
        None
    }
    fn roll(&mut self) -> f64 {
        self.roll
    }
}

/// Run one `llm.*` request.
pub fn eval(req: &Value) -> Result<Value, String> {
    let op = req.get("op").and_then(Value::as_str).unwrap_or_default();
    match op {
        "llm.contract" => Ok(json!({"contract": CONTRACT,
            "ops": OPS.iter().map(|(op, what)| json!({"op": op, "answers": what})).collect::<Vec<_>>()})),
        "llm.backends" => {
            Ok(json!({"backends": builtin().values().map(Spec::summary).collect::<Vec<_>>()}))
        }
        "llm.request" => {
            let spec = spec(req)?;
            let ctx: Context = field(req, "context")?;
            let overrides: Overrides = field(req, "config")?;
            let prompt = req.get("prompt").cloned().unwrap_or(Value::Null);
            let built = Config::resolve(&spec, &overrides, &ctx)
                .and_then(|cfg| request::build(&spec, &cfg, &prompt, &ctx));
            Ok(match built {
                Ok(r) => json!({"ok": true, "request": r}),
                Err(e) => err(e),
            })
        }
        "llm.parse" => {
            let spec = spec(req)?;
            let model = req
                .get("model")
                .and_then(Value::as_str)
                .map(String::from)
                .or(spec.defaults.model.clone())
                .unwrap_or_default();
            let status = req.get("status").and_then(Value::as_u64).unwrap_or(200) as u16;
            let body = req.get("body").cloned().unwrap_or(Value::Null);
            Ok(match response::parse(&spec, &model, status, &body) {
                Ok(r) => json!({"ok": true, "response": r}),
                Err(e) => err(e),
            })
        }
        "llm.complete" => {
            let spec = spec(req)?;
            if spec.kind != Kind::Test {
                return Ok(err(Error::with(
                    "unsupported_operation",
                    "network backends run in the host (`sig llm complete`)",
                )));
            }
            let ctx: Context = field(req, "context")?;
            let opts: testing::Options = field(req, "options")?;
            let roll = req.get("roll").and_then(Value::as_f64).unwrap_or(0.5);
            let prompt = req.get("prompt").cloned().unwrap_or(Value::Null);
            let mut specs = std::collections::BTreeMap::new();
            specs.insert(spec.name.clone(), spec.clone());
            let config = ClientConfig {
                default_backend: spec.name.clone(),
                ..Default::default()
            };
            let client = Client::new(&specs, &config);
            let mut breakers = breaker::Breakers::default();
            let mut host = Clockless { roll };
            Ok(
                match client.generate(&mut host, &mut breakers, &prompt, &ctx, &opts, None) {
                    Ok(c) => json!({"ok": true, "response": c.response}),
                    Err(e) => err(e),
                },
            )
        }
        "llm.classify" => {
            let e: Error = serde_json::from_value(req.get("error").cloned().unwrap_or_default())
                .map_err(|e| format!("bad_request: error: {e}"))?;
            Ok(json!(e.classify()))
        }
        "llm.breaker" => {
            let config: BreakerConfig = field(req, "config")?;
            let mut b: Breaker = match req.get("breaker") {
                Some(v) if !v.is_null() => serde_json::from_value(v.clone())
                    .map_err(|e| format!("bad_request: breaker: {e}"))?,
                _ => Breaker::new(
                    req.get("name").and_then(Value::as_str).unwrap_or("breaker"),
                    config,
                ),
            };
            let events: Vec<Value> = field(req, "events")?;
            let mut steps = Vec::new();
            for ev in events {
                let at = ev.get("at").and_then(Value::as_u64).unwrap_or(0);
                let kind = ev.get("kind").and_then(Value::as_str).unwrap_or("state");
                let answer = match kind {
                    "admit" => json!(b.admit(at)),
                    "success" => {
                        b.record(Outcome::Success, at);
                        json!("recorded")
                    }
                    "failure" => {
                        b.record(Outcome::Failure, at);
                        json!("recorded")
                    }
                    "call_ok" | "call_err" => {
                        let admitted = b.admit(at);
                        if admitted != Admission::Reject {
                            let o = if kind == "call_ok" {
                                Outcome::Success
                            } else {
                                Outcome::Failure
                            };
                            b.record(o, at);
                        }
                        json!(admitted)
                    }
                    "reset" => {
                        b.reset();
                        json!("reset")
                    }
                    _ => json!(b.state(at)),
                };
                steps.push(json!({"at": at, "kind": kind, "answer": answer,
                    "state": b.state, "failure_count": b.failure_count}));
            }
            Ok(json!({"breaker": b, "steps": steps}))
        }
        "llm.retry" => {
            let policies = Policies::builtin();
            let policy = policies
                .get(req.get("policy").and_then(Value::as_str))
                .map_err(|e| e.to_string())?;
            let e: Error = serde_json::from_value(req.get("error").cloned().unwrap_or_default())
                .map_err(|e| format!("bad_request: error: {e}"))?;
            let attempt = req.get("attempt").and_then(Value::as_u64).unwrap_or(1) as u32;
            let jitter = req.get("jitter").and_then(Value::as_f64).unwrap_or(0.5);
            Ok(json!({"policy": policy, "decision": policy.decide(attempt, &e, jitter)}))
        }
        "llm.cost" => {
            let spec = spec(req)?;
            let ctx: Context = field(req, "context")?;
            let model = ctx
                .model
                .clone()
                .or(spec.defaults.model.clone())
                .unwrap_or_default();
            let prompt = req.get("prompt").cloned().unwrap_or(Value::Null);
            Ok(json!(cost::estimate(&spec, &model, &prompt, &ctx)))
        }
        other => Err(format!("unknown_op: {other}")),
    }
}
