//! `sig docs links`: every relative link in the repository's Markdown resolves.
//!
//! port: Mix.Tasks.Docs.Validate
//!
//! A relative link is a Markdown link (`[text](target)`, an image, or a reference definition
//! `[id]: target`) whose target has no URL scheme and does not start with `#` or `//`. Its
//! target, without `#fragment` or `?query` and percent-decoded, must name a file or directory
//! inside the repository, every segment in exactly the case of the entry it names (a
//! case-insensitive file system, the macOS default, would otherwise accept a link that every
//! Linux checkout breaks), read relative to the linking file, or to the root when it starts
//! with `/`. Links in fenced code blocks and in inline code are examples and are skipped.
//!
//! Issues: `broken` (the target does not exist, or lies outside the root) and `ignored` (it
//! exists but git ignores it, so every clone and CI miss it; a warning, an error with
//! `--strict`). External links are not fetched.
//!
//! Files read: without `--staged-only`, every Markdown file git knows (tracked, or untracked
//! and not ignored); with it, the staged ones; outside a git repository, every `*.md` under the
//! root except `deps/`, `_build/`, `node_modules/` and dot entries (and nothing with
//! `--staged-only`). A symbolic link is not read (its target is), and `garden/` is skipped:
//! read-only legacy clones (ADR-0008) whose links point into trees this repository lacks.

use super::Report;
use regex::Regex;
use serde_json::json;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::ffi::OsString;
use std::path::{Path, PathBuf};
use std::sync::LazyLock;

