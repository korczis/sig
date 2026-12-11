//! Port markers: `//! port: Sig.OSINT.ProviderRegistry` (or `/// port: ...`) in a Rust source
//! under `<rust>/<crate>/src/`. The value is one or more module globs, separated by commas or
//! spaces. A marker is evidence only in a file that holds Rust code, not only comments.

use super::glob;
use regex::Regex;
use serde::Serialize;
use std::path::{Path, PathBuf};

const MARKER: &str = r"^\s*//[/!]\s*port:\s*(.+?)\s*$";
/// A Rust item outside comments: what makes a file evidence rather than a claim.
const ITEM: &str = r"^\s*(?:pub(?:\([^)]*\))?\s+)?(?:async\s+)?(?:fn|struct|enum|trait|impl|mod|type|const|static)\b";

#[derive(Debug, Clone, Serialize)]
pub struct Marker {
    pub file: String,
    pub line: usize,
    #[serde(rename = "crate")]
    pub krate: String,
    pub glob: String,
    /// Modules the glob matches among the ledger's.
    pub matches: usize,
    pub has_code: bool,
}

/// Every regular file under `dir` (sorted, symbolic links not followed), relative to `root`.
pub fn walk(root: &Path, dir: &Path, out: &mut Vec<PathBuf>) {
    let Ok(rd) = std::fs::read_dir(dir) else {
        return;
    };
    let mut entries: Vec<_> = rd.flatten().collect();
    entries.sort_by_key(|e| e.file_name());
    for e in entries {
        let Ok(ft) = e.file_type() else { continue };
        let p = e.path();
        if ft.is_dir() {
            walk(root, &p, out);
        } else if ft.is_file() {
            out.push(p.strip_prefix(root).unwrap_or(&p).to_path_buf());
        }
    }
}

/// A relative path with `/` separators.
pub fn rel(p: &Path) -> String {
    p.components()
        .map(|c| c.as_os_str().to_string_lossy())
        .collect::<Vec<_>>()
        .join("/")
}

/// The markers of the workspace `<root>/<rust>`, each with how many of `modules` it matches.
pub fn scan(root: &Path, rust: &str, modules: &[&str]) -> Vec<Marker> {
    let marker_re = Regex::new(MARKER).unwrap();
    let item_re = Regex::new(ITEM).unwrap();
    let rust_dir = root.join(rust);
    let mut rs = vec![];
    walk(&rust_dir, &rust_dir, &mut rs);
    let rust_prefix = rust.trim_end_matches('/');
    let mut markers: Vec<Marker> = vec![];
    for inside in rs.iter().map(|p| rel(p)) {
        let p = format!("{rust_prefix}/{inside}");
        let mut parts = inside.splitn(3, '/');
        let (Some(krate), Some("src"), Some(_)) = (parts.next(), parts.next(), parts.next()) else {
            continue;
        };
        if !p.ends_with(".rs") {
            continue;
        }
        let text = std::fs::read_to_string(root.join(&p)).unwrap_or_default();
        let has_code = text
            .lines()
            .any(|l| !l.trim_start().starts_with("//") && item_re.is_match(l));
        for (n, l) in text.lines().enumerate() {
            if let Some(c) = marker_re.captures(l) {
                for g in c[1].split(|ch: char| ch == ',' || ch.is_whitespace()) {
                    if g.is_empty() {
                        continue;
                    }
                    markers.push(Marker {
                        file: p.clone(),
                        line: n + 1,
                        krate: krate.to_string(),
                        glob: g.to_string(),
                        matches: modules.iter().filter(|m| glob::module(g, m)).count(),
                        has_code,
                    });
                }
            }
        }
    }
    markers
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn markers_are_read_from_crate_sources_with_their_code_and_matches() {
        let tmp = tempfile::tempdir().unwrap();
        let w = |rel: &str, text: &str| {
            let p = tmp.path().join(rel);
            std::fs::create_dir_all(p.parent().unwrap()).unwrap();
            std::fs::write(p, text).unwrap();
        };
        w(
            "crates/a/src/lib.rs",
            "//! port: App.One, App.Two.**\npub fn x() {}\n",
        );
        w(
            "crates/a/src/empty.rs",
            "/// port: App.Gone\n// pub fn not_code() {}\n",
        );
        w("crates/a/tests/t.rs", "//! port: App.One\nfn t() {}\n");
        w("crates/a/src/notes.md", "//! port: App.One\n");
        let m = scan(
            tmp.path(),
            "crates/",
            &["App.One", "App.Two.Three", "App.Two"],
        );
        let got: Vec<(&str, usize, &str, &str, usize, bool)> = m
            .iter()
            .map(|k| {
                (
                    k.file.as_str(),
                    k.line,
                    k.krate.as_str(),
                    k.glob.as_str(),
                    k.matches,
                    k.has_code,
                )
            })
            .collect();
        assert_eq!(
            got,
            [
                ("crates/a/src/empty.rs", 1, "a", "App.Gone", 0, false),
                ("crates/a/src/lib.rs", 1, "a", "App.One", 1, true),
                ("crates/a/src/lib.rs", 1, "a", "App.Two.**", 2, true),
            ]
        );
        assert!(scan(tmp.path(), "nowhere", &[]).is_empty());
    }
}
