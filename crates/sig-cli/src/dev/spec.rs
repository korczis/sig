//! The federation spec: `share/dev/federation.yaml`, overlaid by the private
//! `$SIG_HOME/dev/federation.yaml`. Lists are appended (the overlay comes first, so its tenant
//! rules win); scalars are overridden.

use serde::{Deserialize, Serialize};
use serde_yaml::Value as Yaml;
use sig_core::dev::Detector;
use std::collections::BTreeMap;
use std::path::Path;

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct Spec {
    pub version: u32,
    pub walk: Walk,
    pub files: Vec<FileRule>,
    pub secret_names: Vec<String>,
    #[serde(default)]
    pub secret_exempt: Vec<String>,
    #[serde(default)]
    pub must_ignore: Vec<String>,
    pub secret_vars: Vec<String>,
    pub providers: Vec<Provider>,
    #[serde(default)]
    pub integrations: Vec<Integration>,
    #[serde(default)]
    pub commands: Vec<String>,
    #[serde(default)]
    pub tenants: Vec<TenantRule>,
    #[serde(default)]
    pub requires: BTreeMap<String, Vec<String>>,
    /// Directories a version manager installs `<tool>/<version>` under (`~/`, `$VAR` expanded).
    #[serde(default)]
    pub toolchain_installs: Vec<String>,
    /// The command a `system` pin resolves to on PATH, when it differs from the tool name.
    #[serde(default)]
    pub toolchain_commands: BTreeMap<String, String>,
    /// Credential grants: only ever in the private overlay.
    #[serde(default)]
    pub grants: Vec<Grant>,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct Walk {
    /// Depth below a repository root.
    pub max_depth: usize,
    /// Depth below a linked worktree's root (it mirrors its primary checkout).
    pub worktree_depth: usize,
    /// Depth below the walk root or a repository, outside any repository, to find repositories.
    pub search_depth: usize,
    pub max_entries: usize,
    pub skip_dirs: Vec<String>,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct FileRule {
    #[serde(default)]
    pub name: Option<String>,
    #[serde(default)]
    pub path: Option<String>,
    pub family: String,
    pub read: String,
    #[serde(default)]
    pub tool: Option<String>,
    #[serde(default)]
    pub build: Option<String>,
    #[serde(default)]
    pub secret: bool,
    /// The tool that reads this file resolves a partial version (`3.12`, `18`) to the newest
    /// installed release under it; otherwise a pin names one exact install.
    #[serde(default)]
    pub fuzzy: bool,
    #[serde(default)]
    pub marks: Option<String>,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct Provider {
    pub id: String,
    pub class: String,
    pub command: String,
    pub detect: String,
    #[serde(default)]
    pub probe: Vec<String>,
    /// Run once per referenced item (`{reference}`): present or not, never its value.
    #[serde(default)]
    pub probe_reference: Vec<String>,
    /// Exit statuses of `probe` that mean reachable.
    #[serde(default = "ok_exit_default")]
    pub ok_exit: Vec<i32>,
    #[serde(default)]
    pub resolve: Vec<String>,
}

fn ok_exit_default() -> Vec<i32> {
    vec![0]
}

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct Integration {
    pub id: String,
    pub pattern: String,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct TenantRule {
    pub glob: String,
    pub tenant: String,
}

/// A grant: one variable of one repository, resolved from one provider reference, only at
/// execution time and only into that repository's child process.
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq)]
pub struct Grant {
    pub repo: String,
    pub tenant: String,
    pub env: String,
    pub provider: String,
    pub reference: String,
    /// `YYYY-MM-DD`; a grant past it is refused.
    #[serde(default)]
    pub expires: Option<String>,
}

impl Spec {
    pub fn detectors(&self) -> Vec<Detector> {
        self.providers
            .iter()
            .map(|p| Detector {
                provider: p.id.clone(),
                pattern: p.detect.clone(),
                class: p.class.clone(),
            })
            .collect()
    }

    pub fn provider(&self, id: &str) -> Option<&Provider> {
        self.providers.iter().find(|p| p.id == id)
    }

    /// The tenant of a repository (its path relative to the root), first rule wins.
    pub fn tenant_of(&self, repo: &str) -> String {
        self.tenants
            .iter()
            .find(|t| glob(&t.glob, repo))
            .map(|t| t.tenant.clone())
            .unwrap_or_else(|| "personal".into())
    }
}

fn merge(base: &mut Yaml, over: Yaml) {
    match (base, over) {
        (Yaml::Mapping(b), Yaml::Mapping(o)) => {
            for (k, v) in o {
                match b.get_mut(&k) {
                    Some(slot) => merge(slot, v),
                    None => {
                        b.insert(k, v);
                    }
                }
            }
        }
        (Yaml::Sequence(b), Yaml::Sequence(mut o)) => {
            o.append(b);
            *b = o;
        }
        (slot, v) => *slot = v,
    }
}

pub fn load(share: &Path, home: &Path) -> Result<Spec, String> {
    let read = |p: &Path| -> Result<Yaml, String> {
        let text = std::fs::read_to_string(p).map_err(|e| format!("{}: {e}", p.display()))?;
        serde_yaml::from_str(&text).map_err(|e| format!("{}: {e}", p.display()))
    };
    let mut base = read(&share.join("dev/federation.yaml"))?;
    let overlay = home.join("dev/federation.yaml");
    if overlay.exists() {
        merge(&mut base, read(&overlay)?);
    }
    serde_yaml::from_value(base).map_err(|e| format!("federation spec: {e}"))
}

/// Shell-style glob over a whole string: `*` any run, `?` one character. No classes.
pub fn glob(pattern: &str, s: &str) -> bool {
    fn go(p: &[u8], s: &[u8]) -> bool {
        match (p.first(), s.first()) {
            (None, None) => true,
            (Some(b'*'), _) => go(&p[1..], s) || (!s.is_empty() && go(p, &s[1..])),
            (Some(b'?'), Some(_)) => go(&p[1..], &s[1..]),
            (Some(a), Some(b)) if a == b => go(&p[1..], &s[1..]),
            _ => false,
        }
    }
    go(pattern.as_bytes(), s.as_bytes())
}

/// Majordomus's own secret names: the repository's `.ai/repo/scope.yaml`, else the installed
/// Majordomus skeleton, so the list is derived rather than kept twice.
pub fn majordomus_secret_names(repo: &Path) -> Vec<String> {
    let mut candidates = vec![repo.join(".ai/repo/scope.yaml")];
    if let Some(h) = std::env::var_os("HOME") {
        let versions = Path::new(&h).join(".local/share/majordomus/versions");
        let mut vs: Vec<_> = std::fs::read_dir(&versions)
            .into_iter()
            .flatten()
            .flatten()
            .map(|e| e.path())
            .collect();
        vs.sort_by_key(|p| version_key(p));
        if let Some(latest) = vs.last() {
            candidates.push(latest.join("share/skeleton/ai/repo/scope.yaml"));
        }
    }
    for c in candidates {
        let Ok(text) = std::fs::read_to_string(&c) else {
            continue;
        };
        let Ok(y) = serde_yaml::from_str::<Yaml>(&text) else {
            continue;
        };
        if let Some(names) = find_secret_names(&y) {
            return names;
        }
    }
    vec![]
}

fn version_key(p: &Path) -> Vec<u64> {
    p.file_name()
        .map(|f| {
            f.to_string_lossy()
                .split('.')
                .map(|n| n.parse().unwrap_or(0))
                .collect()
        })
        .unwrap_or_default()
}

fn find_secret_names(y: &Yaml) -> Option<Vec<String>> {
    let m = y.as_mapping()?;
    if let Some(Yaml::Sequence(names)) = m.get("secret").and_then(|s| s.get("names")) {
        return Some(
            names
                .iter()
                .filter_map(|n| n.as_str().map(str::to_string))
                .collect(),
        );
    }
    m.values().find_map(find_secret_names)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn globs() {
        assert!(glob("*", "a/b"));
        assert!(glob(".env.*", ".env.local"));
        assert!(!glob(".env.*", ".env"));
        assert!(glob("id_rsa?pub", "id_rsa.pub"));
        assert!(glob("able/*", "able/x/y"));
        assert!(!glob("able/*", "sig"));
    }

    #[test]
    fn overlay_lists_come_first_and_scalars_win() {
        let mut base: Yaml = serde_yaml::from_str("a: 1\nl: [x]\nm: {k: 1}").unwrap();
        merge(
            &mut base,
            serde_yaml::from_str("a: 2\nl: [y]\nm: {j: 2}").unwrap(),
        );
        let s = serde_yaml::to_string(&base).unwrap();
        assert!(
            s.contains("a: 2")
                && s.contains("- y\n- x")
                && s.contains("j: 2")
                && s.contains("k: 1")
        );
    }
}
