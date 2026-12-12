//! `sig know` end to end on synthetic fixtures: repositories built in a temporary directory with
//! `git init`, read through the real binary. The canary stands for anything that must never be
//! read: it sits in `.ai/local/`, in an untracked file, behind a symbolic link and in a file
//! with a secret name, and must appear in no index file and no output.

use serde_json::Value;
use std::path::{Path, PathBuf};
use std::process::Command;

const CANARY: &str = "ghp_KNOWCANARYVALUE0123456789abcdefgh";
const SHARE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../share");

struct Fx {
    _tmp: tempfile::TempDir,
    base: PathBuf,
    root: PathBuf,
    home: PathBuf,
    gitconfig: PathBuf,
}

impl Drop for Fx {
    fn drop(&mut self) {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(
            self.root.join("locked"),
            std::fs::Permissions::from_mode(0o755),
        );
    }
}

fn git(fx: &Fx, dir: &Path, args: &[&str]) {
    let o = Command::new("git")
        .args([
            "-c",
            "user.name=t",
            "-c",
            "user.email=t@example.invalid",
            "-c",
            "init.defaultBranch=main",
        ])
        .args(args)
        .current_dir(dir)
        .env("GIT_CONFIG_GLOBAL", &fx.gitconfig)
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .output()
        .unwrap();
    assert!(
        o.status.success(),
        "git {args:?}: {}",
        String::from_utf8_lossy(&o.stderr)
    );
}

fn write(p: &Path, text: &str) {
    std::fs::create_dir_all(p.parent().unwrap()).unwrap();
    std::fs::write(p, text).unwrap();
}

/// A repository at `rel` with `files`, all committed (forced past any ignore rule).
fn repo(fx: &Fx, rel: &str, files: &[(&str, &str)]) -> PathBuf {
    let d = fx.root.join(rel);
    std::fs::create_dir_all(&d).unwrap();
    git(fx, &d, &["init", "-q"]);
    for (f, t) in files {
        write(&d.join(f), t);
    }
    git(fx, &d, &["add", "-f", "."]);
    git(fx, &d, &["commit", "-q", "-m", "fixture"]);
    d
}

/// A supervised repository: a manifest and one context document.
fn layer(fx: &Fx, rel: &str) -> PathBuf {
    repo(
        fx,
        rel,
        &[
            (".ai/manifest.yaml", "schema: ai-repository/v1\n"),
            (
                ".ai/repo/README.md",
                &format!("---\nid: ai.repo\nkind: context\ntitle: {rel}\n---\n\n# {rel}\n\nWhy.\n"),
            ),
        ],
    )
}

/// The private configuration: the example's, with `knowledge` replaced by `knowledge_yaml`.
fn config(fx: &Fx, knowledge_yaml: &str) {
    let example = std::fs::read_to_string(Path::new(SHARE).join("config.example.yaml")).unwrap();
    let head = &example[..example.find("\n# The knowledge base").unwrap()];
    let head = head.replace(
        "  client:   { flows_to: [client] }\n",
        "  client:   { flows_to: [client] }\n  acme:     { flows_to: [acme], class: client }\n",
    );
    write(
        &fx.home.join("config.yaml"),
        &format!("{head}\n{knowledge_yaml}"),
    );
}

