//! A search without I/O, in two halves the host joins with one HTTP exchange:
//! [`plan`] turns a provider and a query into a request (or an answer that needs none), and
//! [`parse`] turns the response into normalised entities.
//!
//! With the provider files it replaces every provider module: the nine live ones, ČNB, the
//! query helpers and the generated stubs (`share/osint/providers/<id>.yaml`).
//! port: Sig.OSINT.Providers.**

use crate::expr::{self, Scope};
use crate::markup;
use crate::model::{ErrorRule, Format, Provider, Response, Route, Search};
use regex::Regex;
use serde::Serialize;
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;

/// What the host does next.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(tag = "step", rename_all = "snake_case")]
pub enum Plan {
    /// Make this request, then call [`parse`] with the same provider, query and options.
    Request(HttpRequest),
    /// The answer, without a request.
    Done { results: Vec<Value> },
    /// The search fails, without a request.
    Error { error: String },
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct HttpRequest {
    pub route: String,
    pub method: String,
    pub url: String,
    pub headers: Vec<(String, String)>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub body: Option<String>,
    pub timeout_ms: u64,
    /// The operation's retry policy, when it retries at all.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub retry: Option<crate::http::RetryPolicy>,
}

/// The caller's options: `max_results` (the provider's default when absent) and the values
/// of the environment variables the provider declares.
#[derive(Debug, Clone, Default)]
pub struct Options {
    pub max_results: Option<u64>,
    pub env: BTreeMap<String, String>,
}

/// Percent-encode everything but RFC 3986 unreserved characters.
pub fn encode_component(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || b"-._~".contains(&b) {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

/// `application/x-www-form-urlencoded`: a space is `+`.
pub fn encode_form(s: &str) -> String {
    encode_component(s).replace("%20", "+")
}

fn base64(bytes: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    for chunk in bytes.chunks(3) {
        let n = chunk
            .iter()
            .enumerate()
            .fold(0u32, |a, (i, &b)| a | (b as u32) << (16 - 8 * i));
        for i in 0..4 {
            if i <= chunk.len() {
                out.push(T[(n >> (18 - 6 * i) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

/// What an operation answers when the provider does not define it, as a stub does.
fn undefined(op: &str) -> Plan {
    if op == "entity" {
        Plan::Error {
            error: "not_found".into(),
        }
    } else {
        Plan::Done { results: vec![] }
    }
}

fn identity(s: &str) -> String {
    s.to_string()
}

/// The operation's definition, the route a query takes and the scope its templates and
/// mapping see; or the answer when no request is needed.
fn route<'a>(
    provider: &'a Provider,
    op: &str,
    query: &str,
    opts: &Options,
) -> Result<(&'a Search, &'a Route, Scope), Box<Plan>> {
    let search = match provider.operation(op) {
        Ok(Some(s)) => s,
        Ok(None) => return Err(Box::new(undefined(op))),
        Err(error) => return Err(Box::new(Plan::Error { error })),
    };
    for var in &search.env {
        let missing = opts.env.get(&var.name).is_none_or(|v| v.is_empty());
        if let (true, Some(error)) = (missing, &var.missing) {
            return Err(Box::new(Plan::Error {
                error: error.clone(),
            }));
        }
    }
    let query = query.trim();
    if query.is_empty() {
        return Err(Box::new(Plan::Error {
            error: "Empty query".into(),
        }));
    }
    let mut max = opts.max_results.unwrap_or(search.max_results);
    if let Some(cap) = search.max_results_cap {
        max = max.min(cap);
    }
    let mut scope = Scope {
        query: query.to_string(),
        max_results: max,
        provider: provider.id.clone(),
        env: opts
            .env
            .iter()
            .filter(|(k, v)| !v.is_empty() && search.env.iter().any(|e| &e.name == *k))
            .map(|(k, v)| (k.clone(), v.clone()))
            .collect(),
        ..Scope::default()
    };
    let fail = |error: String| Box::new(Plan::Error { error });
    for r in &search.routes {
        let subject = if r.upper {
            query.to_uppercase()
        } else {
            query.to_string()
        };
        if let Some(pattern) = &r.pattern {
            let re = Regex::new(pattern)
                .map_err(|e| fail(format!("{}: route {}: {e}", provider.id, r.id)))?;
            let Some(caps) = re.captures(&subject) else {
                continue;
            };
            for name in re.capture_names().flatten() {
                if let Some(m) = caps.name(name) {
                    scope
                        .captures
                        .insert(name.to_string(), m.as_str().to_string());
                }
            }
        }
        for (name, e) in &r.bindings {
            let v = e.eval(&Value::Null, &Map::new(), &scope);
            scope.captures.insert(name.clone(), expr::text_of(&v));
        }
        return Ok((search, r, scope));
    }
    Err(Box::new(undefined(op)))
}

fn fill(value: &Value, scope: &Scope) -> Result<Value, String> {
    Ok(match value {
        Value::String(s) => match expr::template_value(s, scope)? {
            Some(v) => v,
            None => json!(expr::render_template(s, scope, &identity)?),
        },
        Value::Array(a) => {
            Value::Array(a.iter().map(|v| fill(v, scope)).collect::<Result<_, _>>()?)
        }
        Value::Object(m) => Value::Object(
            m.iter()
                .map(|(k, v)| Ok((k.clone(), fill(v, scope)?)))
                .collect::<Result<_, String>>()?,
        ),
        other => other.clone(),
    })
}

/// The first step of operation `op` (`search`, `entity`, `relationships`, `documents`) of
/// `provider` for `query` (an entity id for the last three).
pub fn plan(provider: &Provider, op: &str, query: &str, opts: &Options) -> Plan {
    let (search, r, scope) = match route(provider, op, query, opts) {
        Ok(x) => x,
        Err(done) => return *done,
    };
    if let Some(e) = &r.error {
        return Plan::Error {
            error: expr::render_template(e, &scope, &identity).unwrap_or_else(|x| x),
        };
    }
    let Some(req) = &r.request else {
        return match &r.response {
            Some(resp) => Plan::Done {
                results: entities(resp, vec![Value::Null], &scope),
            },
            None => Plan::Done { results: vec![] },
        };
    };
    let build = || -> Result<HttpRequest, String> {
        let mut url = expr::render_template(&req.url, &scope, &encode_component)?;
        let mut sep = if url.contains('?') { '&' } else { '?' };
        for (k, v) in &req.query {
            let v = expr::render_template(v, &scope, &identity)?;
            url.push(sep);
            url.push_str(&format!("{}={}", encode_form(k), encode_form(&v)));
            sep = '&';
        }
        let mut headers = vec![];
        for (k, v) in search.headers.iter().chain(req.headers.iter()) {
            headers.push((k.clone(), expr::render_template(v, &scope, &identity)?));
        }
        if let Some(auth) = &req.basic_auth {
            let user = expr::render_template(&auth.username, &scope, &identity)?;
            let pass = expr::render_template(&auth.password, &scope, &identity)?;
            headers.push((
                "Authorization".into(),
                format!("Basic {}", base64(format!("{user}:{pass}").as_bytes())),
            ));
        }
        let body = match &req.body {
            Some(b) => Some(fill(b, &scope)?.to_string()),
            None => None,
        };
        Ok(HttpRequest {
            route: r.id.clone(),
            method: req.method.to_uppercase(),
            url,
            headers,
            body,
            timeout_ms: search.timeout_ms,
            retry: (search.retries > 0).then_some(crate::http::RetryPolicy {
                retries: search.retries,
                delay_ms: search.retry_delay_ms,
            }),
        })
    };
    match build() {
        Ok(h) => Plan::Request(h),
        Err(error) => Plan::Error { error },
    }
}

fn decode_body(format: Format, body: &str) -> Result<Value, String> {
    match format {
        Format::Json => serde_json::from_str(body).map_err(|_| "unexpected_body: not JSON".into()),
        Format::Html => Ok(markup::parse(body, true)),
        Format::Xml if body.trim_start().starts_with('<') => Ok(markup::parse(body, false)),
        Format::Xml => Err("parse: not XML".into()),
    }
}

fn rule_outcome(
    rules: &[ErrorRule],
    body: &Value,
    scope: &Scope,
) -> Option<Result<Vec<Value>, String>> {
    let rule = rules.iter().find(|r| {
        r.status.is_none_or(|s| s == scope.status)
            && r.when
                .as_ref()
                .is_none_or(|w| w.test(body, &Map::new(), scope))
    })?;
    Some(match (rule.result.as_deref(), &rule.error) {
        (Some("empty"), _) => Ok(vec![]),
        (_, Some(e)) => Err(expr::render_template(e, scope, &identity).unwrap_or_else(|x| x)),
        _ => Err(format!("http_status {}", scope.status)),
    })
}

fn entities(resp: &Response, mut records: Vec<Value>, scope: &Scope) -> Vec<Value> {
    if let Some(f) = &resp.filter {
        records.retain(|x| f.test(x, &Map::new(), scope));
    }
    if let Some(first) = &resp.first {
        // stable: the records the condition holds for come first, each group in order
        records.sort_by_key(|x| !first.test(x, &Map::new(), scope));
    }
    if resp.take {
        records.truncate(scope.max_results as usize);
    }
    records
        .iter()
        .map(|x| Value::Object(expr::entity(&resp.fields, x, scope)))
        .filter(|e| {
            resp.keep
                .as_ref()
                .is_none_or(|k| k.test(e, &Map::new(), scope))
        })
        .collect()
}

/// The entities of the response (`status`, `body`) to the request [`plan`] made for the same
/// provider, operation, query and options. Status 0 is a transport failure, `body` its
/// message.
pub fn parse(
    provider: &Provider,
    op: &str,
    query: &str,
    opts: &Options,
    status: u16,
    body: &str,
) -> Result<Vec<Value>, String> {
    let (search, r, mut scope) = match route(provider, op, query, opts) {
        Ok(x) => x,
        Err(early) => {
            return match *early {
                Plan::Done { results } => Ok(results),
                Plan::Error { error } => Err(error),
                Plan::Request(_) => unreachable!("routing never requests"),
            }
        }
    };
    scope.status = status;
    if !(200..300).contains(&status) {
        let decoded = serde_json::from_str(body).unwrap_or(Value::String(body.to_string()));
        return rule_outcome(&r.errors, &decoded, &scope)
            .or_else(|| rule_outcome(&search.errors, &decoded, &scope))
            .unwrap_or_else(|| {
                Err(if status == 0 {
                    format!("transport: {body}")
                } else {
                    format!("http_status {status}")
                })
            });
    }
    let Some(resp) = &r.response else {
        return Ok(vec![]);
    };
    let decoded = decode_body(resp.format, body)?;
    scope.body = decoded.clone();
    let items = match &resp.items {
        Some(e) => e.eval(&decoded, &Map::new(), &scope),
        None => decoded,
    };
    let records = match items {
        Value::Array(a) => a,
        Value::Null => vec![],
        one => vec![one],
    };
    Ok(entities(resp, records, &scope))
}

/// An `entity` operation's answer: its first entity, else `not_found`.
pub fn single(results: Vec<Value>) -> Result<Value, String> {
    results.into_iter().next().ok_or_else(|| "not_found".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encodings() {
        assert_eq!(encode_component("Škoda a/s"), "%C5%A0koda%20a%2Fs");
        assert_eq!(encode_form("a b&c"), "a+b%26c");
        assert_eq!(base64(b"key:"), "a2V5Og==");
        assert_eq!(base64(b"ab"), "YWI=");
        assert_eq!(base64(b"abc"), "YWJj");
    }
}
