//! The chat tools of `sig mcp`: `chat_message` is the port of `POST
//! /api/chat/:channel/message` (`SigWeb.ChatController`), `chat_history` reads what it
//! posted. Both act on the chat `sig chat` keeps in `$SIG_HOME/chat/chat.json`
//! ([`crate::chat`]), so a conversation started over MCP continues in `sig chat repl`.
//!
//! As the controller did: the API's backend names map to the LLM backends (`claude` is
//! anthropic, `chatgpt` openai, `ollama`, `lm-studio` lm_studio), the question and the answer
//! are posted to `#<channel>` with its recent history in the prompt, and a failure is
//! classified (`classify_llm_error/1`, now [`sig_llm::Error::classify`]) into an error code,
//! its HTTP status and whether the static fallback message stands in for the model. The
//! asker is the server's subject (`--as`), where the controller wrote `api_client`.
//!
//! Divergences: `test` names the in-core test backend, so the tool answers without any key;
//! the options (`max_tokens`, `temperature`, `timeout`, `model`) are applied, where the
//! controller parsed and dropped them; a failure is a refusal (`isError`) carrying the
//! controller's error body and its fallback, never an answer that looks like the model's;
//! there is no rate limit (a stdio server has one caller) and no telemetry. Before a request
//! may leave the machine [`crate::llm::guard`] judges it, and nothing is posted when it
//! refuses.
//!
//! The controller's OpenApiSpex schemas are the tools' own: `ChatRequest` is
//! `chat_message`'s input schema, `ChatResponse` its output schema, `ChatErrorResponse` and
//! `FallbackResponse` the body of its refusal (`error` and `fallback`).
//!
//! port: SigWeb.ChatController
//! port: SigWeb.Schemas.Chat, SigWeb.Schemas.Chat.ChatRequest, SigWeb.Schemas.Chat.ChatResponse
//! port: SigWeb.Schemas.Chat.ChatErrorResponse, SigWeb.Schemas.Chat.FallbackResponse

use super::tools::{object, shape, Refusal, Tool};
use super::Ctx;
use crate::chat::{self as host, Ask, Llm};
use serde_json::{json, Value};
use sig_agents::chat::Spec;

/// The API's backend names and the backends they mean (`@backend_mapping`).
pub const BACKENDS: &[(&str, &str)] = &[
    ("claude", "anthropic"),
    ("chatgpt", "openai"),
    ("ollama", "ollama"),
    ("lm-studio", "lm_studio"),
    ("test", "test"),
];

/// The static fallback messages by error code (`@fallback_messages`).
pub fn fallback_message(code: &str) -> &'static str {
    match code {
        "timeout" => "I'm taking longer than usual to respond. Please try again in a moment.",
        "unavailable" => "The language model is not reachable right now. Please try again later.",
        "quota_exceeded" => "I've reached my usage limit. Please try again later.",
        "invalid_request" => "I couldn't understand your request. Please try rephrasing.",
        _ => "I encountered an unexpected error. Please try again.",
    }
}

fn channel_prop() -> Value {
    json!({"type": "string", "minLength": 1,
           "description": "The channel, without '#': letters, digits, '_' and '-', at most 50 (general)."})
}

