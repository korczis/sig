//! The site's search: a static index built with the site (`api/search.json`), searched in the
//! browser by the blackboard's search in `sig_core.wasm` (`search/`).
//!
//! `Sig.MeiliSearch.IndexManager` configured indexes on a hosted Meilisearch server (primary
//! key, searchable, filterable and sortable attributes, ranking rules) and indexed, searched,
//! counted and deleted documents in them. Here the indexes are what a reader can search on a
//! static site: every page the build writes, split into one index per section of the site
//! (`adrs`, `docs`, `providers`, ...), plus one document per provider, per port area and per
//! licence section, so a hit leads to the exact row. The index declares the same settings
//! Meilisearch took (`primary_key`, `searchable_attributes`, `filterable_attributes`,
//! `ranking_rules`) and the page applies them: every term must appear (`words`), hits in the
//! title rank first (`attribute`), then by how often the terms occur. The indexes of a running
//! node (agent messages, society events, LLM content, system logs) hold no data on a static
//! site and are not built.
//!
//! port: Sig.MeiliSearch.**

use crate::pages::Page;
use regex::Regex;
use serde::Serialize;
use serde_json::{json, Value};
use std::collections::BTreeMap;

/// The schema of `api/search.json`.
pub const SCHEMA: &str = "sig.search.index/v1";

/// The longest text a document keeps, in characters.
pub const MAX_TEXT: usize = 6000;

/// One document of the index.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Entry {
    pub id: String,
    pub index: String,
    pub title: String,
    pub text: String,
    /// Relative to the base.
    pub href: String,
}

/// The visible text of an HTML fragment: scripts, styles and tags out, entities decoded,
/// whitespace collapsed.
pub fn text(html: &str) -> String {
    let blocks = Regex::new(r"(?is)<(script|style|svg|nav)\b.*?</(script|style|svg|nav)>").unwrap();
    let tags = Regex::new(r"<[^>]*>").unwrap();
    let t = blocks.replace_all(html, " ");
    let t = tags.replace_all(&t, " ");
    let t = t
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&nbsp;", " ")
        .replace("&amp;", "&");
    t.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn cut(s: &str) -> String {
    s.chars().take(MAX_TEXT).collect()
}

/// The index a page path belongs to: its first segment (`adrs/x.html` -> `adrs`), the
/// top-level pages to `pages`.
pub fn index_of(path: &str) -> String {
    match path.split_once('/') {
        Some((first, _)) => first.to_string(),
        None => "pages".into(),
    }
}

/// The href of a page path: `index.html` drops, so `docs/index.html` is `docs/`.
pub fn href_of(path: &str) -> String {
    path.strip_suffix("index.html").unwrap_or(path).to_string()
}

/// One document per HTML page (data files and the 404 page left out).
pub fn from_pages(pages: &[Page]) -> Vec<Entry> {
    pages
        .iter()
        .filter(|p| p.layout && p.path != "404.html")
        .map(|p| Entry {
            id: format!("page:{}", href_of(&p.path)),
            index: index_of(&p.path),
            title: p.title.clone(),
            text: cut(&format!("{} {}", p.description, text(&p.content))),
            href: href_of(&p.path),
        })
        .collect()
}

/// The index as `api/search.json`: the settings of each index (with its document count) and
/// every document, sorted by id.
pub fn json(mut entries: Vec<Entry>, revision: &str) -> Value {
    entries.sort_by(|a, b| a.id.cmp(&b.id));
    entries.dedup_by(|a, b| a.id == b.id);
    let mut counts: BTreeMap<&str, usize> = BTreeMap::new();
    for e in &entries {
        *counts.entry(e.index.as_str()).or_default() += 1;
    }
    let indexes: Vec<Value> = counts
        .iter()
        .map(|(uid, n)| {
            json!({
                "uid": uid,
                "primary_key": "id",
                "searchable_attributes": ["title", "text"],
                "filterable_attributes": ["index"],
                "ranking_rules": ["words", "attribute", "frequency"],
                "documents": n,
            })
        })
        .collect();
    json!({
        "schema": SCHEMA,
        "revision": revision,
        "indexes": indexes,
        "documents": entries,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn text_drops_markup_scripts_and_entities() {
        let html = "<h1>A &amp; B</h1><script>var x = '<p>';</script>\n<p>one  <b>two</b></p><nav>menu</nav>";
        assert_eq!(text(html), "A & B one two");
    }

    #[test]
    fn indexes_and_hrefs_follow_the_path() {
        assert_eq!(index_of("index.html"), "pages");
        assert_eq!(index_of("adrs/x.html"), "adrs");
        assert_eq!(href_of("docs/index.html"), "docs/");
        assert_eq!(href_of("adrs/x.html"), "adrs/x.html");
    }

    #[test]
    fn pages_become_documents_and_the_index_counts_them() {
        let pages = vec![
            Page::html("index.html", "Home", None, "d", "<p>hello</p>".into()),
            Page::html("adrs/a.html", "A", None, "", "x".repeat(MAX_TEXT + 10)),
            Page::html("404.html", "Missing", None, "", String::new()),
            Page::data("api/x.json", "{}".into()),
        ];
        let entries = from_pages(&pages);
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0].text, "d hello");
        assert_eq!(entries[1].text.chars().count(), MAX_TEXT);
        let j = json(entries, "abc");
        assert_eq!(j["schema"], SCHEMA);
        assert_eq!(j["indexes"][0]["uid"], "adrs");
        assert_eq!(j["indexes"][1]["documents"], 1);
        // the home page's href is empty, so its id sorts first
        assert_eq!(j["documents"][0]["id"], "page:");
        assert_eq!(j["documents"][1]["id"], "page:adrs/a.html");
    }
}
