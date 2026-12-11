//! The quality page (`quality/`, `api/quality.json`): test coverage, the tests the repository
//! declares, and the port ledger, all read at build time.
//!
//! `SigWeb.CoverageLive` read `cover/excoveralls.json` from the running node's working
//! directory and showed the overall coverage, the files by coverage band, the coverage per
//! module and tabs to switch between them. Here the report is CI's: the `elixir` job of
//! `ci.yml` runs `mix coveralls.cobertura` and uploads `cover/cobertura.xml`, which the Pages
//! build downloads before `sig site build`, so the page shows the coverage of the commit it
//! was built from. A build without the report (a local one) says so instead of inventing one.
//! The dashboard's function counts, recent tests and history were generated, not measured, and
//! are not carried over; its "run the tests" button ran `mix test` on the server, which CI does
//! on every push.
//!
//! port: SigWeb.CoverageLive

use crate::fsutil;
use regex::Regex;
use serde::Serialize;
use std::collections::BTreeMap;
use std::path::Path;

/// Where the coverage report is read from, relative to the repository root.
pub const REPORT: &str = "cover/cobertura.xml";

/// One source file's coverage.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct FileCoverage {
    pub file: String,
    pub relevant: usize,
    pub covered: usize,
    pub percent: f64,
    /// `excellent` (90+), `good` (80+), `fair` (70+) or `poor`, CoverageLive's bands.
    pub band: &'static str,
    pub missing: Vec<u64>,
}

/// Coverage of a group of files (CoverageLive grouped by the first three path segments).
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct GroupCoverage {
    pub group: String,
    pub files: usize,
    pub relevant: usize,
    pub covered: usize,
    pub percent: f64,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Coverage {
    pub report: String,
    pub relevant: usize,
    pub covered: usize,
    pub percent: f64,
    pub bands: BTreeMap<&'static str, usize>,
    pub files: Vec<FileCoverage>,
    pub groups: Vec<GroupCoverage>,
}

/// Tests declared per place: a test directory or a crate.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct TestCount {
    pub place: String,
    pub kind: &'static str,
    pub tests: usize,
}

/// One decimal, as the ledger and CoverageLive print percentages.
pub fn percent(part: usize, whole: usize) -> f64 {
    if whole == 0 {
        0.0
    } else {
        (part as f64 * 1000.0 / whole as f64).round() / 10.0
    }
}

pub fn band(p: f64) -> &'static str {
    if p >= 90.0 {
        "excellent"
    } else if p >= 80.0 {
        "good"
    } else if p >= 70.0 {
        "fair"
    } else {
        "poor"
    }
}

