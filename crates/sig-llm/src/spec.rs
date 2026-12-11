//! A backend as data (`share/llm/backends/<name>.yaml`, schema `sig.llm.backend/v1`): where
//! it lives, how it authenticates (the NAME of the environment variable holding the key,
//! never a key), how a request body is laid out, how a response and an error are read, its
//! models and prices. The four provider backends of the Elixir application are four files;
//! a new OpenAI-compatible server is a new file, not new code.
//!
//! port: Sig.LLM.Impl.AnthropicBackend, Sig.LLM.Impl.OpenAIBackend
//! port: Sig.LLM.Impl.OllamaBackend, Sig.LLM.Impl.LMStudioBackend

use crate::error::Error;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::BTreeMap;

/// The backends shipped in `share/llm/backends/`, embedded at build time.
pub const BUILTIN: &[(&str, &str)] = &[
    (
        "anthropic",
        include_str!("../../../share/llm/backends/anthropic.yaml"),
    ),
    (
        "openai",
        include_str!("../../../share/llm/backends/openai.yaml"),
    ),
    (
        "ollama",
        include_str!("../../../share/llm/backends/ollama.yaml"),
    ),
    (
        "lm_studio",
        include_str!("../../../share/llm/backends/lm_studio.yaml"),
    ),
    (
        "test",
        include_str!("../../../share/llm/backends/test.yaml"),
    ),
];

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    /// A provider reached over HTTP by the host.
    Http,
    /// Answered in-core ([`crate::testing`]), never over a network.
    Test,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Spec {
    #[serde(default)]
    pub schema: Option<String>,
    pub name: String,
    #[serde(default)]
    pub title: String,
    pub kind: Kind,
    #[serde(default)]
    pub base_url: String,
    #[serde(default = "default_timeout")]
    pub timeout_ms: u64,
    #[serde(default)]
    pub auth: Option<Auth>,
    #[serde(default)]
    pub headers: BTreeMap<String, String>,
    #[serde(default)]
    pub defaults: Defaults,
    #[serde(default)]
    pub limits: Limits,
    #[serde(default = "million")]
    pub price_unit: f64,
    #[serde(default)]
    pub models: Vec<ModelPrice>,
    /// What every model of the backend can do (a listed model adds `vision` when its
    /// entry says it reads images).
    #[serde(default)]
    pub capabilities: Vec<String>,
    #[serde(default)]
    pub local_cost: Vec<LocalCost>,
    #[serde(default)]
    pub request: Option<RequestSpec>,
    #[serde(default)]
    pub prompt_request: Option<RequestSpec>,
    #[serde(default)]
    pub response: Option<ResponseSpec>,
    #[serde(default)]
    pub errors: Option<ErrorSpec>,
    #[serde(default)]
    pub models_request: Option<ModelsRequest>,
    #[serde(default)]
    pub health: BTreeMap<String, HealthMap>,
    #[serde(default)]
    pub test: Option<TestSpec>,
}

fn default_timeout() -> u64 {
    30_000
}
fn million() -> f64 {
    1_000_000.0
}