fn fixture() -> Fx {
    let tmp = tempfile::tempdir().unwrap();
    let base = std::fs::canonicalize(tmp.path()).unwrap();
    let root = base.join("dev");
    let home = base.join("sighome");
    std::fs::create_dir_all(&root).unwrap();
    let gitconfig = base.join("gitconfig");
    write(&gitconfig, "");
    let fx = Fx {
        _tmp: tmp,
        base,
        root,
        home,
        gitconfig,
    };
    config(&fx, "");
    write(
        &fx.base.join("outside.md"),
        &format!("# Outside\n\n{CANARY}\n"),
    );

    // a: every kind of document, and every file that must not be read
    let a = repo(
        &fx,
        "a",
        &[
            (".ai/manifest.yaml", "schema: ai-repository/v1\n"),
            (
                ".ai/repo/README.md",
                "---\nschema: context/v1\nid: ai.repo\nkind: context\ntitle: The layer\n\
                 description: What a layer holds.\n---\n\n# The layer\n",
            ),
            (
                ".ai/repo/adrs/0001-first.md",
                "---\nschema: adr/v1\nid: adr-0001\nkind: adr\ntitle: First\n---\n\n# 1. First\n\n\
                 ## Context\n\nThe reason.\n",
            ),
            (
                ".ai/repo/rules/project/r.v1.md",
                "---\nid: project.r\nversion: 1\nkind: rule\ntitle: R\nstatement: Always R.\n---\n",
            ),
            (
                ".ai/repo/knowledge/curated/note.md",
                "---\nid: n\nkind: context\ntitle: Note\ndescription: A curated fact.\n---\n",
            ),
            (
                ".ai/repo/project/milestones/M001.yaml",
                "id: M001\ntitle: First milestone\noutcome: It ships.\n",
            ),
            (
                ".ai/repo/project/issues/I001.yaml",
                "id: I001\ntitle: First issue\nobjective: Do it.\n",
            ),
            (".ai/repo/prompts/continue.md", "# Continue\n\nPick up.\n"),
            (".ai/repo/project/project.yaml", "id: not-indexed\n"),
            (".ai/repo/policy.yaml", "version: 1\n"),
            (
                ".ai/repo/rules/vendor/fleet/rules/v.v1.md",
                "---\nid: fleet.v\nversion: 1\nkind: rule\n---\n",
            ),
            (".ai/repo/bad.md", "---\nid: [unclosed\n---\nbody\n"),
            (".ai/repo/credentials.md", &format!("{CANARY}\n")),
            (".ai/repo/gone.md", "# Gone\n"),
            (".ai/local/state/handover.md", &format!("{CANARY}\n")),
            (".gitignore", ".ai/local/\n"),
        ],
    );
    std::os::unix::fs::symlink(fx.base.join("outside.md"), a.join(".ai/repo/link.md")).unwrap();
    git(&fx, &a, &["add", ".ai/repo/link.md"]);
    git(&fx, &a, &["commit", "-q", "-m", "a tracked symbolic link"]);
    std::fs::remove_file(a.join(".ai/repo/gone.md")).unwrap();
    write(&a.join(".ai/repo/untracked.md"), &format!("{CANARY}\n"));
    write(&a.join(".ai/local/untracked.md"), &format!("{CANARY}\n"));

    // a repository nested in a, two linked worktrees of a, a repository without a layer
    layer(&fx, "a/vendor/inner");
    let wt = |path: &str, branch: &str| {
        let p = fx.root.join(path).display().to_string();
        git(&fx, &a, &["worktree", "add", "-q", "-b", branch, &p]);
    };
    wt("a-wt/feat", "feat");
    wt("elsewhere", "other");
    repo(&fx, "plain", &[("README.md", "# Plain\n")]);
    // client repositories, one beyond the search depth, a symbolic link, a locked directory
    layer(&fx, "clients/x1");
    layer(&fx, "deep/1/2/3/r");
    std::os::unix::fs::symlink(&a, fx.root.join("link-to-a")).unwrap();
    std::fs::create_dir_all(fx.root.join("locked")).unwrap();
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(
            fx.root.join("locked"),
            std::fs::Permissions::from_mode(0o000),
        )
        .unwrap();
    }
    fx
}

fn sig_env(fx: &Fx, args: &[&str], env: &[(&str, &Path)]) -> (i32, String, String) {
    let o = Command::new(env!("CARGO_BIN_EXE_sig"))
        .args(args)
        .env("SIG_HOME", &fx.home)
        .env("GIT_CONFIG_GLOBAL", &fx.gitconfig)
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .envs(env.iter().copied())
        .output()
        .unwrap();
    (
        o.status.code().unwrap_or(-1),
        String::from_utf8_lossy(&o.stdout).into(),
        String::from_utf8_lossy(&o.stderr).into(),
    )
}

fn sig(fx: &Fx, args: &[&str]) -> (i32, String, String) {
    sig_env(fx, args, &[])
}

fn json(s: &str) -> Value {
    serde_json::from_str(s).unwrap_or_else(|e| panic!("{e}: {s}"))
}

fn scan(fx: &Fx) -> Value {
    let root = fx.root.display().to_string();
    let (code, out, err) = sig(fx, &["know", "scan", "--root", &root]);
    assert_eq!(code, 0, "{out}{err}");
    assert!(!out.contains(CANARY));
    json(&out)
}

fn index(fx: &Fx) -> Value {
    json(&std::fs::read_to_string(fx.home.join("know/index.json")).unwrap())
}

fn layer_of<'a>(idx: &'a Value, repo: &str) -> Option<&'a Value> {
    idx["body"]["layers"]
        .as_array()
        .unwrap()
        .iter()
        .find(|l| l["repo"] == repo)
}

fn repos(idx: &Value) -> Vec<String> {
    idx["body"]["layers"]
        .as_array()
        .unwrap()
        .iter()
        .map(|l| l["repo"].as_str().unwrap().to_string())
        .collect()
}

fn record<'a>(layer: &'a Value, path: &str) -> &'a Value {
    layer["records"]
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["path"] == path)
        .unwrap_or_else(|| panic!("no record {path}"))
}

