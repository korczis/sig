//! `sig dev doctor --env`: one repository's development environment against its declared
//! contract, `share/dev/environment.yaml`.
//!
//! port: Mix.Tasks.Env.Check
//!
//! Five kinds of check, each ok, warning or error: variables (required ones missing is an
//! error, optional ones a warning only with `--strict`), a URL variable's scheme, commands on
//! PATH, files and directories (required missing is an error, optional a warning). The doctor
//! fails on an error, and with `--strict` on a warning too.
//!
//! Names only: variables are read from the caller's environment (nothing is sourced), a value
//! is read at most to judge its scheme and never leaves this module, and a file is checked for
//! existence without being opened.

use serde::Deserialize;
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

#[derive(Debug, Deserialize)]
pub struct Contract {
    pub version: u32,
    pub checks: Vec<Check>,
}

#[derive(Debug, Deserialize)]
pub struct Check {
    pub id: String,
    pub title: String,
    #[serde(default)]
    pub variables: Option<Split>,
    #[serde(default)]
    pub url: Option<Url>,
    #[serde(default)]
    pub commands: Option<Vec<Command>>,
    #[serde(default)]
    pub files: Option<Split>,
    #[serde(default)]
    pub directories: Option<Split>,
}

#[derive(Debug, Deserialize, Default)]
pub struct Split {
    #[serde(default)]
    pub required: Vec<String>,
    #[serde(default)]
    pub optional: Vec<String>,
}

#[derive(Debug, Deserialize)]
pub struct Url {
    pub variable: String,
    pub schemes: Vec<String>,
    pub format: String,
}

#[derive(Debug, Deserialize)]
pub struct Command {
    pub command: String,
    pub name: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    Ok,
    Warning,
    Error,
}

impl Status {
    fn as_str(self) -> &'static str {
        match self {
            Status::Ok => "ok",
            Status::Warning => "warning",
            Status::Error => "error",
        }
    }
}

pub struct Outcome {
    pub status: Status,
    pub message: String,
    pub issues: Vec<String>,
}

fn outcome(status: Status, message: String, issues: Vec<String>) -> Outcome {
    Outcome {
        status,
        message,
        issues,
    }
}

/// The world a check reads: the environment and PATH, injectable for tests.
pub trait World {
    fn var(&self, name: &str) -> Option<String>;
    fn executable(&self, command: &str) -> bool;
}

pub struct Process;

impl World for Process {
    fn var(&self, name: &str) -> Option<String> {
        std::env::var_os(name).map(|v| v.to_string_lossy().into_owned())
    }

    fn executable(&self, command: &str) -> bool {
        use std::os::unix::fs::PermissionsExt;
        std::env::var_os("PATH").is_some_and(|path| {
            std::env::split_paths(&path).any(|d| {
                std::fs::metadata(d.join(command))
                    .is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
            })
        })
    }
}

pub fn load(file: &Path) -> Result<Contract, String> {
    let text = std::fs::read_to_string(file).map_err(|e| format!("{}: {e}", file.display()))?;
    let c: Contract =
        serde_yaml::from_str(&text).map_err(|e| format!("{}: {e}", file.display()))?;
    if c.version != 1 {
        return Err(format!(
            "{}: version {} (this sig reads 1)",
            file.display(),
            c.version
        ));
    }
    for k in &c.checks {
        let kinds = [
            k.variables.is_some(),
            k.url.is_some(),
            k.commands.is_some(),
            k.files.is_some(),
            k.directories.is_some(),
        ];
        if kinds.iter().filter(|x| **x).count() != 1 {
            return Err(format!(
                "{}: check {} must declare exactly one of variables, url, commands, files, \
                 directories",
                file.display(),
                k.id
            ));
        }
    }
    Ok(c)
}

/// The URL's scheme, when the value has the `scheme://` shape `URI.parse` gives a host for.
fn scheme(value: &str) -> Option<String> {
    let (s, rest) = value.split_once(':')?;
    let valid = s.chars().next().is_some_and(|c| c.is_ascii_alphabetic())
        && s.chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '+' | '-' | '.'));
    (valid && rest.starts_with("//")).then(|| s.to_ascii_lowercase())
}

fn missing(names: &[String], present: impl Fn(&str) -> bool) -> Vec<&str> {
    names
        .iter()
        .map(String::as_str)
        .filter(|n| !present(n))
        .collect()
}

