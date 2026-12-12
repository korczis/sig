//! The read-only scanner: a bounded walk under one root that never follows a symbolic link,
//! never opens a secret file, never executes what it reads, and asks git (read-only) what git
//! knows. Every file it opens is parsed into names and kinds; values are dropped on the spot.

use super::spec::{glob, majordomus_secret_names, FileRule, Spec};
use regex::Regex;
use serde::{Deserialize, Serialize};
use sig_core::dev::{self as core, Envrc, ProviderRef};
use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

const MAX_READ: u64 = 1 << 20;

#[derive(Debug, Default, Clone, Serialize, Deserialize, PartialEq)]
pub struct WalkStats {
    pub dirs: usize,
    pub entries: usize,
    pub matched: usize,
    pub skipped_dirs: BTreeMap<String, usize>,
    pub inaccessible: Vec<String>,
    pub symlinks_inside: usize,
    pub symlinks_outside: usize,
    pub symlinks_broken: usize,
    /// Directories not entered because of a depth limit: how many, and the first of them.
    pub truncated_dirs: usize,
    pub truncated_sample: Vec<String>,
    pub stopped_at_max_entries: bool,
    pub unreadable_files: Vec<String>,
}

#[derive(Debug, Default, Clone, Serialize, Deserialize, PartialEq)]
pub struct Repo {
    pub kind: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub nested_in: Option<String>,
    pub supervised: bool,
    pub tenant: String,
    pub git: Git,
    pub files: Vec<FileFact>,
    pub builds: BTreeSet<String>,
    pub toolchains: BTreeMap<String, Vec<Pin>>,
    pub envrc: Vec<EnvrcFact>,
    pub env_templates: BTreeMap<String, Vec<String>>,
    pub tasks: BTreeMap<String, Vec<String>>,
    pub mcp: Vec<McpServer>,
    pub providers: BTreeSet<ProviderRef>,
    pub integrations: BTreeSet<String>,
    pub secret_files: Vec<SecretFile>,
    pub tracked_secrets: Vec<String>,
    pub not_ignored: Vec<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub direnv: Option<String>,
}