fn paths(layer: &Value, key: &str) -> Vec<String> {
    layer[key]
        .as_array()
        .unwrap()
        .iter()
        .map(|r| {
            r["path"]
                .as_str()
                .map(str::to_string)
                .unwrap_or_else(|| r.to_string())
        })
        .collect()
}

#[test]
fn k01_nested_repositories_and_every_kind_of_document() {
    let fx = fixture();
    let out = scan(&fx);
    let idx = index(&fx);
    assert_eq!(
        repos(&idx),
        ["a", "a/vendor/inner", "clients/x1", "deep/1/2/3/r"]
    );
    let a = layer_of(&idx, "a").unwrap();
    for (p, kind, summary) in [
        (".ai/repo/README.md", "context", "What a layer holds."),
        (".ai/repo/adrs/0001-first.md", "adr", "The reason."),
        (".ai/repo/rules/project/r.v1.md", "rule", "Always R."),
        (
            ".ai/repo/knowledge/curated/note.md",
            "knowledge",
            "A curated fact.",
        ),
        (
            ".ai/repo/project/milestones/M001.yaml",
            "milestone",
            "It ships.",
        ),
        (".ai/repo/project/issues/I001.yaml", "issue", "Do it."),
        (".ai/repo/prompts/continue.md", "document", "Pick up."),
    ] {
        let r = record(a, p);
        assert_eq!(
            (&r["kind"], &r["summary"], &r["domain"]),
            (&kind.into(), &summary.into(), &"personal".into())
        );
    }
    assert_eq!(
        record(a, ".ai/repo/rules/project/r.v1.md")["id"],
        "project.r@1"
    );
    // only Markdown and the plan's milestones and issues; the vendored rules are not its own
    assert_eq!(a["records"].as_array().unwrap().len(), 7);
    let got = paths(a, "records");
    for p in [
        ".ai/repo/project/project.yaml",
        ".ai/repo/policy.yaml",
        ".ai/repo/rules/vendor/fleet/rules/v.v1.md",
    ] {
        assert!(!got.contains(&p.to_string()), "{p} indexed");
    }
    assert_eq!(a["errors"].as_array().unwrap().len(), 1);
    assert!(a["errors"][0]
        .as_str()
        .unwrap()
        .starts_with("malformed_front_matter: .ai/repo/bad.md:"));
    assert_eq!(out["summary"]["layers"], 4);
    assert_eq!(out["summary"]["records"], 10);
    assert_eq!(out["summary"]["records_by_kind"]["context"], 4);
    assert_eq!(out["summary"]["errors"], 1);
    assert_eq!(out["summary"]["walk"]["supervised"], 4);
    // a and three more layers, plus the repository without one
    assert_eq!(out["summary"]["walk"]["repositories"], 5);
    let evidence = std::fs::read_dir(fx.home.join("evidence")).unwrap().count();
    assert_eq!(evidence, 1);
}

#[test]
fn k02_linked_worktrees_and_symbolic_links_are_never_entered() {
    let fx = fixture();
    let out = scan(&fx);
    let idx = index(&fx);
    for r in repos(&idx) {
        assert!(
            !r.starts_with("a-wt") && r != "elsewhere" && r != "link-to-a",
            "{r}"
        );
    }
    // a-wt by its name, elsewhere by its .git file
    assert_eq!(out["summary"]["walk"]["worktrees_skipped"], 2);
    assert!(
        out["summary"]["walk"]["symlinks_not_followed"]
            .as_u64()
            .unwrap()
            >= 1
    );
    assert_eq!(idx["body"]["walk"]["inaccessible"][0], "locked");
}

#[test]
fn k03_ai_local_untracked_secret_named_and_linked_files_are_never_read() {
    let fx = fixture();
    scan(&fx);
    let idx = index(&fx);
    let a = layer_of(&idx, "a").unwrap();
    let records = paths(a, "records");
    assert!(records.iter().all(|p| p.starts_with(".ai/repo/")));
    assert!(!records
        .iter()
        .any(|p| p.contains("untracked") || p.contains(".ai/local")));
    let skipped: Vec<(String, String)> = a["skipped"]
        .as_array()
        .unwrap()
        .iter()
        .map(|s| {
            (
                s["path"].as_str().unwrap().into(),
                s["reason"].as_str().unwrap().into(),
            )
        })
        .collect();
    let want = |p: &str, r: &str| (p.to_string(), r.to_string());
    assert_eq!(
        skipped,
        [
            want(".ai/repo/credentials.md", "secret-name"),
            want(".ai/repo/gone.md", "unreadable"),
            want(".ai/repo/link.md", "symlink"),
        ]
    );
    for f in ["index.json", "index.body.json", "index.prev.json"] {
        if let Ok(t) = std::fs::read_to_string(fx.home.join("know").join(f)) {
            assert!(!t.contains(CANARY), "{f} carries what must not be read");
        }
    }
    let (_, layers, _) = sig(&fx, &["know", "layers"]);
    assert!(!layers.contains(CANARY));
}

