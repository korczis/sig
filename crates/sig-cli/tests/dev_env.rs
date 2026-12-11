//! `sig dev doctor --env` end to end (the port of `mix env.check`): a fixture repository, the
//! fixture contract `tests/fixtures/dev_env/environment.yaml` (every kind of check), a PATH of
//! fake tools, and an environment built per case from nothing. The verdicts and messages are
//! those of the Elixir task; a variable's value never reaches the output, and the fixture's
//! `.envrc` (which would write a canary file) is never run. The last test runs the
//! repository's own contract, `share/dev/environment.yaml`, over this checkout.

use serde_json::Value;
use std::path::{Path, PathBuf};
use std::process::Command;

const CANARY: &str = "s3cr3t-db-password-never-shown";
const SPEC: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/tests/fixtures/dev_env/environment.yaml"
);
const TOOLS: [&str; 5] = ["elixir", "mix", "psql", "git", "cargo"];

struct Fx {
    _tmp: tempfile::TempDir,
    base: PathBuf,
    root: PathBuf,
    bin: PathBuf,
}

fn fx() -> Fx {
    let tmp = tempfile::tempdir().unwrap();
    let base = std::fs::canonicalize(tmp.path()).unwrap();
    let root = base.join("repo");
    let bin = base.join("bin");
    for d in [
        "lib", "config", "priv", "crates", "share", "test", "assets", "deps", "_build",
    ] {
        std::fs::create_dir_all(root.join(d)).unwrap();
    }
    for f in [
        "mix.exs",
        "config/config.exs",
        "Cargo.toml",
        ".envrc.local",
        "config/dev.exs",
        "config/test.exs",
        "config/prod.exs",
    ] {
        std::fs::write(root.join(f), "x").unwrap();
    }
    std::fs::write(
        root.join(".envrc"),
        format!("touch {}\n", base.join("envrc-ran").display()),
    )
    .unwrap();
    std::fs::create_dir_all(&bin).unwrap();
    for t in TOOLS {
        tool(&bin, t, 0o755);
    }
    Fx {
        _tmp: tmp,
        base,
        root,
        bin,
    }
}

fn tool(bin: &Path, name: &str, mode: u32) {
    use std::os::unix::fs::PermissionsExt;
    let p = bin.join(name);
    std::fs::write(&p, "#!/bin/sh\nexit 0\n").unwrap();
    std::fs::set_permissions(&p, std::fs::Permissions::from_mode(mode)).unwrap();
}

const GOOD_ENV: [(&str, &str); 3] = [
    ("MIX_ENV", "dev"),
    (
        "DATABASE_URL",
        "ecto://sig:s3cr3t-db-password-never-shown@localhost:5432/sig_dev",
    ),
    ("SECRET_KEY_BASE", "s3cr3t-db-password-never-shown"),
];

impl Fx {
    fn doctor(&self, env: &[(&str, &str)], args: &[&str]) -> (i32, String, String) {
        let o = Command::new(env!("CARGO_BIN_EXE_sig"))
            .args(["dev", "doctor", "--env", "--root"])
            .arg(&self.root)
            .args(if args.contains(&"--spec") {
                vec![]
            } else {
                vec!["--spec", SPEC]
            })
            .args(args)
            .env_clear()
            // cargo llvm-cov's profile path, so the child's coverage is not lost in the cwd
            .envs(std::env::var_os("LLVM_PROFILE_FILE").map(|v| ("LLVM_PROFILE_FILE", v)))
            .env("PATH", &self.bin)
            .env("HOME", &self.base)
            .env("SIG_HOME", self.base.join("sighome"))
            .envs(env.iter().copied())
            .output()
            .unwrap();
        let (out, err) = (
            String::from_utf8_lossy(&o.stdout).into_owned(),
            String::from_utf8_lossy(&o.stderr).into_owned(),
        );
        assert!(!out.contains(CANARY) && !err.contains(CANARY), "{out}{err}");
        assert!(!self.base.join("envrc-ran").exists(), ".envrc was run");
        (o.status.code().unwrap_or(-1), out, err)
    }

    fn json(&self, env: &[(&str, &str)], args: &[&str]) -> (i32, Value) {
        let (code, out, err) = self.doctor(env, args);
        let v = serde_json::from_str(&out).unwrap_or_else(|e| panic!("{e}: {out}{err}"));
        (code, v)
    }
}

fn result<'a>(v: &'a Value, id: &str) -> &'a Value {
    v["results"]
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["id"] == id)
        .unwrap()
}

