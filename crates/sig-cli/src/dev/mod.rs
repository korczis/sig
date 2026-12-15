//! `sig dev`: the SIG Dev Federation.
//!
//! ```text
//! sig dev scan [--root DIR]          read-only inventory of DIR (default $SIG_DEV_ROOT or ~/dev)
//!                                    into $SIG_HOME/dev/registry.{json,md}; under a Majordomus
//!                                    task when the SIG ledger exists
//! sig dev list                       repositories
//! sig dev inspect <repo>             one repository: files, toolchains, envrc, providers,
//!                                    capabilities, findings, activation plan
//! sig dev doctor                     commands, findings, missing dependencies (exit 10 on high)
//! sig dev diff <repo-a> <repo-b>     what two repositories declare differently
//! sig dev capabilities [--status S] [--kind K]  the capability registry
//! sig dev activate <repo> [-- cmd]   the activation plan, or run cmd inside it
//! sig dev verify [<repo>]            verify capabilities in AlgoGlyph's topological order
//! sig dev rollback                   restore the previous registry
//! ```
//!
//! Nothing here sources an `.envrc`, runs a repository script, opens a secret file or prints a
//! credential. The registry lives in the private SIG home and is never committed. An evidence
//! line that names a repository (`dev.activate`, the `dev.verify` of one repository) carries
//! its domain beside it ([`evidence_domain`]), which `sig mcp`'s `evidence_read` judges the run
//! by.

mod activate;
pub mod registry;
pub mod scan;
pub mod spec;
mod verify;

use crate::know::domains;
use crate::{config, host};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};

pub const USAGE: &str = "usage:
  sig dev scan [--root DIR]
  sig dev list
  sig dev inspect <repo>
  sig dev doctor
  sig dev diff <repo-a> <repo-b>
  sig dev capabilities [--status S] [--kind K]
  sig dev activate <repo> [-- cmd args...]
  sig dev verify [<repo> | <capability-id>]
  sig dev rollback";

/// Refuse any `--flag` the command does not take, rather than ignore it.
fn only_flags(args: &[String], known: &[&str]) -> Result<(), String> {
    match args
        .iter()
        .find(|a| a.starts_with("--") && !known.contains(&a.as_str()))
    {
        Some(a) => Err(format!("unknown option {a}\n{USAGE}")),
        None => Ok(()),
    }
}

fn flag(args: &[String], name: &str) -> Option<String> {
    args.iter()
        .position(|a| a == name)
        .and_then(|i| args.get(i + 1).cloned())
}

fn default_root() -> PathBuf {
    match std::env::var("SIG_DEV_ROOT") {
        Ok(r) if !r.is_empty() => config::expand(&r),
        _ => config::expand("~/dev"),
    }
}

pub fn redact(v: Value) -> Value {
    sig_core::redact::value(&v, std::env::var("HOME").ok().as_deref())
}

/// The domain an evidence line records beside the repository it names (`repo`, its id under
/// the scanned root): `know::domains::of_repository` under the `knowledge.domains` rules of
/// the private config, so `evidence_read` (`sig mcp`) refuses the run to every audience that
/// domain does not flow to. Without a readable config it is `null`, and `evidence_read`
/// refuses such a line to every audience.
pub fn evidence_domain(home: &Path, repo: &str) -> Value {
    match config::load(home) {
        Ok(cfg) => json!(domains::of_repository(&cfg, repo)),
        Err(_) => Value::Null,
    }
}

pub fn main(home: &Path, share: &Path, args: &[String]) -> Result<Value, String> {
    let spec = spec::load(share, home)?;
    let rest = args.get(1..).unwrap_or(&[]);
    let v = match args.first().map(String::as_str) {
        Some("scan") => scan_cmd(home, &spec, rest)?,
        Some("list") => list(&registry::read(home)?),
        Some("inspect") => inspect(&spec, &registry::read(home)?, rest)?,
        Some("doctor") => doctor(&spec, home)?,
        Some("diff") => diff(&registry::read(home)?, rest)?,
        Some("capabilities") => {
            only_flags(rest, &["--status", "--kind"])?;
            capabilities(&registry::read(home)?, rest)
        }
        Some("activate") => activate_cmd(&spec, home, rest)?,
        Some("verify") => verify_cmd(&spec, home, rest)?,
        Some("rollback") => registry::rollback(home)?,
        _ => return Err(USAGE.into()),
    };
    Ok(redact(v))
}