fn sha256(bytes: &[u8]) -> String {
    let o = Command::new("shasum")
        .args(["-a", "256"])
        .stdin(std::process::Stdio::piped())
        .stdout(std::process::Stdio::piped())
        .spawn()
        .and_then(|mut c| {
            use std::io::Write;
            c.stdin.take().unwrap().write_all(bytes)?;
            c.wait_with_output()
        })
        .unwrap();
    String::from_utf8_lossy(&o.stdout)
        .split_whitespace()
        .next()
        .unwrap()
        .to_string()
}

fn tree(dir: &Path, out: &mut Vec<String>) {
    let Ok(rd) = std::fs::read_dir(dir) else {
        return;
    };
    let mut es: Vec<_> = rd.flatten().collect();
    es.sort_by_key(|e| e.path());
    for e in es {
        let p = e.path();
        let m = std::fs::symlink_metadata(&p).unwrap();
        if m.is_dir() {
            tree(&p, out);
        } else if m.is_file() {
            out.push(format!(
                "{} {}",
                p.display(),
                sha256(&std::fs::read(&p).unwrap())
            ));
        }
    }
}

#[test]
fn k04_the_index_is_deterministic_and_a_rescan_is_idempotent() {
    let fx = fixture();
    let mut before = vec![];
    tree(&fx.root, &mut before);
    let one = scan(&fx)["summary"]["digest"].clone();
    let body_one = std::fs::read(fx.home.join("know/index.body.json")).unwrap();
    let two = scan(&fx)["summary"]["digest"].clone();
    let body_two = std::fs::read(fx.home.join("know/index.body.json")).unwrap();
    assert_eq!(one, two);
    assert_eq!(body_one, body_two);
    let mut after = vec![];
    tree(&fx.root, &mut after);
    assert_eq!(before, after, "a scan writes nothing under the root");
    let idx = index(&fx);
    assert_eq!(idx["digest"].as_str().unwrap(), sha256(&body_two));
    assert!(!String::from_utf8_lossy(&body_two).contains("generated_at"));
    let prev = json(&std::fs::read_to_string(fx.home.join("know/index.prev.json")).unwrap());
    assert_eq!(prev["digest"], idx["digest"]);
    let check = Command::new("shasum")
        .args(["-a", "256", "-c", "index.sha256"])
        .current_dir(fx.home.join("know"))
        .output()
        .unwrap();
    assert!(check.status.success());
    use std::os::unix::fs::PermissionsExt;
    let mode = std::fs::metadata(fx.home.join("know/index.json"))
        .unwrap()
        .permissions()
        .mode();
    assert_eq!(mode & 0o777, 0o600);
}

#[test]
fn k05_rollback_restores_the_previous_index_and_an_edited_one_is_refused() {
    let fx = fixture();
    let (code, _, err) = sig(&fx, &["know", "layers"]);
    assert_eq!((code, err.contains("run `sig know scan` first")), (2, true));
    let first = scan(&fx)["summary"]["digest"].clone();
    let (code, _, err) = sig(&fx, &["know", "rollback"]);
    assert_eq!((code, err.contains("no previous index")), (2, true));
    let a = fx.root.join("a");
    write(
        &a.join(".ai/repo/adrs/0002-second.md"),
        "---\nid: adr-0002\nkind: adr\n---\n",
    );
    git(&fx, &a, &["add", ".ai/repo/adrs/0002-second.md"]);
    git(&fx, &a, &["commit", "-q", "-m", "second"]);
    let second = scan(&fx)["summary"]["digest"].clone();
    assert_ne!(first, second);
    let (code, out, _) = sig(&fx, &["know", "rollback"]);
    assert_eq!(code, 0);
    assert_eq!(json(&out)["rolled_back_to"], first);
    assert_eq!(index(&fx)["digest"], first);
    let body = std::fs::read(fx.home.join("know/index.body.json")).unwrap();
    assert_eq!(sha256(&body), first.as_str().unwrap());
    // an index edited by hand is refused
    let p = fx.home.join("know/index.json");
    let edited = std::fs::read_to_string(&p)
        .unwrap()
        .replace("\"personal\"", "\"public\"");
    std::fs::write(&p, edited).unwrap();
    let (code, _, err) = sig(&fx, &["know", "layers"]);
    assert_eq!((code, err.contains("digest mismatch")), (2, true), "{err}");
}

