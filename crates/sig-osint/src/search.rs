//! A search without I/O, in two halves the host joins with one HTTP exchange:
//! [`plan`] turns a provider and a query into a request (or an answer that needs none), and
//! [`parse`] turns the response into normalised entities.

use crate::expr::{self, Scope};
use crate::markup;
use crate::model::{ErrorRule, Format, Provider, Route};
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

/// The route a query takes and the scope its templates and mapping see.
fn route<'a>(
    provider: &'a Provider,
    query: &str,
    opts: &Options,
) -> Result<(&'a Route, Scope), Box<Plan>> {
    let search = provider
        .search
        .as_ref()
        .ok_or(Box::new(Plan::Done { results: vec![] }))?;
    for var in &search.env {
        if opts.env.get(&var.name).is_none_or(|v| v.is_empty()) {
            return Err(Box::new(Plan::Error {
                error: var.missing.clone(),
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
        captures: BTreeMap::new(),
        env: opts.env.clone(),
        body: Value::Null,
    };
    for r in &search.routes {
        let subject = if r.upper {
            query.to_uppercase()
        } else {
            query.to_string()
        };
        let Some(pattern) = &r.pattern else {
            return Ok((r, scope));
        };
        let re = Regex::new(pattern).map_err(|e| {
            Box::new(Plan::Error {
                error: format!("{}: route {}: {e}", provider.id, r.id),
            })
        })?;
        if let Some(caps) = re.captures(&subject) {
            for name in re.capture_names().flatten() {
                if let Some(m) = caps.name(name) {
                    scope
                        .captures
                        .insert(name.to_string(), m.as_str().to_string());
                }
            }
            return Ok((r, scope));
        }
    }
    Err(Box::new(Plan::Done { results: vec![] }))
}

fn fill(value: &Value, scope: &Scope) -> Result<Value, String> {
    Ok(match value {
        Value::String(s) => match expr::template_value(s, scope)? {
            Some(v) => v,
            None => json!(expr::render_template(s, scope, &|x| x.to_string())?),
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

/// The first step of a search of `provider` for `query`.
pub fn plan(provider: &Provider, query: &str, opts: &Options) -> Plan {
    let (r, scope) = match route(provider, query, opts) {
        Ok(x) => x,
        Err(done) => return *done,
    };
    if let Some(e) = &r.error {
        return Plan::Error { error: e.clone() };
    }
    let Some(req) = &r.request else {
        return Plan::Done { results: vec![] };
    };
    let search = provider.search.as_ref().unwrap();
    let build = || -> Result<HttpRequest, String> {
        let mut url = expr::render_template(&req.url, &scope, &encode_component)?;
        let mut sep = if url.contains('?') { '&' } else { '?' };
        for (k, v) in &req.query {
            let v = expr::render_template(v, &scope, &|x| x.to_string())?;
            url.push(sep);
            url.push_str(&format!("{}={}", encode_form(k), encode_form(&v)));
            sep = '&';
        }
        let mut headers = vec![];
        for (k, v) in search.headers.iter().chain(req.headers.iter()) {
            headers.push((
                k.clone(),
                expr::render_template(v, &scope, &|x| x.to_string())?,
            ));
        }
        if let Some(auth) = &req.basic_auth {
            let user = expr::render_template(&auth.username, &scope, &|x| x.to_string())?;
            let pass = expr::render_template(&auth.password, &scope, &|x| x.to_string())?;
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
        })
    };
    match build() {
        Ok(h) => Plan::Request(h),
        Err(error) => Plan::Error { error },
    }
}

fn decode_body(format: Format, body: &str) -> Value {
    match format {
        Format::Json => serde_json::from_str(body).unwrap_or(Value::String(body.to_string())),
        Format::Html => markup::parse(body, true),
        Format::Xml => markup::parse(body, false),
    }
}

fn rule_outcome(
    rules: &[ErrorRule],
    status: u16,
    body: &Value,
    scope: &Scope,
) -> Option<Result<Vec<Value>, String>> {
    let rule = rules.iter().find(|r| {
        r.status.is_none_or(|s| s == status)
            && r.when
                .as_ref()
                .is_none_or(|w| w.test(body, &Map::new(), scope))
    })?;
    Some(match (&r_result(rule), &rule.error) {
        (Some(_), _) => Ok(vec![]),
        (None, Some(e)) => Err(e.clone()),
        (None, None) => Err(format!("http_status {status}")),
    })
}

fn r_result(rule: &ErrorRule) -> Option<&str> {
    rule.result.as_deref().filter(|r| *r == "empty")
}

/// The entities of the response (`status`, `body`) to the request [`plan`] made for the same
/// provider, query and options. Status 0 is a transport failure, `body` its message.
pub fn parse(
    provider: &Provider,
    query: &str,
    opts: &Options,
    status: u16,
    body: &str,
) -> Result<Vec<Value>, String> {
    let (r, mut scope) = match route(provider, query, opts) {
        Ok(x) => x,
        Err(early) => {
            return match *early {
                Plan::Done { results } => Ok(results),
                Plan::Error { error } => Err(error),
                Plan::Request(_) => unreachable!("routing never requests"),
            }
        }
    };
    let search = provider.search.as_ref().unwrap();
    let format = r.response.as_ref().map(|x| x.format).unwrap_or_default();
    if !(200..300).contains(&status) {
        let decoded = serde_json::from_str(body).unwrap_or(Value::String(body.to_string()));
        return rule_outcome(&r.errors, status, &decoded, &scope)
            .or_else(|| rule_outcome(&search.errors, status, &decoded, &scope))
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
    let decoded = decode_body(format, body);
    if format == Format::Json && decoded.is_string() {
        return Err("unexpected_body: not JSON".into());
    }
    scope.body = decoded.clone();
    let items = match &resp.items {
        Some(e) => e.eval(&decoded, &Map::new(), &scope),
        None => decoded,
    };
    let mut records = match items {
        Value::Array(a) => a,
        Value::Null => vec![],
        one => vec![one],
    };
    if let Some(f) = &resp.filter {
        records.retain(|x| f.test(x, &Map::new(), &scope));
    }
    if let Some(first) = &resp.first {
        // stable: the records the condition holds for come first, each group in order
        records.sort_by_key(|x| !first.test(x, &Map::new(), &scope));
    }
    if resp.take {
        records.truncate(scope.max_results as usize);
    }
    Ok(records
        .iter()
        .map(|x| Value::Object(expr::entity(&resp.fields, x, &scope)))
        .collect())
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
