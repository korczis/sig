//! Request building: a prompt (a string, or a list of messages) and a context become the
//! [`HttpRequest`] a backend's spec lays out. Ported from the `build_request_body`,
//! `format_messages` and `request` functions of the four Elixir provider backends.
//!
//! A message is a string (a user message), `{role, content}` (string or atom-like role),
//! `{type: "text", text}`, or an image part: `{type: "image", image_url}` for a backend whose
//! `images` is `source_block` (a `data:<type>;base64,` URL becomes base64 data, anything else
//! a URL source), `{type: "image_url", image_url}` for `image_url`.

use crate::error::Error;
use crate::http::{join, Header, HeaderValue, HttpRequest};
use crate::model::{Config, Context};
use crate::spec::{ImageMode, RequestSpec, Spec, StopMode, SystemMode};
use serde_json::{json, Map, Value};

/// The normalised prompt: the system text kept apart (for a `separate` backend) and the
/// conversation.
#[derive(Debug, Clone, PartialEq)]
pub struct Messages {
    pub system: Option<String>,
    pub messages: Vec<Value>,
}

/// Normalise a prompt for a request spec.
pub fn messages(req: &RequestSpec, prompt: &Value, ctx: &Context) -> Result<Messages, Error> {
    let mut system: Vec<String> = ctx.system.iter().cloned().collect();
    let mut out = Vec::new();
    let items: Vec<Value> = match prompt {
        Value::String(s) => vec![json!({"role": "user", "content": s})],
        Value::Array(items) => items.clone(),
        other => return Err(Error::with("invalid_prompt", other.clone())),
    };
    if req.system == SystemMode::Inline {
        if let Some(s) = system.pop() {
            out.push(json!({"role": "system", "content": s}));
        }
    }
    for item in &items {
        let m = message(req, item)?;
        if req.system == SystemMode::Separate && m["role"] == "system" {
            match &m["content"] {
                Value::String(s) => system.push(s.clone()),
                other => system.push(other.to_string()),
            }
            continue;
        }
        if !req.roles.is_empty() && !req.roles.iter().any(|r| m["role"] == r.as_str()) {
            return Err(if req.role_error == "invalid_message" {
                Error::with("invalid_message", item.clone())
            } else {
                Error::with("invalid_role", m["role"].clone())
            });
        }
        out.push(m);
    }
    Ok(Messages {
        system: (!system.is_empty()).then(|| system.join("\n\n")),
        messages: out,
    })
}

fn message(req: &RequestSpec, item: &Value) -> Result<Value, Error> {
    let invalid = || Error::with("invalid_message", item.clone());
    match item {
        Value::String(s) => Ok(json!({"role": "user", "content": s})),
        Value::Object(o) => {
            let ty = o.get("type").and_then(Value::as_str);
            match (ty, req.images) {
                (Some("image"), Some(ImageMode::SourceBlock)) => {
                    let url = o.get("image_url").ok_or_else(invalid)?;
                    return Ok(json!({"role": "user",
                        "content": [{"type": "image", "source": image_source(url)}]}));
                }
                (Some("image_url"), Some(ImageMode::ImageUrl)) => {
                    let url = o.get("image_url").ok_or_else(invalid)?;
                    return Ok(json!({"role": "user",
                        "content": [{"type": "image_url", "image_url": url}]}));
                }
                (Some("text"), _) if !o.contains_key("role") => {
                    let text = o.get("text").and_then(Value::as_str).ok_or_else(invalid)?;
                    return Ok(json!({"role": "user", "content": text}));
                }
                _ => {}
            }
            let role = o.get("role").and_then(Value::as_str).ok_or_else(invalid)?;
            let content = o
                .get("content")
                .filter(|c| !c.is_null())
                .ok_or_else(invalid)?;
            Ok(json!({"role": role, "content": content}))
        }
        _ => Err(invalid()),
    }
}

fn image_source(url: &Value) -> Value {
    let url = match url {
        Value::Object(o) => o.get("url").cloned().unwrap_or(Value::Null),
        other => other.clone(),
    };
    let s = url.as_str().unwrap_or_default();
    if let Some(data) = s.strip_prefix("data:") {
        if let Some((media_type, b64)) = data.split_once(";base64,") {
            return json!({"type": "base64", "media_type": media_type, "data": b64});
        }
    }
    json!({"type": "url", "url": s})
}