#[test]
fn k06_layers_lists_repositories_with_domains_and_counts() {
    let fx = fixture();
    let digest = scan(&fx)["summary"]["digest"].clone();
    let (code, out, err) = sig(&fx, &["know", "layers"]);
    assert_eq!(code, 0, "{err}");
    let v = json(&out);
    assert_eq!(v["digest"], digest);
    assert_eq!(v["domains"]["personal"], 4);
    let a = &v["layers"][0];
    assert_eq!(
        (a["repo"].clone(), a["domain"].clone()),
        ("a".into(), "personal".into())
    );
    assert_eq!(
        (a["records"].clone(), a["skipped"].clone()),
        (7.into(), 3.into())
    );
    assert_eq!(a["kinds"]["milestone"], 1);
    assert_eq!(a["errors"].as_array().unwrap().len(), 1);
}

#[test]
fn k07_the_default_domain_is_personal_and_the_default_root_is_dev() {
    let fx = fixture();
    // no roots, no domain rules: ~/dev, with HOME at the fixture's base
    let (code, out, err) = sig_env(&fx, &["know", "scan"], &[("HOME", &fx.base)]);
    assert_eq!(code, 0, "{err}");
    let v = json(&out);
    // printed with the home directory redacted
    assert_eq!(v["summary"]["roots"][0], "~/dev");
    assert!(!out.contains(fx.base.to_str().unwrap()));
    assert_eq!(v["summary"]["records_by_domain"]["personal"], 10);
    let idx = index(&fx);
    assert!(idx["body"]["layers"]
        .as_array()
        .unwrap()
        .iter()
        .all(|l| l["domain"] == "personal"
            && l["records"]
                .as_array()
                .unwrap()
                .iter()
                .all(|r| r["domain"] == "personal")));
}

#[test]
fn k08_a_glob_sends_repositories_to_a_client_domain_and_config_roots_are_read() {
    let fx = fixture();
    config(
        &fx,
        &format!(
            "knowledge:\n  roots: [\"{}\"]\n  domains:\n    - {{ glob: \"clients/*\", domain: acme }}\n    \
             - {{ glob: \"a\", domain: public }}\n",
            fx.root.display()
        ),
    );
    let (code, out, err) = sig(&fx, &["know", "scan"]);
    assert_eq!(code, 0, "{err}");
    assert_eq!(json(&out)["summary"]["records_by_domain"]["acme"], 1);
    let idx = index(&fx);
    let x1 = layer_of(&idx, "clients/x1").unwrap();
    assert_eq!(x1["domain"], "acme");
    assert_eq!(x1["records"][0]["domain"], "acme");
    assert_eq!(layer_of(&idx, "a").unwrap()["domain"], "public");
    assert_eq!(
        layer_of(&idx, "a/vendor/inner").unwrap()["domain"],
        "personal"
    );
    // the same root twice is read once
    let root = fx.root.display().to_string();
    let (_, out, _) = sig(&fx, &["know", "scan", "--root", &root, "--root", &root]);
    assert_eq!(json(&out)["summary"]["layers"], 4);
}

fn refused(fx: &Fx, knowledge: &str) -> String {
    config(fx, knowledge);
    let root = fx.root.display().to_string();
    let (code, out, err) = sig(fx, &["know", "scan", "--root", &root]);
    assert_eq!(code, 2, "{out}");
    assert!(
        !fx.home.join("know/index.json").exists(),
        "nothing is written"
    );
    err
}

#[test]
fn k09_a_client_repository_mapped_to_public_or_elsewhere_is_refused() {
    let fx = fixture();
    // by the rules alone: a public catch-all before the client rule
    let err = refused(
        &fx,
        "knowledge:\n  domains:\n    - { glob: \"*\", domain: public }\n    \
         - { glob: \"clients/*\", domain: acme }\n",
    );
    assert!(
        err.contains("client_to_public: knowledge.domains[0]"),
        "{err}"
    );
    // the name-class client domain is a client domain too
    let err = refused(
        &fx,
        "knowledge:\n  domains:\n    - { glob: \"clients/*\", domain: personal }\n    \
         - { glob: \"clients/x*\", domain: client }\n",
    );
    assert!(err.contains("client_to_personal"), "{err}");
    // by a repository both rules match, though neither glob matches the other's text
    let err = refused(
        &fx,
        "knowledge:\n  domains:\n    - { glob: \"c*\", domain: public }\n    \
         - { glob: \"*x1\", domain: acme }\n",
    );
    assert!(
        err.contains("client_to_public: repository clients/x1 matches `*x1` -> acme"),
        "{err}"
    );
    // a later rule for the same client is no conflict
    config(
        &fx,
        "knowledge:\n  domains:\n    - { glob: \"clients/*\", domain: acme }\n    \
         - { glob: \"clients/x1\", domain: acme }\n",
    );
    assert_eq!(
        sig(
            &fx,
            &["know", "scan", "--root", &fx.root.display().to_string()]
        )
        .0,
        0
    );
}

