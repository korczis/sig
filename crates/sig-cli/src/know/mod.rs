//! `sig know`: the knowledge base, read from the owner's repositories' Majordomus `.ai/repo`
//! layers (ADR 0006).
//!
//! ```text
//! sig know scan [--root DIR]...   index every layer under each root (default: the private
//!                                 config's knowledge.roots, else ~/dev) into
//!                                 $SIG_HOME/know/index.json
//! sig know layers                 repositories with their domain and record counts
//! sig know rollback               restore the previous index
//! sig ask <question> [--audience DOMAIN] [--limit N]
//!                                 the top facts for a question, each with its file, from the
//!                                 layers whose domain flows to the audience (`ask.rs`)
//! ```
//!
//! What is read: only files `git ls-files .ai/repo` lists in a repository that has
//! `.ai/manifest.yaml`, so never `.ai/local/` and never an untracked file; never a file whose
//! name is a secret name, never a symbolic link, never a linked worktree. Each repository is
//! in one domain (`domains.rs`); a client's repository is never classified anything else.

pub mod ask;
pub mod domains;
pub mod index;

use crate::config;
use crate::dev::{redact, scan, spec};
use crate::host;
use index::{Body, Entry, Index, Layer, Skip, Walk};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

pub const USAGE: &str = "usage:
  sig know scan [--root DIR]...
  sig know layers
  sig know rollback";

pub const ASK_USAGE: &str = "usage:
  sig ask <question> [--audience DOMAIN] [--limit N]";

/// Files larger than this are not knowledge; they are reported unreadable.
const MAX_READ: u64 = 1 << 20;

pub fn main(home: &Path, share: &Path, args: &[String]) -> Result<Value, String> {
    let rest = args.get(1..).unwrap_or(&[]);
    let v = match args.first().map(String::as_str) {
        Some("scan") => scan_cmd(home, share, rest)?,
        Some("layers") => layers(&index::read(home)?),
        Some("rollback") => index::rollback(home)?,
        _ => return Err(USAGE.into()),
    };
    Ok(redact(v))
}

/// `sig ask <question>... [--audience DOMAIN] [--limit N]`: the words of the question may come
/// as one argument or several; the audience is `public` unless named.
pub fn ask_cmd(home: &Path, args: &[String]) -> Result<Value, String> {
    let (mut words, mut audience, mut limit) = (vec![], ask::DEFAULT_AUDIENCE, ask::DEFAULT_LIMIT);
    let mut it = args.iter();
    while let Some(a) = it.next() {
        match a.as_str() {
            "--audience" => audience = it.next().ok_or("--audience needs a domain")?,
            "--limit" => limit = ask::limit(it.next().map(String::as_str))?,
            f if f.starts_with("--") => return Err(format!("unknown argument {f}\n{ASK_USAGE}")),
            w => words.push(w),
        }
    }
    let question = words.join(" ");
    if question.trim().is_empty() {
        return Err(ASK_USAGE.into());
    }
    let cfg = config::load(home)?;
    let bound = ask::Bound {
        domains: &cfg.domains,
        audience,
        readable: None,
    };
    bound.check()?;
    let answer = ask::ask(&bound, &index::read(home)?, &question, limit)?;
    let run = host::run_id();
    host::Evidence::open(home, &run).record(ask::evidence("know.ask", &answer));
    let mut v = json!(answer);
    v["run"] = json!(run);
    Ok(redact(v))
}

/// `--root DIR`, repeatable; anything else is refused rather than ignored.
fn roots_from(args: &[String]) -> Result<Vec<String>, String> {
    let mut roots = vec![];
    let mut it = args.iter();
    while let Some(a) = it.next() {
        match a.as_str() {
            "--root" => roots.push(it.next().ok_or("--root needs a directory")?.clone()),
            other => return Err(format!("unknown argument {other}\n{USAGE}")),
        }
    }
    Ok(roots)
}

