//! A copy of this repository's site inputs with stand-ins for the toolchain (tailwind, the
//! wasm build, the yarn packages, ExDoc), so a whole build runs in a test without Node, curl
//! or the wasm32 target. Used by this crate's tests and sig-cli's.

use crate::fsutil;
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
/// two-page ExDoc output at `<dir>/exdoc`. Returns the root.
pub fn create(dir: &Path) -> Result<PathBuf, String> {
    let repo = repo();
    let root = dir.join("repo");
    let copies: [(&str, &Keep); 9] = [
        ("lib", &|_| true),
        ("test", &|n| n.ends_with("_test.exs")),
        ("crates", &|n| n.ends_with(".rs") || n == "Cargo.toml"),
        ("docs/adrs", &|n| n.ends_with(".md")),
        ("share/api", &|_| true),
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
    fsutil::copy_into(&repo.join("mix.exs"), &root)?;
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
    // ExDoc is a dev dependency; a two-page stand-in with a relative link takes its place
    let docs = dir.join("exdoc");
    fsutil::write(&docs.join("index.html"), r#"<a href="Sig.html">Sig</a>"#)?;
    fsutil::write(
        &docs.join("Sig.html"),
        r##"<a href="index.html#top">i</a>"##,
    )?;
    Ok(root)
}
