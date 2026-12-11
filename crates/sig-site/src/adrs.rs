//! The architecture decisions of both collections: the Phoenix-era ADRs in `docs/adrs`
//! (`adr-NNNN-slug.md`; the template `adr-0000.md` has no slug and is left out) and the
//! Majordomus-layer ADRs in `.ai/repo/adrs` (`NNNN-slug.md`).
//!
//! Each is rendered with comrak (the CommonMark engine MDEx wraps). A relative link to another
//! ADR points to its page; any other relative link points to the file on GitHub at the built
//! revision, so no link leads to a path the site does not serve.

use crate::fsutil;
use percent_encoding::{utf8_percent_encode, AsciiSet, NON_ALPHANUMERIC};
use regex::Regex;
use serde::Serialize;
use std::collections::BTreeMap;
use std::path::Path;

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Adr {
    pub slug: String,
    pub number: String,
    pub title: String,
    pub status: String,
    pub collection: String,
    pub source: String,
    #[serde(skip)]
    pub markdown: String,
}

const COLLECTIONS: [(&str, &str, &str); 2] = [
    ("docs/adrs", r"\Aadr-(\d{4})-[a-z0-9].*\.md\z", ""),
    (".ai/repo/adrs", r"\A(\d{4})-[a-z0-9].*\.md\z", "ai-"),
];

/// Every ADR under `root`, in collection order, then by file name.
pub fn discover(root: &Path) -> Result<Vec<Adr>, String> {
    let mut adrs = vec![];
    for (dir, pattern, prefix) in COLLECTIONS {
        let re = Regex::new(pattern).unwrap();
        let path = root.join(dir);
        let mut names: Vec<String> = std::fs::read_dir(&path)
            .map_err(|e| format!("{}: {e}", path.display()))?
            .flatten()
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        for file in names {
            let Some(c) = re.captures(&file) else {
                continue;
            };
            let text = fsutil::read(&path.join(&file))?;
            let body = strip_frontmatter(&text);
            adrs.push(Adr {
                slug: format!("{prefix}{}", file.trim_end_matches(".md")),
                number: c[1].to_string(),
                title: title(&body, &file),
                status: status(&text),
                collection: dir.into(),
                source: format!("{dir}/{file}"),
                markdown: body,
            });
        }
    }
    Ok(adrs)
}

pub fn strip_frontmatter(text: &str) -> String {
    let re = Regex::new(r"(?s)\A(?:---\n.*?\n---|\+\+\+\n.*?\n\+\+\+)\n").unwrap();
    re.replace(text, "").into_owned()
}

pub fn title(body: &str, file: &str) -> String {
    match Regex::new(r"(?m)^#\s+(.+)$").unwrap().captures(body) {
        Some(c) => c[1].trim().into(),
        None => file.into(),
    }
}

/// Front matter `status:`, `**Status:** X`, `Status: X`, or the paragraph under `## Status`.
pub fn status(text: &str) -> String {
    let patterns = [
        r#"(?m)^status:\s*["']?([^"'\n]+)"#,
        r"(?m)^\*\*Status:?\*\*:?\s*([^\n]+)",
        r"(?m)^Status:\s*([^\n]+)",
        r"(?m)^##\s+Status\s*\n+\s*([^\n]+)",
    ];
    let strip = Regex::new(r"[*_`]").unwrap();
    for p in patterns {
        if let Some(c) = Regex::new(p).unwrap().captures(text) {
            return strip.replace_all(&c[1], "").trim().into();
        }
    }
    "unknown".into()
}

/// Characters `URI.encode/1` keeps: unreserved and reserved ones.
const URI_KEEP: &AsciiSet = &NON_ALPHANUMERIC
    .remove(b'-')
    .remove(b'.')
    .remove(b'_')
    .remove(b'~')
    .remove(b'!')
    .remove(b'$')
    .remove(b'&')
    .remove(b'\'')
    .remove(b'(')
    .remove(b')')
    .remove(b'*')
    .remove(b'+')
    .remove(b',')
    .remove(b';')
    .remove(b'=')
    .remove(b':')
    .remove(b'@')
    .remove(b'/')
    .remove(b'?')
    .remove(b'#')
    .remove(b'[')
    .remove(b']');

/// The ADR's body as HTML. `others` are all ADRs (for links between them), `blob` the base
/// URL of a file on GitHub at the built revision (`<repo>/blob/<sha>`).
pub fn render(adr: &Adr, others: &[Adr], blob: &str) -> String {
    let pages: BTreeMap<&str, String> = others
        .iter()
        .map(|a| (a.source.as_str(), format!("{}.html", a.slug)))
        .collect();
    render_markdown(&adr.markdown, &adr.source, &pages, blob)
}