fn resolve<'a>(reg: &'a registry::Registry, name: &str) -> Result<&'a str, String> {
    if let Some((k, _)) = reg.body.repos.get_key_value(name) {
        return Ok(k);
    }
    let hits: Vec<&String> = reg
        .body
        .repos
        .keys()
        .filter(|k| k.ends_with(&format!("/{name}")))
        .collect();
    match hits.as_slice() {
        [one] => Ok(one),
        [] => Err(format!("unknown repository: {name}")),
        many => Err(format!("ambiguous repository `{name}`: {many:?}")),
    }
}

/// Build a registry from a scan of `root` (no Majordomus, no write): the pure core of `scan`.
pub fn build_registry(
    spec: &spec::Spec,
    home: &Path,
    root: &Path,
    probe_direnv: bool,
) -> Result<registry::Registry, String> {
    let s = scan::scan(spec, root, probe_direnv)?;
    let body = registry::build(spec, &s, &registry::read_verifications(home));
    Ok(registry::Registry {
        generated_at: host::now().1,
        root: std::fs::canonicalize(root)
            .map_err(|e| e.to_string())?
            .display()
            .to_string(),
        digest: registry::digest(&body),
        body,
    })
}

fn summary(reg: &registry::Registry) -> Value {
    let b = &reg.body;
    let mut sev: BTreeMap<&str, usize> = BTreeMap::new();
    for f in &b.findings {
        *sev.entry(f.severity.as_str()).or_default() += 1;
    }
    let mut status: BTreeMap<&str, usize> = BTreeMap::new();
    for c in b.capabilities.values() {
        *status.entry(c.status.as_str()).or_default() += 1;
    }
    let mut kinds: BTreeMap<&str, usize> = BTreeMap::new();
    for r in b.repos.values() {
        *kinds.entry(r.kind.as_str()).or_default() += 1;
    }
    let files: usize = b.repos.values().map(|r| r.files.len()).sum();
    let mut builds: BTreeMap<&str, usize> = BTreeMap::new();
    for r in b.repos.values() {
        for x in &r.builds {
            *builds.entry(x.as_str()).or_default() += 1;
        }
    }
    json!({
        "digest": reg.digest,
        "repositories": b.repos.len(),
        "repository_kinds": kinds,
        "supervised": b.repos.values().filter(|r| r.supervised).count(),
        "config_files": files,
        "build_systems": builds,
        "toolchains": b.capabilities.keys().filter_map(|k| k.strip_prefix("toolchain:"))
            .filter_map(|k| k.split('@').next()).collect::<BTreeSet<_>>().len(),
        "toolchain_pins": b.capabilities.keys().filter(|k| k.starts_with("toolchain:")).count(),
        "mcp_servers": b.capabilities.keys().filter(|k| k.starts_with("mcp:")).count(),
        "credential_provider_refs": b.repos.values().map(|r| r.providers.len()).sum::<usize>(),
        "capabilities_by_status": status,
        "findings_by_severity": sev,
        "findings_folded_into_primary": b.findings_folded,
        "walk": {"dirs": b.walk.dirs, "entries": b.walk.entries, "inaccessible": b.walk.inaccessible.len(),
                 "symlinks_not_followed": b.walk.symlinks_inside + b.walk.symlinks_outside + b.walk.symlinks_broken,
                 "truncated_dirs": b.walk.truncated_dirs, "stopped_at_max_entries": b.walk.stopped_at_max_entries},
        "duplications": {"shared_task_candidates": b.duplications.tasks.len(),
                         "toolchain_divergence": b.duplications.toolchain_versions.len(),
                         "mcp_redeclared": b.duplications.mcp_servers.len()},
    })
}