#[derive(Debug, Default, Clone, Serialize, Deserialize, PartialEq)]
pub struct Git {
    pub branch: Option<String>,
    pub remotes: Vec<String>,
    pub hooks: Vec<String>,
    pub hooks_path: Option<String>,
    pub worktrees: usize,
    /// For a linked worktree: its primary checkout (relative to the root when inside it).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub primary: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct FileFact {
    pub path: String,
    pub family: String,
    pub read: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Pin {
    pub version: String,
    pub declared_by: String,
    /// The declaring file's reader resolves a partial version (see `FileRule::fuzzy`).
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub fuzzy: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct EnvrcFact {
    pub path: String,
    #[serde(flatten)]
    pub parsed: Envrc,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct McpServer {
    pub name: String,
    pub declared_by: String,
    /// The executable's base name, or the URL's host: never its arguments.
    pub runs: String,
    pub env_names: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct SecretFile {
    pub path: String,
    pub tracked: bool,
    pub ignored: bool,
}

pub struct Scan {
    pub stats: WalkStats,
    pub repos: BTreeMap<String, Repo>,
}

pub fn rel(root: &Path, p: &Path) -> String {
    let r = p
        .strip_prefix(root)
        .unwrap_or(p)
        .to_string_lossy()
        .into_owned();
    if r.is_empty() {
        ".".into()
    } else {
        r
    }
}

/// `.git` as a directory is a repository; as a file, a linked worktree or a submodule.
pub fn repo_kind(dir: &Path) -> Option<String> {
    let dot = dir.join(".git");
    let meta = std::fs::symlink_metadata(&dot).ok()?;
    if meta.is_dir() {
        return Some("repository".into());
    }
    if meta.is_file() {
        let text = std::fs::read_to_string(&dot).ok()?;
        let gitdir = text
            .lines()
            .next()?
            .strip_prefix("gitdir:")?
            .trim()
            .to_string();
        return Some(
            if gitdir.contains("/worktrees/") {
                "worktree"
            } else {
                "submodule"
            }
            .into(),
        );
    }
    None
}

fn read_text(p: &Path, stats: &mut WalkStats, root: &Path) -> Option<String> {
    let meta = std::fs::metadata(p).ok()?;
    if meta.len() > MAX_READ {
        stats
            .unreadable_files
            .push(format!("{} (over {} bytes)", rel(root, p), MAX_READ));
        return None;
    }
    match std::fs::read(p) {
        Ok(b) if b.iter().take(8192).any(|&c| c == 0) => None,
        Ok(b) => Some(String::from_utf8_lossy(&b).into_owned()),
        Err(e) => {
            stats
                .unreadable_files
                .push(format!("{} ({})", rel(root, p), e.kind()));
            None
        }
    }
}

pub fn git(repo: &Path, args: &[&str]) -> Option<String> {
    let o = Command::new("git")
        .arg("-C")
        .arg(repo)
        .args(args)
        .env("GIT_TERMINAL_PROMPT", "0")
        .env("GIT_OPTIONAL_LOCKS", "0")
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .ok()?;
    o.status
        .success()
        .then(|| String::from_utf8_lossy(&o.stdout).into_owned())
}

/// `git check-ignore --no-index`: which of these repository-relative paths the repository's
/// rules (local, nested, global, negations included) ignore. The paths need not exist.
pub fn ignored(repo: &Path, paths: &[String]) -> BTreeSet<String> {
    if paths.is_empty() {
        return BTreeSet::new();
    }
    let child = Command::new("git")
        .arg("-C")
        .arg(repo)
        .args(["check-ignore", "--no-index", "--stdin", "-z"])
        .env("GIT_OPTIONAL_LOCKS", "0")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn();
    let Ok(mut child) = child else {
        return BTreeSet::new();
    };
    {
        use std::io::Write;
        let mut stdin = child.stdin.take().unwrap();
        for p in paths {
            let _ = stdin.write_all(p.as_bytes());
            let _ = stdin.write_all(b"\0");
        }
    }
    let out = child
        .wait_with_output()
        .map(|o| o.stdout)
        .unwrap_or_default();
    String::from_utf8_lossy(&out)
        .split('\0')
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .collect()
}

fn git_facts(repo: &Path, kind: &str) -> Git {
    let branch = git(repo, &["rev-parse", "--abbrev-ref", "HEAD"]).map(|s| s.trim().to_string());
    let mut remotes: Vec<String> = git(repo, &["remote", "-v"])
        .unwrap_or_default()
        .lines()
        .filter_map(|l| l.split_whitespace().nth(1).map(core::redact_remote))
        .collect();
    remotes.sort();
    remotes.dedup();
    let hooks_path =
        git(repo, &["config", "--get", "core.hooksPath"]).map(|s| s.trim().to_string());
    let common = git(
        repo,
        &["rev-parse", "--path-format=absolute", "--git-common-dir"],
    )
    .map(|s| PathBuf::from(s.trim()));
    let mut hooks: Vec<String> = common
        .as_ref()
        .map(|c| c.join("hooks"))
        .and_then(|h| std::fs::read_dir(h).ok())
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .filter(|n| !n.ends_with(".sample"))
        .collect();
    hooks.sort();
    let worktrees = if kind == "repository" {
        git(repo, &["worktree", "list", "--porcelain"])
            .map(|s| {
                s.lines()
                    .filter(|l| l.starts_with("worktree "))
                    .count()
                    .saturating_sub(1)
            })
            .unwrap_or(0)
    } else {
        0
    };
    let primary = (kind == "worktree")
        .then(|| {
            common
                .as_ref()
                .and_then(|c| c.parent().map(Path::to_path_buf))
        })
        .flatten()
        .map(|p| p.display().to_string());
    Git {
        branch,
        remotes,
        hooks,
        hooks_path,
        worktrees,
        primary,
    }
}

pub fn is_secret_name(name: &str, names: &[String], exempt: &[String]) -> bool {
    names.iter().any(|g| glob(g, name)) && !exempt.iter().any(|g| glob(g, name))
}

/// The direnv allow state of a directory's `.envrc`, asked of direnv, which compares hashes
/// and never runs the file. `allowed`, `not-allowed`, `denied`, or the reason it is unknown.
pub fn direnv_state(dir: &Path) -> String {
    let out = Command::new("direnv")
        .args(["status", "--json"])
        .current_dir(dir)
        .env_remove("DIRENV_DIR")
        .env_remove("DIRENV_FILE")
        .env_remove("DIRENV_DIFF")
        .env_remove("DIRENV_WATCHES")
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output();
    let Ok(o) = out else {
        return "direnv-missing".into();
    };
    let v: serde_json::Value = serde_json::from_slice(&o.stdout).unwrap_or_default();
    let found = &v["state"]["foundRC"];
    if found.is_null() {
        return "no-rc".into();
    }
    match found["allowed"].as_i64() {
        Some(0) => "allowed".into(),
        Some(1) => "not-allowed".into(),
        Some(2) => "denied".into(),
        _ => "unknown".into(),
    }
}

struct Ctx<'a> {
    spec: &'a Spec,
    root: PathBuf,
    detectors: Vec<core::Detector>,
    integrations: Vec<(String, Regex)>,
    env_name: Regex,
    probe_direnv: bool,
}

pub fn scan(spec: &Spec, root: &Path, probe_direnv: bool) -> Result<Scan, String> {
    let root = std::fs::canonicalize(root).map_err(|e| format!("{}: {e}", root.display()))?;
    let ctx = Ctx {
        spec,
        detectors: spec.detectors(),
        integrations: spec
            .integrations
            .iter()
            .filter_map(|i| Regex::new(&i.pattern).ok().map(|r| (i.id.clone(), r)))
            .collect(),
        env_name: Regex::new(r"(?m)^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=").unwrap(),
        root: root.clone(),
        probe_direnv,
    };
    let mut stats = WalkStats::default();
    let mut repos: BTreeMap<String, Repo> = BTreeMap::new();
    // (dir, depth below the nearest repository root or the walk root, owning repository).
    // Depth is counted from the nearest repository, so a deep tree of repositories is walked
    // as deep as a shallow one; a worktree, which mirrors its primary, is walked shallower.
    let mut stack: Vec<(PathBuf, usize, Option<String>)> = vec![(root.clone(), 0, None)];
    let mut truncated: Vec<String> = vec![];
    let skip: BTreeSet<&str> = spec.walk.skip_dirs.iter().map(String::as_str).collect();

    while let Some((dir, depth, owner)) = stack.pop() {
        let mut owner = owner;
        let mut depth = depth;
        if let Some(kind) = repo_kind(&dir) {
            depth = 0;
            let id = rel(&root, &dir);
            repos.insert(
                id.clone(),
                Repo {
                    kind,
                    nested_in: owner.clone(),
                    tenant: spec.tenant_of(&id),
                    ..Default::default()
                },
            );
            owner = Some(id);
        }
        stats.dirs += 1;
        let entries = match std::fs::read_dir(&dir) {
            Ok(rd) => rd,
            Err(_) => {
                stats.inaccessible.push(rel(&root, &dir));
                continue;
            }
        };
        let mut entries: Vec<_> = entries.flatten().collect();
        entries.sort_by_key(|e| e.file_name());
        let mut subdirs = vec![];
        for entry in entries {
            stats.entries += 1;
            if stats.entries > spec.walk.max_entries {
                stats.stopped_at_max_entries = true;
                break;
            }
            let path = entry.path();
            let name = entry.file_name().to_string_lossy().into_owned();
            let Ok(meta) = std::fs::symlink_metadata(&path) else {
                continue;
            };
            if meta.file_type().is_symlink() {
                match std::fs::canonicalize(&path) {
                    Ok(t) if t.starts_with(&root) => stats.symlinks_inside += 1,
                    Ok(_) => stats.symlinks_outside += 1,
                    Err(_) => stats.symlinks_broken += 1,
                }
                continue; // never followed: no loop, no escape from the root
            }
            let Some(repo_id) = owner.clone() else {
                if meta.is_dir() && !skip.contains(name.as_str()) {
                    subdirs.push(path);
                }
                continue;
            };
            let repo_root = root.join(if repo_id == "." { "" } else { &repo_id });
            let in_repo = rel(&repo_root, &path);
            if meta.is_dir() {
                if let Some(rule) = ctx
                    .spec
                    .files
                    .iter()
                    .find(|r| r.path.as_deref() == Some(&in_repo))
                {
                    record(
                        &ctx,
                        repos.get_mut(&repo_id).unwrap(),
                        rule,
                        &path,
                        &in_repo,
                        &mut stats,
                    );
                }
                if skip.contains(name.as_str()) {
                    *stats.skipped_dirs.entry(name).or_default() += 1;
                } else {
                    subdirs.push(path);
                }
                continue;
            }
            let repo = repos.get_mut(&repo_id).unwrap();
            let rule = ctx.spec.files.iter().find(|r| {
                r.name.as_deref() == Some(name.as_str())
                    || r.path.as_deref() == Some(in_repo.as_str())
            });
            if let Some(rule) = rule {
                record(&ctx, repo, rule, &path, &in_repo, &mut stats);
            } else if is_secret_name(&name, &spec.secret_names, &spec.secret_exempt) {
                // presence only: the file is never opened
                repo.secret_files.push(SecretFile {
                    path: in_repo,
                    tracked: false,
                    ignored: false,
                });
                stats.matched += 1;
            }
        }
        let limit = match owner.as_ref().and_then(|o| repos.get(o)) {
            None => spec.walk.search_depth,
            Some(r) if r.kind == "worktree" => spec.walk.worktree_depth,
            Some(_) => spec.walk.max_depth,
        };
        for sub in subdirs.into_iter().rev() {
            if depth + 1 > limit && repo_kind(&sub).is_none() {
                truncated.push(rel(&root, &sub));
            } else {
                stack.push((sub, depth + 1, owner.clone()));
            }
        }
        if stats.stopped_at_max_entries {
            break;
        }
    }

    for (id, repo) in repos.iter_mut() {
        let dir = root.join(if id == "." { "" } else { id.as_str() });
        finish_repo(&ctx, &dir, repo);
    }
    stats.inaccessible.sort();
    truncated.sort();
    stats.truncated_dirs = truncated.len();
    stats.truncated_sample = truncated.into_iter().take(25).collect();
    stats.unreadable_files.sort();
    Ok(Scan { stats, repos })
}

fn record(
    ctx: &Ctx,
    repo: &mut Repo,
    rule: &FileRule,
    path: &Path,
    in_repo: &str,
    stats: &mut WalkStats,
) {
    stats.matched += 1;
    repo.files.push(FileFact {
        path: in_repo.into(),
        family: rule.family.clone(),
        read: rule.read.clone(),
    });
    if let Some(b) = &rule.build {
        repo.builds.insert(b.clone());
    }
    if rule.marks.as_deref() == Some("supervised") {
        repo.supervised = true;
    }
    if rule.secret {
        repo.secret_files.push(SecretFile {
            path: in_repo.into(),
            tracked: false,
            ignored: false,
        });
    }
    if rule.read == "presence" || rule.secret {
        return;
    }
    let Some(text) = read_text(path, stats, &ctx.root) else {
        return;
    };
    let mut pin = |tool: &str, version: &str| {
        repo.toolchains.entry(tool.into()).or_default().push(Pin {
            version: version.into(),
            declared_by: in_repo.into(),
            fuzzy: rule.fuzzy,
        });
    };
    match rule.read.as_str() {
        "envrc" => {
            let parsed = core::parse_envrc(&text, &ctx.detectors, &ctx.spec.secret_vars);
            for l in &parsed.lines {
                repo.providers.extend(l.providers.iter().cloned());
                if let core::Statement::Command { providers } = &l.statement {
                    repo.providers.extend(providers.iter().cloned());
                }
            }
            repo.envrc.push(EnvrcFact {
                path: in_repo.into(),
                parsed,
            });
        }
        "tool_versions" => {
            for (tool, versions) in core::parse_tool_versions(&text) {
                for v in versions {
                    pin(&tool, &v);
                }
            }
        }
        "version" => {
            if let (Some(tool), Some(v)) = (
                &rule.tool,
                text.lines().map(str::trim).find(|l| !l.is_empty()),
            ) {
                pin(tool, v.trim_start_matches('v'));
            }
        }
        "mise" => {
            let mut in_tools = false;
            let kv = Regex::new(r#"^\s*"?([A-Za-z0-9_:/.@-]+)"?\s*=\s*\[?\s*"([^"]+)""#).unwrap();
            for l in text.lines() {
                let t = l.trim();
                if t.starts_with('[') {
                    in_tools = t == "[tools]";
                } else if in_tools {
                    if let Some(c) = kv.captures(t) {
                        pin(&c[1], &c[2]);
                    }
                }
            }
        }
        "env_template" => {
            let mut names: Vec<String> = ctx
                .env_name
                .captures_iter(&text)
                .map(|c| c[1].to_string())
                .collect();
            names.sort();
            names.dedup();
            repo.env_templates.insert(in_repo.into(), names);
        }
        "justfile" => {
            repo.tasks
                .entry("just".into())
                .or_default()
                .extend(core::justfile_recipes(&text));
            integrations(ctx, repo, &text);
        }
        "makefile" => {
            repo.tasks
                .entry("make".into())
                .or_default()
                .extend(core::makefile_targets(&text));
            integrations(ctx, repo, &text);
        }
        "package_json" => {
            if let Ok(v) = serde_json::from_str::<serde_json::Value>(&text) {
                if let Some(s) = v["scripts"].as_object() {
                    repo.tasks
                        .entry("npm".into())
                        .or_default()
                        .extend(s.keys().cloned());
                    let joined: Vec<String> = s
                        .values()
                        .filter_map(|x| x.as_str().map(str::to_string))
                        .collect();
                    integrations(ctx, repo, &joined.join("\n"));
                }
                for deps in ["dependencies", "devDependencies"] {
                    if let Some(d) = v[deps].as_object() {
                        integrations(ctx, repo, &d.keys().cloned().collect::<Vec<_>>().join("\n"));
                    }
                }
            }
        }
        "mcp_json" => {
            if let Ok(v) = serde_json::from_str::<serde_json::Value>(&text) {
                if let Some(servers) = v["mcpServers"].as_object() {
                    for (name, s) in servers {
                        let runs = s["command"]
                            .as_str()
                            .map(|c| {
                                Path::new(c)
                                    .file_name()
                                    .map(|f| f.to_string_lossy().into_owned())
                                    .unwrap_or_default()
                            })
                            .or_else(|| {
                                s["url"].as_str().map(|u| {
                                    core::redact_remote(u)
                                        .split('/')
                                        .nth(2)
                                        .unwrap_or("")
                                        .to_string()
                                })
                            })
                            .unwrap_or_default();
                        let mut env_names: Vec<String> = s["env"]
                            .as_object()
                            .map(|e| e.keys().cloned().collect())
                            .unwrap_or_default();
                        env_names.sort();
                        repo.mcp.push(McpServer {
                            name: name.clone(),
                            declared_by: in_repo.into(),
                            runs,
                            env_names,
                        });
                    }
                }
            }
            integrations(ctx, repo, "mcp");
        }
        _ => integrations(ctx, repo, &text),
    }
}

fn integrations(ctx: &Ctx, repo: &mut Repo, text: &str) {
    for (id, re) in &ctx.integrations {
        if re.is_match(text) {
            repo.integrations.insert(id.clone());
        }
    }
}

fn finish_repo(ctx: &Ctx, dir: &Path, repo: &mut Repo) {
    repo.git = git_facts(dir, &repo.kind);
    repo.git.primary = repo.git.primary.take().map(|p| {
        let p = PathBuf::from(p);
        match p.strip_prefix(&ctx.root) {
            Ok(r) if r.as_os_str().is_empty() => ".".to_string(),
            Ok(r) => r.display().to_string(),
            Err(_) => p.display().to_string(),
        }
    });
    for v in repo.tasks.values_mut() {
        v.sort();
        v.dedup();
    }
    repo.files.sort_by(|a, b| a.path.cmp(&b.path));
    // Secret names: the repository's Majordomus scope first, then the spec's.
    let mut names = majordomus_secret_names(dir);
    names.extend(ctx.spec.secret_names.iter().cloned());
    let tracked: Vec<String> = git(dir, &["ls-files", "-z"])
        .unwrap_or_default()
        .split('\0')
        .filter(|p| !p.is_empty())
        .filter(|p| {
            let base = p.rsplit('/').next().unwrap_or(p);
            is_secret_name(base, &names, &ctx.spec.secret_exempt)
        })
        .map(str::to_string)
        .collect();
    let mut ask: Vec<String> = repo.secret_files.iter().map(|s| s.path.clone()).collect();
    ask.extend(ctx.spec.must_ignore.iter().cloned());
    let ign = ignored(dir, &ask);
    for s in repo.secret_files.iter_mut() {
        s.tracked = tracked.contains(&s.path);
        s.ignored = ign.contains(&s.path);
    }
    repo.secret_files.sort_by(|a, b| a.path.cmp(&b.path));
    repo.tracked_secrets = tracked;
    repo.not_ignored = ctx
        .spec
        .must_ignore
        .iter()
        .filter(|p| !ign.contains(*p))
        .cloned()
        .collect();
    if ctx.probe_direnv && repo.files.iter().any(|f| f.path == ".envrc") {
        repo.direnv = Some(direnv_state(dir));
    }
}