/// Markdown read from `source` (a repository path) as HTML: a relative link to a file that
/// `pages` maps (repository path to href) points to that page, any other relative link to the
/// file on GitHub (`blob`), so no link leads to a path the site does not serve.
pub fn render_markdown(
    markdown: &str,
    source: &str,
    pages: &BTreeMap<&str, String>,
    blob: &str,
) -> String {
    let mut options = comrak::Options::default();
    options.extension.table = true;
    options.extension.tasklist = true;
    options.extension.strikethrough = true;
    options.extension.autolink = true;
    options.extension.header_id_prefix = Some(String::new());
    options.render.r#unsafe = false;
    // MDEx ended the HTML without a newline; the template supplies the line break
    let html = comrak::markdown_to_html(markdown, &options);
    let html = html.strip_suffix('\n').unwrap_or(&html);
    let link = Regex::new(r##"(href|src)="([^"#:]+)(#[^"]*)?""##).unwrap();
    link.replace_all(html, |c: &regex::Captures| {
        let fragment = c.get(3).map_or("", |m| m.as_str());
        format!(
            r#"{}="{}{fragment}""#,
            &c[1],
            target(&c[2], source, pages, blob)
        )
    })
    .into_owned()
}

/// A relative link, resolved against the ADR's directory.
fn target(path: &str, source: &str, pages: &BTreeMap<&str, String>, blob: &str) -> String {
    let decoded = percent_encoding::percent_decode_str(path).decode_utf8_lossy();
    let dir = Path::new(source)
        .parent()
        .map(|d| d.to_string_lossy().into_owned())
        .unwrap_or_default();
    let file = expand(&format!("{dir}/{decoded}"));
    match pages.get(file.as_str()) {
        Some(page) => page.clone(),
        None => format!("{blob}/{}", utf8_percent_encode(&file, URI_KEEP)),
    }
}

/// `Path.expand(path, "/")` without the leading slash: `.` and `..` resolved, never above
/// the root.
fn expand(path: &str) -> String {
    let mut parts: Vec<&str> = vec![];
    for seg in path.split('/') {
        match seg {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            s => parts.push(s),
        }
    }
    parts.join("/")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture() -> tempfile::TempDir {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        fsutil::write(&root.join("docs/adrs/adr-0000.md"), "# ADR-NNNN: [Title]\n").unwrap();
        fsutil::write(
            &root.join("docs/adrs/adr-0007-untitled.md"),
            "**Status:** Proposed\n\nSee [the other](../../.ai/repo/adrs/0001-other.md#why), \
             [code](../../lib/a%20b.ex)\nand [top](#status).\n",
        )
        .unwrap();
        fsutil::write(
            &root.join(".ai/repo/adrs/0001-other.md"),
            "---\nstatus: accepted\n---\n# 1. Other\n",
        )
        .unwrap();
        fsutil::write(&root.join(".ai/repo/adrs/README.md"), "# Not an ADR\n").unwrap();
        tmp
    }

    #[test]
    fn discovers_both_collections_titles_statuses_and_links_between_them() {
        let tmp = fixture();
        let adrs = discover(tmp.path()).unwrap();
        assert_eq!(adrs.len(), 2);
        let (untitled, other) = (&adrs[0], &adrs[1]);
        assert_eq!(untitled.slug, "adr-0007-untitled");
        assert_eq!(untitled.title, "adr-0007-untitled.md");
        assert_eq!(untitled.status, "Proposed");
        assert_eq!(other.slug, "ai-0001-other");
        assert_eq!(other.title, "1. Other");
        assert_eq!(other.status, "accepted");
        assert_eq!(other.number, "0001");
        assert_eq!(other.collection, ".ai/repo/adrs");

        let html = render(untitled, &adrs, "https://git.example/blob/abc");
        assert!(html.contains(r#"href="ai-0001-other.html#why""#), "{html}");
        assert!(html.contains(r#"href="https://git.example/blob/abc/lib/a%20b.ex""#));
        assert!(html.contains(r##"href="#status""##));
    }

    #[test]
    fn statuses_come_from_every_form() {
        assert_eq!(status("Status: Draft\n"), "Draft");
        assert_eq!(
            status("## Status\n\n**Accepted** (2025)\n"),
            "Accepted (2025)"
        );
        assert_eq!(status("nothing\n"), "unknown");
        assert_eq!(status("status: \"superseded\"\n"), "superseded");
    }

    #[test]
    fn headings_get_ids_and_raw_html_is_not_rendered() {
        let adr = Adr {
            slug: "x".into(),
            number: "0001".into(),
            title: "t".into(),
            status: "s".into(),
            collection: "docs/adrs".into(),
            source: "docs/adrs/x.md".into(),
            markdown: "# Hello World\n\n<script>alert(1)</script>\n\n| a |\n|---|\n| b |\n".into(),
        };
        let html = render(&adr, std::slice::from_ref(&adr), "https://g/blob/s");
        assert!(html.contains(r#"<h1 id="hello-world">"#), "{html}");
        assert!(!html.contains("<script>"));
        assert!(html.contains("<table>"));
    }

    #[test]
    fn expand_never_climbs_above_the_root() {
        assert_eq!(expand("docs/adrs/../../../x.md"), "x.md");
        assert_eq!(expand("docs/./adrs//y.md"), "docs/adrs/y.md");
    }

    #[test]
    fn a_missing_collection_is_an_error() {
        let tmp = tempfile::tempdir().unwrap();
        assert!(discover(tmp.path()).unwrap_err().contains("docs/adrs"));
    }
}
