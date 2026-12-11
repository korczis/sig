//! The numbers and catalogues the site shows, derived at build time from the repository's
//! files, never typed: the OSINT providers ([`crate::providers`]), the API from the OpenAPI
//! document of the static JSON API the host generates ([`Facts::set_openapi`]), the LiveView
//! routes from `lib/sig_web/router.ex`, the LLM backends from the module
//! names under `lib/`, the declared tests from the test sources, and the revision from git.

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

/// The live routes `live_dashboard "/path"` adds (Phoenix.LiveDashboard.Router): the path,
/// `/:page` and `/:node/:page`.
const LIVE_DASHBOARD_ROUTES: [&str; 3] = ["", "/:page", "/:node/:page"];

#[derive(Debug, Clone, Serialize)]
pub struct Facts {
    pub revision: String,
    pub repo_url: String,
    pub providers: Vec<Provider>,
    pub provider_counts: Counts,
    pub openapi: Value,
    pub api_operations: usize,
    pub api_paths: usize,
    pub exunit_tests: usize,
    pub rust_tests: usize,
    pub liveview_routes: usize,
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
    let lib = root.join("lib");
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
        exunit_tests: count_matches(
            &root.join("test"),
            &|n| n.ends_with("_test.exs"),
            &Regex::new(r#"(?m)^\s*(test|property)\s+""#).unwrap(),
        )?,
        rust_tests: count_matches(
            &root.join("crates"),
            &|n| n.ends_with(".rs"),
            &Regex::new(r"#\[test\]").unwrap(),
        )?,
        liveview_routes: liveview_routes(&fsutil::read(&lib.join("sig_web/router.ex"))?),
        llm_backends: llm_backends(&lib)?,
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

/// The distinct LiveView paths a router source declares: `live "/path"` under the prefixes of
/// the enclosing `scope "/prefix"` blocks, plus the routes of `live_dashboard`. Routes behind
/// `if Application.compile_env(:sig, :dev_routes)` count, as in the dev build the site was
/// built from before.
pub fn liveview_routes(router: &str) -> usize {
    let scope = Regex::new(r#"^scope\s+"([^"]*)""#).unwrap();
    let live = Regex::new(r#"^live\s+"([^"]*)""#).unwrap();
    let dashboard = Regex::new(r#"^live_dashboard\s+"([^"]*)""#).unwrap();
    let mut stack: Vec<String> = vec![];
    let mut paths = BTreeSet::new();
    let join = |stack: &[String], path: &str| {
        let mut full: String = stack.concat();
        full.push_str(path);
        full.replace("//", "/")
    };
    for line in router.lines() {
        let line = line.trim();
        if line.starts_with('#') {
            continue;
        }
        if let Some(c) = scope.captures(line) {
            stack.push(c[1].to_string());
        } else if line == "end" {
            stack.pop();
        } else if line.ends_with(" do") || line == "do" {
            stack.push(String::new());
        } else if let Some(c) = live.captures(line) {
            paths.insert(join(&stack, &c[1]));
        } else if let Some(c) = dashboard.captures(line) {
            for suffix in LIVE_DASHBOARD_ROUTES {
                paths.insert(join(&stack, &format!("{}{suffix}", &c[1])));
            }
        }
    }
    paths.len()
}

/// The production LLM backends: the `Sig.LLM.Impl.*Backend` modules under `lib`, the test
/// backend aside, sorted.
pub fn llm_backends(lib: &Path) -> Result<Vec<String>, String> {
    let re = Regex::new(r"(?m)^\s*defmodule\s+Sig\.LLM\.Impl\.(\w+)Backend\s+do").unwrap();
    let mut found = BTreeSet::new();
    for file in fsutil::files(lib, &|n| n.ends_with(".ex")) {
        for c in re.captures_iter(&fsutil::read(&file)?) {
            if &c[1] != "Test" {
                found.insert(c[1].to_string());
            }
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
    fn liveview_routes_follow_scopes_and_count_distinct_paths() {
        let router = r#"
  scope "/", SigWeb do
    pipe_through :browser
    live "/osint", OsintLive.Index, :index
    live "/osint", OsintLive.Index, :again
    # live "/commented", X
    live "/labs/:category", LabsLive.Index, :category
  end

  scope "/api", SigWeb do
    get "/x", C, :x
  end

  if Application.compile_env(:sig, :dev_routes) do
    scope "/dev" do
      live_dashboard "/dashboard", metrics: SigWeb.Telemetry
      live "/ide", SigWeb.IDELive.Workspace, :index
    end
    scope "/", SigWeb do
      live "/osint", Dup, :index
    end
  end
"#;
        // /osint, /labs/:category, /dev/ide, and the three dashboard routes
        assert_eq!(liveview_routes(router), 6);
    }

    #[test]
    fn llm_backends_skip_the_test_backend() {
        let tmp = tempfile::tempdir().unwrap();
        let lib = tmp.path().join("lib");
        for (f, m) in [
            ("a.ex", "Sig.LLM.Impl.OpenAIBackend"),
            ("b.ex", "Sig.LLM.Impl.TestBackend"),
            ("c.ex", "Sig.LLM.Impl.Helper"),
            ("d.ex", "Sig.LLM.Impl.AnthropicBackend"),
        ] {
            fsutil::write(&lib.join(f), format!("defmodule {m} do\nend\n")).unwrap();
        }
        assert_eq!(llm_backends(&lib).unwrap(), ["Anthropic", "OpenAI"]);
    }

    #[test]
    fn matches_are_counted_across_files_and_dot_dirs_are_skipped() {
        let tmp = tempfile::tempdir().unwrap();
        let t = tmp.path();
        fsutil::write(
            &t.join("a_test.exs"),
            "  test \"one\"\n  property \"two\"\n",
        )
        .unwrap();
        fsutil::write(&t.join("sub/b_test.exs"), "test \"three\" do\n").unwrap();
        fsutil::write(&t.join(".hidden/c_test.exs"), "test \"no\"\n").unwrap();
        fsutil::write(&t.join("helper.exs"), "test \"no\"\n").unwrap();
        let re = Regex::new(r#"(?m)^\s*(test|property)\s+""#).unwrap();
        assert_eq!(
            count_matches(t, &|n| n.ends_with("_test.exs"), &re).unwrap(),
            3
        );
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
