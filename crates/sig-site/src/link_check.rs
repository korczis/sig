//! Every internal `href` and `src` of every HTML file of a built site must name a file of the
//! site, as the site is served under its base path (`/sig/` on GitHub Pages), and every
//! fragment must name an element of the page it points to.
//!
//! A root-relative link must start with the base and name a file below it; a relative link
//! must not climb above the site root. A directory link resolves to its `index.html`. A path
//! must spell each file's name in its exact case, as GitHub Pages serves it. A fragment (`page.html#section`, or `#section` on the same page) must equal the `id` (or the
//! `name` of an `<a>`) of an element of the target HTML page; `#` and `#top` mean the top of
//! the page, a fragment holding `=` is page state a script reads (`providers/#status=live`),
//! not an element, and a line range of a rustdoc source page (`lib.rs.html#12-34`) names the
//! element of its first line (`id="12"`). An id may be spelled as the link spells it or
//! percent-decoded (rustdoc writes `id="impl-From%3CT%3E-for-T"`), as a browser tries both. Links with a scheme (`https:`, `mailto:`, `data:`) and protocol-relative
//! links leave the site and are not followed, but an `http:` or `https:` URL must parse (a
//! Markdown autolink that swallowed a quote, `http://localhost:4000%22`, does not).

use crate::fsutil;
use scraper::{Html, Selector};
use serde::Serialize;
use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Broken {
    pub page: String,
    pub link: String,
}

struct Page {
    links: Vec<String>,
    ids: BTreeSet<String>,
}

/// The broken links of the site in `out`, served under `base`.
pub fn run(out: &Path, base: &str) -> Result<Vec<Broken>, String> {
    let linked = Selector::parse("[href], [src]").unwrap();
    let with_id = Selector::parse("[id]").unwrap();
    let named = Selector::parse("a[name]").unwrap();
    let mut pages = BTreeMap::new();
    for file in fsutil::all_files(out, &|n| n.ends_with(".html")) {
        let doc = Html::parse_document(&fsutil::read(&file)?);
        let mut links: Vec<String> = vec![];
        for el in doc.select(&linked) {
            for attr in ["href", "src"] {
                if let Some(v) = el.value().attr(attr) {
                    if !links.iter().any(|l| l == v) {
                        links.push(v.to_string());
                    }
                }
            }
        }
        let mut ids: BTreeSet<String> = doc
            .select(&with_id)
            .filter_map(|e| e.value().attr("id").map(str::to_string))
            .collect();
        ids.extend(
            doc.select(&named)
                .filter_map(|e| e.value().attr("name").map(str::to_string)),
        );
        pages.insert(fsutil::rel(&file, out), Page { links, ids });
    }
    // Every file by its exact name: a lookup on a case-insensitive file system (the macOS
    // default) would accept `Foo.html` for `foo.html`, which GitHub Pages serves as a 404
    let files: BTreeSet<String> = fsutil::all_files(out, &|_| true)
        .iter()
        .map(|f| fsutil::rel(f, out))
        .collect();
    let mut broken = vec![];
    for (rel, page) in &pages {
        for link in &page.links {
            if !resolves(link, rel, &files, base, &pages) {
                broken.push(Broken {
                    page: rel.clone(),
                    link: link.clone(),
                });
            }
        }
    }
    Ok(broken)
}

/// An error listing every broken link; `Ok` when there is none.
pub fn ensure(broken: &[Broken]) -> Result<(), String> {
    if broken.is_empty() {
        return Ok(());
    }
    let lines: Vec<String> = broken
        .iter()
        .map(|b| format!("  {}: {}", b.page, b.link))
        .collect();
    Err(format!(
        "{} broken internal link(s):\n{}",
        broken.len(),
        lines.join("\n")
    ))
}

fn has_scheme(link: &str) -> bool {
    let mut chars = link.chars();
    match chars.next() {
        Some(c) if c.is_ascii_alphabetic() => {}
        _ => return false,
    }
    for c in chars {
        if c == ':' {
            return true;
        }
        if !(c.is_ascii_alphanumeric() || "+.-".contains(c)) {
            return false;
        }
    }
    false
}

