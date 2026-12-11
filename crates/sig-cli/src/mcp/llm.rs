//! The LLM tools of `sig mcp`, over `sig llm`'s host ([`crate::llm`]): the backends as data
//! (`share/llm/backends`, `$SIG_HOME/llm`), the client configuration, the persisted
//! breakers and one host per process (`SIG_LLM_REPLAY`'s recorded replies are consumed in
//! order across calls). Before a request may leave the machine, [`crate::llm::guard`]
//! judges it: the in-core test backend sends nothing, a keyed backend needs its key in the
//! server's environment, a keyless one must be on the loopback. A key is never an argument,
//! never in an answer.

use super::tools::{object, shape, Refusal, Tool};
use super::Ctx;
use crate::chat::Llm;
use crate::llm;
use serde_json::{json, Value};
use sig_llm::client::Host;
use sig_llm::model::{Context, Health};
use sig_llm::testing::Options;

fn backend_prop() -> Value {
    json!({"type": "string", "minLength": 1,
           "description": "A backend (test, anthropic, openai, ollama, lm_studio; default: the configured default, test)."})
}

fn prompt_prop() -> Value {
    json!({"type": ["string", "array"], "minLength": 1,
           "description": "The prompt text, or a conversation: [{role, content}] or strings."})
}

pub const TOOLS: &[Tool] = &[
    Tool {
        name: "llm_backends",
        title: "LLM backends",
        description: "The LLM backends sig knows (sig llm backends): name, title, kind (http or \
            the in-core test), base URL, the environment variable its key is read from and \
            whether it is set (never the value), the default model and the priced models, and \
            the default backend. No request is made.",
        input: || object(json!({}), &[]),
        output: || {
            shape(
                json!({"backends": {"type": "array"}, "default_backend": {"type": "string"}}),
                &["backends", "default_backend"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "llm_complete",
        title: "LLM completion",
        description: "Answer a prompt with an LLM backend (sig llm complete, no retry): the \
            answer, its request id and metadata (model, tokens, finish reason, estimated cost). \
            The test backend answers in-core; a provider is asked only when its key is in the \
            server's environment (else a missing_api_key refusal, nothing sent), a keyless \
            local backend only on the loopback. A failure is a refusal with its classification.",
        input: || {
            object(
                json!({
                    "prompt": prompt_prop(),
                    "backend": backend_prop(),
                    "model": {"type": "string", "minLength": 1},
                    "max_tokens": {"type": "integer", "minimum": 1, "maximum": 200000},
                    "temperature": {"type": "number", "minimum": 0, "maximum": 2},
                    "system": {"type": "string"},
                }),
                &["prompt"],
            )
        },
        output: || {
            shape(
                json!({"outcome": {"type": "string"}, "request_id": {"type": "string"},
                       "attempts": {"type": "integer"}, "response": {"type": "object"}}),
                &["outcome", "request_id", "attempts", "response"],
            )
        },
        read_only: false,
        destructive: false,
        open_world: true,
    },
    Tool {
        name: "llm_health",
        title: "LLM backend health",
        description: "Each backend's health, or one's (sig llm health): ok, degraded with \
            issues, or error with a reason. A provider is asked (its models listing, no \
            tokens) only when its request may leave the machine; otherwise its health is the \
            reason it may not (missing_api_key, not_local).",
        input: || object(json!({"backend": backend_prop()}), &[]),
        output: || shape(json!({"health": {"type": "object"}}), &["health"]),
        read_only: true,
        destructive: false,
        open_world: true,
    },
    Tool {
        name: "llm_cost",
        title: "LLM cost estimate",
        description: "The estimated cost of a prompt on a backend and model (sig llm cost): \
            input tokens counted, output tokens at max_tokens, priced from the backend's \
            model table. No request is made.",
        input: || {
            object(
                json!({
                    "prompt": prompt_prop(),
                    "backend": backend_prop(),
                    "model": {"type": "string", "minLength": 1},
                    "max_tokens": {"type": "integer", "minimum": 1, "maximum": 200000},
                }),
                &["prompt"],
            )
        },
        output: || shape(json!({"estimate": {"type": "object"}}), &["estimate"]),
        read_only: true,
        destructive: false,
        open_world: false,
    },
];

fn context(a: &Value) -> Context {
    Context {
        backend: a["backend"].as_str().map(String::from),
        model: a["model"].as_str().map(String::from),
        max_tokens: a["max_tokens"].as_u64(),
        temperature: a["temperature"].as_f64(),
        system: a["system"].as_str().map(String::from),
        ..Default::default()
    }
}

fn failed(e: &sig_llm::Error) -> Refusal {
    Refusal(crate::chat::llm_failure(e))
}

pub fn run(ctx: &Ctx, name: &str, a: &Value) -> Result<Value, Refusal> {
    let l = Llm::load(&ctx.home, &ctx.share)?;
    let client = l.client();
    match name {
        "llm_backends" => llm::with_host(|host| {
            let rows: Vec<Value> = l
                .specs
                .values()
                .map(|s| {
                    let mut v = s.summary();
                    v["key_present"] = s
                        .auth
                        .as_ref()
                        .map(|k| host.key(&k.env).is_some_and(|k| !k.is_empty()))
                        .into();
                    v
                })
                .collect();
            json!({"backends": rows, "default_backend": l.config.default_backend})
        })
        .map_err(Refusal::from),
        "llm_complete" => {
            let c = context(a);
            llm::with_host(|host| {
                llm::guard(&client, c.backend.as_deref(), host).map_err(|e| failed(&e))?;
                let mut breakers = llm::load_breakers(&ctx.home);
                let r = client.generate(
                    host,
                    &mut breakers,
                    &a["prompt"],
                    &c,
                    &Options::default(),
                    None,
                );
                llm::save_breakers(&ctx.home, &breakers)?;
                let done = r.map_err(|e| failed(&e))?;
                if let Some(i) = &done.interaction {
                    llm::log_interaction(&ctx.home, &ctx.share, i)?;
                }
                Ok(json!({"outcome": "ok", "request_id": done.request_id,
                          "attempts": done.attempts, "response": done.response,
                          "logged": done.interaction.is_some()}))
            })?
        }
        "llm_health" => {
            let only = a["backend"].as_str();
            if let Some(b) = only {
                client
                    .select(&Context {
                        backend: Some(b.into()),
                        ..Default::default()
                    })
                    .map_err(|e| failed(&e))?;
            }
            llm::with_host(|host| {
                let mut report = serde_json::Map::new();
                for n in l.specs.keys().filter(|n| only.is_none_or(|b| b == *n)) {
                    let h = match llm::guard(&client, Some(n), host) {
                        Err(e) => Health::Error { reason: e.code },
                        Ok(()) => client
                            .health_check(host, Some(n))
                            .unwrap_or_else(|e| Health::Error { reason: e.code }),
                    };
                    report.insert(n.clone(), json!(h));
                }
                json!({"health": report})
            })
            .map_err(Refusal::from)
        }
        "llm_cost" => client
            .estimate_cost(&a["prompt"], &context(a))
            .map(|e| json!({"estimate": e}))
            .map_err(|e| failed(&e)),
        other => Err(format!("unknown tool {other}").into()),
    }
}