fn verdict(v: &Value, id: &str) -> (String, String, Vec<String>) {
    let r = result(v, id);
    (
        r["status"].as_str().unwrap().into(),
        r["message"].as_str().unwrap().into(),
        r["issues"]
            .as_array()
            .unwrap()
            .iter()
            .map(|i| i.as_str().unwrap().to_string())
            .collect(),
    )
}

#[test]
fn a_complete_environment_passes_every_check() {
    let f = fx();
    let (code, v) = f.json(&GOOD_ENV, &["--strict"]);
    assert_eq!(code, 0, "{v:#}");
    assert_eq!(v["outcome"], "completed");
    assert_eq!(
        v["summary"],
        serde_json::json!({"total_checks": 5, "passed": 5, "warnings": 0, "failed": 0})
    );
    assert_eq!(verdict(&v, "database").1, "Database configuration is valid");
    assert_eq!(verdict(&v, "tools").1, "All required tools are available");
    assert_eq!(
        verdict(&v, "files").1,
        "All required configuration files are present"
    );
    assert_eq!(
        verdict(&v, "directories").1,
        "Directory structure is complete"
    );
}

#[test]
fn missing_required_variables_fail_and_optional_ones_only_with_strict() {
    let f = fx();
    let (code, v) = f.json(&[("DATABASE_URL", "ecto://h/db")], &[]);
    assert_eq!(code, 10);
    assert_eq!(
        verdict(&v, "variables"),
        (
            "error".into(),
            "Missing 1 required environment variables".into(),
            vec!["Missing required environment variables: MIX_ENV".into()]
        )
    );

    let env = [("MIX_ENV", "dev"), ("DATABASE_URL", "ecto://h/db")];
    let (code, v) = f.json(&env, &[]);
    assert_eq!(code, 0);
    assert_eq!(verdict(&v, "variables").0, "ok");
    let (code, v) = f.json(&env, &["--strict"]);
    assert_eq!(code, 10);
    assert_eq!(
        verdict(&v, "variables"),
        (
            "warning".into(),
            "Missing 1 optional environment variables".into(),
            vec!["Missing optional vars: SECRET_KEY_BASE".into()]
        )
    );
    assert_eq!(
        v["next"],
        "--strict: resolve the warnings (results[].issues)"
    );
}

#[test]
fn the_database_url_is_judged_by_its_scheme_and_never_printed() {
    let f = fx();
    let bad = format!("postgres://sig:{CANARY}@localhost/sig_dev");
    let (code, v) = f.json(&[("MIX_ENV", "dev"), ("DATABASE_URL", &bad)], &[]);
    assert_eq!(code, 10);
    assert_eq!(
        verdict(&v, "database"),
        (
            "error".into(),
            "Invalid DATABASE_URL format".into(),
            vec![
                "DATABASE_URL should be in format: ecto://user:password@host:port/database".into()
            ]
        )
    );
    let (_, v) = f.json(&[("MIX_ENV", "dev")], &[]);
    assert_eq!(
        verdict(&v, "database"),
        (
            "error".into(),
            "DATABASE_URL environment variable not set".into(),
            vec!["DATABASE_URL is required for database connectivity".into()]
        )
    );
}

#[test]
fn a_tool_missing_or_not_executable_is_an_error() {
    let f = fx();
    std::fs::remove_file(f.bin.join("psql")).unwrap();
    tool(&f.bin, "cargo", 0o644);
    let (code, v) = f.json(&GOOD_ENV, &[]);
    assert_eq!(code, 10);
    assert_eq!(
        verdict(&v, "tools"),
        (
            "error".into(),
            "Missing 2 required tools".into(),
            vec!["Missing tools: PostgreSQL client, Rust build tool".into()]
        )
    );
}

