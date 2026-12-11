//! The numbers and catalogues the site shows, derived at build time from the repository's
//! files, never typed: the OSINT providers ([`crate::providers`]), the API from the OpenAPI
//! document of the static JSON API the host generates ([`Facts::set_openapi`]), the LLM
//! backends from their definitions in `share/llm/backends/`, the declared tests from the Rust
//! sources, the crates from `crates/*/Cargo.toml`, and the revision from git.

use crate::fsutil;
use crate::providers::{self, Counts, Provider};
use regex::Regex;
use serde::Serialize;
use serde_json::Value;
use std::collections::BTreeSet;
use std::path::Path;

const HTTP_METHODS: [&str; 8] = [
    "get", "put", "post", "delete", "patch", "options", "head", "trace",
];

#[derive(Debug, Clone, Serialize)]
pub struct Facts {
    pub revision: String,
    pub repo_url: String,
    pub providers: Vec<Provider>,
    pub provider_counts: Counts,
    pub openapi: Value,
    pub api_operations: usize,
    pub api_paths: usize,
    pub rust_tests: usize,
    pub llm_backends: Vec<String>,
    /// The workspace's crates, as the Rust API reference lists them.
    pub crates: Vec<crate::rustdoc::Crate>,
}

/// The repository's URL: the workspace manifest's `repository`.
pub const REPO_URL: &str = env!("CARGO_PKG_REPOSITORY");

/// Every derived fact, for the repository at `root`.
pub fn derive(root: &Path) -> Result<Facts, String> {
    derive_with(root, None)
}

/// [`derive()`], naming `revision` (checked) instead of deriving it.
pub fn derive_with(root: &Path, revision: Option<&str>) -> Result<Facts, String> {
    let providers = providers::catalogue(root)?;
    Ok(Facts {
        revision: match revision {
            Some(sha) => check_revision(sha)?,
            None => self::revision(root)?,
        },
        repo_url: REPO_URL.into(),
        provider_counts: providers::counts(&providers),
        providers,
        api_operations: 0,
        api_paths: 0,
        openapi: Value::Null,
        rust_tests: count_matches(
            &root.join("crates"),
            &|n| n.ends_with(".rs"),
            &Regex::new(r"#\[test\]").unwrap(),
        )?,
        llm_backends: llm_backends(root)?,
        crates: crate::rustdoc::crates(root)?,
    })
}

impl Facts {
    /// The API's OpenAPI document (`api/openapi.json` of `sig api build`) and the numbers
    /// counted from it: operations and paths.
    pub fn set_openapi(&mut self, openapi: Value) {
        self.api_operations = count_operations(&openapi);
        self.api_paths = openapi["paths"].as_object().map_or(0, |p| p.len());
        self.openapi = openapi;
    }
}

/// The number of operations (path and HTTP method pairs) in an OpenAPI document.
pub fn count_operations(openapi: &Value) -> usize {
    openapi["paths"].as_object().map_or(0, |paths| {
        paths
            .values()
            .filter_map(Value::as_object)
            .map(|item| {
                item.keys()
                    .filter(|m| HTTP_METHODS.contains(&m.as_str()))
                    .count()
            })
            .sum()
    })
}

/// How many times `re` matches across the files under `dir` whose name `keep` accepts.
pub fn count_matches(dir: &Path, keep: &dyn Fn(&str) -> bool, re: &Regex) -> Result<usize, String> {
    let mut n = 0;
    for file in fsutil::files(dir, keep) {
        n += re.find_iter(&fsutil::read(&file)?).count();
    }
    Ok(n)
}

/// Where the LLM backends are defined, relative to the repository root.
pub const LLM_BACKENDS: &str = "share/llm/backends";

/// The production LLM backends: the `name` of each definition under [`LLM_BACKENDS`] (the
/// backends `sig llm` and sig-llm run), the test backend aside, sorted.
pub fn llm_backends(root: &Path) -> Result<Vec<String>, String> {
    let mut found = BTreeSet::new();
    for file in fsutil::files(&root.join(LLM_BACKENDS), &|n| n.ends_with(".yaml")) {
        let spec: Value = serde_yaml::from_str(&fsutil::read(&file)?)
            .map_err(|e| format!("{}: {e}", file.display()))?;
        let name = spec["name"]
            .as_str()
            .ok_or_else(|| format!("{}: no name", file.display()))?;
        if name != "test" {
            found.insert(name.to_string());
        }
    }
    Ok(found.into_iter().collect())
}