fn note(home: &Path, run: &str, outcome: &str, state: &str) -> Result<PathBuf, String> {
    let dir = home.join("notes");
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let p = dir.join(format!("{run}-{outcome}.md"));
    let mut text = format!(
        "# Objective\n\nRead-only inventory of the development root into the SIG Dev Federation registry.\n\n\
         # Current State\n\n{state}\n\n"
    );
    if outcome == "failed" {
        text += &format!("# Reason\n\n{state}\n\n");
    }
    text += "# Next Action\n\n`sig dev doctor`, then `sig dev verify`.\n";
    registry::write_private(&p, text)?;
    Ok(p)
}

fn scan_cmd(home: &Path, spec: &spec::Spec, args: &[String]) -> Result<Value, String> {
    let root = flag(args, "--root")
        .map(|r| config::expand(&r))
        .unwrap_or_else(default_root);
    let run = host::run_id();
    let ev = host::Evidence::open(home, &run);
    let ledger = home.join("ledger");
    let mj = config::load(home)
        .ok()
        .map(|c| c.capabilities.majordomus.command)
        .filter(|_| ledger.join(".ai/manifest.yaml").is_file());
    // (task id when Majordomus started one, the start's own result)
    let started = mj.as_ref().map(|exe| {
        let r = host::majordomus::start(
            exe,
            &ledger,
            &format!("dev.scan {run}"),
            &["outbox/dev".into()],
        );
        ev.record(json!({"step": "majordomus.start", "ran": r.evidence()}));
        (host::majordomus::task_id(&r), r)
    });
    let result = build_registry(spec, home, &root, true).and_then(|mut reg| {
        let _held = registry::lock(home)?;
        // a verify that finished while this scan walked is folded in, not lost
        registry::apply_verifications(
            &mut reg.body.capabilities,
            &registry::read_verifications(home),
        );
        reg.digest = registry::digest(&reg.body);
        registry::write(home, &reg)?;
        Ok(reg)
    });
    let (mut outcome, state, value) = match &result {
        Ok(reg) => (
            "completed",
            format!("Registry {} written.", reg.digest),
            summary(reg),
        ),
        Err(e) => ("failed", format!("Scan failed: {e}"), json!({"error": e})),
    };
    ev.record(json!({"step": "dev.scan", "outcome": outcome, "summary": value}));
    let mut governance = json!("not governed: no SIG ledger (run `sig setup`)");
    match (&mj, started) {
        // Majordomus refused the start: the scan is not governed, so it did not complete as
        // asked, and no task that this scan did not start is ever finished.
        (Some(_), Some((None, r))) => {
            governance = json!({"start_refused": r.output.lines().next().unwrap_or_default(),
                "start_exit": r.exit});
            outcome = "failed";
        }
        (Some(exe), Some((Some(task), _))) => {
            let verify = format!(
                "cd '{}' && shasum -a 256 -c registry.sha256",
                registry::dir(home).display()
            );
            let n = note(home, &run, outcome, &state)?;
            let r = host::majordomus::finish(exe, &ledger, outcome, &verify, &n);
            ev.record(json!({"step": "majordomus.finish", "ran": r.evidence()}));
            governance = json!({"task": task, "finish_exit": r.exit});
            if !r.ok() {
                // A task this scan started is always closed, with what happened.
                let why = format!(
                    "Majordomus refused `completed`: {}",
                    r.output.lines().take(3).collect::<Vec<_>>().join(" ")
                );
                let n = note(home, &run, "failed", &why)?;
                let r2 = host::majordomus::finish(exe, &ledger, "failed", &verify, &n);
                ev.record(json!({"step": "majordomus.finish.failed", "ran": r2.evidence()}));
                governance["closed_as_failed_exit"] = json!(r2.exit);
                outcome = "failed";
            }
        }
        _ => {}
    }
    let reg = result?;
    Ok(json!({"outcome": outcome, "run": run, "root": reg.root,
        "registry": registry::dir(home).join("registry.json"),
        "report": registry::dir(home).join("registry.md"),
        "governance": governance, "summary": value}))
}