pub const TOOLS: &[Tool] = &[
    Tool {
        name: "chat_message",
        title: "Chat: ask an LLM in a channel",
        description: "Send a message to an LLM backend in a chat channel and get its answer \
            (the port of POST /api/chat/:channel/message): claude, chatgpt, ollama, lm-studio, \
            or the in-core test backend. The message and the answer are posted to #<channel> \
            (sig chat history shows them) with the channel's recent history in the prompt. \
            Answers {content, channel, backend, metadata, timestamp}. A provider is asked only \
            when its key is in the server's environment; a failure is a refusal with the error \
            code, its HTTP status, the breaker state and the static fallback message.",
        input: || {
            object(
                json!({
                    "channel": channel_prop(),
                    "backend": {"type": "string", "enum": ["claude", "chatgpt", "ollama", "lm-studio", "test"]},
                    "message": {"type": "string", "minLength": 1},
                    "opts": object(
                        json!({
                            "max_tokens": {"type": "integer", "minimum": 1, "maximum": 200000},
                            "temperature": {"type": "number", "minimum": 0, "maximum": 2},
                            "timeout": {"type": "integer", "minimum": 1, "maximum": 600000, "description": "Milliseconds."},
                            "model": {"type": "string", "minLength": 1},
                        }),
                        &[],
                    ),
                }),
                &["channel", "backend", "message"],
            )
        },
        output: || {
            shape(
                json!({"content": {"type": "string"}, "channel": {"type": "string"},
                       "backend": {"type": "string"}, "metadata": {"type": "object"},
                       "timestamp": {"type": "string"}}),
                &["content", "channel", "backend", "metadata", "timestamp"],
            )
        },
        read_only: false,
        destructive: false,
        open_world: true,
    },
    Tool {
        name: "chat_history",
        title: "Chat: a channel's messages",
        description: "A chat channel's latest messages, oldest first (sig chat history): \
            sender, content, type (message, user_message, llm_response, action, system, ...), \
            the LLM backend that wrote it and its metadata.",
        input: || {
            object(
                json!({"channel": channel_prop(),
                       "limit": {"type": "integer", "minimum": 1, "maximum": 500}}),
                &["channel"],
            )
        },
        output: || {
            shape(
                json!({"channel": {"type": "string"}, "messages": {"type": "array"}}),
                &["channel", "messages"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: false,
    },
];

/// The channel path parameter's rule: `^[a-zA-Z0-9_-]+$`, 1 to 50 characters.
fn channel(a: &Value) -> Result<String, Refusal> {
    let c = a["channel"].as_str().unwrap_or_default();
    if c.is_empty()
        || c.chars().count() > 50
        || !c
            .chars()
            .all(|x| x.is_ascii_alphanumeric() || x == '_' || x == '-')
    {
        return Err(Refusal(json!({"error": {"code": "invalid_request",
            "message": "channel: letters, digits, '_' and '-', 1 to 50 characters"}})));
    }
    Ok(c.to_string())
}

/// A Unix-millisecond time as ISO 8601 UTC, to the second.
pub fn iso(ms: i64) -> String {
    let secs = ms.div_euclid(1000);
    let (days, rem) = (secs.div_euclid(86_400), secs.rem_euclid(86_400));
    // Howard Hinnant's civil_from_days
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z",
        rem / 3600,
        rem % 3600 / 60,
        rem % 60
    )
}

pub fn run(ctx: &Ctx, name: &str, a: &Value) -> Result<Value, Refusal> {
    let spec = Spec::builtin();
    let ch = format!("#{}", channel(a)?);
    match name {
        "chat_message" => message(ctx, spec, &ch, a),
        "chat_history" => {
            let c = host::load(&ctx.home, &spec)?;
            let limit = a["limit"].as_u64().unwrap_or(host::MESSAGE_LIMIT as u64) as usize;
            Ok(json!({"channel": ch.trim_start_matches('#'), "messages": c.messages(&ch, limit)}))
        }
        other => Err(format!("unknown tool {other}").into()),
    }
}

fn message(ctx: &Ctx, mut spec: Spec, ch: &str, a: &Value) -> Result<Value, Refusal> {
    let api = a["backend"].as_str().unwrap_or_default();
    // the input schema's enum admits only the mapped names
    let backend = BACKENDS
        .iter()
        .find(|(n, _)| *n == api)
        .map_or(api, |(_, b)| *b);
    let o = &a["opts"];
    if let Some(n) = o["max_tokens"].as_u64() {
        spec.llm_request.max_tokens = n;
    }
    if let Some(t) = o["temperature"].as_f64() {
        spec.llm_request.temperature = t;
    }
    if let Some(t) = o["timeout"].as_u64() {
        spec.llm_request.timeout_ms = t;
    }
    if let Some(m) = o["model"].as_str() {
        spec.llm_request.model = Some(m.into());
    }
    let text = a["message"].as_str().unwrap_or_default();
    let r = host::ask(
        &ctx.home,
        &ctx.share,
        &spec,
        Ask::Channel(ch),
        backend,
        &ctx.subject,
        text,
    )?;
    match r {
        Ok(reply) => Ok(json!({
            "content": reply.content,
            "channel": ch.trim_start_matches('#'),
            "backend": api,
            "metadata": reply.metadata.unwrap_or_else(|| json!({})),
            "timestamp": iso(reply.timestamp),
        })),
        Err(e) => {
            let c = e.classify();
            let l = Llm::load(&ctx.home, &ctx.share)?;
            let mut breakers = crate::llm::load_breakers(&ctx.home);
            let state = l.client().circuit_breaker_state(
                &mut breakers,
                Some(backend),
                crate::agents::now_ms().max(0) as u64,
            );
            Err(Refusal(json!({
                "error": {"code": c.code, "message": fallback_message(c.code), "backend": api,
                          "http_status": c.http_status, "circuit_breaker_state": state,
                          "fallback_available": c.fallback, "reason": e},
                "fallback": {"content": fallback_message(c.code), "type": "static"},
                "channel": ch.trim_start_matches('#'),
                "timestamp": iso(crate::agents::now_ms()),
            })))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn iso_writes_utc_civil_time() {
        assert_eq!(iso(0), "1970-01-01T00:00:00Z");
        assert_eq!(iso(951_782_400_000), "2000-02-29T00:00:00Z");
        assert_eq!(iso(1_797_009_769_963), "2026-12-11T17:22:49Z");
        assert_eq!(iso(-1000), "1969-12-31T23:59:59Z");
    }

    #[test]
    fn a_name_no_table_lists_is_refused() {
        let tmp = std::env::temp_dir().join(format!("sig-mcp-unknown-{}", std::process::id()));
        let share = std::path::PathBuf::from(concat!(env!("CARGO_MANIFEST_DIR"), "/../../share"));
        let ctx = Ctx {
            home: tmp.clone(),
            share: share.clone(),
            root: share.parent().unwrap().to_path_buf(),
            subject: "owner".into(),
            board: "default".into(),
        };
        let a = json!({"channel": "general"});
        for r in [
            run(&ctx, "chat_nope", &a),
            super::super::llm::run(&ctx, "llm_nope", &a),
            super::super::agents::run(&ctx, "agents_nope", &a),
        ] {
            let e = r.unwrap_or_else(|Refusal(e)| e);
            assert!(e["error"].as_str().unwrap().starts_with("unknown tool"));
        }
        let _ = std::fs::remove_dir_all(tmp);
    }

    #[test]
    fn every_error_code_has_its_fallback() {
        for (code, start) in [
            ("timeout", "I'm taking"),
            ("unavailable", "The language model"),
            ("quota_exceeded", "I've reached"),
            ("invalid_request", "I couldn't"),
            ("server_error", "I encountered"),
        ] {
            assert!(fallback_message(code).starts_with(start), "{code}");
        }
    }
}