/// The 40-hex commit the site is built from: `GITHUB_SHA` in GitHub Actions, else
/// `git rev-parse HEAD` at `root`.
pub fn revision(root: &Path) -> Result<String, String> {
    let sha = match std::env::var("GITHUB_SHA") {
        Ok(s) if !s.is_empty() => s,
        _ => git_head(root)?,
    };
    check_revision(&sha)
}

/// The value itself when it is a lower-case 40-hex commit.
pub fn check_revision(sha: &str) -> Result<String, String> {
    if sha.len() == 40
        && sha
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
    {
        Ok(sha.into())
    } else {
        Err(format!("not a commit: {sha}"))
    }
}

fn git_head(root: &Path) -> Result<String, String> {
    let out = std::process::Command::new("git")
        .args(["rev-parse", "HEAD"])
        .current_dir(root)
        .output()
        .map_err(|e| format!("git: {e}"))?;
    if !out.status.success() {
        return Err(format!(
            "git rev-parse HEAD: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        ));
    }
    Ok(String::from_utf8_lossy(&out.stdout).trim().into())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn operations_count_methods_only() {
        let spec = json!({"paths": {
            "/a": {"get": {}, "post": {}, "parameters": []},
            "/b": {"delete": {}, "summary": "x"}
        }});
        assert_eq!(count_operations(&spec), 3);
        assert_eq!(count_operations(&json!({})), 0);
    }

    #[test]
    fn llm_backends_skip_the_test_backend() {
        let tmp = tempfile::tempdir().unwrap();
        let dir = tmp.path().join(LLM_BACKENDS);
        for name in ["openai", "test", "anthropic"] {
            fsutil::write(&dir.join(format!("{name}.yaml")), format!("name: {name}\n")).unwrap();
        }
        fsutil::write(&dir.join("README.md"), "not a backend").unwrap();
        assert_eq!(llm_backends(tmp.path()).unwrap(), ["anthropic", "openai"]);
        fsutil::write(&dir.join("bad.yaml"), "title: no name\n").unwrap();
        assert!(llm_backends(tmp.path()).unwrap_err().contains("no name"));
        fsutil::write(&dir.join("bad.yaml"), "[unclosed\n").unwrap();
        assert!(llm_backends(tmp.path()).is_err());
        let repo = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        assert!(llm_backends(&repo)
            .unwrap()
            .contains(&"anthropic".to_string()));
    }

    #[test]
    fn matches_are_counted_across_files_and_dot_dirs_are_skipped() {
        let tmp = tempfile::tempdir().unwrap();
        let t = tmp.path();
        fsutil::write(&t.join("a.rs"), "#[test]\nfn a() {}\n#[test]\nfn b() {}\n").unwrap();
        fsutil::write(&t.join("sub/b.rs"), "#[test]\n").unwrap();
        fsutil::write(&t.join(".hidden/c.rs"), "#[test]\n").unwrap();
        fsutil::write(&t.join("notes.md"), "#[test]\n").unwrap();
        let re = Regex::new(r"#\[test\]").unwrap();
        assert_eq!(count_matches(t, &|n| n.ends_with(".rs"), &re).unwrap(), 3);
    }

    #[test]
    fn a_revision_must_be_a_40_hex_commit() {
        let sha = "0123456789abcdef0123456789abcdef01234567";
        assert_eq!(check_revision(sha).unwrap(), sha);
        assert_eq!(
            check_revision("not-a-sha").unwrap_err(),
            "not a commit: not-a-sha"
        );
        assert!(check_revision(&sha.to_uppercase()).is_err());
    }

    #[test]
    fn the_repository_revision_is_its_head() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let rev = git_head(&root).unwrap();
        assert!(check_revision(&rev).is_ok());
        assert!(git_head(Path::new("/")).is_err());
    }

    #[test]
    fn the_api_numbers_are_counted_from_the_document_set() {
        let mut f = derive_with(
            &Path::new(env!("CARGO_MANIFEST_DIR")).join("../.."),
            Some("0123456789abcdef0123456789abcdef01234567"),
        )
        .unwrap();
        assert_eq!((f.api_operations, f.api_paths), (0, 0));
        f.set_openapi(json!({"paths": {"/a.json": {"get": {}}, "/b.json": {"get": {}}}}));
        assert_eq!((f.api_operations, f.api_paths), (2, 2));
        assert_eq!(f.openapi["paths"]["/a.json"], json!({"get": {}}));
    }
}