fn scan_cmd(home: &Path, share: &Path, args: &[String]) -> Result<Value, String> {
    let mut roots = roots_from(args)?;
    let cfg = config::load(home)?;
    domains::validate(&cfg)?;
    if roots.is_empty() {
        roots.clone_from(&cfg.knowledge.roots);
    }
    if roots.is_empty() {
        roots.push("~/dev".into());
    }
    let spec = spec::load(share, home)?;
    let body = build(&spec, &cfg, &roots)?;
    let idx = Index {
        generated_at: host::now().0,
        digest: crate::dev::registry::digest(&body),
        body,
    };
    {
        let _held = index::lock(home)?;
        index::write(home, &idx)?;
    }
    let run = host::run_id();
    let summary = summary(&idx);
    host::Evidence::open(home, &run).record(json!({"step": "know.scan", "summary": summary}));
    Ok(json!({"outcome": "completed", "run": run,
        "index": index::dir(home).join("index.json"), "summary": summary}))
}

/// The index body of every layer under `roots`: no clock, sorted, the same for the same tree.
pub fn build(spec: &spec::Spec, cfg: &config::Config, roots: &[String]) -> Result<Body, String> {
    let mut body = Body {
        schema: index::SCHEMA.into(),
        ..Default::default()
    };
    for r in roots {
        let root = std::fs::canonicalize(config::expand(r)).map_err(|e| format!("{r}: {e}"))?;
        let shown = root.display().to_string();
        if body.roots.contains(&shown) {
            continue;
        }
        body.roots.push(shown.clone());
        for dir in find(spec, &root, &mut body.walk) {
            body.walk.repositories += 1;
            let manifest = std::fs::symlink_metadata(dir.join(".ai/manifest.yaml"));
            if !manifest.is_ok_and(|m| m.is_file()) {
                continue;
            }
            body.walk.supervised += 1;
            let repo = scan::rel(&root, &dir);
            let domain = domains::classify(cfg, &repo)?;
            body.layers
                .push(layer(spec, &dir, shown.clone(), repo, domain));
        }
    }
    body.layers
        .sort_by(|a, b| (&a.root, &a.repo).cmp(&(&b.root, &b.repo)));
    Ok(body)
}

/// Repositories under `root`: a bounded walk (the federation spec's depths and skipped
/// directories) that never follows a symbolic link and never enters a linked worktree.
fn find(spec: &spec::Spec, root: &Path, walk: &mut Walk) -> Vec<PathBuf> {
    let mut found = vec![];
    // (directory, depth below the nearest repository or the root, inside a repository)
    let mut stack = vec![(root.to_path_buf(), 0usize, false)];
    while let Some((dir, depth, inside)) = stack.pop() {
        walk.dirs += 1;
        // a linked worktree is never entered (a comparison, not a `Some("...") =>` arm, which
        // the documentation gate would read as a subcommand of `sig know`)
        let kind = scan::repo_kind(&dir);
        if kind.as_deref() == Some("worktree") {
            walk.worktrees_skipped += 1;
            continue;
        }
        let (depth, inside) = if kind.is_some() {
            found.push(dir.clone());
            (0, true)
        } else {
            (depth, inside)
        };
        let Ok(entries) = std::fs::read_dir(&dir) else {
            walk.inaccessible.push(scan::rel(root, &dir));
            continue;
        };
        let limit = if inside {
            spec.walk.max_depth
        } else {
            spec.walk.search_depth
        };
        for e in entries.flatten() {
            let name = e.file_name().to_string_lossy().into_owned();
            match e.file_type() {
                Ok(t) if t.is_symlink() => walk.symlinks_not_followed += 1,
                Ok(t) if t.is_dir() && name.ends_with("-wt") => walk.worktrees_skipped += 1,
                Ok(t) if t.is_dir() && !spec.walk.skip_dirs.contains(&name) => {
                    let path = e.path();
                    if depth < limit || scan::repo_kind(&path).is_some() {
                        stack.push((path, depth + 1, inside));
                    }
                }
                _ => {}
            }
        }
    }
    walk.inaccessible.sort();
    found.sort();
    found
}

