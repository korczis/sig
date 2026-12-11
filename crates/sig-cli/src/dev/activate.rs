//! Project-scoped activation: five layers composed for one child process, never for the
//! calling shell.
//!
//! ```text
//! GLOBAL SAFE DEFAULTS   a whitelist of the caller's variables (PATH, HOME, LANG, ...); every
//!                        other variable of the caller, its credentials included, is dropped
//! TOOLCHAIN              the version manager's shims first on PATH, when the repository pins
//! REPOSITORY             `direnv exec <repo>` when, and only when, the owner allowed .envrc
//! TENANT                 SIG_TENANT and SIG_REPO
//! EXECUTION GRANTS       variables resolved from their provider now, for this child only
//! ```
//!
//! Credentials are not inherited: a grant names one repository and one tenant, and a grant
//! for another repository or tenant is refused, not merged. A resolved value goes into the
//! child's environment and nowhere else: not to output, evidence or the registry.

use super::registry::Registry;
use super::spec::{Grant, Spec};
use crate::host;
use serde_json::{json, Value};
use std::path::Path;
use std::process::{Command, Stdio};

pub const SAFE_DEFAULTS: &[&str] = &[
    "PATH",
    "HOME",
    "USER",
    "LOGNAME",
    "SHELL",
    "TERM",
    "COLORTERM",
    "LANG",
    "LC_ALL",
    "LC_CTYPE",
    "TMPDIR",
    "TZ",
];

#[derive(Debug)]
pub struct Plan {
    pub repo: String,
    pub tenant: String,
    pub dir: std::path::PathBuf,
    pub shims: Option<std::path::PathBuf>,
    pub direnv: String,
    pub grants: Vec<Grant>,
    pub refused: Vec<Value>,
}

fn today() -> String {
    host::now().1[..10].to_string()
}

pub fn plan(spec: &Spec, reg: &Registry, root: &Path, repo: &str) -> Result<Plan, String> {
    let r = reg
        .body
        .repos
        .get(repo)
        .ok_or_else(|| format!("unknown repository: {repo}"))?;
    let dir = root.join(if repo == "." { "" } else { repo });
    let tenant = r.tenant.clone();
    let shims = if r.toolchains.is_empty() {
        None
    } else {
        let home = std::env::var("HOME").unwrap_or_default();
        let asdf = std::env::var("ASDF_DATA_DIR").unwrap_or_else(|_| format!("{home}/.asdf"));
        Some(Path::new(&asdf).join("shims")).filter(|p| p.is_dir())
    };
    let direnv = if dir.join(".envrc").is_file() {
        super::scan::direnv_state(&dir)
    } else {
        "no-rc".into()
    };
    let mut grants = vec![];
    let mut refused = vec![];
    let today = today();
    for g in spec.grants.iter().filter(|g| g.repo == repo) {
        let reason = if g.tenant != tenant {
            Some(format!(
                "grant is for tenant `{}`, the repository is `{tenant}`",
                g.tenant
            ))
        } else if g.expires.as_deref().is_some_and(|e| e < today.as_str()) {
            Some(format!("expired {}", g.expires.as_deref().unwrap()))
        } else if spec
            .provider(&g.provider)
            .is_none_or(|p| p.resolve.is_empty())
        {
            Some(format!("provider `{}` cannot resolve", g.provider))
        } else {
            None
        };
        match reason {
            Some(reason) => {
                refused.push(json!({"env": g.env, "provider": g.provider, "reason": reason}))
            }
            None => grants.push(g.clone()),
        }
    }
    Ok(Plan {
        repo: repo.into(),
        tenant,
        dir,
        shims,
        direnv,
        grants,
        refused,
    })
}

impl Plan {
    /// What would be composed: names, sources and decisions; never a value.
    pub fn describe(&self) -> Value {
        json!({
            "repo": self.repo,
            "tenant": self.tenant,
            "layers": [
                {"layer": "global-safe-defaults", "variables": SAFE_DEFAULTS,
                 "note": "every other variable of the caller is dropped"},
                {"layer": "toolchain", "path_prepend": self.shims.as_ref().map(|_| "version-manager shims"),
                 "applies": self.shims.is_some()},
                {"layer": "repository", "direnv": self.direnv,
                 "applies": self.direnv == "allowed",
                 "note": if self.direnv == "allowed" { "direnv exec, as allowed by the owner" }
                         else if self.direnv == "no-rc" { "no .envrc" }
                         else { "withheld: review .envrc, then run `direnv allow` yourself" }},
                {"layer": "tenant", "variables": ["SIG_TENANT", "SIG_REPO"]},
                {"layer": "execution-grants",
                 "variables": self.grants.iter().map(|g| json!({"env": g.env, "provider": g.provider,
                     "reference": g.reference, "expires": g.expires})).collect::<Vec<_>>(),
                 "refused": self.refused},
            ],
        })
    }

    fn resolve(&self, spec: &Spec, g: &Grant) -> Result<String, String> {
        let p = spec.provider(&g.provider).ok_or("provider vanished")?;
        let argv: Vec<String> = p
            .resolve
            .iter()
            .map(|a| a.replace("{reference}", &g.reference))
            .collect();
        let out = Command::new(&argv[0])
            .args(&argv[1..])
            .env_clear()
            .envs(
                SAFE_DEFAULTS
                    .iter()
                    .filter_map(|k| std::env::var(k).ok().map(|v| (*k, v))),
            )
            .stdin(Stdio::null())
            .stderr(Stdio::null())
            .output()
            .map_err(|e| {
                format!(
                    "grant {}: {} could not start: {}",
                    g.env,
                    g.provider,
                    e.kind()
                )
            })?;
        if !out.status.success() {
            return Err(format!(
                "grant {}: {} refused (exit {})",
                g.env,
                g.provider,
                out.status.code().unwrap_or(-1)
            ));
        }
        Ok(String::from_utf8_lossy(&out.stdout)
            .trim_end_matches(['\n', '\r'])
            .to_string())
    }

    /// Run `cmd` in the repository with the composed environment. Every grant resolves first,
    /// or nothing runs.
    pub fn exec(&self, spec: &Spec, cmd: &[String]) -> Result<i32, String> {
        let mut resolved = vec![];
        for g in &self.grants {
            resolved.push((g.env.clone(), self.resolve(spec, g)?));
        }
        let mut path = std::env::var("PATH").unwrap_or_default();
        if let Some(s) = &self.shims {
            path = format!("{}:{path}", s.display());
        }
        let (exe, args): (String, Vec<String>) = if self.direnv == "allowed" {
            let mut a = vec!["exec".to_string(), self.dir.display().to_string()];
            a.extend(cmd.iter().cloned());
            ("direnv".into(), a)
        } else {
            (cmd[0].clone(), cmd[1..].to_vec())
        };
        let status = Command::new(&exe)
            .args(&args)
            .current_dir(&self.dir)
            .env_clear()
            .envs(
                SAFE_DEFAULTS
                    .iter()
                    .filter_map(|k| std::env::var(k).ok().map(|v| (*k, v))),
            )
            .env("PATH", path)
            .env("SIG_TENANT", &self.tenant)
            .env("SIG_REPO", &self.repo)
            .envs(resolved)
            .status()
            .map_err(|e| format!("{exe}: {e}"))?;
        Ok(status.code().unwrap_or(-1))
    }
}