/// A Cobertura report as coverage: every `<class>` by its `filename`, its `<line>`s merged
/// per file (a line counts once, covered when any class covers it). An absolute filename is
/// cut to the part from `lib/` on.
pub fn parse(xml: &str, report: &str) -> Coverage {
    let class = Regex::new(r#"(?s)<class\b([^>]*)>(.*?)</class>"#).unwrap();
    let filename = Regex::new(r#"filename="([^"]*)""#).unwrap();
    let line = Regex::new(r#"<line\b[^>]*?number="(\d+)"[^>]*?hits="(\d+)""#).unwrap();
    let mut lines: BTreeMap<String, BTreeMap<u64, bool>> = BTreeMap::new();
    for c in class.captures_iter(xml) {
        let Some(f) = filename.captures(&c[1]) else {
            continue;
        };
        let mut name = f[1].to_string();
        if let Some(at) = name.find("/lib/") {
            name = name[at + 1..].to_string();
        }
        let entry = lines.entry(name).or_default();
        for l in line.captures_iter(&c[2]) {
            let n: u64 = l[1].parse().unwrap_or(0);
            let hit = &l[2] != "0";
            *entry.entry(n).or_insert(false) |= hit;
        }
    }
    let files: Vec<FileCoverage> = lines
        .into_iter()
        .map(|(file, l)| {
            let relevant = l.len();
            let covered = l.values().filter(|h| **h).count();
            let p = percent(covered, relevant);
            FileCoverage {
                file,
                relevant,
                covered,
                percent: p,
                band: band(p),
                missing: l.iter().filter(|(_, h)| !**h).map(|(n, _)| *n).collect(),
            }
        })
        .collect();
    let mut groups: BTreeMap<String, (usize, usize, usize)> = BTreeMap::new();
    for f in &files {
        let g: Vec<&str> = f.file.split('/').take(3).collect();
        let key = g.join("/").trim_end_matches(".ex").to_string();
        let e = groups.entry(key).or_default();
        e.0 += 1;
        e.1 += f.relevant;
        e.2 += f.covered;
    }
    let mut bands: BTreeMap<&'static str, usize> = ["excellent", "good", "fair", "poor"]
        .into_iter()
        .map(|b| (b, 0))
        .collect();
    for f in &files {
        *bands.entry(f.band).or_default() += 1;
    }
    let relevant = files.iter().map(|f| f.relevant).sum();
    let covered = files.iter().map(|f| f.covered).sum();
    Coverage {
        report: report.into(),
        relevant,
        covered,
        percent: percent(covered, relevant),
        bands,
        groups: groups
            .into_iter()
            .map(|(group, (n, r, c))| GroupCoverage {
                group,
                files: n,
                relevant: r,
                covered: c,
                percent: percent(c, r),
            })
            .collect(),
        files,
    }
}

/// The coverage report under `root`, if the build has one.
pub fn read(root: &Path) -> Result<Option<Coverage>, String> {
    let path = root.join(REPORT);
    if !path.is_file() {
        return Ok(None);
    }
    Ok(Some(parse(&fsutil::read(&path)?, REPORT)))
}

/// The tests the repository declares: ExUnit `test`/`property` per directory under `test/`,
/// `#[test]` per crate (the same patterns as the landing's totals).
pub fn tests(root: &Path) -> Result<Vec<TestCount>, String> {
    let exunit = Regex::new(r#"(?m)^\s*(test|property)\s+""#).unwrap();
    let rust = Regex::new(r"#\[test\]").unwrap();
    let mut out: BTreeMap<(String, &'static str), usize> = BTreeMap::new();
    for f in fsutil::files(&root.join("test"), &|n| n.ends_with("_test.exs")) {
        let rel = fsutil::rel(&f, root);
        let place: Vec<&str> = rel.split('/').take(2).collect();
        let place = if place.len() == 2 && place[1].ends_with(".exs") {
            "test".to_string()
        } else {
            place.join("/")
        };
        let n = exunit.find_iter(&fsutil::read(&f)?).count();
        *out.entry((place, "ExUnit")).or_default() += n;
    }
    for f in fsutil::files(&root.join("crates"), &|n| n.ends_with(".rs")) {
        let rel = fsutil::rel(&f, root);
        let place: String = rel.split('/').take(2).collect::<Vec<_>>().join("/");
        let n = rust.find_iter(&fsutil::read(&f)?).count();
        if n > 0 {
            *out.entry((place, "Rust")).or_default() += n;
        }
    }
    Ok(out
        .into_iter()
        .filter(|(_, n)| *n > 0)
        .map(|((place, kind), tests)| TestCount { place, kind, tests })
        .collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    const XML: &str = r#"<?xml version="1.0"?>
<coverage><packages><package name="a"><classes>
<class name="A" filename="/home/x/repo/lib/sig/a.ex" line-rate="0.5"><lines>
<line number="1" hits="2"/><line number="2" hits="0"/></lines></class>
<class name="A.B" filename="/home/x/repo/lib/sig/a.ex"><lines>
<line number="2" hits="1"/><line number="3" hits="0"/></lines></class>
<class name="W" filename="lib/sig_web/w.ex"><lines>
<line number="5" hits="1"/></lines></class>
</classes></package></packages></coverage>"#;

    #[test]
    fn a_report_merges_lines_per_file_and_bands_them() {
        let c = parse(XML, REPORT);
        assert_eq!(c.files.len(), 2);
        let a = &c.files[0];
        assert_eq!(a.file, "lib/sig/a.ex");
        assert_eq!((a.relevant, a.covered), (3, 2));
        assert_eq!(a.percent, 66.7);
        assert_eq!(a.band, "poor");
        assert_eq!(a.missing, [3]);
        assert_eq!(c.files[1].band, "excellent");
        assert_eq!((c.relevant, c.covered, c.percent), (4, 3, 75.0));
        assert_eq!(c.bands["poor"], 1);
        assert_eq!(c.bands["good"], 0);
        assert_eq!(c.groups[0].group, "lib/sig/a");
        assert_eq!(c.groups[1].group, "lib/sig_web/w");
    }

    #[test]
    fn percentages_have_one_decimal_and_bands_follow_coverage_live() {
        assert_eq!(percent(1, 3), 33.3);
        assert_eq!(percent(0, 0), 0.0);
        assert_eq!(
            [95.0, 85.0, 75.0, 10.0].map(band),
            ["excellent", "good", "fair", "poor"]
        );
    }

    #[test]
    fn no_report_is_none_and_the_repository_declares_tests() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let tmp = tempfile::tempdir().unwrap();
        assert_eq!(read(tmp.path()).unwrap(), None);
        let t = tests(&root).unwrap();
        assert!(t
            .iter()
            .any(|t| t.kind == "Rust" && t.place == "crates/sig-site"));
        assert!(t.iter().any(|t| t.kind == "ExUnit"));
    }
}