pub fn list(reg: &registry::Registry) -> Value {
    json!(reg.body.repos.iter().map(|(id, r)| json!({
        "repo": id, "kind": r.kind, "nested_in": r.nested_in, "supervised": r.supervised,
        "tenant": r.tenant, "builds": r.builds, "toolchains": r.toolchains.keys().collect::<Vec<_>>(),
        "envrc": r.envrc.len(), "direnv": r.direnv,
        "findings": reg.body.findings.iter().filter(|f| &f.repo == id).count(),
    })).collect::<Vec<_>>())
}

fn inspect(spec: &spec::Spec, reg: &registry::Registry, args: &[String]) -> Result<Value, String> {
    let name = args.first().ok_or("usage: sig dev inspect <repo>")?;
    let id = resolve(reg, name)?;
    let r = &reg.body.repos[id];
    let caps: Vec<&registry::Capability> = reg
        .body
        .capabilities
        .values()
        .filter(|c| c.source_repos.contains(id) && c.kind != "repository")
        .collect();
    let plan = activate::plan(spec, reg, Path::new(&reg.root), id)?;
    Ok(json!({
        "repo": id, "facts": r,
        "capabilities": caps.iter().map(|c| json!({"id": c.id, "status": c.status})).collect::<Vec<_>>(),
        "activation": reg.body.capabilities.get(&format!("repository:{id}")),
        "plan": plan.describe(),
        "findings": reg.body.findings.iter().filter(|f| f.repo == id).collect::<Vec<_>>(),
    }))
}

fn doctor(spec: &spec::Spec, home: &Path) -> Result<Value, String> {
    let (present, missing): (Vec<&String>, Vec<&String>) = spec
        .commands
        .iter()
        .partition(|c| registry::on_path(c).is_some());
    let reg = match registry::read(home) {
        Ok(r) => r,
        Err(e) => {
            return Ok(json!({"outcome": "failed", "registry": e,
                "commands": {"present": present, "missing": missing}, "next": "sig dev scan"}))
        }
    };
    let caps = &reg.body.capabilities;
    let mut needs: BTreeMap<String, BTreeSet<String>> = BTreeMap::new();
    for c in caps.values().filter(|c| c.kind == "repository") {
        for d in &c.dependencies {
            if caps
                .get(d)
                .is_some_and(|x| x.status == "unavailable" || x.status == "conflict")
            {
                needs
                    .entry(d.clone())
                    .or_default()
                    .extend(c.source_repos.iter().cloned());
            }
        }
    }
    let explain: Vec<Value> = needs
        .iter()
        .map(|(d, repos)| {
            json!({"capability": d, "status": caps[d].status, "needed_by": repos.len(),
            "evidence": caps[d].evidence.iter().take(5).collect::<Vec<_>>()})
        })
        .collect();
    let high: Vec<&registry::Finding> = reg
        .body
        .findings
        .iter()
        .filter(|f| f.severity == "high")
        .collect();
    let unverified = caps
        .values()
        .filter(|c| c.status != "verified" && c.kind != "integration")
        .count();
    Ok(json!({
        "outcome": if high.is_empty() { "completed" } else { "failed" },
        "registry": {"digest": reg.digest, "generated_at": reg.generated_at},
        "commands": {"present": present, "missing": missing},
        "summary": summary(&reg),
        "high_findings": high,
        "missing_dependencies": explain,
        "unverified_capabilities": unverified,
        "next": if high.is_empty() { "sig dev verify" } else { "resolve the high findings (see registry.md)" },
    }))
}