#[test]
fn k10_an_unknown_domain_is_refused() {
    let fx = fixture();
    let err = refused(
        &fx,
        "knowledge:\n  domains:\n    - { glob: \"a\", domain: nowhere }\n",
    );
    assert!(
        err.contains("unknown_domain: knowledge.domains[0] names `nowhere`"),
        "{err}"
    );
    // the default must be declared too
    config(&fx, "");
    let example = std::fs::read_to_string(fx.home.join("config.yaml")).unwrap();
    let without = example.replace("  personal: { flows_to: [personal] }\n", "");
    assert_ne!(without, example);
    std::fs::write(fx.home.join("config.yaml"), without).unwrap();
    let (code, _, err) = sig(
        &fx,
        &["know", "scan", "--root", &fx.root.display().to_string()],
    );
    assert_eq!(code, 2);
    assert!(
        err.contains("the default domain `personal` is not declared"),
        "{err}"
    );
}

#[test]
fn k11_arguments_are_checked() {
    let fx = fixture();
    let usage = sig(&fx, &["know"]);
    assert_eq!((usage.0, usage.2.contains("sig know scan")), (2, true));
    let unknown = sig(&fx, &["know", "scan", "--deep"]);
    assert!(
        unknown.2.contains("unknown argument --deep"),
        "{}",
        unknown.2
    );
    let bare = sig(&fx, &["know", "scan", "--root"]);
    assert!(bare.2.contains("--root needs a directory"), "{}", bare.2);
    let missing = sig(&fx, &["know", "scan", "--root", "/nonexistent-sig-root"]);
    assert!(missing.2.contains("/nonexistent-sig-root"), "{}", missing.2);
}

// --- sig ask ----------------------------------------------------------------------------------

/// Layers in every kind of domain, each answering the same question with its own marker: the
/// public site, the owner's notes, two clients, and one domain the configuration drops later.
fn ask_fixture() -> Fx {
    let fx = fixture();
    let doc = |marker: &str| {
        format!(
            "---\nid: {marker}\nkind: context\ntitle: Receptionist {marker}\n\
             description: The receptionist answers with {marker}.\n---\n\n# {marker}\n"
        )
    };
    for (rel, marker) in [
        ("pub", "publicmarker"),
        ("notes", "personalmarker"),
        ("clients/acme", "acmemarker"),
        ("clients/globex", "globexmarker"),
    ] {
        repo(
            &fx,
            rel,
            &[
                (".ai/manifest.yaml", "schema: ai-repository/v1\n"),
                (".ai/repo/knowledge/curated/answer.md", &doc(marker)),
                (
                    ".ai/repo/adrs/0001-why.md",
                    &format!("---\nid: adr-0001\nkind: adr\ntitle: Why {marker}\n---\n"),
                ),
            ],
        );
    }
    ask_config(&fx, "");
    fx
}

/// The example configuration with two named clients and the fixture's domain rules; `extra` is
/// appended to the `domains` map.
fn ask_config(fx: &Fx, extra: &str) {
    let example = std::fs::read_to_string(Path::new(SHARE).join("config.example.yaml")).unwrap();
    let head = &example[..example.find("\n# The knowledge base").unwrap()];
    let head = head.replace(
        "  public:   { flows_to: [public, personal, client] }\n",
        "  public:   { flows_to: [public, personal, client, acme, globex] }\n",
    );
    let head = head.replace(
        "  client:   { flows_to: [client] }\n",
        &format!(
            "  client:   {{ flows_to: [client] }}\n  acme:     {{ flows_to: [acme], class: client }}\n  \
             globex:   {{ flows_to: [globex], class: client }}\n{extra}"
        ),
    );
    write(
        &fx.home.join("config.yaml"),
        &format!(
            "{head}\nknowledge:\n  domains:\n    - {{ glob: \"clients/acme\", domain: acme }}\n    \
             - {{ glob: \"clients/globex\", domain: globex }}\n    \
             - {{ glob: \"pub\", domain: public }}\n    - {{ glob: \".\", domain: public }}\n"
        ),
    );
}

