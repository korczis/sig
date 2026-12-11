//! The static GitHub Pages site of SIG (`.ai/repo/adrs/0003`), built by `sig site build`.
//!
//! port: Sig.Site.**, Mix.Tasks.Site.**
//!
//! It writes a complete site: the landing page with numbers derived from the repository
//! ([`facts`]), the provider catalogue as a page and as `api/providers.json`, the OpenAPI
//! document (`share/api/openapi.json`) with Swagger UI, the ADRs of both collections
//! ([`adrs`]), the ExDoc output under `docs/api/`, an interactive demo of `sig_core.wasm`,
//! the port ledger (`port/`, `api/port.json`), a live blackboard on the wasm core
//! (`blackboard/`), `revision.txt` (the commit) and `.nojekyll`. Every internal link is checked against the
//! output under the base path ([`link_check`]), the ExDoc pages included: a broken one fails
//! the build.
//!
//! Nothing here asks the BEAM: what `mix site.build` read from the running application
//! (provider registry, API spec, router, LLM backend modules) is read from files.

pub mod adrs;
pub mod assets;
pub mod facts;
#[doc(hidden)]
pub mod fixture;
pub mod fsutil;
pub mod link_check;
pub mod pages;
pub mod port;
pub mod providers;

use serde::Serialize;
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

/// The base path GitHub Pages serves the site under.
pub const DEFAULT_BASE: &str = "/sig/";

/// What to build. `docs` is the ExDoc output; `ledger` the port ledger
/// (`sig.port.ledger/v1`), which the host computes in-process.
#[derive(Debug, Clone)]
pub struct Options {
    pub root: PathBuf,
    pub out: PathBuf,
    pub base: String,
    pub docs: PathBuf,
    pub ledger: Value,
    /// The commit to name; `None` derives it (`GITHUB_SHA`, else `git rev-parse HEAD`).
    pub revision: Option<String>,
}

impl Options {
    /// The defaults of `sig site build` for a repository root: `_site`, `/sig/`,
    /// `priv/static/docs/api`.
    pub fn new(root: &Path, ledger: Value) -> Options {
        Options {
            root: root.to_path_buf(),
            out: root.join("_site"),
            base: DEFAULT_BASE.into(),
            docs: root.join("priv/static/docs/api"),
            ledger,
            revision: None,
        }
    }
}

/// What a build wrote.
#[derive(Debug, Serialize)]
pub struct Summary {
    pub out: PathBuf,
    pub base: String,
    pub pages: Vec<String>,
    pub facts: facts::Facts,
    pub adrs: usize,
    pub wasm: assets::Wasm,
}

/// Builds the site into `opts.out` (emptied first). Fails on a missing input or a broken
/// internal link.
pub fn build(opts: &Options) -> Result<Summary, String> {
    let base = normalize_base(&opts.base);
    let out = &opts.out;
    if out.exists() {
        std::fs::remove_dir_all(out).map_err(|e| format!("{}: {e}", out.display()))?;
    }
    fsutil::mkdir(out)?;

    let facts = facts::derive_with(&opts.root, opts.revision.as_deref())?;
    let federation = assets::federation(&opts.root)?;
    assets::copy_docs(
        &opts.docs,
        &out.join("docs/api"),
        &format!("{base}docs/api/"),
        &assets::project_version(&opts.root)?,
    )?;
    assets::stylesheet(&opts.root, out)?;
    assets::scripts(&opts.root, out)?;
    let wasm = assets::wasm(&opts.root, out)?;
    let adrs = adrs::discover(&opts.root)?;

    let ctx = pages::Ctx {
        base: base.clone(),
        facts: &facts,
        adrs: &adrs,
        federation: &federation,
        wasm: &wasm,
        ledger: &opts.ledger,
    };
    let written = pages::write_all(&ctx, out)?;
    write_data(out, &facts, &federation, &opts.ledger)?;

    // every page, ExDoc's included: an extras link to a file ExDoc does not publish points at
    // its GitHub URL in the Markdown source, so a relative one that names nothing is a defect
    link_check::ensure(&link_check::run(out, &base)?)?;

    Ok(Summary {
        out: out.clone(),
        base,
        pages: written,
        adrs: adrs.len(),
        facts,
        wasm,
    })
}

fn write_data(
    out: &Path,
    facts: &facts::Facts,
    federation: &Value,
    ledger: &Value,
) -> Result<(), String> {
    json_file(&out.join("api/openapi.json"), &facts.openapi)?;
    json_file(
        &out.join("api/providers.json"),
        &json!({
            "generated_from": providers::GENERATED_FROM,
            "revision": facts.revision,
            "counts": facts.provider_counts,
            "providers": facts.providers,
        }),
    )?;
    json_file(&out.join("api/port.json"), ledger)?;
    json_file(&out.join("wasm/federation.json"), federation)?;
    fsutil::write(&out.join("revision.txt"), format!("{}\n", facts.revision))?;
    fsutil::write(&out.join(".nojekyll"), "")?;
    Ok(())
}

fn json_file(file: &Path, data: &impl Serialize) -> Result<(), String> {
    let text = serde_json::to_string_pretty(data).map_err(|e| e.to_string())?;
    fsutil::write(file, text)
}

/// The base path in the form links need: one leading and one trailing slash.
///
/// ```
/// assert_eq!(sig_site::normalize_base("sig"), "/sig/");
/// assert_eq!(sig_site::normalize_base("/"), "/");
/// ```
pub fn normalize_base(base: &str) -> String {
    match base.trim_matches('/') {
        "" => "/".into(),
        path => format!("/{path}/"),
    }
}