// PCRE's `\s` (ASCII whitespace), spelled out so that Rust's Unicode `\s` does not widen it.
static INLINE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"\]\([ \t\n\x0B\x0C\r]*(<[^>]*>|[^) \t\n\x0B\x0C\r]*)").unwrap());
static REFERENCE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^[ \t\n\x0B\x0C\r]{0,3}\[[^\]]+\]:[ \t\n\x0B\x0C\r]*(<[^>]*>|[^ \t\n\x0B\x0C\r]+)")
        .unwrap()
});
static SCHEME: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[a-zA-Z][a-zA-Z0-9+.-]*:").unwrap());
static FENCE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[ \t\n\x0B\x0C\r]{0,3}(`{3,}|~{3,})").unwrap());

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Format {
    Text,
    Json,
    Junit,
}

pub struct Opts {
    pub strict: bool,
    pub staged_only: bool,
    pub verbose: bool,
    pub format: Format,
    pub output: Option<PathBuf>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Link {
    pub file: String,
    pub line: usize,
    pub target: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Kind {
    Broken,
    Ignored,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Issue {
    pub kind: Kind,
    pub file: String,
    pub line: usize,
    pub target: String,
}

impl Issue {
    pub fn message(&self) -> String {
        match self.kind {
            Kind::Broken => format!(
                "broken link {} (no such file or directory in the repository)",
                self.target
            ),
            Kind::Ignored => format!(
                "link into a git-ignored path {} (missing from every clone)",
                self.target
            ),
        }
    }

    fn kind_name(&self) -> &'static str {
        match self.kind {
            Kind::Broken => "broken",
            Kind::Ignored => "ignored",
        }
    }

    fn render(&self) -> String {
        format!("{}:{}: {}", self.file, self.line, self.message())
    }
}

/// The Markdown files to read, relative to `root`, sorted.
pub fn files(root: &Path, staged_only: bool) -> Vec<String> {
    let args: &[&str] = if staged_only {
        &[
            "diff",
            "--cached",
            "--name-only",
            "--diff-filter=ACMR",
            "-z",
            "--",
            "*.md",
        ]
    } else {
        &["ls-files", "-co", "--exclude-standard", "-z", "--", "*.md"]
    };
    let mut found = match super::git(root, args) {
        Some(out) => super::nul_paths(&out),
        None if staged_only => return vec![],
        None => {
            let mut all = vec![];
            walk_markdown(root, "", &mut all);
            all.retain(|p| {
                !["deps/", "_build/", "node_modules/"]
                    .iter()
                    .any(|d| p.starts_with(d))
            });
            all
        }
    };
    found.retain(|p| markdown_file(root, p));
    found.sort();
    found
}

/// `**/*.md` without dot entries, not through symbolic links.
fn walk_markdown(root: &Path, rel: &str, out: &mut Vec<String>) {
    let Ok(entries) = std::fs::read_dir(root.join(rel)) else {
        return;
    };
    for e in entries.flatten() {
        let name = e.file_name().to_string_lossy().into_owned();
        if name.starts_with('.') {
            continue;
        }
        let path = if rel.is_empty() {
            name.clone()
        } else {
            format!("{rel}/{name}")
        };
        match e.file_type() {
            Ok(t) if t.is_dir() => walk_markdown(root, &path, out),
            Ok(_) if name.ends_with(".md") => out.push(path),
            _ => {}
        }
    }
}

// garden/ is read-only legacy (ADR-0008); a symbolic link is read at the file it points to
fn markdown_file(root: &Path, path: &str) -> bool {
    !path.starts_with("garden/")
        && std::fs::symlink_metadata(root.join(path)).is_ok_and(|m| m.file_type().is_file())
}

/// The relative links of a Markdown text, as `{file, line, target}` in reading order.
pub fn links_in(file: &str, text: &str) -> Vec<Link> {
    let mut found = vec![];
    let mut fence: Option<String> = None;
    for (i, line) in text.split('\n').enumerate() {
        let marker = FENCE.captures(line).map(|c| c[1].to_string());
        match (&fence, marker) {
            (None, Some(opening)) => fence = Some(opening),
            (None, None) => found.extend(line_targets(line).into_iter().map(|target| Link {
                file: file.to_string(),
                line: i + 1,
                target,
            })),
            (Some(open), Some(closing)) => {
                if closes(open, &closing, line) {
                    fence = None;
                }
            }
            (Some(_), None) => {}
        }
    }
    found
}

/// The relative links of a Markdown file under `root`.
pub fn links(root: &Path, file: &str) -> Result<Vec<Link>, String> {
    let bytes = std::fs::read(root.join(file)).map_err(|e| format!("{file}: {e}"))?;
    Ok(links_in(file, &String::from_utf8_lossy(&bytes)))
}

// A fence closes with the same character, at least as many times, and nothing after it
fn closes(open: &str, closing: &str, line: &str) -> bool {
    open.chars().next() == closing.chars().next()
        && closing.chars().count() >= open.chars().count()
        && line.trim() == closing
}

fn line_targets(line: &str) -> Vec<String> {
    let prose = strip_code_spans(line);
    let mut targets: Vec<String> = REFERENCE
        .captures(&prose)
        .map(|c| c[1].to_string())
        .into_iter()
        .collect();
    targets.extend(INLINE.captures_iter(&prose).map(|c| c[1].to_string()));
    targets
        .into_iter()
        .map(|t| t.trim_start_matches('<').trim_end_matches('>').to_string())
        .filter(|t| relative(t))
        .collect()
}

fn relative(target: &str) -> bool {
    !(target.is_empty()
        || target.starts_with('#')
        || target.starts_with("//")
        || SCHEME.is_match(target))
}

/// Remove inline code spans: the matches of the PCRE `` (`+)(?:(?!\1).)+?\1 `` (a run of
/// backticks, at least one character that does not start that run again, then the run),
/// leftmost first, the opening run as long as it can be, as `Regex.replace` removed them.
fn strip_code_spans(line: &str) -> String {
    let b = line.as_bytes();
    let ticks = |p: usize, n: usize| p + n <= b.len() && b[p..p + n].iter().all(|c| *c == b'`');
    let span_at = |s: usize| -> Option<usize> {
        let run = b[s..].iter().take_while(|c| **c == b'`').count();
        (1..=run).rev().find_map(|n| {
            let mut p = s + n;
            // the first content character may not start the run again
            if p >= b.len() || ticks(p, n) {
                return None;
            }
            p += 1;
            loop {
                if ticks(p, n) {
                    return Some(p + n);
                }
                if p >= b.len() {
                    return None;
                }
                p += 1;
            }
        })
    };
    let mut out = Vec::with_capacity(b.len());
    let mut s = 0;
    while s < b.len() {
        match (b[s] == b'`').then(|| span_at(s)).flatten() {
            Some(end) => s = end,
            None => {
                out.push(b[s]);
                s += 1;
            }
        }
    }
    // only whole backtick runs and the bytes between them are removed: still UTF-8
    String::from_utf8(out).unwrap_or_default()
}

/// Percent-decode: `%XX` becomes its byte, any other `%` stays (as Elixir's `URI.decode`).
fn percent_decode(s: &str) -> String {
    let b = s.as_bytes();
    let hex = |c: u8| (c as char).to_digit(16).map(|d| d as u8);
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' && i + 2 < b.len() {
            if let (Some(h), Some(l)) = (hex(b[i + 1]), hex(b[i + 2])) {
                out.push(h * 16 + l);
                i += 3;
                continue;
            }
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Where a link's target lands, relative to the root: `"."` for the root itself, `None` when
/// it lies outside. Purely lexical, as `Path.expand/2` is.
pub fn resolve(root: &Path, file: &str, target: &str) -> Option<String> {
    let cut = target.find(['#', '?']).map_or(target, |i| &target[..i]);
    let path = percent_decode(cut);
    let root_parts: Vec<String> = root
        .components()
        .filter_map(|c| match c {
            std::path::Component::Normal(s) => Some(s.to_string_lossy().into_owned()),
            _ => None,
        })
        .collect();
    // `Path.expand/2` expands a leading `~` even after the leading `/` is trimmed
    let rest = path.trim_start_matches('/');
    let (mut parts, rest) = if rest == "~" || rest.starts_with("~/") {
        let home: Vec<String> = std::env::var("HOME")
            .unwrap_or_default()
            .split('/')
            .filter(|s| !s.is_empty())
            .map(str::to_string)
            .collect();
        (home, &rest[1..])
    } else if path.starts_with('/') {
        (root_parts.clone(), rest)
    } else {
        let mut base = root_parts.clone();
        if let Some((dir, _)) = file.rsplit_once('/') {
            base.extend(dir.split('/').filter(|s| !s.is_empty()).map(str::to_string));
        }
        (base, rest)
    };
    for seg in rest.split('/') {
        match seg {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            s => parts.push(s.to_string()),
        }
    }
    if parts.len() < root_parts.len() || parts[..root_parts.len()] != root_parts[..] {
        return None;
    }
    let inside = &parts[root_parts.len()..];
    Some(if inside.is_empty() {
        ".".into()
    } else {
        inside.join("/")
    })
}

/// Each segment names an entry of its directory under exactly that name (the case-insensitive
/// file system macOS uses would find `IDEA-0012-x.md` where git and Linux hold `idea-0012-x.md`).
struct Listings {
    root: PathBuf,
    cache: HashMap<PathBuf, Option<HashSet<OsString>>>,
}

impl Listings {
    fn exists_exactly(&mut self, rel: &str) -> bool {
        if rel == "." {
            return true;
        }
        let mut dir = self.root.clone();
        for seg in rel.split('/') {
            let names = self.cache.entry(dir.clone()).or_insert_with(|| {
                std::fs::read_dir(&dir)
                    .ok()
                    .map(|rd| rd.flatten().map(|e| e.file_name()).collect())
            });
            match names {
                Some(n) if n.contains(&OsString::from(seg)) => dir.push(seg),
                _ => return false,
            }
        }
        true
    }
}

/// The issues among `links`, sorted by file, line and target.
pub fn check(root: &Path, links: &[Link]) -> Vec<Issue> {
    let mut listings = Listings {
        root: root.to_path_buf(),
        cache: HashMap::new(),
    };
    let mut issues = vec![];
    let mut existing: Vec<(&Link, String)> = vec![];
    for l in links {
        match resolve(root, &l.file, &l.target) {
            Some(p) if listings.exists_exactly(&p) => existing.push((l, p)),
            _ => issues.push(issue(Kind::Broken, l)),
        }
    }
    let mut unique: Vec<String> = vec![];
    let mut seen = HashSet::new();
    for (_, p) in &existing {
        if seen.insert(p.clone()) {
            unique.push(p.clone());
        }
    }
    let ignored = super::ignored(root, &unique);
    issues.extend(
        existing
            .iter()
            .filter(|(_, p)| ignored.contains(p))
            .map(|(l, _)| issue(Kind::Ignored, l)),
    );
    issues.sort_by(|a, b| (&a.file, a.line, &a.target).cmp(&(&b.file, b.line, &b.target)));
    issues
}

fn issue(kind: Kind, l: &Link) -> Issue {
    Issue {
        kind,
        file: l.file.clone(),
        line: l.line,
        target: l.target.clone(),
    }
}

fn top_directory(file: &str) -> &str {
    file.split_once('/').map_or(".", |(d, _)| d)
}

fn xml(text: &str) -> String {
    text.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
}

/// `sig docs links`.
pub fn run(root: &Path, o: &Opts) -> Result<Report, String> {
    let root = std::fs::canonicalize(root).map_err(|e| format!("{}: {e}", root.display()))?;
    let files = files(&root, o.staged_only);
    let mut all = vec![];
    for f in &files {
        all.extend(links(&root, f)?);
    }
    let issues = check(&root, &all);
    let count = |k: Kind| issues.iter().filter(|i| i.kind == k).count();
    let summary = format!(
        "{} files, {} relative links: {} broken, {} into git-ignored paths",
        files.len(),
        all.len(),
        count(Kind::Broken),
        count(Kind::Ignored)
    );
    let mut r = Report::new();
    match o.format {
        Format::Text => {
            for i in &issues {
                r.error(format!("  {}", i.render()));
            }
            if o.verbose {
                let mut by_dir: BTreeMap<&str, usize> = BTreeMap::new();
                for l in &all {
                    *by_dir.entry(top_directory(&l.file)).or_default() += 1;
                }
                for (d, n) in by_dir {
                    r.info(format!("  {d}: {n} links"));
                }
            }
            r.info(summary.clone());
        }
        Format::Json => {
            let report = json!({
                "files": files.len(),
                "links": all.len(),
                "summary": summary,
                "issues": issues.iter().map(|i| json!({
                    "kind": i.kind_name(), "file": i.file, "line": i.line,
                    "target": i.target, "message": i.message(),
                })).collect::<Vec<_>>(),
            });
            write(
                &mut r,
                serde_json::to_string_pretty(&report).unwrap(),
                &o.output,
            )?;
        }
        Format::Junit => {
            let mut by_file: BTreeMap<&str, Vec<&Issue>> = BTreeMap::new();
            for i in &issues {
                by_file.entry(&i.file).or_default().push(i);
            }
            let cases: Vec<String> = files
                .iter()
                .map(|f| match by_file.get(f.as_str()) {
                    None => format!(
                        r#"  <testcase classname="sig docs links" name="{}"/>"#,
                        xml(f)
                    ),
                    Some(list) => {
                        let body: Vec<String> = list.iter().map(|i| xml(&i.render())).collect();
                        format!(
                            "  <testcase classname=\"sig docs links\" name=\"{}\">\n    \
                             <failure message=\"{} link issues\">{}</failure>\n  </testcase>",
                            xml(f),
                            list.len(),
                            body.join("\n")
                        )
                    }
                })
                .collect();
            let report = format!(
                "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
                 <testsuite name=\"sig docs links\" tests=\"{}\" failures=\"{}\">\n{}\n</testsuite>\n",
                files.len(),
                by_file.len(),
                cases.join("\n")
            );
            write(&mut r, report, &o.output)?;
        }
    }
    if issues.iter().any(|i| i.kind == Kind::Broken || o.strict) {
        r.ok = false;
        r.error(format!("sig docs links: {summary}"));
    }
    Ok(r)
}

fn write(r: &mut Report, report: String, output: &Option<PathBuf>) -> Result<(), String> {
    match output {
        None => r.info(report.trim_end_matches('\n')),
        Some(p) => {
            std::fs::write(p, report).map_err(|e| format!("{}: {e}", p.display()))?;
            r.info(format!("Wrote {}", p.display()));
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn code_spans_are_removed_as_the_pcre_pattern_removed_them() {
        assert_eq!(strip_code_spans("a `[x](y)` b"), "a  b");
        assert_eq!(strip_code_spans("``a ` b`` c"), " c");
        assert_eq!(strip_code_spans("```"), "```");
        assert_eq!(strip_code_spans("`a``"), "`");
        assert_eq!(strip_code_spans("x ` y"), "x ` y");
        assert_eq!(strip_code_spans("é `ü` ñ"), "é  ñ");
    }

    #[test]
    fn targets_inline_reference_angle_and_nested() {
        let l = links_in(
            "a.md",
            "[a](b.md) ![i](<c d.md>) [x [y](z.md)](w.md) [e](https://x) [f](#g) [h]()\n[r]: s.md",
        );
        let t: Vec<&str> = l.iter().map(|l| l.target.as_str()).collect();
        assert_eq!(t, ["b.md", "c d.md", "z.md", "w.md", "s.md"]);
        assert_eq!(l[4].line, 2);
    }

    #[test]
    fn fences_open_and_close_by_character_and_length() {
        let text = "````\n[a](a.md)\n```\n[b](b.md)\n````\n[c](c.md)\n~~~\n[d](d.md)\n";
        let t: Vec<String> = links_in("f.md", text)
            .into_iter()
            .map(|l| l.target)
            .collect();
        assert_eq!(t, ["c.md"]);
    }

    #[test]
    fn resolution_is_lexical_and_bounded_by_the_root() {
        let root = Path::new("/r/repo");
        assert_eq!(
            resolve(root, "docs/a.md", "../b.md#x").as_deref(),
            Some("b.md")
        );
        assert_eq!(
            resolve(root, "docs/a.md", "/c/d.md?q").as_deref(),
            Some("c/d.md")
        );
        assert_eq!(resolve(root, "a.md", "./").as_deref(), Some("."));
        assert_eq!(
            resolve(root, "a.md", "with%20space.md").as_deref(),
            Some("with space.md")
        );
        assert_eq!(resolve(root, "a.md", "100%.md").as_deref(), Some("100%.md"));
        assert_eq!(resolve(root, "a.md", "../../x.md"), None);
        assert_eq!(
            resolve(root, "a.md", "a//b/../c/./").as_deref(),
            Some("a/c")
        );
    }

    #[test]
    fn percent_decoding_leaves_a_stray_percent() {
        assert_eq!(percent_decode("a%20b%zz%4"), "a b%zz%4");
        assert_eq!(percent_decode("%C3%A9"), "é");
        assert_eq!(percent_decode("%"), "%");
    }
}
