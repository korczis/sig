//! Response parsing: a provider's `(status, body)` becomes a [`Response`] or an [`Error`],
//! read through the backend's spec. Ported from the `handle_message`, `handle_completion`,
//! `handle_generation`, `api_error` and `categorize_api_error` functions of the four Elixir
//! provider backends.

use crate::cost;
use crate::error::Error;
use crate::model::{Metadata, Response};
use crate::path::{first, get};
use crate::spec::Spec;
use serde_json::{Map, Value};

/// Read an answer. `model` is the model the request named (the response reports it, as the
/// Elixir backends did, rather than the provider's echo, which is in the provider metadata).
pub fn parse(spec: &Spec, model: &str, status: u16, body: &Value) -> Result<Response, Error> {
    if !(200..300).contains(&status) {
        return Err(error(spec, status, body));
    }
    let rs = spec.response.clone().unwrap_or_default();
    let unexpected = || Error::with("unexpected_response_format", body.clone());
    if let Some(req) = &rs.require {
        if first(body, req).is_none() {
            return Err(unexpected());
        }
    }
    let mut content = None;
    for p in &rs.text {
        let found = get(body, p);
        if !found.is_empty() {
            let texts: Vec<&str> = found.iter().filter_map(|v| v.as_str()).collect();
            content = Some(texts.join("\n"));
            break;
        }
    }
    let content = match content {
        Some(c) => c,
        None if rs.require.is_some() => String::new(),
        None => return Err(unexpected()),
    };
    let int = |p: &Option<String>| {
        p.as_deref()
            .and_then(|p| first(body, p))
            .and_then(Value::as_u64)
            .unwrap_or(0)
    };
    let input = int(&rs.input_tokens);
    let output = int(&rs.output_tokens);
    let total = match &rs.total_tokens {
        Some(_) => int(&rs.total_tokens),
        None => input + output,
    };
    let raw_finish = rs.finish.as_deref().and_then(|p| first(body, p));
    let finish = raw_finish
        .and_then(Value::as_str)
        .and_then(|r| rs.finish_map.get(r))
        .cloned()
        .unwrap_or_else(|| "unknown".into());
    let provider: Map<String, Value> = rs
        .provider
        .iter()
        .map(|(k, p)| (k.clone(), first(body, p).cloned().unwrap_or(Value::Null)))
        .collect();
    Ok(Response {
        content,
        backend: spec.name.clone(),
        model: model.to_string(),
        metadata: Metadata {
            model: model.to_string(),
            tokens_used: total,
            input_tokens: input,
            output_tokens: output,
            processing_time_ms: 0,
            finish_reason: finish,
            estimated_cost_usd: cost::usage_cost(spec, model, input, output),
            provider_metadata: Value::Object(provider),
            client_metadata: None,
        },
    })
}

/// Read an error answer: the first of the spec's rules that matches names the reason, with
/// the status; a known shape without a matching rule is `unknown_api_error`; a body without
/// the spec's error object is `api_error` carrying the body.
pub fn error(spec: &Spec, status: u16, body: &Value) -> Error {
    let Some(es) = &spec.errors else {
        return Error::with("api_error", body.clone()).status(status);
    };
    if let Some(req) = &es.require {
        if first(body, req).is_none() {
            return Error::with("api_error", body.clone()).status(status);
        }
    }
    let message = es
        .message
        .as_deref()
        .and_then(|p| first(body, p))
        .map(|m| match m {
            Value::String(s) => s.clone(),
            other => other.to_string(),
        })
        .unwrap_or_default();
    for rule in &es.rules {
        let status_ok = rule.status.is_empty() || rule.status.contains(&status);
        let match_ok = rule
            .matches
            .iter()
            .all(|(p, want)| first(body, p).and_then(Value::as_str) == Some(want.as_str()));
        let msg_ok = rule
            .message_contains
            .as_deref()
            .is_none_or(|needle| message.contains(needle));
        if status_ok && match_ok && msg_ok {
            return Error::with(&rule.reason, message).status(status);
        }
    }
    Error::with("unknown_api_error", message).status(status)
}

/// The model ids a models listing answered.
pub fn model_ids(spec: &Spec, body: &Value) -> Result<Vec<Value>, Error> {
    let mr = spec
        .models_request
        .as_ref()
        .ok_or_else(|| Error::with("unsupported_operation", "list_models"))?;
    let list = first(body, &mr.list)
        .and_then(Value::as_array)
        .ok_or_else(|| Error::with("unexpected_response_format", body.clone()))?;
    Ok(list
        .iter()
        .map(|m| {
            let id = first(m, &mr.id).cloned().unwrap_or(Value::Null);
            crate::model::model_info(spec, id.as_str().unwrap_or_default(), Some(m))
        })
        .collect())
}
