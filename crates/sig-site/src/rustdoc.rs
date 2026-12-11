//! The Rust API reference under `docs/api/`: the workspace's rustdoc (`cargo doc --no-deps
//! --workspace`), copied as rustdoc wrote it, and an index page of this site that lists every
//! crate of `crates/` with its description and leads to its documentation. It replaces the
//! ExDoc reference of the retired Elixir application (`.ai/repo/adrs/0005`).
//!
//! Nothing is listed by hand: the crates are the directories of `crates/` with a
//! `Cargo.toml`, and the build fails when rustdoc wrote no page for one of them.

use crate::fsutil;
use regex::Regex;
use serde::Serialize;
use std::path::Path;

/// One crate of the workspace, as its manifest declares it and rustdoc names it.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Crate {
    /// The package (`sig-cli`).
    pub package: String,
    /// The directory rustdoc writes it to: the library's name (`sig_core`), or a binary-only
    /// crate's binary (`sig`).
    pub doc: String,
    /// `library` or `binary`.
    pub kind: &'static str,
    pub description: String,
    /// The crate's directory in the repository (`crates/sig-cli`).
    pub path: String,
}

/// The value of `key = "..."` in a manifest section's lines.
fn value(lines: &[&str], key: &str) -> Option<String> {
    let re = Regex::new(&format!(r#"^\s*{key}\s*=\s*"((?:[^"\\]|\\.)*)""#)).unwrap();
    lines
        .iter()
        .find_map(|l| re.captures(l).map(|c| c[1].replace("\\\"", "\"")))
}

/// A manifest split into its sections: (`[package]`, its lines), in file order.
fn sections(text: &str) -> Vec<(String, Vec<&str>)> {
    let mut out: Vec<(String, Vec<&str>)> = vec![(String::new(), vec![])];
    for line in text.lines() {
        let t = line.trim();
        if t.starts_with('[') && t.ends_with(']') {
            out.push((t.to_string(), vec![]));
        } else if let Some(last) = out.last_mut() {
            last.1.push(line);
        }
    }
    out
}

/// The crate a manifest declares, `dir` being its directory relative to the root.
pub fn parse(manifest: &str, dir: &str, has_lib: bool) -> Result<Crate, String> {
    let secs = sections(manifest);
    let get = |name: &str, key: &str| {
        secs.iter()
            .find(|(n, _)| n == name)
            .and_then(|(_, lines)| value(lines, key))
    };
    let package = get("[package]", "name").ok_or_else(|| format!("{dir}: no package name"))?;
    let description = get("[package]", "description").unwrap_or_default();
    let (doc, kind) = if has_lib {
        let lib = get("[lib]", "name").unwrap_or_else(|| package.replace('-', "_"));
        (lib, "library")
    } else {
        let bin = get("[[bin]]", "name").unwrap_or_else(|| package.clone());
        (bin.replace('-', "_"), "binary")
    };
    Ok(Crate {
        package,
        doc,
        kind,
        description,
        path: dir.into(),
    })
}

/// Every crate under `<root>/crates`, by directory name.
pub fn crates(root: &Path) -> Result<Vec<Crate>, String> {
    let dir = root.join("crates");
    let mut names: Vec<String> = std::fs::read_dir(&dir)
        .map_err(|e| format!("{}: {e}", dir.display()))?
        .flatten()
        .filter(|e| e.path().join("Cargo.toml").is_file())
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    names
        .iter()
        .map(|n| {
            let c = dir.join(n);
            parse(
                &fsutil::read(&c.join("Cargo.toml"))?,
                &format!("crates/{n}"),
                c.join("src/lib.rs").is_file(),
            )
        })
        .collect()
}

/// What rustdoc writes for a trait's implementors in other crates, with none: a trait page
/// loads `trait.impl/<crate>/<path>/trait.<Name>.js` whether or not any documented crate
/// implements it, and rustdoc writes the file only when one does, so a trait nothing in the
/// workspace implements would load a file that is not there (a 404 in the reader's browser).
pub const NO_IMPLEMENTORS: &str =
    "(function() {\n    var implementors = Object.fromEntries([]);\n    \
     if (window.register_implementors) {\n        window.register_implementors(implementors);\n    \
     } else {\n        window.pending_implementors = implementors;\n    }\n})()\n";

/// Copies the rustdoc output in `source` to `dest`. Every crate of `crates` must have its
/// `<doc>/index.html` there. A `trait.impl` script a page loads and rustdoc did not write is
/// written with [`NO_IMPLEMENTORS`]; returns those files, relative to `dest`.
pub fn copy(source: &Path, dest: &Path, crates: &[Crate]) -> Result<Vec<String>, String> {
    let missing: Vec<&str> = crates
        .iter()
        .filter(|c| !source.join(&c.doc).join("index.html").is_file())
        .map(|c| c.package.as_str())
        .collect();
    if !missing.is_empty() {
        return Err(format!(
            "no rustdoc for {} in {}: run `cargo doc --no-deps --workspace` first",
            missing.join(", "),
            source.display()
        ));
    }
    fsutil::copy_tree(source, dest)?;
    let script = Regex::new(r#"<script src="((?:\.\./)*trait\.impl/[^"]+\.js)""#).unwrap();
    let mut written = std::collections::BTreeSet::new();
    for page in fsutil::all_files(dest, &|n| n.ends_with(".html")) {
        let dir = page.parent().unwrap_or(dest);
        for c in script.captures_iter(&fsutil::read(&page)?) {
            let mut file = dir.to_path_buf();
            for seg in c[1].split('/') {
                if seg == ".." {
                    file.pop();
                } else {
                    file.push(seg);
                }
            }
            if file.starts_with(dest) && !file.is_file() {
                fsutil::write(&file, NO_IMPLEMENTORS)?;
                written.insert(fsutil::rel(&file, dest));
            }
        }
    }
    Ok(written.into_iter().collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_manifest_names_its_crate_and_rustdoc_directory() {
        let lib = "[package]\nname = \"sig-core\"\ndescription = \"A \\\"core\\\".\"\n\n\
                   [lib]\nname = \"sig_core\"\n\n[dependencies]\nname = \"no\"\n";
        let c = parse(lib, "crates/sig-core", true).unwrap();
        assert_eq!(
            (c.package.as_str(), c.doc.as_str(), c.kind),
            ("sig-core", "sig_core", "library")
        );
        assert_eq!(c.description, "A \"core\".");
        let bin =
            "[package]\nname = \"sig-cli\"\n[[bin]]\nname = \"sig\"\npath = \"src/main.rs\"\n";
        let c = parse(bin, "crates/sig-cli", false).unwrap();
        assert_eq!((c.doc.as_str(), c.kind), ("sig", "binary"));
        let plain = "[package]\nname = \"a-b\"\n";
        assert_eq!(parse(plain, "x", true).unwrap().doc, "a_b");
        assert_eq!(parse(plain, "x", false).unwrap().doc, "a_b");
        assert!(parse("[lib]\nname = \"x\"\n", "crates/x", true).is_err());
    }

    #[test]
    fn the_workspace_crates_are_found() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let all = crates(&root).unwrap();
        let site = all.iter().find(|c| c.package == "sig-site").unwrap();
        assert_eq!(
            (site.doc.as_str(), site.path.as_str()),
            ("sig_site", "crates/sig-site")
        );
        let cli = all.iter().find(|c| c.package == "sig-cli").unwrap();
        assert_eq!((cli.doc.as_str(), cli.kind), ("sig", "binary"));
        assert!(crates(&root.join("nowhere")).is_err());
    }

    #[test]
    fn a_crate_without_rustdoc_fails_with_the_remedy() {
        let tmp = tempfile::tempdir().unwrap();
        let src = tmp.path().join("doc");
        fsutil::write(&src.join("a/index.html"), "<p>a</p>").unwrap();
        fsutil::write(&src.join("static.files/x.js"), "x").unwrap();
        let krate = |doc: &str| Crate {
            package: doc.replace('_', "-"),
            doc: doc.into(),
            kind: "library",
            description: String::new(),
            path: String::new(),
        };
        let dest = tmp.path().join("out/docs/api");
        let e = copy(&src, &dest, &[krate("a"), krate("b_c")]).unwrap_err();
        assert!(e.contains("no rustdoc for b-c in"), "{e}");
        assert!(e.contains("cargo doc --no-deps --workspace"), "{e}");
        assert_eq!(
            copy(&src, &dest, &[krate("a")]).unwrap(),
            Vec::<String>::new()
        );
        assert!(dest.join("static.files/x.js").is_file());
        assert!(dest.join("a/index.html").is_file());
    }

    #[test]
    fn a_trait_page_without_its_implementors_file_gets_an_empty_one() {
        let tmp = tempfile::tempdir().unwrap();
        let src = tmp.path().join("doc");
        let page = r#"<script src="../../trait.impl/a/m/trait.T.js" async></script>"#;
        fsutil::write(&src.join("a/index.html"), "<p>a</p>").unwrap();
        fsutil::write(&src.join("a/m/trait.T.html"), page).unwrap();
        fsutil::write(&src.join("a/m/trait.U.html"), page.replace(".T.", ".U.")).unwrap();
        fsutil::write(&src.join("trait.impl/a/m/trait.U.js"), "kept").unwrap();
        let krate = Crate {
            package: "a".into(),
            doc: "a".into(),
            kind: "library",
            description: String::new(),
            path: String::new(),
        };
        let dest = tmp.path().join("out");
        assert_eq!(
            copy(&src, &dest, &[krate]).unwrap(),
            ["trait.impl/a/m/trait.T.js"]
        );
        assert_eq!(
            fsutil::read(&dest.join("trait.impl/a/m/trait.T.js")).unwrap(),
            NO_IMPLEMENTORS
        );
        assert_eq!(
            fsutil::read(&dest.join("trait.impl/a/m/trait.U.js")).unwrap(),
            "kept"
        );
    }
}
