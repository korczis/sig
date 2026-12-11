//! The capability registry: derived from one scan, deterministic (sorted, no clock in the
//! body), digested, written atomically beside its previous version, and rendered to Markdown
//! from the JSON, which stays the only source of truth.

use super::scan::{Repo, Scan, WalkStats};
use super::spec::Spec;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sig_core::dev::{Statement, ValueClass};
use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};

pub const SCHEMA: &str = "sig/dev-registry/v1";

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct Body {
    pub schema: String,
    pub walk: WalkStats,
    pub repos: BTreeMap<String, Repo>,
    pub capabilities: BTreeMap<String, Capability>,
    pub findings: Vec<Finding>,
    /// Findings of linked worktrees that repeat their primary checkout's, folded into it.
    pub findings_folded: usize,
    pub duplications: Duplications,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct Registry {
    pub generated_at: String,
    /// The scanned root (absolute; redacted to `~` whenever printed).
    pub root: String,
    pub digest: String,
    pub body: Body,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct Capability {
    pub id: String,
    pub kind: String,
    pub provider: String,
    pub source_repos: BTreeSet<String>,
    pub env_names: BTreeSet<String>,
    pub credential_refs: BTreeSet<String>,
    pub trust_scope: BTreeSet<String>,
    pub dependencies: Vec<String>,
    pub activation: String,
    pub verification: String,
    /// discovered | available | configured | verified | unavailable | conflict | requires-approval
    pub status: String,
    pub evidence: Vec<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_verified: Option<String>,
    /// The status the scan derived, kept while a passing verification shows `verified`, so a
    /// later failed or undecided verification returns to it instead of leaving `verified`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub derived_status: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, PartialOrd, Ord)]
pub struct Finding {
    pub severity: String,
    pub kind: String,
    pub repo: String,
    pub detail: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct Duplications {
    /// Task name -> repositories that define it (in three or more: a shared-command candidate).
    pub tasks: BTreeMap<String, BTreeSet<String>>,
    /// Tool -> version -> repositories pinning it (more than one version: divergence).
    pub toolchain_versions: BTreeMap<String, BTreeMap<String, BTreeSet<String>>>,
    /// MCP server name -> what each declaring repository runs.
    pub mcp_servers: BTreeMap<String, BTreeMap<String, String>>,
}

/// One verification outcome, kept in `$SIG_HOME/dev/verifications.json`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Verification {
    pub passed: bool,
    pub at: String,
    pub exit: i32,
}

pub fn on_path(cmd: &str) -> Option<PathBuf> {
    let path = std::env::var_os("PATH")?;
    std::env::split_paths(&path)
        .map(|d| d.join(cmd))
        .find(|p| std::fs::metadata(p).map(|m| m.is_file()).unwrap_or(false))
}

/// Expand one `toolchain_installs` entry: `~/` and `$VAR` (an unset variable drops the entry).
pub fn expand_install_dir(entry: &str) -> Option<PathBuf> {
    let home = std::env::var("HOME").unwrap_or_default();
    let mut out = entry.replacen("~/", &format!("{home}/"), 1);
    while let Some(i) = out.find('$') {
        let rest = &out[i + 1..];
        let end = rest
            .find(|c: char| !(c.is_ascii_alphanumeric() || c == '_'))
            .unwrap_or(rest.len());
        let value = std::env::var(&rest[..end]).ok().filter(|v| !v.is_empty())?;
        out = format!("{}{}{}", &out[..i], value, &rest[end..]);
    }
    Some(PathBuf::from(out))
}

/// Whether a version manager installed `tool@version`: a directory test over the spec's
/// `toolchain_installs`. Nothing is run.
/// The install that satisfies a pin: the directory named exactly by `version`, or, for a
/// fuzzy pin, the newest one under it (`3.12` -> `3.12.7`, never `3.120`). `system` is
/// present when its command is on PATH.
pub fn resolve_install(spec: &Spec, tool: &str, version: &str, fuzzy: bool) -> Option<String> {
    if version == "system" {
        // asdf's `system` delegates to whatever is on PATH: present when its command is
        let cmd = spec
            .toolchain_commands
            .get(tool)
            .map_or(tool, String::as_str);
        return on_path(cmd).map(|_| "system".to_string());
    }
    let names = [
        tool.to_string(),
        tool.replace("nodejs", "node"),
        tool.replace("node", "nodejs"),
    ];
    let dirs: Vec<PathBuf> = spec
        .toolchain_installs
        .iter()
        .filter_map(|e| expand_install_dir(e))
        .flat_map(|d| names.iter().map(move |n| d.join(n)))
        .collect();
    if dirs.iter().any(|d| d.join(version).is_dir()) {
        return Some(version.to_string());
    }
    if !fuzzy {
        return None;
    }
    let under = format!("{version}.");
    dirs.iter()
        .filter_map(|d| std::fs::read_dir(d).ok())
        .flatten()
        .flatten()
        .filter(|e| e.path().is_dir())
        .filter_map(|e| e.file_name().into_string().ok())
        .filter(|n| n.starts_with(&under))
        .max_by(|a, b| version_key(a).cmp(&version_key(b)))
}

/// Numeric-aware ordering for version strings: `3.12.10` after `3.12.9`.
fn version_key(v: &str) -> Vec<(u64, String)> {
    v.split(['.', '-'])
        .map(|p| (p.parse::<u64>().unwrap_or(0), p.to_string()))
        .collect()
}

fn finding(f: &mut Vec<Finding>, severity: &str, kind: &str, repo: &str, detail: String) {
    f.push(Finding {
        severity: severity.into(),
        kind: kind.into(),
        repo: repo.into(),
        detail,
    });
}

pub fn build(spec: &Spec, scan: &Scan, verifications: &BTreeMap<String, Verification>) -> Body {
    let mut caps: BTreeMap<String, Capability> = BTreeMap::new();
    let mut findings = vec![];
    let mut dup = Duplications::default();
    let cap = |id: &str, kind: &str, provider: &str| -> Capability {
        Capability {
            id: id.into(),
            kind: kind.into(),
            provider: provider.into(),
            dependencies: spec.requires.get(id).cloned().unwrap_or_default(),
            ..Default::default()
        }
    };

    for c in &spec.commands {
        let id = format!("command:{c}");
        let mut k = cap(&id, "command", "PATH");
        let found = on_path(c).is_some();
        k.status = if found { "available" } else { "unavailable" }.into();
        k.activation = "on PATH".into();
        k.verification = format!("`{c} --version` exits 0 (sig dev verify)");
        k.evidence.push(if found {
            "found on PATH".into()
        } else {
            "not on PATH".into()
        });
        caps.insert(id, k);
    }

    for p in &spec.providers {
        let id = format!("provider:{}", p.id);
        let mut k = cap(&id, &format!("{}-provider", p.class), &p.id);
        k.dependencies.push(format!("command:{}", p.command));
        k.dependencies.sort();
        k.dependencies.dedup();
        k.activation = if p.resolve.is_empty() {
            "used by the repository's own tooling".into()
        } else {
            "resolved only at execution, by a grant, into one child process".into()
        };
        k.verification = if p.probe.is_empty() {
            "none declared: cannot be verified, only found".into()
        } else {
            let mut v = format!("`{}` exit status, output discarded", p.probe.join(" "));
            if !p.probe_reference.is_empty() {
                v += &format!(
                    "; each referenced item: `{}` (present or not, never its value)",
                    p.probe_reference.join(" ")
                );
            }
            v
        };
        caps.insert(id, k);
    }

    for (id, repo) in &scan.repos {
        // a worktree counts as its primary checkout: one project, however many checkouts
        let project = repo.git.primary.clone().unwrap_or_else(|| id.clone());
        // providers referenced by .envrc
        for r in &repo.providers {
            let pid = format!("provider:{}", r.provider);
            if let Some(k) = caps.get_mut(&pid) {
                k.source_repos.insert(id.clone());
                k.trust_scope.insert(repo.tenant.clone());
                if let Some(reference) = &r.reference {
                    k.credential_refs.insert(reference.clone());
                }
            }
        }
        // envrc findings
        for e in &repo.envrc {
            for l in &e.parsed.lines {
                if let Statement::Export {
                    name,
                    value,
                    secret_like,
                    ..
                } = &l.statement
                {
                    if *secret_like && *value == ValueClass::Literal {
                        finding(
                            &mut findings,
                            "high",
                            "envrc-literal-secret",
                            id,
                            format!("{}:{} assigns {name} a literal value", e.path, l.line),
                        );
                    }
                }
            }
            if e.parsed.review_required {
                finding(
                    &mut findings,
                    "medium",
                    "envrc-needs-review",
                    id,
                    format!(
                        "{}: {} opaque line(s), confidence {}",
                        e.path, e.parsed.opaque, e.parsed.confidence
                    ),
                );
            }
        }
        match repo.direnv.as_deref() {
            Some("not-allowed") | Some("denied") => finding(
                &mut findings,
                "info",
                "direnv-not-allowed",
                id,
                ".envrc is not allowed: review it, then `direnv allow` yourself".into(),
            ),
            _ => {}
        }
        // secrets
        for t in &repo.tracked_secrets {
            finding(
                &mut findings,
                "high",
                "tracked-secret-file",
                id,
                format!("{t} is tracked by git; an ignore rule does not untrack it"),
            );
        }
        for s in &repo.secret_files {
            if !s.tracked && !s.ignored {
                finding(
                    &mut findings,
                    "high",
                    "secret-file-not-ignored",
                    id,
                    format!("{} exists and git would not ignore it", s.path),
                );
            }
        }
        if !repo.not_ignored.is_empty() {
            let uses_env = !repo.envrc.is_empty() || !repo.env_templates.is_empty();
            finding(
                &mut findings,
                if uses_env { "medium" } else { "low" },
                "missing-secret-exclusion",
                id,
                format!("git would not ignore: {}", repo.not_ignored.join(", ")),
            );
        }
        // toolchains: one capability per pinned tool@version, so a repository depends on
        // exactly its own pins and a pin missing elsewhere never blocks it
        let mut repo_conflict = false;
        for (tool, pins) in &repo.toolchains {
            let versions: BTreeSet<&str> = pins.iter().map(|p| p.version.as_str()).collect();
            for p in pins {
                let tid = format!("toolchain:{tool}@{}", p.version);
                let k = caps.entry(tid.clone()).or_insert_with(|| {
                    let mut k = cap(&tid, "toolchain", "asdf/mise");
                    k.activation =
                        "the repository's pin, through the version manager's shims".into();
                    k.verification =
                        "the version manager's install directory for this version exists".into();
                    k.dependencies = vec!["provider:asdf".into()];
                    k.status = "available".into();
                    k
                });
                // every pin of this tool@version must be met by its own reader's rule: an exact
                // pin elsewhere is not satisfied by a fuzzy match here
                match resolve_install(spec, tool, &p.version, p.fuzzy) {
                    Some(found) if k.status == "available" => {
                        let e = if found == p.version {
                            "install directory present".to_string()
                        } else {
                            format!("{found} installed, satisfies the partial pin {}", p.version)
                        };
                        if !k.evidence.contains(&e) {
                            k.evidence.push(e);
                        }
                    }
                    Some(_) => {}
                    None => {
                        k.status = "unavailable".into();
                        k.evidence = vec!["not installed".into()];
                    }
                }
                k.source_repos.insert(id.clone());
                dup.toolchain_versions
                    .entry(tool.clone())
                    .or_default()
                    .entry(p.version.clone())
                    .or_default()
                    .insert(project.clone());
            }
            let files: BTreeSet<&str> = pins.iter().map(|p| p.declared_by.as_str()).collect();
            if versions.len() > 1 && files.len() > 1 {
                repo_conflict = true;
                finding(
                    &mut findings,
                    "medium",
                    "toolchain-conflict",
                    id,
                    format!(
                        "{tool} pinned to {} by {}",
                        versions.into_iter().collect::<Vec<_>>().join(" vs "),
                        files.into_iter().collect::<Vec<_>>().join(", ")
                    ),
                );
            }
        }
        // tasks and MCP
        for recipes in repo.tasks.values() {
            for r in recipes {
                dup.tasks
                    .entry(r.clone())
                    .or_default()
                    .insert(project.clone());
            }
        }
        for m in &repo.mcp {
            dup.mcp_servers
                .entry(m.name.clone())
                .or_default()
                .insert(format!("{project}:{}", m.declared_by), m.runs.clone());
            let mid = format!("mcp:{}", m.name);
            let k = caps.entry(mid.clone()).or_insert_with(|| {
                let mut k = cap(&mid, "mcp-server", "mcp");
                k.activation = "registered by the repository's .mcp.json".into();
                k.verification = "its launcher on PATH makes it configured; nothing verifies the \
                    server short of exercising it, which verify does not do"
                    .into();
                k
            });
            k.source_repos.insert(id.clone());
            k.env_names.extend(m.env_names.iter().cloned());
            k.trust_scope.insert(repo.tenant.clone());
            if !m.runs.contains('.') && on_path(&m.runs).is_none() {
                k.evidence.push(format!("{id}: `{}` not on PATH", m.runs));
            }
        }
        // integrations
        for i in &repo.integrations {
            let iid = format!("integration:{i}");
            let k = caps.entry(iid.clone()).or_insert_with(|| {
                let mut k = cap(&iid, "integration", i);
                k.activation = "referenced by repository files".into();
                k.verification = "a reference is not proof: verify the provider or command".into();
                k
            });
            k.source_repos.insert(id.clone());
            k.trust_scope.insert(repo.tenant.clone());
        }
        // the repository's own activation
        let rid = format!("repository:{id}");
        let mut k = cap(&rid, "repository", "sig dev activate");
        k.trust_scope.insert(repo.tenant.clone());
        k.source_repos.insert(id.clone());
        k.dependencies = repo
            .toolchains
            .iter()
            .flat_map(|(t, pins)| {
                pins.iter()
                    .map(move |p| format!("toolchain:{t}@{}", p.version))
            })
            .collect();
        k.dependencies.extend(
            repo.providers
                .iter()
                .map(|p| format!("provider:{}", p.provider)),
        );
        if !repo.envrc.is_empty() {
            k.dependencies.push("command:direnv".into());
        }
        k.dependencies.sort();
        k.dependencies.dedup();
        k.env_names = repo
            .envrc
            .iter()
            .flat_map(|e| e.parsed.lines.iter())
            .filter_map(|l| match &l.statement {
                Statement::Export { name, .. } => Some(name.clone()),
                _ => None,
            })
            .collect();
        k.activation = match repo.direnv.as_deref() {
            Some("allowed") => "direnv exec (allowed by the owner)".into(),
            Some(_) => "direnv layer withheld until the owner allows .envrc".into(),
            None => "no .envrc: safe defaults and toolchain only".into(),
        };
        k.verification = "every dependency verified, and direnv reports the .envrc allowed".into();
        k.status = match repo.direnv.as_deref() {
            _ if repo_conflict => "conflict".into(),
            Some("not-allowed") | Some("denied") | Some("unknown") => "requires-approval".into(),
            _ => "available".into(),
        };
        caps.insert(rid, k);
    }

    // statuses that depend on everything seen
    let present: BTreeMap<String, bool> = spec
        .commands
        .iter()
        .map(|c| (c.clone(), on_path(c).is_some()))
        .collect();
    for k in caps.values_mut() {
        match k.kind.as_str() {
            "credential-provider" | "environment-provider" => {
                let cmd = k
                    .dependencies
                    .iter()
                    .find_map(|d| d.strip_prefix("command:"))
                    .unwrap_or("")
                    .to_string();
                let found = present
                    .get(&cmd)
                    .copied()
                    .unwrap_or_else(|| on_path(&cmd).is_some());
                k.status = if !found {
                    "unavailable"
                } else if !k.source_repos.is_empty() || !k.credential_refs.is_empty() {
                    "configured"
                } else {
                    "available"
                }
                .into();
                k.evidence.push(format!(
                    "`{cmd}` {}",
                    if found { "on PATH" } else { "not on PATH" }
                ));
                if !k.source_repos.is_empty() {
                    k.evidence.push(format!(
                        "referenced by {} repositor(ies)",
                        k.source_repos.len()
                    ));
                }
            }
            "mcp-server" => {
                let runs: BTreeSet<&String> = dup
                    .mcp_servers
                    .get(k.id.trim_start_matches("mcp:"))
                    .map(|m| m.values().collect())
                    .unwrap_or_default();
                k.status = if runs.len() > 1 {
                    "conflict"
                } else if k.evidence.iter().any(|e| e.contains("not on PATH")) {
                    "unavailable"
                } else {
                    "configured"
                }
                .into();
            }
            "integration" => k.status = "discovered".into(),
            _ => {}
        }
        k.evidence.sort();
        k.evidence.dedup();
    }
    apply_verifications(&mut caps, verifications);
    dup.tasks.retain(|_, repos| repos.len() >= 3);
    dup.toolchain_versions.retain(|_, v| v.len() > 1);
    dup.mcp_servers.retain(|_, v| v.len() > 1);
    // fold a worktree's finding into its primary checkout's when the primary has the same one
    let by_repo: BTreeSet<(String, String, String)> = findings
        .iter()
        .map(|f| (f.repo.clone(), f.kind.clone(), f.detail.clone()))
        .collect();
    let before = findings.len();
    findings.retain(|f| {
        let primary = scan.repos.get(&f.repo).and_then(|r| r.git.primary.clone());
        !primary.is_some_and(|p| by_repo.contains(&(p, f.kind.clone(), f.detail.clone())))
    });
    let findings_folded = before - findings.len();
    findings.sort();
    findings.dedup();
    Body {
        schema: SCHEMA.into(),
        walk: scan.stats.clone(),
        repos: scan.repos.clone(),
        capabilities: caps,
        findings,
        findings_folded,
        duplications: dup,
    }
}

/// VERIFIED only from a passing verification, never from configuration. A failed one, or no
/// verification at all (an undecided one is dropped), leaves the status the scan derived.
pub fn apply_verifications(
    caps: &mut BTreeMap<String, Capability>,
    verifications: &BTreeMap<String, Verification>,
) {
    for k in caps.values_mut() {
        // undo an earlier fold first; a registry folded before `derived_status` existed kept
        // only `verified`, and `available` is what a failed verification gave it then
        let derived = match k.derived_status.take() {
            Some(d) => d,
            None if k.status == "verified" => "available".into(),
            None => k.status.clone(),
        };
        k.status = derived.clone();
        k.evidence.retain(|e| !e.starts_with("verification at "));
        let Some(v) = verifications.get(&k.id) else {
            k.last_verified = None;
            continue;
        };
        k.last_verified = Some(v.at.clone());
        if v.passed && derived != "conflict" && derived != "unavailable" {
            k.status = "verified".into();
            k.derived_status = Some(derived);
        }
        k.evidence.push(format!(
            "verification at {}: {}",
            v.at,
            if v.passed { "passed" } else { "failed" }
        ));
        k.evidence.sort();
    }
}

/// The body as canonical JSON: keys sorted, compact. What the digest is taken over, so anyone
/// can recompute it (`jq -cS .body registry.json | tr -d '\n' | shasum -a 256`).
pub fn canonical<T: Serialize>(body: &T) -> String {
    serde_json::to_string(&serde_json::to_value(body).unwrap()).unwrap()
}

pub fn digest<T: Serialize>(body: &T) -> String {
    sig_core::sha256_hex(canonical(body).as_bytes())
}

pub fn dir(home: &Path) -> PathBuf {
    home.join("dev")
}

/// Write a registry file readable by its owner only (0600): it names repositories, variables
/// and credential references, never values, yet it is nobody else's business.
pub fn write_private(path: impl AsRef<Path>, bytes: impl AsRef<[u8]>) -> Result<(), String> {
    use std::io::Write;
    let path = path.as_ref();
    let mut o = std::fs::OpenOptions::new();
    o.write(true).create(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        o.mode(0o600);
    }
    let mut f = o
        .open(path)
        .map_err(|e| format!("{}: {e}", path.display()))?;
    f.write_all(bytes.as_ref()).map_err(|e| e.to_string())?;
    #[cfg(unix)]
    {
        // a file created earlier with wider rights is narrowed too
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))
            .map_err(|e| e.to_string())?;
    }
    Ok(())
}

pub fn ensure_private(d: &Path) -> Result<(), String> {
    std::fs::create_dir_all(d).map_err(|e| format!("{}: {e}", d.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(d, std::fs::Permissions::from_mode(0o700))
            .map_err(|e| e.to_string())?;
    }
    Ok(())
}

/// Holds `registry.lock` exclusively. Every read-modify-write of the registry directory runs
/// under it, so concurrent scans, verifies and rollbacks never interleave their files; the
/// lock goes with the guard (closing the file releases it, a crash included).
pub struct Lock(#[allow(dead_code)] std::fs::File);

pub fn lock(home: &Path) -> Result<Lock, String> {
    lock_file(&dir(home).join("registry.lock"))
}

/// Holds the lock file `p` exclusively, in a private directory created if absent.
pub fn lock_file(p: &Path) -> Result<Lock, String> {
    ensure_private(p.parent().unwrap())?;
    let mut o = std::fs::OpenOptions::new();
    o.create(true).truncate(false).write(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        o.mode(0o600);
    }
    let f = o.open(p).map_err(|e| format!("{}: {e}", p.display()))?;
    f.lock().map_err(|e| format!("{}: {e}", p.display()))?;
    Ok(Lock(f))
}

/// Write the registry atomically: the new one beside a temporary name, the live one kept as
/// `registry.prev.json`, then a rename. A failure before the rename leaves the live one intact.
pub fn write(home: &Path, reg: &Registry) -> Result<PathBuf, String> {
    let d = dir(home);
    ensure_private(&d)?;
    let live = d.join("registry.json");
    let tmp = d.join("registry.json.tmp");
    write_private(&tmp, serde_json::to_vec_pretty(reg).unwrap()).map_err(|e| e.to_string())?;
    if live.exists() {
        std::fs::copy(&live, d.join("registry.prev.json")).map_err(|e| e.to_string())?;
    }
    std::fs::rename(&tmp, &live).map_err(|e| e.to_string())?;
    write_private(d.join("registry.md"), markdown(reg)).map_err(|e| e.to_string())?;
    write_private(
        d.join("registry.sha256"),
        format!("{}  registry.body.json\n", reg.digest),
    )
    .map_err(|e| e.to_string())?;
    write_private(d.join("registry.body.json"), canonical(&reg.body)).map_err(|e| e.to_string())?;
    Ok(live)
}

pub fn read(home: &Path) -> Result<Registry, String> {
    let p = dir(home).join("registry.json");
    let text = std::fs::read_to_string(&p)
        .map_err(|_| "no registry: run `sig dev scan` first".to_string())?;
    let reg: Registry = serde_json::from_str(&text).map_err(|e| format!("{}: {e}", p.display()))?;
    if digest(&reg.body) != reg.digest {
        return Err(format!(
            "{}: digest mismatch, the registry was edited; rescan or roll back",
            p.display()
        ));
    }
    Ok(reg)
}

/// Swap the live registry and its previous version back.
pub fn rollback(home: &Path) -> Result<Value, String> {
    let _held = lock(home)?;
    let d = dir(home);
    let (live, prev) = (d.join("registry.json"), d.join("registry.prev.json"));
    if !prev.exists() {
        return Err("no previous registry to roll back to".into());
    }
    let tmp = d.join("registry.swap");
    std::fs::rename(&live, &tmp).map_err(|e| e.to_string())?;
    std::fs::rename(&prev, &live).map_err(|e| e.to_string())?;
    std::fs::rename(&tmp, &prev).map_err(|e| e.to_string())?;
    // a swap keeps each file's mode, so a registry written before 0600 is narrowed here
    #[cfg(unix)]
    for f in [&live, &prev] {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(f, std::fs::Permissions::from_mode(0o600))
            .map_err(|e| e.to_string())?;
    }
    let reg = read(home)?;
    // every derived file follows the live registry, so `shasum -c registry.sha256` holds
    write_private(d.join("registry.md"), markdown(&reg)).map_err(|e| e.to_string())?;
    write_private(
        d.join("registry.sha256"),
        format!("{}  registry.body.json\n", reg.digest),
    )
    .map_err(|e| e.to_string())?;
    write_private(d.join("registry.body.json"), canonical(&reg.body)).map_err(|e| e.to_string())?;
    Ok(json!({"rolled_back_to": reg.digest, "generated_at": reg.generated_at}))
}

pub fn read_verifications(home: &Path) -> BTreeMap<String, Verification> {
    std::fs::read_to_string(dir(home).join("verifications.json"))
        .ok()
        .and_then(|t| serde_json::from_str(&t).ok())
        .unwrap_or_default()
}

pub fn write_verifications(home: &Path, v: &BTreeMap<String, Verification>) -> Result<(), String> {
    ensure_private(&dir(home))?;
    write_private(
        dir(home).join("verifications.json"),
        serde_json::to_vec_pretty(v).unwrap(),
    )
    .map_err(|e| e.to_string())
}

/// The human-readable form, generated from the JSON and nothing else.
pub fn markdown(reg: &Registry) -> String {
    let b = &reg.body;
    let mut s = format!(
        "# SIG Dev Federation registry\n\nGenerated {} from `registry.json` (schema `{}`, digest `{}`). \
         Do not edit: rescan.\n\n## Walk\n\n| measure | value |\n|---|---|\n",
        reg.generated_at, b.schema, &reg.digest[..12]
    );
    for (k, v) in [
        ("directories", b.walk.dirs),
        ("entries", b.walk.entries),
        ("files matched", b.walk.matched),
        ("repositories", b.repos.len()),
        ("inaccessible", b.walk.inaccessible.len()),
        (
            "symlinks not followed (inside / outside / broken)",
            b.walk.symlinks_inside,
        ),
    ] {
        if k.starts_with("symlinks") {
            s += &format!(
                "| {k} | {} / {} / {} |\n",
                v, b.walk.symlinks_outside, b.walk.symlinks_broken
            );
        } else {
            s += &format!("| {k} | {v} |\n");
        }
    }
    let mut by_status: BTreeMap<&str, usize> = BTreeMap::new();
    for c in b.capabilities.values() {
        *by_status.entry(c.status.as_str()).or_default() += 1;
    }
    s += "\n## Capabilities by status\n\n| status | count |\n|---|---|\n";
    for (k, v) in &by_status {
        s += &format!("| {k} | {v} |\n");
    }
    s += "\n## Capabilities\n\n| id | status | repos | scope | verification |\n|---|---|---|---|---|\n";
    for c in b.capabilities.values().filter(|c| c.kind != "repository") {
        s += &format!(
            "| `{}` | {} | {} | {} | {} |\n",
            c.id,
            c.status,
            c.source_repos.len(),
            c.trust_scope.iter().cloned().collect::<Vec<_>>().join(", "),
            c.verification.replace('|', "\\|")
        );
    }
    s += "\n## Repositories\n\n| repository | kind | supervised | tenant | builds | toolchains | .envrc | direnv |\n|---|---|---|---|---|---|---|---|\n";
    for (id, r) in &b.repos {
        s += &format!(
            "| `{id}` | {} | {} | {} | {} | {} | {} | {} |\n",
            r.kind,
            if r.supervised { "yes" } else { "" },
            r.tenant,
            r.builds.iter().cloned().collect::<Vec<_>>().join(", "),
            r.toolchains
                .iter()
                .map(|(t, p)| format!(
                    "{t} {}",
                    p.iter()
                        .map(|x| x.version.as_str())
                        .collect::<Vec<_>>()
                        .join("/")
                ))
                .collect::<Vec<_>>()
                .join(", "),
            r.envrc.len(),
            r.direnv.clone().unwrap_or_default()
        );
    }
    s += "\n## Findings\n\n| severity | kind | repository | detail |\n|---|---|---|---|\n";
    for f in &b.findings {
        s += &format!(
            "| {} | {} | `{}` | {} |\n",
            f.severity,
            f.kind,
            f.repo,
            f.detail.replace('|', "\\|")
        );
    }
    s += "\n## Duplications\n\n### Shared task candidates (three or more projects)\n\n";
    let mut tasks: Vec<(&String, usize)> = b
        .duplications
        .tasks
        .iter()
        .map(|(t, r)| (t, r.len()))
        .collect();
    tasks.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(b.0)));
    s += &format!(
        "{} task names are defined in three or more projects; the 40 most shared:\n\n",
        tasks.len()
    );
    for (t, n) in tasks.into_iter().take(40) {
        s += &format!("- `{t}`: {n} projects\n");
    }
    s += "\n### Toolchain divergence\n\n";
    for (t, vs) in &b.duplications.toolchain_versions {
        s += &format!(
            "- `{t}`: {}\n",
            vs.iter()
                .map(|(v, r)| format!("{v} ({})", r.len()))
                .collect::<Vec<_>>()
                .join(", ")
        );
    }
    s += "\n### MCP servers declared more than once\n\n";
    for (m, decl) in &b.duplications.mcp_servers {
        s += &format!(
            "- `{m}`: {}\n",
            decl.values()
                .cloned()
                .collect::<BTreeSet<_>>()
                .into_iter()
                .collect::<Vec<_>>()
                .join(" vs ")
        );
    }
    s
}