/// The request a backend sends for a prompt: its spec's body template filled with the
/// effective configuration and the context. A bare string prompt goes to the spec's
/// `prompt_request` when it has one (Ollama's /api/generate).
pub fn build(
    spec: &Spec,
    cfg: &Config,
    prompt: &Value,
    ctx: &Context,
) -> Result<HttpRequest, Error> {
    let bare = prompt.is_string() && ctx.system.is_none();
    let req = match (&spec.prompt_request, bare) {
        (Some(p), true) => p,
        _ => spec
            .request
            .as_ref()
            .ok_or_else(|| Error::with("unsupported_backend", spec.name.clone()))?,
    };
    let mut vars = Map::new();
    vars.insert("model".into(), cfg.model.clone().into());
    if let Some(t) = ctx.max_tokens.or(cfg.max_tokens) {
        vars.insert("max_tokens".into(), t.into());
    }
    if let Some(t) = ctx.temperature.or(cfg.temperature) {
        vars.insert("temperature".into(), t.into());
    }
    if let Some(p) = ctx.top_p.filter(|p| *p > 0.0 && *p <= 1.0) {
        vars.insert("top_p".into(), p.into());
    }
    if let Some(k) = ctx.top_k {
        vars.insert("top_k".into(), k.into());
    }
    if let Some(tools) = ctx.tools.as_ref().filter(|t| t.is_array()) {
        vars.insert("tools".into(), tools.clone());
    }
    let stop = ctx.stop.as_ref().or(ctx.stop_sequences.as_ref());
    if let Some(stop) =
        stop.filter(|s| s.is_array() || (req.stop == StopMode::ListOrString && s.is_string()))
    {
        vars.insert("stop".into(), stop.clone());
    }
    if bare && spec.prompt_request.is_some() {
        vars.insert("prompt".into(), prompt.clone());
    } else {
        let m = messages(req, prompt, ctx)?;
        if let Some(s) = m.system {
            vars.insert("system".into(), s.into());
        }
        vars.insert("messages".into(), Value::Array(m.messages));
    }
    let body = fill(&req.body, &vars).unwrap_or(Value::Null);
    let mut headers: Vec<Header> = spec
        .headers
        .iter()
        .map(|(k, v)| Header {
            name: k.clone(),
            value: HeaderValue::Text(v.clone()),
        })
        .collect();
    headers.push(Header {
        name: "content-type".into(),
        value: HeaderValue::Text("application/json".into()),
    });
    if let Some(auth) = &spec.auth {
        headers.push(Header {
            name: auth.header.clone(),
            value: HeaderValue::Secret {
                env: auth.env.clone(),
                scheme: auth.scheme.clone(),
            },
        });
    }
    Ok(HttpRequest {
        method: req.method.clone(),
        url: join(&cfg.base_url, &req.path),
        headers,
        body: Some(body),
        timeout_ms: cfg.timeout_ms,
    })
}

/// The models listing request of a backend.
pub fn models_request(spec: &Spec, cfg: &Config) -> Option<HttpRequest> {
    get_request(spec, cfg, &spec.models_request.as_ref()?.path)
}

/// The request for one model's entry (the configured model).
pub fn model_info_request(spec: &Spec, cfg: &Config) -> Option<HttpRequest> {
    let path = spec.models_request.as_ref()?.info_path.as_ref()?;
    get_request(spec, cfg, &path.replace("{model}", &cfg.model))
}

fn get_request(spec: &Spec, cfg: &Config, path: &str) -> Option<HttpRequest> {
    let mut headers: Vec<Header> = spec
        .headers
        .iter()
        .map(|(k, v)| Header {
            name: k.clone(),
            value: HeaderValue::Text(v.clone()),
        })
        .collect();
    if let Some(auth) = &spec.auth {
        headers.push(Header {
            name: auth.header.clone(),
            value: HeaderValue::Secret {
                env: auth.env.clone(),
                scheme: auth.scheme.clone(),
            },
        });
    }
    Some(HttpRequest {
        method: "GET".into(),
        url: join(&cfg.base_url, path),
        headers,
        body: None,
        timeout_ms: cfg.timeout_ms,
    })
}

/// Fill a template: `"{name}"` becomes the value (absent: `null`), `"{name?}"` is left out
/// when absent. Returns `None` for an optional placeholder that is absent.
fn fill(template: &Value, vars: &Map<String, Value>) -> Option<Value> {
    match template {
        Value::String(s) if s.starts_with('{') && s.ends_with('}') && s.len() > 2 => {
            let inner = &s[1..s.len() - 1];
            match inner.strip_suffix('?') {
                Some(name) => vars.get(name).cloned(),
                None => Some(vars.get(inner).cloned().unwrap_or(Value::Null)),
            }
        }
        Value::Object(o) => Some(Value::Object(
            o.iter()
                .filter_map(|(k, v)| fill(v, vars).map(|v| (k.clone(), v)))
                .collect(),
        )),
        Value::Array(a) => Some(Value::Array(
            a.iter().filter_map(|v| fill(v, vars)).collect(),
        )),
        other => Some(other.clone()),
    }
}
