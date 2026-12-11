//! A provider as data: its metadata (what the Elixir `provider_info/0` said) and, for a live
//! provider, how a query becomes requests and how a response becomes entities.
//!
//! It replaces the provider contract (`Sig.OSINT.Behaviour`, `Sig.OSINT.Provider`) and the
//! provider catalogue (`Sig.OSINT.Providers`: list, live, by country, feature, priority).
//! port: Sig.OSINT.Behaviour, Sig.OSINT.Provider, Sig.OSINT.Providers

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
    /// One entity by its id (`get_entity/2`): the first entity the operation yields.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub entity: Option<Search>,
    /// The entity's relationships (`get_relationships/2`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub relationships: Option<Search>,
    /// The entity's documents (`get_documents/2`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub documents: Option<Search>,
    /// Every other metadata key (language, data_types, rate_limits, ...), verbatim.
    #[serde(flatten)]
    pub extra: BTreeMap<String, Value>,
}

/// The operations a provider may define. One it does not define answers as a stub does:
/// no results, and `not_found` for an entity.
pub const OPERATIONS: [&str; 4] = ["search", "entity", "relationships", "documents"];

impl Provider {
    /// The definition of operation `op`, if the provider has one.
    pub fn operation(&self, op: &str) -> Result<Option<&Search>, String> {
        Ok(match op {
            "search" => self.search.as_ref(),
            "entity" => self.entity.as_ref(),
            "relationships" => self.relationships.as_ref(),
            "documents" => self.documents.as_ref(),
            other => return Err(format!("unknown operation: {other}")),
        })
    }

    /// The data types the provider serves (`entity`, `document`, `relationship`): its
    /// `data_types`, all three when it declares none (`Sig.OSINT.Providers`' default).
    pub fn data_types(&self) -> Vec<String> {
        match self.extra.get("data_types").and_then(Value::as_array) {
            Some(list) => list
                .iter()
                .filter_map(|v| v.as_str().map(str::to_string))
                .collect(),
            None => ["entity", "document", "relationship"]
                .map(String::from)
                .to_vec(),
        }
    }

    /// Whether a search of `search_type` (`all` or a data type) asks this provider.
    pub fn supports(&self, search_type: &str) -> bool {
        search_type == "all" || self.data_types().iter().any(|t| t == search_type)
    }

    /// The environment variables any operation reads (secrets are read by the host).
    pub fn env_names(&self) -> Vec<String> {
        let mut names: Vec<String> = OPERATIONS
            .iter()
            .filter_map(|op| self.operation(op).ok().flatten())
            .flat_map(|s| s.env.iter().map(|e| e.name.clone()))
            .collect();
        names.sort();
        names.dedup();
        names
    }
}

fn default_max_results() -> u64 {
    10
}

fn default_timeout() -> u64 {
    15_000
}

fn default_retry_delay() -> u64 {
    1_000
}

fn is_zero(n: &u32) -> bool {
    *n == 0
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
    /// How many times the host retries a transient failure (status 0, 408, 429, 5xx); 0, one
    /// attempt, unless the provider says otherwise (see [`crate::http`]).
    #[serde(default, skip_serializing_if = "is_zero")]
    pub retries: u32,
    /// The delay between those attempts.
    #[serde(default = "default_retry_delay")]
    pub retry_delay_ms: u64,
    /// Headers of every request; values are templates (`{env.NAME}`).
    #[serde(default, skip_serializing_if = "IndexMap::is_empty")]
    pub headers: IndexMap<String, String>,
    /// How a non-2xx status (or a transport failure, status 0) is answered.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub errors: Vec<ErrorRule>,
    /// The first route whose `match` fits the trimmed query decides.
    pub routes: Vec<Route>,
}

/// An environment variable: with `missing`, required (its absence is that error); without,
/// optional (a template reads it as `$env.NAME`, null when unset).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EnvVar {
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub missing: Option<String>,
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
    /// Values computed from the query before anything else (`$capture.<name>`).
    #[serde(default, rename = "let", skip_serializing_if = "IndexMap::is_empty")]
    pub bindings: IndexMap<String, Expr>,
    /// `empty`: no result, no request.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub result: Option<String>,
    /// A template (`$query` is the query): the search fails without a request.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    /// Without a request, a `response` builds one entity from the query alone.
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
    /// `empty` (no result); else `error`, a template (`$status`, `$query`).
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
/// come first (`first`), how many (`take`), each entity's fields (a field may read another
/// as `@name`), and which entities to keep (`where`, over the entity).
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
    #[serde(default, rename = "where", skip_serializing_if = "Option::is_none")]
    pub keep: Option<Expr>,
}