fn ask(fx: &Fx, args: &[&str]) -> Value {
    let mut all = vec!["ask"];
    all.extend(args);
    let (code, out, err) = sig(fx, &all);
    assert_eq!(code, 0, "{out}{err}");
    assert!(!out.contains(CANARY));
    json(&out)
}

fn fact_domains(v: &Value) -> Vec<String> {
    let mut d: Vec<String> = v["facts"]
        .as_array()
        .unwrap()
        .iter()
        .map(|f| f["domain"].as_str().unwrap().to_string())
        .collect();
    d.sort();
    d.dedup();
    d
}

fn refused_of<'a>(v: &'a Value, domain: &str) -> &'a Value {
    v["refused"]
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["domain"] == domain)
        .unwrap_or_else(|| panic!("{domain} is not reported refused: {v}"))
}

#[test]
fn k12_a_personal_record_never_reaches_a_public_audience() {
    let fx = ask_fixture();
    scan(&fx);
    let (code, out, err) = sig(
        &fx,
        &[
            "ask",
            "receptionist",
            "answers",
            "--audience",
            "public",
            "--limit",
            "50",
        ],
    );
    assert_eq!(code, 0, "{err}");
    let v = json(&out);
    assert_eq!(v["question"], "receptionist answers");
    assert_eq!(v["audience"], "public");
    assert_eq!(fact_domains(&v), ["public"]);
    assert_eq!(v["read"], serde_json::json!(["public"]));
    assert_eq!(
        v["facts"][0]["fact"],
        "The receptionist answers with publicmarker."
    );
    // nothing of the personal or client layers is in the answer, not even a client's name
    for hidden in ["personalmarker", "acme", "globex", "notes", "clients/"] {
        assert!(
            !out.contains(hidden),
            "{hidden} reached a public answer: {out}"
        );
    }
    // ... and each refused domain is reported with its reason and counts
    let personal = refused_of(&v, "personal");
    assert_eq!(
        personal["reason"],
        "flow_denied: personal may not flow to public"
    );
    // the personal default holds the base fixture's layers too: a, a/vendor/inner, notes, ...
    assert!(personal["records"].as_u64().unwrap() >= 2, "{personal}");
    let clients = refused_of(&v, "client");
    assert_eq!(
        clients["reason"],
        "flow_denied: client may not flow to public"
    );
    assert_eq!(
        (clients["layers"].clone(), clients["records"].clone()),
        (2.into(), 4.into())
    );
    // the default audience is public
    let default = ask(&fx, &["receptionist"]);
    assert_eq!(
        (default["audience"].clone(), fact_domains(&default)),
        ("public".into(), vec!["public".to_string()])
    );
}

#[test]
fn k13_a_client_record_reaches_only_its_client() {
    let fx = ask_fixture();
    scan(&fx);
    let acme = ask(
        &fx,
        &["receptionist", "--audience", "acme", "--limit", "50"],
    );
    assert_eq!(fact_domains(&acme), ["acme", "public"]);
    let text = acme.to_string();
    assert!(
        text.contains("acmemarker") && !text.contains("globex"),
        "{text}"
    );
    assert!(!text.contains("personalmarker"), "{text}");
    // the other client is refused, by its class and not its name
    assert_eq!(
        refused_of(&acme, "client")["reason"],
        "flow_denied: client may not flow to acme"
    );
    assert_eq!(refused_of(&acme, "client")["layers"], 1);
    assert!(refused_of(&acme, "personal")["reason"]
        .as_str()
        .unwrap()
        .starts_with("flow_denied"));
    // the client's records reach no other audience
    for audience in ["public", "personal", "globex", "client"] {
        let v = ask(
            &fx,
            &["acmemarker", "--audience", audience, "--limit", "50"],
        );
        assert!(v["facts"].as_array().unwrap().is_empty(), "{audience}: {v}");
        assert!(!v.to_string().contains("clients/acme"), "{audience}: {v}");
    }
    // the owner's own domain reads public and personal, never a client
    let personal = ask(
        &fx,
        &["receptionist", "--audience", "personal", "--limit", "50"],
    );
    assert_eq!(fact_domains(&personal), ["personal", "public"]);
}