/// One check's verdict.
pub fn judge(check: &Check, root: &Path, world: &dyn World, strict: bool) -> Outcome {
    if let Some(v) = &check.variables {
        let set = |n: &str| world.var(n).is_some();
        let (req, opt) = (missing(&v.required, set), missing(&v.optional, set));
        return if !req.is_empty() {
            outcome(
                Status::Error,
                format!("Missing {} required environment variables", req.len()),
                vec![format!(
                    "Missing required environment variables: {}",
                    req.join(", ")
                )],
            )
        } else if !opt.is_empty() && strict {
            outcome(
                Status::Warning,
                format!("Missing {} optional environment variables", opt.len()),
                vec![format!("Missing optional vars: {}", opt.join(", "))],
            )
        } else {
            outcome(
                Status::Ok,
                "All required environment variables are set".into(),
                vec![],
            )
        };
    }
    if let Some(u) = &check.url {
        let name = &u.variable;
        return match world.var(name) {
            None => outcome(
                Status::Error,
                format!("{name} environment variable not set"),
                vec![format!("{name} is required for database connectivity")],
            ),
            Some(value) if scheme(&value).is_some_and(|s| u.schemes.contains(&s)) => {
                outcome(Status::Ok, "Database configuration is valid".into(), vec![])
            }
            Some(_) => outcome(
                Status::Error,
                format!("Invalid {name} format"),
                vec![format!("{name} should be in format: {}", u.format)],
            ),
        };
    }
    if let Some(cmds) = &check.commands {
        let gone: Vec<&str> = cmds
            .iter()
            .filter(|c| !world.executable(&c.command))
            .map(|c| c.name.as_str())
            .collect();
        return if gone.is_empty() {
            outcome(
                Status::Ok,
                "All required tools are available".into(),
                vec![],
            )
        } else {
            outcome(
                Status::Error,
                format!("Missing {} required tools", gone.len()),
                vec![format!("Missing tools: {}", gone.join(", "))],
            )
        };
    }
    let (split, dirs) = match (&check.files, &check.directories) {
        (Some(f), _) => (f, false),
        (_, Some(d)) => (d, true),
        _ => unreachable!("load() admits exactly one kind per check"),
    };
    let exists = |n: &str| {
        let p = root.join(n);
        if dirs {
            p.is_dir()
        } else {
            p.exists()
        }
    };
    let (req, opt) = (
        missing(&split.required, exists),
        missing(&split.optional, exists),
    );
    let (noun, short) = if dirs {
        ("directories", "directories")
    } else {
        ("configuration files", "files")
    };
    if !req.is_empty() {
        outcome(
            Status::Error,
            format!("Missing {} required {noun}", req.len()),
            vec![format!("Missing {short}: {}", req.join(", "))],
        )
    } else if !opt.is_empty() {
        outcome(
            Status::Warning,
            format!("Missing {} optional {noun}", opt.len()),
            vec![format!("Missing optional {short}: {}", opt.join(", "))],
        )
    } else if dirs {
        outcome(Status::Ok, "Directory structure is complete".into(), vec![])
    } else {
        outcome(
            Status::Ok,
            "All required configuration files are present".into(),
            vec![],
        )
    }
}

/// Every check of the contract, as the doctor's JSON.
pub fn doctor(contract: &Contract, root: &Path, world: &dyn World, strict: bool) -> Value {
    let results: Vec<(&Check, Outcome)> = contract
        .checks
        .iter()
        .map(|c| (c, judge(c, root, world, strict)))
        .collect();
    let count = |s: Status| results.iter().filter(|(_, o)| o.status == s).count();
    let (errors, warnings) = (count(Status::Error), count(Status::Warning));
    let failed = errors > 0 || (strict && warnings > 0);
    json!({
        "outcome": if failed { "failed" } else { "completed" },
        "root": root,
        "strict": strict,
        "results": results.iter().map(|(c, o)| json!({
            "id": c.id, "title": c.title, "status": o.status.as_str(),
            "message": o.message, "issues": o.issues,
        })).collect::<Vec<_>>(),
        "summary": {"total_checks": results.len(), "passed": count(Status::Ok),
                    "warnings": warnings, "failed": errors},
        "next": if errors > 0 {
            "fix the errors (results[].issues), then `sig dev doctor --env` again"
        } else if failed {
            "--strict: resolve the warnings (results[].issues)"
        } else {
            "environment is properly configured"
        },
    })
}

/// The repository the doctor judges by default: `$SIG_ROOT`, else this checkout.
pub fn default_root() -> PathBuf {
    match std::env::var("SIG_ROOT") {
        Ok(s) if !s.is_empty() => s.into(),
        _ => concat!(env!("CARGO_MANIFEST_DIR"), "/../..").into(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn schemes_need_an_authority_and_compare_lowercase() {
        assert_eq!(scheme("ecto://u:p@h:5432/db").as_deref(), Some("ecto"));
        assert_eq!(scheme("ECTO://h/db").as_deref(), Some("ecto"));
        assert_eq!(scheme("ecto:/h/db"), None);
        assert_eq!(scheme("postgres"), None);
        assert_eq!(scheme("1x://h"), None);
    }
}
