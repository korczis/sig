//! A copy of this repository's site inputs with stand-ins for the toolchain (tailwind, the
//! wasm build, the yarn packages, rustdoc), so a whole build runs in a test without Node, curl
//! or the wasm32 target. Used by this crate's tests and sig-cli's.

use crate::fsutil;
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

/// Which files of a directory the fixture copies.
type Keep = dyn Fn(&str) -> bool;

/// A commit the fixture builds name.
pub const REVISION: &str = "0123456789abcdef0123456789abcdef01234567";

/// The bytes the stand-in `scripts/wasm.sh` writes as `dist/sig_core.wasm`.
pub const WASM: &[u8] = b"\0asm\x01\0\0\0sig-site fixture";

/// This repository.
pub fn repo() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

/// A fixture root in `dir`: the repository's inputs, stand-in scripts and packages, and a
/// rustdoc output at `<dir>/rustdoc` with a page per crate. Returns the root.
pub fn create(dir: &Path) -> Result<PathBuf, String> {
    let repo = repo();
    let root = dir.join("repo");
    let copies: [(&str, &Keep); 12] = [
        ("lib", &|_| true),
        ("docs/requirements", &|n| n.ends_with(".md")),
        ("docs/ideas", &|n| n.ends_with(".md")),
        ("docs/garden", &|n| n.ends_with(".md")),
        ("share/labs", &|_| true),
        ("test", &|n| n.ends_with("_test.exs")),
        ("crates", &|n| n.ends_with(".rs") || n == "Cargo.toml"),
        ("docs/adrs", &|n| n.ends_with(".md")),
        ("share/dev", &|_| true),
        ("share/osint", &|_| true),
        ("share/port", &|_| true),
        ("assets/js/site", &|_| true),
    ];
    for (dir, keep) in copies {
        for file in fsutil::files(&repo.join(dir), keep) {
            let rel = fsutil::rel(&file, &repo);
            std::fs::create_dir_all(root.join(&rel).parent().unwrap())
                .map_err(|e| e.to_string())?;
            std::fs::copy(&file, root.join(&rel)).map_err(|e| format!("{rel}: {e}"))?;
        }
    }
    // dot directories are skipped by the walk; the Majordomus ADRs live under one
    for file in fsutil::files(&repo.join(".ai/repo/adrs"), &|n| n.ends_with(".md")) {
        fsutil::copy_into(&file, &root.join(".ai/repo/adrs"))?;
    }
    for file in [
        "mix.exs",
        "README.md",
        "MVP.md",
        "AGENTS.md",
        "CLAUDE.md",
        "LICENSE.md",
    ] {
        fsutil::copy_into(&repo.join(file), &root)?;
    }
    fsutil::write(
        &root.join("scripts/tailwind.sh"),
        "for a in \"$@\"; do case \"$a\" in --output=*) echo '/* css */' > \"${a#--output=}\";; esac; done\n",
    )?;
    fsutil::write(
        &root.join("scripts/wasm.sh"),
        "mkdir -p dist && printf '\\000asm\\001\\000\\000\\000sig-site fixture' > dist/sig_core.wasm\n",
    )?;
    let modules = root.join("assets/node_modules");
    fsutil::write(
        &modules.join("flowbite/dist/flowbite.min.js"),
        "/* flowbite */",
    )?;
    fsutil::write(
        &modules.join("swagger-ui-dist/swagger-ui-bundle.js"),
        "/* swagger */",
    )?;
    fsutil::write(
        &modules.join("swagger-ui-dist/swagger-ui.css"),
        "/* swagger */",
    )?;
    // what `cargo doc --no-deps --workspace` writes, in small: a page per crate with a link
    // to a shared file and to a line range of a source page
    let docs = dir.join("rustdoc");
    fsutil::write(&docs.join("static.files/rustdoc.js"), "/* rustdoc */")?;
    for c in crate::rustdoc::crates(&root)? {
        fsutil::write(
            &docs.join(&c.doc).join("index.html"),
            format!(
                r##"<script src="../static.files/rustdoc.js"></script><h1 id="top">{}</h1><a href="../src/{0}/lib.rs.html#1-2">source</a>"##,
                c.doc
            ),
        )?;
        fsutil::write(
            &docs.join(format!("src/{}/lib.rs.html", c.doc)),
            "<a href=#1 id=1>1</a>\n<a href=#2 id=2>2</a>",
        )?;
    }
    Ok(root)
}

/// A stand-in for the static API `sig api build` generates (crates/sig-cli/src/api): the
/// files the site's pages link to, an OpenAPI document of two operations, and the ledger as
/// `api/port.json`. sig-cli's tests build the site with the real one.
pub fn api(ledger: &Value) -> BTreeMap<String, Value> {
    let get = |summary: &str| {
        json!({"get": {"summary": summary,
                       "responses": {"200": {"description": summary}}}})
    };
    [
        (
            "api/openapi.json",
            json!({"openapi": "3.1.0",
                   "info": {"title": "SIG static JSON API (fixture)", "version": "0"},
                   "servers": [{"url": "/sig/"}],
                   "paths": {"/api/health.json": get("health"), "/api/port.json": get("ledger")}}),
        ),
        (
            "api/health.json",
            json!({"status": "ok", "service": "sig", "commit": REVISION}),
        ),
        ("api/index.json", json!({"files": ["api/health.json"]})),
        ("api/osint/providers.json", json!({"providers": []})),
        ("api/port.json", ledger.clone()),
    ]
    .into_iter()
    .map(|(k, v)| (k.to_string(), v))
    .collect()
}