#[test]
fn k14_every_fact_names_its_path() {
    let fx = ask_fixture();
    let root = fx.root.display().to_string();
    // a repository that is a root itself is cited by its file path alone
    let pub_root = fx.root.join("pub").display().to_string();
    let (code, out, err) = sig(&fx, &["know", "scan", "--root", &root, "--root", &pub_root]);
    assert_eq!(code, 0, "{out}{err}");
    let v = ask(
        &fx,
        &[
            "receptionist publicmarker",
            "acmemarker",
            "--audience",
            "acme",
            "--limit",
            "50",
        ],
    );
    let facts = v["facts"].as_array().unwrap();
    assert!(facts.len() >= 6, "{v}");
    for (i, f) in facts.iter().enumerate() {
        assert_eq!(f["rank"], i + 1);
        let path = f["path"].as_str().unwrap();
        let repo = f["repo"].as_str().unwrap();
        assert!(repo == "." || path.starts_with(&format!("{repo}/")), "{f}");
        let file = Path::new(f["root"].as_str().unwrap()).join(path);
        assert!(file.is_file(), "{f} names no file");
        let text = std::fs::read_to_string(&file).unwrap();
        assert!(text.contains(f["id"].as_str().unwrap()), "{f}");
        assert!(!f["fact"].as_str().unwrap().is_empty());
        assert!(f["score"].as_f64().unwrap() > 0.0);
    }
    let cited: Vec<&str> = facts.iter().map(|f| f["path"].as_str().unwrap()).collect();
    assert!(
        cited.contains(&".ai/repo/knowledge/curated/answer.md"),
        "{cited:?}"
    );
    assert!(
        cited.contains(&"pub/.ai/repo/knowledge/curated/answer.md"),
        "{cited:?}"
    );
    assert!(
        cited.contains(&"clients/acme/.ai/repo/adrs/0001-why.md"),
        "{cited:?}"
    );
    // ranked best first; a fact without a summary is its title
    let adr = facts.iter().find(|f| f["kind"] == "adr").unwrap();
    assert!(adr["fact"].as_str().unwrap().starts_with("Why "), "{adr}");
    let scores: Vec<f64> = facts.iter().map(|f| f["score"].as_f64().unwrap()).collect();
    assert!(scores.windows(2).all(|w| w[0] >= w[1]), "{scores:?}");
    // the answer is evidence: the files and refusals, the question only as its digest
    let run = v["run"].as_str().unwrap();
    let ev =
        std::fs::read_to_string(fx.home.join("evidence").join(format!("{run}.jsonl"))).unwrap();
    let line = json(ev.lines().next().unwrap());
    assert_eq!(line["step"], "know.ask");
    assert_eq!(line["facts"].as_array().unwrap().len(), facts.len());
    assert_eq!(line["facts"][0]["path"], facts[0]["path"]);
    assert_eq!(line["refused"], v["refused"]);
    assert!(!ev.contains("publicmarker") && line["question_sha256"].is_string());
}

#[test]
fn k15_ask_arguments_and_refusals() {
    let fx = ask_fixture();
    // no index yet
    let (code, _, err) = sig(&fx, &["ask", "receptionist"]);
    assert_eq!((code, err.contains("no index")), (2, true), "{err}");
    scan(&fx);
    let fails = |args: &[&str], says: &str| {
        let (code, out, err) = sig(&fx, args);
        assert_eq!(code, 2, "{args:?}: {out}");
        assert!(err.contains(says), "{args:?}: {err}");
    };
    fails(&["ask"], "sig ask <question>");
    fails(&["ask", "  "], "sig ask <question>");
    fails(
        &["ask", "x", "--audience", "nowhere"],
        "unknown_audience: `nowhere`",
    );
    fails(&["ask", "x", "--audience"], "--audience needs a domain");
    fails(
        &["ask", "x", "--limit", "0"],
        "--limit needs a number from 1 to 50",
    );
    fails(&["ask", "x", "--limit", "51"], "--limit needs a number");
    fails(&["ask", "x", "--limit"], "--limit needs a number");
    fails(&["ask", "x", "--deep"], "unknown argument --deep");
    // a limit caps the facts; a question nothing matches answers none, still with refusals
    let two = ask(
        &fx,
        &["receptionist", "--audience", "personal", "--limit", "2"],
    );
    assert_eq!(two["facts"].as_array().unwrap().len(), 2);
    let none = ask(&fx, &["nothingmatchesthis"]);
    assert!(none["facts"].as_array().unwrap().is_empty());
    assert!(!none["refused"].as_array().unwrap().is_empty());
    // a domain the configuration no longer declares is refused as undeclared, not dropped
    ask_config(&fx, "");
    let cfg = std::fs::read_to_string(fx.home.join("config.yaml")).unwrap();
    std::fs::write(
        fx.home.join("config.yaml"),
        cfg.replace("  globex:   { flows_to: [globex], class: client }\n", "")
            .replace(", acme, globex]", ", acme]"),
    )
    .unwrap();
    let v = ask(&fx, &["receptionist", "--audience", "public"]);
    let undeclared = refused_of(&v, "globex");
    assert_eq!(
        undeclared["reason"],
        "domain_undeclared: globex is not declared"
    );
    assert_eq!(undeclared["layers"], 1);
}