/// How the key is sent. `env` is the name of the variable the host reads at run time.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Auth {
    pub header: String,
    #[serde(default)]
    pub scheme: String,
    pub env: String,
    #[serde(default)]
    pub prefix: String,
    #[serde(default)]
    pub min_length: usize,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct Defaults {
    #[serde(default)]
    pub model: Option<String>,
    #[serde(default)]
    pub max_tokens: Option<u64>,
    #[serde(default)]
    pub temperature: Option<f64>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct Limits {
    /// The largest `max_tokens` the provider accepts.
    #[serde(default)]
    pub max_tokens: Option<u64>,
    /// `[min, max]`, either end open (`null`).
    #[serde(default)]
    pub temperature: Option<[Option<f64>; 2]>,
}

/// A model's price per `price_unit` tokens (USD), with the long-prompt rate where one applies.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ModelPrice {
    pub id: String,
    pub input: f64,
    pub output: f64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub long_prompt: Option<LongPrompt>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub context_window: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub max_output: Option<u64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LongPrompt {
    pub above: u64,
    pub input: f64,
    pub output: f64,
}

/// Local compute cost: the first rule whose `contains` matches the model name (an empty
/// list matches every name).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LocalCost {
    #[serde(default)]
    pub contains: Vec<String>,
    pub per_token: f64,
    #[serde(default)]
    pub memory_gb: f64,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SystemMode {
    /// System messages are joined into the `{system}` value, apart from the conversation.
    Separate,
    /// System messages stay in the conversation.
    #[default]
    Inline,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ImageMode {
    /// `{type: image, image_url}` becomes an image block with a base64 or URL `source`.
    SourceBlock,
    /// `{type: image_url, image_url}` is passed as an `image_url` content part.
    ImageUrl,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StopMode {
    /// Only a list of stop sequences is sent.
    List,
    /// A list or a single string.
    #[default]
    ListOrString,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RequestSpec {
    #[serde(default = "post")]
    pub method: String,
    pub path: String,
    #[serde(default)]
    pub system: SystemMode,
    /// The roles a message may carry; empty: any.
    #[serde(default)]
    pub roles: Vec<String>,
    /// The error code for a role outside `roles` (`invalid_role`, or `invalid_message`).
    #[serde(default = "invalid_role")]
    pub role_error: String,
    #[serde(default)]
    pub images: Option<ImageMode>,
    #[serde(default)]
    pub stop: StopMode,
    pub body: Value,
}

fn post() -> String {
    "POST".into()
}
fn invalid_role() -> String {
    "invalid_role".into()
}

/// Where a successful answer's parts are.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct ResponseSpec {
    /// A path that must exist in a successful body, else `unexpected_response_format`.
    #[serde(default)]
    pub require: Option<String>,
    /// Text paths, tried in order; the strings the first one reaches are joined by `\n`.
    #[serde(default)]
    pub text: Vec<String>,
    #[serde(default)]
    pub input_tokens: Option<String>,
    #[serde(default)]
    pub output_tokens: Option<String>,
    /// When absent, tokens used are input plus output.
    #[serde(default)]
    pub total_tokens: Option<String>,
    #[serde(default)]
    pub finish: Option<String>,
    #[serde(default)]
    pub finish_map: BTreeMap<String, String>,
    #[serde(default)]
    pub provider: BTreeMap<String, String>,
}

/// How an error answer is read: rules in order, the first that matches names the reason.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct ErrorSpec {
    /// A body without this path is `api_error` with the status and the body.
    #[serde(default)]
    pub require: Option<String>,
    #[serde(default)]
    pub message: Option<String>,
    #[serde(default)]
    pub rules: Vec<ErrorRule>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ErrorRule {
    /// Statuses the rule applies to; empty: any.
    #[serde(default)]
    pub status: Vec<u16>,
    /// Paths that must hold these strings.
    #[serde(default, rename = "match")]
    pub matches: BTreeMap<String, String>,
    #[serde(default)]
    pub message_contains: Option<String>,
    pub reason: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ModelsRequest {
    pub path: String,
    pub list: String,
    /// One model's entry: `{model}` is replaced by the model id.
    #[serde(default)]
    pub info_path: Option<String>,
    #[serde(default = "id_field")]
    pub id: String,
}

fn id_field() -> String {
    "id".into()
}

/// A health answer for an error reason: `error: <reason>` or `degraded: <issue>`.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct HealthMap {
    #[serde(default)]
    pub error: Option<String>,
    #[serde(default)]
    pub degraded: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TestSpec {
    pub default_response: String,
    #[serde(default = "ok")]
    pub health: String,
    #[serde(default)]
    pub responses: BTreeMap<String, Value>,
    #[serde(default)]
    pub models: Vec<Value>,
}

fn ok() -> String {
    "ok".into()
}

impl Spec {
    /// Parse one backend file.
    pub fn from_yaml(text: &str) -> Result<Spec, String> {
        let spec: Spec = serde_yaml::from_str(text).map_err(|e| e.to_string())?;
        spec.check()?;
        Ok(spec)
    }

    /// The shape rules serde cannot express.
    fn check(&self) -> Result<(), String> {
        let at = &self.name;
        match self.kind {
            Kind::Http => {
                if self.request.is_none() || self.response.is_none() {
                    return Err(format!("{at}: an http backend needs request and response"));
                }
                if !self.base_url.starts_with("http://") && !self.base_url.starts_with("https://") {
                    return Err(format!(
                        "{at}: base_url must start with http:// or https://"
                    ));
                }
            }
            Kind::Test => {
                if self.test.is_none() {
                    return Err(format!("{at}: a test backend needs `test`"));
                }
            }
        }
        Ok(())
    }

    /// The price of a model, when the table has it.
    pub fn price(&self, model: &str) -> Option<&ModelPrice> {
        self.models.iter().find(|m| m.id == model)
    }

    /// Validate a key the host read from `auth.env`: present, of the provider's form. The
    /// key itself is never part of the answer.
    pub fn validate_key(&self, key: Option<&str>) -> Result<(), Error> {
        let Some(auth) = &self.auth else {
            return Ok(());
        };
        let Some(key) = key.filter(|k| !k.is_empty()) else {
            return Err(Error::with(
                "missing_api_key",
                format!("set {} in the environment", auth.env),
            ));
        };
        if !key.starts_with(&auth.prefix) || key.chars().count() < auth.min_length {
            return Err(Error::with(
                "invalid_api_key_format",
                format!(
                    "API key should start with '{}' and be longer than {} characters",
                    auth.prefix,
                    auth.min_length.saturating_sub(1)
                ),
            ));
        }
        Ok(())
    }

    /// What a listing shows: everything but the templates.
    pub fn summary(&self) -> Value {
        serde_json::json!({
            "name": self.name,
            "title": self.title,
            "kind": self.kind,
            "base_url": self.base_url,
            "key_env": self.auth.as_ref().map(|a| a.env.clone()),
            "default_model": self.defaults.model,
            "timeout_ms": self.timeout_ms,
            "models": self.models.iter().map(|m| m.id.clone()).collect::<Vec<_>>(),
        })
    }
}

/// Every built-in backend, by name.
pub fn builtin() -> BTreeMap<String, Spec> {
    BUILTIN
        .iter()
        .map(|(name, text)| {
            let spec = Spec::from_yaml(text).unwrap_or_else(|e| panic!("share/llm/{name}: {e}"));
            (spec.name.clone(), spec)
        })
        .collect()
}

/// One built-in backend.
pub fn builtin_spec(name: &str) -> Result<Spec, Error> {
    builtin()
        .remove(name)
        .ok_or_else(|| Error::with("unknown_backend", name))
}