/// Whether a tracked path of `.ai/repo` is knowledge: Markdown, and the plan's milestones and
/// issues. The vendored rules are the same in every repository and are not its own knowledge.
fn indexable(path: &str) -> bool {
    !path.starts_with(".ai/repo/rules/vendor/")
        && (path.ends_with(".md")
            || ((path.starts_with(".ai/repo/project/milestones/")
                || path.starts_with(".ai/repo/project/issues/"))
                && path.ends_with(".yaml")))
}

fn layer(spec: &spec::Spec, dir: &Path, root: String, repo: String, domain: String) -> Layer {
    let mut names = spec::majordomus_secret_names(dir);
    names.extend(spec.secret_names.iter().cloned());
    let mut l = Layer {
        root,
        repo,
        domain,
        ..Default::default()
    };
    let listed = scan::git(dir, &["ls-files", "-z", "--", ".ai/repo"]).unwrap_or_default();
    for path in listed.split('\0').filter(|p| indexable(p)) {
        let skip = |reason: &str| Skip {
            path: path.into(),
            reason: reason.into(),
        };
        let base = path.rsplit('/').next().unwrap_or(path);
        if scan::is_secret_name(base, &names, &spec.secret_exempt) {
            l.skipped.push(skip("secret-name")); // never opened
            continue;
        }
        let abs = dir.join(path);
        let text = match std::fs::symlink_metadata(&abs) {
            Ok(m) if m.file_type().is_symlink() => {
                l.skipped.push(skip("symlink")); // never followed
                continue;
            }
            Ok(m) if m.len() <= MAX_READ => std::fs::read_to_string(&abs).ok(),
            _ => None,
        };
        match text.map(|t| sig_core::know::parse(path, &t)) {
            Some(Ok(mut record)) => {
                for f in [&mut record.title, &mut record.summary, &mut record.text] {
                    *f = sig_core::redact::text(f, None);
                }
                l.records.push(Entry {
                    domain: l.domain.clone(),
                    record,
                });
            }
            Some(Err(e)) => l.errors.push(e),
            None => l.skipped.push(skip("unreadable")),
        }
    }
    l
}

fn counts<'a>(items: impl Iterator<Item = &'a str>) -> BTreeMap<&'a str, usize> {
    let mut m = BTreeMap::new();
    for i in items {
        *m.entry(i).or_default() += 1;
    }
    m
}

fn records(idx: &Index) -> impl Iterator<Item = &Entry> {
    idx.body.layers.iter().flat_map(|l| l.records.iter())
}

fn summary(idx: &Index) -> Value {
    let b = &idx.body;
    json!({
        "digest": idx.digest,
        "roots": b.roots,
        "layers": b.layers.len(),
        "records": records(idx).count(),
        "records_by_domain": counts(records(idx).map(|e| e.domain.as_str())),
        "records_by_kind": counts(records(idx).map(|e| e.record.kind.as_str())),
        "skipped": counts(b.layers.iter().flat_map(|l| l.skipped.iter().map(|s| s.reason.as_str()))),
        "errors": b.layers.iter().map(|l| l.errors.len()).sum::<usize>(),
        "walk": b.walk,
    })
}

fn layers(idx: &Index) -> Value {
    let layers: Vec<Value> = idx
        .body
        .layers
        .iter()
        .map(|l| {
            json!({"root": l.root, "repo": l.repo, "domain": l.domain,
                "records": l.records.len(),
                "kinds": counts(l.records.iter().map(|e| e.record.kind.as_str())),
                "skipped": l.skipped.len(), "errors": l.errors})
        })
        .collect();
    json!({"digest": idx.digest, "generated_at": idx.generated_at,
        "domains": counts(idx.body.layers.iter().map(|l| l.domain.as_str())),
        "layers": layers})
}