fn diff(reg: &registry::Registry, args: &[String]) -> Result<Value, String> {
    let [a, b] = args else {
        return Err("usage: sig dev diff <repo-a> <repo-b>".into());
    };
    let (ia, ib) = (resolve(reg, a)?, resolve(reg, b)?);
    let (ra, rb) = (&reg.body.repos[ia], &reg.body.repos[ib]);
    fn sets(r: &scan::Repo) -> BTreeMap<&'static str, BTreeSet<String>> {
        let mut m = BTreeMap::new();
        m.insert("builds", r.builds.iter().cloned().collect());
        m.insert(
            "toolchains",
            r.toolchains
                .iter()
                .flat_map(|(t, p)| p.iter().map(move |x| format!("{t} {}", x.version)))
                .collect(),
        );
        m.insert(
            "tasks",
            r.tasks
                .iter()
                .flat_map(|(k, v)| v.iter().map(move |t| format!("{k}:{t}")))
                .collect(),
        );
        m.insert(
            "providers",
            r.providers.iter().map(|p| p.provider.clone()).collect(),
        );
        m.insert("integrations", r.integrations.iter().cloned().collect());
        m.insert(
            "env_names",
            r.envrc
                .iter()
                .flat_map(|e| e.parsed.lines.iter())
                .filter_map(|l| match &l.statement {
                    sig_core::dev::Statement::Export { name, .. } => Some(name.clone()),
                    _ => None,
                })
                .collect(),
        );
        m.insert("mcp", r.mcp.iter().map(|m| m.name.clone()).collect());
        m
    }
    let (sa, sb) = (sets(ra), sets(rb));
    let mut out = serde_json::Map::new();
    for (k, va) in &sa {
        let vb = &sb[k];
        let only_a: Vec<&String> = va.difference(vb).collect();
        let only_b: Vec<&String> = vb.difference(va).collect();
        if !only_a.is_empty() || !only_b.is_empty() {
            out.insert(k.to_string(), json!({ia: only_a, ib: only_b}));
        }
    }
    let shared: Vec<String> = ra
        .toolchains
        .keys()
        .filter(|t| rb.toolchains.contains_key(*t))
        .filter(|t| {
            let v = |r: &scan::Repo| {
                r.toolchains[*t]
                    .iter()
                    .map(|p| p.version.clone())
                    .collect::<BTreeSet<_>>()
            };
            v(ra) != v(rb)
        })
        .cloned()
        .collect();
    Ok(
        json!({"a": ia, "b": ib, "differences": out, "toolchain_version_conflicts": shared,
        "tenants": [ra.tenant, rb.tenant]}),
    )
}

fn capabilities(reg: &registry::Registry, args: &[String]) -> Value {
    let status = flag(args, "--status");
    let kind = flag(args, "--kind");
    json!(reg
        .body
        .capabilities
        .values()
        .filter(|c| c.kind != "repository")
        .filter(|c| status.as_ref().is_none_or(|s| &c.status == s))
        // a kind (`provider`, `mcp-server`) or the id's prefix (`mcp`)
        .filter(|c| kind
            .as_ref()
            .is_none_or(|k| &c.kind == k || c.id.split(':').next() == Some(k.as_str())))
        .map(
            |c| json!({"id": c.id, "status": c.status, "repos": c.source_repos.len(),
            "scope": c.trust_scope, "env_names": c.env_names, "credential_refs": c.credential_refs,
            "dependencies": c.dependencies, "verification": c.verification,
            "last_verified": c.last_verified})
        )
        .collect::<Vec<_>>())
}

fn activate_cmd(spec: &spec::Spec, home: &Path, args: &[String]) -> Result<Value, String> {
    let reg = registry::read(home)?;
    let name = args
        .first()
        .ok_or("usage: sig dev activate <repo> [-- cmd args...]")?;
    let id = resolve(&reg, name)?.to_string();
    let plan = activate::plan(spec, &reg, Path::new(&reg.root), &id)?;
    let cmd: Vec<String> = match args.iter().position(|a| a == "--") {
        Some(i) => args[i + 1..].to_vec(),
        None => vec![],
    };
    let run = host::run_id();
    let ev = host::Evidence::open(home, &run);
    if cmd.is_empty() {
        return Ok(json!({"plan": plan.describe(), "run": "pass `-- <command>` to run inside it"}));
    }
    ev.record(
        json!({"step": "dev.activate", "repo": id, "domain": evidence_domain(home, &id),
        "tenant": plan.tenant, "command": cmd[0],
        "grants": plan.grants.iter().map(|g| &g.env).collect::<Vec<_>>(), "refused": plan.refused}),
    );
    let exit = plan.exec(spec, &cmd)?;
    ev.record(json!({"step": "dev.activate.exit", "exit": exit}));
    Ok(
        json!({"outcome": if exit == 0 { "completed" } else { "failed" }, "run": run, "repo": id, "exit": exit,
        "plan": plan.describe()}),
    )
}