/// `page` is the linking page relative to the site root, `files` holds every file; `pages`
/// maps every HTML page to its ids.
fn resolves(
    link: &str,
    page: &str,
    files: &BTreeSet<String>,
    base: &str,
    pages: &BTreeMap<String, Page>,
) -> bool {
    let (path, fragment) = split(link);
    if link.starts_with("//") {
        true
    } else if has_scheme(link) {
        external_ok(link)
    } else if path.is_empty() {
        fragment_ok(page, &fragment, pages)
    } else if let Some(rest) = path.strip_prefix('/') {
        let below = format!("/{rest}");
        match below.strip_prefix(base) {
            Some(inside) => target_ok(files, segments(inside), &fragment, pages),
            None => false,
        }
    } else {
        let dir = Path::new(page)
            .parent()
            .map(|d| d.to_string_lossy().into_owned())
            .unwrap_or_default();
        let mut segs = segments(&dir);
        segs.extend(segments(&path));
        target_ok(files, segs, &fragment, pages)
    }
}

fn decode(s: &str) -> String {
    percent_encoding::percent_decode_str(s)
        .decode_utf8_lossy()
        .into_owned()
}

/// The decoded path of a link and its fragment's spellings: decoded, then as written when that
/// differs. No fragment gives none.
fn split(link: &str) -> (String, Vec<String>) {
    let (before, fragment) = match link.split_once('#') {
        Some((b, f)) if decode(f) != f => (b, vec![decode(f), f.to_string()]),
        Some((b, f)) => (b, vec![f.to_string()]),
        None => (link, vec![]),
    };
    let path = before.split('?').next().unwrap_or("");
    (decode(path), fragment)
}

fn segments(path: &str) -> Vec<String> {
    path.split('/')
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .collect()
}

fn external_ok(link: &str) -> bool {
    let lower = link.to_ascii_lowercase();
    if lower.starts_with("http:") || lower.starts_with("https:") {
        url::Url::parse(link).is_ok()
    } else {
        true
    }
}

/// The segments of a path below the site root; a `..` above the root resolves to nothing.
fn target_ok(
    files: &BTreeSet<String>,
    segments: Vec<String>,
    fragment: &[String],
    pages: &BTreeMap<String, Page>,
) -> bool {
    let mut parts: Vec<String> = vec![];
    for seg in segments {
        match seg.as_str() {
            "." => {}
            ".." => {
                if parts.pop().is_none() {
                    return false;
                }
            }
            _ => parts.push(seg),
        }
    }
    let joined = parts.join("/");
    let rel = if !parts.is_empty() && files.contains(&joined) {
        joined
    } else {
        let index = if joined.is_empty() {
            "index.html".to_string()
        } else {
            format!("{joined}/index.html")
        };
        if files.contains(&index) {
            index
        } else {
            return false;
        }
    };
    fragment_ok(&rel, fragment, pages)
}

/// A fragment is checked on HTML pages only.
fn fragment_ok(rel: &str, spellings: &[String], pages: &BTreeMap<String, Page>) -> bool {
    let Some(decoded) = spellings.first() else {
        return true;
    };
    if decoded.is_empty() || decoded == "top" || decoded.contains('=') {
        return true;
    }
    let first_line = |f: &str| -> String {
        match f.split_once('-') {
            Some((a, b)) if is_line(a) && is_line(b) => a.to_string(),
            _ => f.to_string(),
        }
    };
    pages
        .get(rel)
        .is_none_or(|p| spellings.iter().any(|f| p.ids.contains(&first_line(f))))
}

