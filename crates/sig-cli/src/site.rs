//! `sig site build`: the static GitHub Pages site (`crates/sig-site`), with the port ledger
//! computed in-process from `share/port/map.yaml` and the static JSON API generated in-process
//! by [`crate::api`] (`api/`: health with the commit, the OSINT providers, the ledger, the
//! OpenAPI document), checked against its own OpenAPI schemas before the site is written.
//!
//! ```text
//! sig site build [--root DIR] [--out DIR] [--base PATH] [--docs DIR]
//! ```
//!
//! Defaults: the repository (`$SIG_ROOT`, else this checkout), `_site` under it, `/sig/`, and
//! the rustdoc output `target/doc`. Needs the site packages (`yarn install` in `assets/`),
//! Rust with the `wasm32-unknown-unknown` target and Node (`scripts/wasm.sh`), curl
//! (`scripts/tailwind.sh` fetches the pinned tailwind CLI once) and the workspace's rustdoc
//! (`cargo doc --no-deps --workspace`).
//! Exit 0 built, 1 a build failure (a broken internal link among them), 2 usage.

use std::path::PathBuf;
use std::process::ExitCode;

pub const USAGE: &str =
    "usage:\n  sig site build [--root DIR] [--out DIR] [--base PATH] [--docs DIR]";

pub fn main(args: &[String]) -> ExitCode {
    match args.first().map(String::as_str) {
        Some("build") => {}
        _ => {
            eprintln!("sig: {USAGE}");
            return ExitCode::from(2);
        }
    }
    let opts = match parse(&args[1..]) {
        Ok(o) => o,
        Err(e) => {
            eprintln!("sig: {e}");
            return ExitCode::from(2);
        }
    };
    match build(opts) {
        Ok(report) => {
            print!("{report}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("sig site: {e}");
            ExitCode::from(1)
        }
    }
}

fn parse(args: &[String]) -> Result<sig_site::Options, String> {
    let mut root: PathBuf = crate::port::default_root();
    let (mut out, mut base, mut docs) = (None, None, None);
    let mut it = args.iter();
    while let Some(a) = it.next() {
        let mut value = || {
            it.next()
                .cloned()
                .ok_or_else(|| format!("{a} needs a value\n{USAGE}"))
        };
        match a.as_str() {
            "--root" => root = value()?.into(),
            "--out" => out = Some(PathBuf::from(value()?)),
            "--base" => base = Some(value()?),
            "--docs" => docs = Some(PathBuf::from(value()?)),
            _ => return Err(format!("unknown argument {a}\n{USAGE}")),
        }
    }
    let cwd = std::env::current_dir().map_err(|e| e.to_string())?;
    let mut o = sig_site::Options::new(&root, serde_json::Value::Null);
    if let Some(out) = out {
        o.out = cwd.join(out);
    }
    if let Some(base) = base {
        o.base = base;
    }
    if let Some(docs) = docs {
        o.docs = cwd.join(docs);
    }
    Ok(o)
}

fn build(mut opts: sig_site::Options) -> Result<String, String> {
    let ledger = crate::port::status(&opts.root, &opts.root.join("share/port/map.yaml"))?;
    opts.ledger = serde_json::to_value(&ledger).map_err(|e| e.to_string())?;
    // one commit names the site (revision.txt) and the API (health.json, index.json)
    let revision = sig_site::facts::revision(&opts.root)?;
    opts.revision = Some(revision.clone());
    let registry = crate::osint::load(&opts.root.join("share/osint/providers"))?;
    let api = crate::api::files(&crate::api::Inputs {
        registry: &registry,
        ledger: &opts.ledger,
        revision: &revision,
        base: &sig_site::normalize_base(&opts.base),
    })?;
    crate::api::check(&api)?;
    opts.api = api;
    let s = sig_site::build(&opts)?;
    let c = s.facts.provider_counts;
    Ok(format!(
        "site: {} (base {}, revision {})\n  pages: {}, ADRs: {}\n  providers: {} ({} live, \
         {} stub)\n  API: {} files, {} operations (api/openapi.json), checked against \
         their schemas\n  sig_core.wasm: {} bytes\n  port: {}% done (ported or dropped)\n  \
         every internal link of the site resolves, the rustdoc pages included\n",
        s.out.display(),
        s.base,
        s.facts.revision,
        s.pages.len(),
        s.adrs,
        c.total,
        c.live,
        c.stub,
        opts.api.len(),
        s.facts.api_operations,
        s.wasm.bytes,
        ledger.totals.done_percent,
    ))
}