/// AlgoGlyph's topological sort over MCP, from the SIG configuration.
pub fn algoglyph_order(home: &Path) -> impl Fn(&Value) -> Result<Value, String> {
    let cfg = config::load(home);
    move |request: &Value| {
        let cfg = cfg
            .as_ref()
            .map_err(|e| format!("algoglyph needs the SIG configuration: {e}"))?;
        let a = &cfg.capabilities.algoglyph;
        let args: Vec<String> = a
            .args
            .iter()
            .map(|x| config::expand(x).display().to_string())
            .collect();
        host::algoglyph::call(
            &a.command,
            &args,
            host::algoglyph::TOPOLOGICAL_SORT,
            request.clone(),
        )
        .map(|(_server, result)| result)
    }
}

fn verify_cmd(spec: &spec::Spec, home: &Path, args: &[String]) -> Result<Value, String> {
    let reg = registry::read(home)?;
    let repo = match args.first() {
        Some(id) if id.contains(':') => Some(id.clone()),
        Some(n) => Some(resolve(&reg, n)?.to_string()),
        None => None,
    };
    let out = verify::run(
        spec,
        &reg,
        Path::new(&reg.root),
        home,
        repo.as_deref(),
        algoglyph_order(home),
    )?;
    // fold the outcome back into the registry: VERIFIED comes only from here. Under the lock,
    // onto the registry as it is now: a scan that finished meanwhile is kept, not overwritten.
    let held = registry::lock(home)?;
    let now = registry::read(home)?;
    let verifs = registry::read_verifications(home);
    let mut body = now.body.clone();
    registry::apply_verifications(&mut body.capabilities, &verifs);
    let updated = registry::Registry {
        digest: registry::digest(&body),
        body,
        ..now
    };
    registry::write(home, &updated)?;
    drop(held);
    host::Evidence::open(home, &host::run_id()).record(verify_line(home, repo.as_deref(), &out));
    Ok(out)
}

/// The evidence line of `sig dev verify`: a repository's verification (`<repo>` or
/// `repository:<repo>`) names the repository, so the line carries its domain beside it; a
/// capability of another kind names none.
fn verify_line(home: &Path, selected: Option<&str>, out: &Value) -> Value {
    let mut line = json!({"step": "dev.verify", "outcome": out["outcome"],
        "verified": out["verified"], "plan": out["plan"]});
    let named = selected.map(|r| r.strip_prefix("repository:").unwrap_or(r));
    if let Some(r) = named.filter(|r| !r.contains(':')) {
        line["repo"] = json!(r);
        line["domain"] = evidence_domain(home, r);
    }
    line
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_verification_names_its_repository_with_the_domain_beside_it() {
        let home = tempfile::tempdir().unwrap();
        let out = json!({"outcome": "completed", "verified": 2, "plan": {}});
        // no config to classify by: the domain is null, and evidence_read refuses the line
        let line = verify_line(home.path(), Some("clients/acme"), &out);
        assert_eq!(
            (&line["repo"], &line["domain"]),
            (&json!("clients/acme"), &Value::Null)
        );
        let example = concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../share/config.example.yaml"
        );
        std::fs::copy(example, home.path().join("config.yaml")).unwrap();
        for (selected, domain) in [
            ("clients/acme", "client"),
            ("repository:public-site", "public"),
            ("notes", "personal"),
        ] {
            let line = verify_line(home.path(), Some(selected), &out);
            assert_eq!(line["domain"], domain, "{selected}: {line}");
            assert_eq!(line["verified"], 2);
        }
        // a capability, or every one, names no repository
        for selected in [Some("provider:keychain"), None] {
            let line = verify_line(home.path(), selected, &out);
            assert!(
                line.get("repo").is_none() && line.get("domain").is_none(),
                "{line}"
            );
        }
    }
}