fn is_line(s: &str) -> bool {
    !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reports_every_broken_internal_link_and_nothing_else() {
        let tmp = tempfile::tempdir().unwrap();
        let out = tmp.path();
        fsutil::write(
            &out.join("a/index.html"),
            r#"<h2 id="f">F</h2><a name="old">o</a>"#,
        )
        .unwrap();
        fsutil::write(&out.join("x.css"), "").unwrap();
        fsutil::write(
            &out.join("src.html"),
            r#"<a href=#3 id=3>3</a><h2 id="impl-A%3CT%3E">i</h2><h2 id="b c">b</h2>"#,
        )
        .unwrap();
        fsutil::write(
            &out.join("index.html"),
            r##"
<a href="/b/a/">ok</a> <a href="a/">ok</a> <link href="x.css"> <a href="#top">ok</a>
<a href="https://example.com/">ok</a> <a href="//cdn.example/x.js">ok</a>
<a href="mailto:a@example.com">ok</a> <a href="a/?q=1#f">ok</a>
<a href="/a/">outside the base</a> <a href="/b/missing.html">missing</a>
<a href="../x.css">above the root</a> <img src="nope.png"> <a href="a/../x.css">ok</a>
<h1 id="here">h</h1> <a href="#here">ok</a> <a href="#">ok</a> <a href="#gone">gone</a>
<a href="a/index.html#old">ok</a> <a href="/b/a/#f">ok</a> <a href="a/#nope">no id</a>
<a href="x.css#any">not HTML</a> <a href="a/#status=live">page state</a>
<a href="X.css">wrong case</a> <a href="A/">wrong case</a> <a href="/b/a/INDEX.html">case</a> <a href="http://localhost:4000%22">unparseable</a>
<a href="/b/">root</a> <a href="./a/index.html">dot</a> <a href="data:text/plain,x">data</a>
<a href="src.html#3-9">line range</a> <a href="src.html#4-9">no line 4</a> <a href="src.html#3-x">no range</a>
<a href="src.html#impl-A%3CT%3E">encoded id</a> <a href="src.html#b%20c">decoded id</a> <a href="src.html#x%3C">no id</a>
"##,
        )
        .unwrap();
        let mut broken: Vec<String> = run(out, "/b/")
            .unwrap()
            .into_iter()
            .map(|b| b.link)
            .collect();
        broken.sort();
        assert_eq!(
            broken,
            [
                "#gone",
                "../x.css",
                "/a/",
                "/b/a/INDEX.html",
                "/b/missing.html",
                "A/",
                "X.css",
                "a/#nope",
                "http://localhost:4000%22",
                "nope.png",
                "src.html#3-x",
                "src.html#4-9",
                "src.html#x%3C"
            ]
        );
    }

    #[test]
    fn links_from_a_nested_page_resolve_against_its_directory() {
        let tmp = tempfile::tempdir().unwrap();
        let out = tmp.path();
        fsutil::write(&out.join("index.html"), r#"<p id="top-id">t</p>"#).unwrap();
        fsutil::write(
            &out.join("docs/api/Sig.html"),
            r##"<a href="../../index.html#top-id">up</a> <a href="../root/MISSING.md">x</a>"##,
        )
        .unwrap();
        let broken = run(out, "/").unwrap();
        assert_eq!(
            broken,
            [Broken {
                page: "docs/api/Sig.html".into(),
                link: "../root/MISSING.md".into()
            }]
        );
    }

    #[test]
    fn ensure_lists_the_broken_links() {
        assert_eq!(ensure(&[]), Ok(()));
        let e = ensure(&[Broken {
            page: "index.html".into(),
            link: "/a/".into(),
        }])
        .unwrap_err();
        assert_eq!(e, "1 broken internal link(s):\n  index.html: /a/");
    }

    #[test]
    fn schemes_are_recognised_as_rfc_3986_has_them() {
        assert!(has_scheme("https://x"));
        assert!(has_scheme("MAILTO:a@b"));
        assert!(has_scheme("a+b.c-d:x"));
        assert!(!has_scheme("a/b:c"));
        assert!(!has_scheme("1http:x"));
        assert!(!has_scheme("noscheme"));
        assert!(!has_scheme(""));
    }
}
