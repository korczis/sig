//! The private configuration: `$SIG_HOME/config.yaml` (default `~/.local/share/sig`). The
//! repository carries only `share/config.example.yaml`, with placeholder values.

use serde::Deserialize;
use sig_core::policy::Domains;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Deserialize)]
pub struct Config {
    pub identity: Identity,
    pub domains: Domains,
    /// Intent kind -> the domains the owner lets it read. No entry, no run.
    pub grants: BTreeMap<String, Vec<String>>,
    pub outputs: BTreeMap<String, Output>,
    pub sources: Vec<SourceSpec>,
    pub capabilities: Capabilities,
    /// Intent kind -> template file under the SIG home.
    pub templates: BTreeMap<String, String>,
    /// Where intents live; the repository's `share/` when absent.
    #[serde(default)]
    pub share: Option<String>,
    /// The knowledge base (`sig know`): which roots to read and each repository's domain.
    #[serde(default)]
    pub knowledge: Knowledge,
    /// The owner's authority (ADR 0009): the Persona, the Capabilities, the Delegations, the
    /// revocation list and the counterpart rules, judged by `sig check`.
    #[serde(default)]
    pub authority: sig_core::authority::Authority,
}

#[derive(Debug, Clone, Default, Deserialize)]
pub struct Knowledge {
    /// Directories whose repositories' `.ai/repo` layers are read; `~/dev` when empty.
    #[serde(default)]
    pub roots: Vec<String>,
    /// Ordered: the first rule whose glob matches a repository's path under its root names
    /// its domain; a repository no rule matches is `personal`.
    #[serde(default)]
    pub domains: Vec<DomainRule>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct DomainRule {
    /// Shell-style, over the whole relative path; `*` crosses `/`.
    pub glob: String,
    pub domain: String,
}

#[derive(Debug, Clone, Deserialize, serde::Serialize)]
pub struct Identity {
    pub name: String,
    pub handle: String,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Output {
    pub domain: String,
    pub channel_id: String,
}

#[derive(Debug, Clone, Deserialize)]
pub struct SourceSpec {
    pub id: String,
    pub domain: String,
    pub fact: String,
    /// `asserted` (the owner states `value`) or `command` (argv, matched by `pattern`).
    pub kind: String,
    #[serde(default)]
    pub value: Option<String>,
    #[serde(default)]
    pub command: Vec<String>,
    #[serde(default)]
    pub pattern: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Capabilities {
    pub majordomus: Majordomus,
    pub algoglyph: AlgoGlyph,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Majordomus {
    #[serde(default = "default_majordomus")]
    pub command: String,
}

fn default_majordomus() -> String {
    "majordomus".into()
}

#[derive(Debug, Clone, Deserialize)]
pub struct AlgoGlyph {
    pub command: String,
    #[serde(default)]
    pub args: Vec<String>,
    /// The install manifest (`algoglyph.install/v1`) whose file digests are checked before the
    /// server is started.
    #[serde(default)]
    pub manifest: Option<String>,
}

pub fn home() -> PathBuf {
    match std::env::var("SIG_HOME") {
        Ok(h) if !h.is_empty() => PathBuf::from(h),
        _ => expand("~/.local/share/sig"),
    }
}

pub fn expand(p: &str) -> PathBuf {
    match (p.strip_prefix("~/"), std::env::var("HOME")) {
        (Some(rest), Ok(h)) => Path::new(&h).join(rest),
        _ => PathBuf::from(p),
    }
}

pub fn load(home: &Path) -> Result<Config, String> {
    let path = home.join("config.yaml");
    let text = std::fs::read_to_string(&path)
        .map_err(|e| format!("config_missing: {} ({e}); run `sig setup`", path.display()))?;
    serde_yaml::from_str(&text).map_err(|e| format!("config_invalid: {}: {e}", path.display()))
}

impl Config {
    pub fn share_dir(&self) -> PathBuf {
        match &self.share {
            Some(s) => expand(s),
            None => match std::env::var("SIG_SHARE") {
                Ok(s) if !s.is_empty() => PathBuf::from(s),
                _ => PathBuf::from(concat!(env!("CARGO_MANIFEST_DIR"), "/../../share")),
            },
        }
    }
}