#[test]
fn files_and_directories_required_are_errors_optional_are_warnings() {
    let f = fx();
    std::fs::remove_file(f.root.join(".envrc.local")).unwrap();
    std::fs::remove_dir(f.root.join("_build")).unwrap();
    std::fs::write(f.root.join("_build"), "a file, not a directory").unwrap();
    let (code, v) = f.json(&GOOD_ENV, &[]);
    assert_eq!(code, 0, "warnings alone pass without --strict");
    assert_eq!(
        verdict(&v, "files"),
        (
            "warning".into(),
            "Missing 1 optional configuration files".into(),
            vec!["Missing optional files: .envrc.local".into()]
        )
    );
    assert_eq!(
        verdict(&v, "directories"),
        (
            "warning".into(),
            "Missing 1 optional directories".into(),
            vec!["Missing optional directories: _build".into()]
        )
    );
    assert_eq!(f.json(&GOOD_ENV, &["--strict"]).0, 10);

    std::fs::remove_file(f.root.join("mix.exs")).unwrap();
    std::fs::remove_dir(f.root.join("priv")).unwrap();
    let (code, v) = f.json(&GOOD_ENV, &[]);
    assert_eq!(code, 10);
    assert_eq!(
        verdict(&v, "files"),
        (
            "error".into(),
            "Missing 1 required configuration files".into(),
            vec!["Missing files: mix.exs".into()]
        )
    );
    assert_eq!(
        verdict(&v, "directories"),
        (
            "error".into(),
            "Missing 1 required directories".into(),
            vec!["Missing directories: priv".into()]
        )
    );
    assert_eq!(v["summary"]["failed"], 2);
}

#[test]
fn a_contract_is_refused_when_malformed_and_flags_need_env() {
    let f = fx();
    let spec = f.base.join("env.yaml");
    std::fs::write(&spec, "version: 2\nchecks: []\n").unwrap();
    let (code, _, err) = f.doctor(&GOOD_ENV, &["--spec", spec.to_str().unwrap()]);
    assert_eq!(code, 2);
    assert!(err.contains("version 2"), "{err}");

    std::fs::write(
        &spec,
        "version: 1\nchecks:\n  - {id: x, title: X, files: {required: [a]}, directories: {}}\n",
    )
    .unwrap();
    let (code, _, err) = f.doctor(&GOOD_ENV, &["--spec", spec.to_str().unwrap()]);
    assert_eq!(code, 2);
    assert!(err.contains("exactly one of"), "{err}");

    std::fs::write(
        &spec,
        "version: 1\nchecks:\n  - {id: v, title: V, variables: {required: [ONLY_THIS]}}\n",
    )
    .unwrap();
    let (code, v) = f.json(&[("ONLY_THIS", "1")], &["--spec", spec.to_str().unwrap()]);
    assert_eq!((code, v["summary"]["total_checks"].as_u64()), (0, Some(1)));

    let o = Command::new(env!("CARGO_BIN_EXE_sig"))
        .args(["dev", "doctor", "--strict"])
        .env("SIG_HOME", f.base.join("sighome"))
        .output()
        .unwrap();
    assert_eq!(o.status.code(), Some(2));
    assert!(String::from_utf8_lossy(&o.stderr).contains("--strict needs --env"));
    let (code, _, err) = f.doctor(&GOOD_ENV, &["--root-dir", "x"]);
    assert_eq!(code, 2);
    assert!(err.contains("unknown option --root-dir"), "{err}");
}

#[test]
fn the_repositorys_contract_is_the_rust_workspace() {
    let tmp = tempfile::tempdir().unwrap();
    let bin = tmp.path().join("bin");
    std::fs::create_dir_all(&bin).unwrap();
    for t in ["cargo", "git", "node", "yarn"] {
        tool(&bin, t, 0o755);
    }
    let repo = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");
    let o = Command::new(env!("CARGO_BIN_EXE_sig"))
        .args(["dev", "doctor", "--env", "--root", repo])
        .env_clear()
        .envs(std::env::var_os("LLVM_PROFILE_FILE").map(|v| ("LLVM_PROFILE_FILE", v)))
        .env("PATH", &bin)
        .env("HOME", tmp.path())
        .env("SIG_HOME", tmp.path().join("sighome"))
        .output()
        .unwrap();
    let v: Value = serde_json::from_slice(&o.stdout)
        .unwrap_or_else(|e| panic!("{e}: {}", String::from_utf8_lossy(&o.stderr)));
    let ids: Vec<&str> = v["results"]
        .as_array()
        .unwrap()
        .iter()
        .map(|r| r["id"].as_str().unwrap())
        .collect();
    assert_eq!(ids, ["variables", "tools", "files", "directories"]);
    for id in ["variables", "tools"] {
        assert_eq!(result(&v, id)["status"], "ok", "{id}: {v}");
    }
    // A fresh checkout has no .envrc.local, target/ or node_modules yet: warnings at most.
    for id in ["files", "directories"] {
        assert_ne!(result(&v, id)["status"], "error", "{id}: {v}");
    }
    assert_eq!(o.status.code(), Some(0), "{v}");
    let text = v.to_string();
    for gone in ["MIX_ENV", "DATABASE_URL", "mix.exs", "elixir"] {
        assert!(!text.contains(gone), "{gone} in {text}");
    }
}
