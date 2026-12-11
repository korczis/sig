//! A provider as data: its metadata (what the Elixir `provider_info/0` said) and, for a live
//! provider, how a query becomes requests and how a response becomes entities.

use crate::expr::Expr;
use indexmap::IndexMap;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::BTreeMap;

fn default_priority() -> i64 {
    5
}

fn default_reliability() -> f64 {
    0.5
}

/// One provider: `share/osint/providers/<id>.yaml`.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Provider {
    pub id: String,
    pub name: String,
    pub country: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub region: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub category: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    #[serde(default)]
    pub primary: bool,
    #[serde(default = "default_priority")]
    pub priority: i64,
    #[serde(default = "default_reliability")]
    pub reliability: f64,
    #[serde(default)]
    pub features: Vec<String>,
    /// Whether results come from a real data source. A provider without `search` is a stub:
    /// it answers no results and never invents a record.
    #[serde(default)]
    pub live: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub authentication: Option<String>,
    /// The generator's provenance and prose (the Elixir `@moduledoc`), kept for the reader.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub doc: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub search: Option<Search>,
    /// Every other metadata key (language, data_types, rate_limits, ...), verbatim.
    #[serde(flatten)]
    pub extra: BTreeMap<String, Value>,
}

fn default_max_results() -> u64 {
    10
}

fn default_timeout() -> u64 {
    15_000
}

/// How a live provider searches.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Search {
    /// Environment variables the host must supply; a missing one fails every search with
    /// its `missing` error before the query is even looked at (no request is made).
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub env: Vec<EnvVar>,
    #[serde(default = "default_max_results")]
    pub max_results: u64,
    /// The most results one request may ask for (`max_results` is clamped to it).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub max_results_cap: Option<u64>,
    #[serde(default = "default_timeout")]
    pub timeout_ms: u64,
    /// Headers of every request; values are templates (`{env.NAME}`).
    #[serde(default, skip_serializing_if = "IndexMap::is_empty")]
    pub headers: IndexMap<String, String>,
    /// How a non-2xx status (or a transport failure, status 0) is answered.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub errors: Vec<ErrorRule>,
    /// The first route whose `match` fits the trimmed query decides.
    pub routes: Vec<Route>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EnvVar {
    pub name: String,
    pub missing: String,
}

/// A query class and what it does: answer at once (`result`), fail (`error`), or request.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Route {
    pub id: String,
    /// A regex over the trimmed query; named groups become template variables. No pattern
    /// matches every query.
    #[serde(default, rename = "match", skip_serializing_if = "Option::is_none")]
    pub pattern: Option<String>,
    /// Match against the upper-cased query.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub upper: bool,
    /// `empty`: no result, no request.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub result: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub request: Option<Request>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub response: Option<Response>,
    /// Checked before the provider's own `errors`.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub errors: Vec<ErrorRule>,
}

fn default_method() -> String {
    "GET".into()
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Request {
    #[serde(default = "default_method")]
    pub method: String,
    /// A template; a placeholder is percent-encoded as a path or query component.
    pub url: String,
    /// Query parameters, form-encoded (`a=b+c`), in this order.
    #[serde(default, skip_serializing_if = "IndexMap::is_empty")]
    pub query: IndexMap<String, String>,
    /// A JSON body; a string that is exactly one placeholder keeps the value's type.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub body: Option<Value>,
    #[serde(default, skip_serializing_if = "IndexMap::is_empty")]
    pub headers: IndexMap<String, String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub basic_auth: Option<BasicAuth>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BasicAuth {
    pub username: String,
    #[serde(default)]
    pub password: String,
}

/// `status` absent: any status outside 2xx, transport failures (status 0) included.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ErrorRule {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub status: Option<u16>,
    /// A condition over the decoded body.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub when: Option<Expr>,
    /// `empty` (no result) or an error text.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub result: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Format {
    #[default]
    Json,
    Html,
    Xml,
}

impl Format {
    fn is_json(&self) -> bool {
        *self == Format::Json
    }
}

/// From a decoded body to entities: the records (`items`), which to keep (`filter`), which
/// come first (`first`), how many (`take`), and each entity's fields (a field may read
/// another as `@name`).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Response {
    #[serde(default, skip_serializing_if = "Format::is_json")]
    pub format: Format,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub items: Option<Expr>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub filter: Option<Expr>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub first: Option<Expr>,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub take: bool,
    pub fields: IndexMap<String, Expr>,
}
