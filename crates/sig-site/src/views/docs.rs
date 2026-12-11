//! The documentation browsers (`docs/`): the Markdown records of the repository rendered at
//! build time, each collection with a filterable index and a page per record, interlinked.
//!
//! What each Phoenix module did, and where it is now:
//!
//! * `Sig.Documentation.Processor` (front matter in TOML or YAML, metadata, title, summary,
//!   rendering, discovery) is [`discover`] and [`Record`], rendering through
//!   [`crate::adrs::render_markdown`] (comrak, raw HTML dropped, relative links resolved).
//! * `SigWeb.DocumentationController` served the root documents it lists (`@documents`) and
//!   the ADRs: the `project` collection is read from that list, the ADRs are `adrs/`.
//! * `SigWeb.AdrsLive` (search, status filter, one ADR) is `adrs/` with its filters.
//! * `SigWeb.RequirementsLive`, `SigWeb.IdeasLive.Index` and `SigWeb.GardenLive.Index` are the
//!   `requirements`, `ideas` and `garden` collections. The ideas and the garden keep their
//!   interactive board (propose and vote an idea, plant and water a seed) on the blackboard in
//!   `sig_core.wasm`, seeded with the records, its actions in the URL hash.
//! * `SigWeb.LicenseLive.Index` (sections, search, bookmarks, reading progress) is
//!   `docs/licence/`, its state in the URL hash.
//! * `SigWeb.DocsLive` (the documentation health dashboard) is the inventory of `docs/`: the
//!   collections, records, words and statuses. Its validation is the build's link check, which
//!   fails the build on any broken internal link; its healing and monitoring acted on a running
//!   node and have no static counterpart.
//!
//! port: Sig.Documentation.**, SigWeb.DocumentationController
//! port: SigWeb.DocsLive, SigWeb.AdrsLive, SigWeb.RequirementsLive, SigWeb.IdeasLive.**
//! port: SigWeb.GardenLive.**, SigWeb.LicenseLive.**

use crate::adrs;
use crate::fsutil;
use regex::Regex;
use serde::Serialize;
use std::collections::BTreeMap;
use std::path::Path;

/// A collection: its id (the path under `docs/`), its label, and where its records come
/// from.
pub struct Source {
    pub id: &'static str,
    pub label: &'static str,
    pub kind: Kind,
    /// The Phoenix modules that served this collection (their old routes lead to its page).
    pub modules: &'static [&'static str],
}

pub enum Kind {
    /// The root documents `SigWeb.DocumentationController` lists in `@documents`.
    Controller(&'static str),
    /// Every `*.md` under a directory (recursively); its own `README.md` is the introduction.
    Dir(&'static str),
    /// One file, split into its `##` sections.
    File(&'static str),
}

/// The collections, in the order the hub shows them.
pub const SOURCES: [Source; 5] = [
    Source {
        id: "project",
        label: "Project documents",
        kind: Kind::Controller("lib/sig_web/controllers/documentation_controller.ex"),
        modules: &["SigWeb.DocumentationController", "SigWeb.DocsLive"],
    },
    Source {
        id: "requirements",
        label: "Requirements",
        kind: Kind::Dir("docs/requirements"),
        modules: &["SigWeb.RequirementsLive"],
    },
    Source {
        id: "ideas",
        label: "Ideas",
        kind: Kind::Dir("docs/ideas"),
        modules: &["SigWeb.IdeasLive"],
    },
    Source {
        id: "garden",
        label: "Knowledge garden",
        kind: Kind::Dir("docs/garden"),
        modules: &["SigWeb.GardenLive"],
    },
    Source {
        id: "licence",
        label: "Licence",
        kind: Kind::File("LICENSE.md"),
        modules: &["SigWeb.LicenseLive"],
    },
];

/// One Markdown record with the metadata `Sig.Documentation.Processor` extracted.
#[derive(Debug, Clone, Serialize)]
pub struct Record {
    pub collection: String,
    /// The page, relative to the base (`docs/ideas/idea-0014-flipper-zero-app.html`).
    pub href: String,
    /// The record's path inside its collection, without `.md` (`hydra/README`).
    pub slug: String,
    pub title: String,
    pub summary: String,
    pub status: String,
    pub priority: String,
    pub category: String,
    pub tags: Vec<String>,
    pub date: String,
    /// The group a record belongs to: its subdirectory (`hydra`), else the collection.
    pub group: String,
    pub words: usize,
    pub source: String,
    #[serde(skip)]
    pub markdown: String,
}

/// A collection with its records and introduction.
#[derive(Debug, Clone, Serialize)]
pub struct Collection {
    pub id: String,
    pub label: String,
    /// Where it is read from (a directory, a file, or the controller's list).
    pub source: String,
    pub records: Vec<Record>,
    /// The collection's own README, rendered on its index.
    #[serde(skip)]
    pub intro: Option<(String, String)>,
}

/// Every collection of [`SOURCES`] under `root`. A missing directory or file is an error.
pub fn discover(root: &Path) -> Result<Vec<Collection>, String> {
    SOURCES.iter().map(|s| collection(root, s)).collect()
}

fn collection(root: &Path, s: &Source) -> Result<Collection, String> {
    let mut intro = None;
    let mut files: Vec<String> = vec![];
    let label_source;
    match s.kind {
        Kind::Controller(file) => {
            label_source = file.to_string();
            files = controller_documents(&fsutil::read(&root.join(file))?)?;
        }
        Kind::Dir(dir) => {
            label_source = dir.to_string();
            let path = root.join(dir);
            if !path.is_dir() {
                return Err(format!("{}: no such directory", path.display()));
            }
            for f in fsutil::files(&path, &|n| n.ends_with(".md")) {
                let rel = fsutil::rel(&f, root);
                if rel == format!("{dir}/README.md") {
                    intro = Some((rel.clone(), fsutil::read(&f)?));
                } else {
                    files.push(rel);
                }
            }
        }
        Kind::File(file) => {
            label_source = file.to_string();
            files.push(file.into());
        }
    }
    files.sort();
    let base_dir = match s.kind {
        Kind::Dir(dir) => format!("{dir}/"),
        _ => String::new(),
    };
    let records = files
        .iter()
        .map(|file| {
            let text = fsutil::read(&root.join(file))?;
            let rel = file.strip_prefix(&base_dir).unwrap_or(file);
            Ok(record(s.id, rel, file, &text))
        })
        .collect::<Result<Vec<_>, String>>()?;
    Ok(Collection {
        id: s.id.into(),
        label: s.label.into(),
        source: label_source,
        records,
        intro,
    })
}

/// The documents `@documents [...]` names in the controller's source.
pub fn controller_documents(source: &str) -> Result<Vec<String>, String> {
    let list = Regex::new(r"@documents\s*\[([^\]]*)\]").unwrap();
    let item = Regex::new(r#""([^"]+)""#).unwrap();
    let c = list
        .captures(source)
        .ok_or("the documentation controller declares no @documents")?;
    Ok(item
        .captures_iter(&c[1])
        .map(|m| m[1].to_string())
        .collect())
}

/// A record from its text: `rel` is its path inside the collection, `source` its path in the
/// repository.
pub fn record(collection: &str, rel: &str, source: &str, text: &str) -> Record {
    let body = adrs::strip_frontmatter(text);
    let slug = rel.trim_end_matches(".md").to_string();
    let group = match slug.rsplit_once('/') {
        Some((dir, _)) => dir.to_string(),
        None => collection.to_string(),
    };
    let href = if collection == "licence" {
        "docs/licence/".to_string()
    } else {
        format!("docs/{collection}/{slug}.html")
    };
    let mut tags = list_meta(text, "tags");
    tags.sort();
    tags.dedup();
    let category = meta(text, "category")
        .or_else(|| list_meta(text, "categories").into_iter().next())
        .unwrap_or_default();
    Record {
        collection: collection.into(),
        href,
        title: clean(&adrs::title(&body, rel)),
        summary: summary(&body),
        status: meta(text, "status").unwrap_or_default(),
        priority: meta(text, "priority").unwrap_or_default(),
        category,
        tags,
        date: meta(text, "date")
            .or_else(|| meta(text, "created"))
            .unwrap_or_default(),
        group,
        words: body.split_whitespace().count(),
        slug,
        source: source.into(),
        markdown: body,
    }
}

/// Inline Markdown emphasis and code marks out of a title.
fn clean(s: &str) -> String {
    Regex::new(r"[*_`]")
        .unwrap()
        .replace_all(s, "")
        .trim()
        .to_string()
}

/// A metadata value in any form the records use: front matter `key: v` or `key = "v"`, or a
/// bold line `**Key**: v` / `**Key:** v`. Case-insensitive; the first match wins.
pub fn meta(text: &str, key: &str) -> Option<String> {
    let k = regex::escape(key);
    let patterns = [
        format!(r#"(?mi)^{k}\s*[:=]\s*["']?([^"'\n\[]+?)["']?\s*$"#),
        format!(r"(?mi)^\*\*{k}\*\*:\s*([^\n]+)"),
        format!(r"(?mi)^\*\*{k}:\*\*\s*([^\n]+)"),
        format!(r"(?mi)^-\s+\*\*{k}\*\*:\s*([^\n]+)"),
    ];
    patterns.iter().find_map(|p| {
        Regex::new(p)
            .unwrap()
            .captures(text)
            .map(|c| clean(&c[1]))
            .filter(|v| !v.is_empty())
    })
}

/// A list value: `key = ["a", "b"]` or `key: [a, b]`.
pub fn list_meta(text: &str, key: &str) -> Vec<String> {
    let re = Regex::new(&format!(
        r"(?mi)^{}\s*[:=]\s*\[([^\]]*)\]",
        regex::escape(key)
    ))
    .unwrap();
    re.captures(text)
        .map(|c| {
            c[1].split(',')
                .map(|s| s.trim().trim_matches(['"', '\'']).trim().to_string())
                .filter(|s| !s.is_empty())
                .collect()
        })
        .unwrap_or_default()
}

/// The first paragraph of prose (no heading, rule, list, table, metadata line or quote),
/// at most 240 characters.
pub fn summary(body: &str) -> String {
    let para = body
        .split("\n\n")
        .map(str::trim)
        .find(|p| {
            !p.is_empty()
                && !p.starts_with(['#', '-', '*', '|', '>', '`', '<', '+', '='])
                && !p.starts_with(char::is_numeric)
        })
        .unwrap_or("");
    let text = clean(&para.split_whitespace().collect::<Vec<_>>().join(" "));
    let links = Regex::new(r"\[([^\]]*)\]\([^)]*\)").unwrap();
    let text = links.replace_all(&text, "$1").into_owned();
    if text.chars().count() > 240 {
        let cut: String = text.chars().take(237).collect();
        format!("{}...", cut.trim_end())
    } else {
        text
    }
}

/// The repository paths every page of the site renders, mapped to their hrefs (with the
/// base): a link between records, or to an ADR, stays on the site.
pub fn page_map<'a>(
    collections: &'a [Collection],
    adrs: &'a [adrs::Adr],
    base: &str,
) -> BTreeMap<&'a str, String> {
    let mut m: BTreeMap<&str, String> = BTreeMap::new();
    for a in adrs {
        m.insert(&a.source, format!("{base}adrs/{}.html", a.slug));
    }
    for c in collections {
        for r in &c.records {
            m.insert(&r.source, format!("{base}{}", r.href));
        }
        if let Some((src, _)) = &c.intro {
            m.insert(src, format!("{base}docs/{}/", c.id));
        }
    }
    m
}

/// A record's Markdown as HTML (see [`adrs::render_markdown`]). A heading that starts with an
/// emoji has two anchors: the id GitHub and comrak give it (`-hydra-garden`) and the one ExDoc
/// gives it (`hydra-garden`), since the records link to both.
pub fn render(markdown: &str, source: &str, pages: &BTreeMap<&str, String>, blob: &str) -> String {
    let html = adrs::render_markdown(markdown, source, pages, blob);
    Regex::new(r#"<h([1-6]) id="(-+)([^"]*)">"#)
        .unwrap()
        .replace_all(&html, r#"<h$1 id="$2$3"><span id="$3"></span>"#)
        .into_owned()
}

/// A section of a rendered document: the HTML between one `<h2>` and the next.
#[derive(Debug, Clone, Serialize)]
pub struct Section {
    pub id: String,
    pub title: String,
    pub html: String,
    pub words: usize,
}

/// Splits rendered HTML at its `<h2>` headings: the part before the first is the preamble
/// (`id` empty), every other part starts with its heading.
pub fn sections(html: &str) -> Vec<Section> {
    let h2 = Regex::new(r#"<h2(?: id="([^"]*)")?>"#).unwrap();
    let tags = Regex::new(r"<[^>]+>").unwrap();
    let mut starts: Vec<(usize, String)> = h2
        .captures_iter(html)
        .map(|c| {
            (
                c.get(0).unwrap().start(),
                c.get(1).map_or("", |m| m.as_str()).into(),
            )
        })
        .collect();
    starts.insert(0, (0, String::new()));
    let mut out = vec![];
    for (i, (at, id)) in starts.iter().enumerate() {
        let end = starts.get(i + 1).map_or(html.len(), |(e, _)| *e);
        let part = &html[*at..end];
        if id.is_empty() && part.trim().is_empty() {
            continue;
        }
        let title = part
            .find("</h2>")
            .filter(|_| !id.is_empty())
            .map(|e| tags.replace_all(&part[..e], "").trim().to_string())
            .unwrap_or_default();
        let words = tags.replace_all(part, " ").split_whitespace().count();
        out.push(Section {
            id: id.clone(),
            title: decode(&title),
            html: part.to_string(),
            words,
        });
    }
    out
}

/// The entities comrak writes, back to text (the template escapes again).
fn decode(s: &str) -> String {
    s.replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&amp;", "&")
}

/// The documentation inventory the hub shows (the port of the DocsLive overview): per
/// collection its records and words, and the statuses across all of them.
#[derive(Debug, Clone, Serialize)]
pub struct Inventory {
    pub records: usize,
    pub words: usize,
    pub collections: usize,
    pub statuses: Vec<(String, usize)>,
}

pub fn inventory(collections: &[Collection]) -> Inventory {
    let mut statuses: BTreeMap<String, usize> = BTreeMap::new();
    let mut records = 0;
    let mut words = 0;
    for c in collections {
        for r in &c.records {
            records += 1;
            words += r.words;
            let s = if r.status.is_empty() {
                "no status".to_string()
            } else {
                r.status.to_lowercase()
            };
            *statuses.entry(s).or_default() += 1;
        }
    }
    let mut statuses: Vec<(String, usize)> = statuses.into_iter().collect();
    statuses.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
    Inventory {
        records,
        words,
        collections: collections.len(),
        statuses,
    }
}

/// The distinct non-empty values of a field across records, sorted.
pub fn distinct(records: &[Record], field: fn(&Record) -> &str) -> Vec<String> {
    let mut v: Vec<String> = records
        .iter()
        .map(field)
        .filter(|s| !s.is_empty())
        .map(String::from)
        .collect();
    v.sort();
    v.dedup();
    v
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn metadata_comes_from_toml_yaml_and_bold_lines() {
        let toml = "+++\ntitle = \"T\"\ndate = 2025-01-09\n[taxonomies]\ntags = [\"b\", \"a\"]\n\
                    categories = [\"research\", \"technical\"]\n+++\n# IDEA-0003: Nabla\n\nBody.\n";
        let r = record(
            "ideas",
            "idea-0003-nabla.md",
            "docs/ideas/idea-0003-nabla.md",
            toml,
        );
        assert_eq!(r.title, "IDEA-0003: Nabla");
        assert_eq!(r.date, "2025-01-09");
        assert_eq!(r.tags, ["a", "b"]);
        assert_eq!(r.category, "research");
        assert_eq!(r.href, "docs/ideas/idea-0003-nabla.html");
        assert_eq!(r.summary, "Body.");

        let bold =
            "# REQ\n\n**Status**: Active  \n**Priority:** Critical\n**Category**: Functional\n\n\
                    The system **SHALL** answer.\n";
        let r = record("requirements", "r.md", "docs/requirements/r.md", bold);
        assert_eq!(
            (r.status.as_str(), r.priority.as_str()),
            ("Active", "Critical")
        );
        assert_eq!(r.category, "Functional");
        assert_eq!(r.summary, "The system SHALL answer.");
        assert_eq!(r.group, "requirements");

        let nested = record(
            "garden",
            "hydra/README.md",
            "docs/garden/hydra/README.md",
            "x\n",
        );
        assert_eq!(
            (nested.group.as_str(), nested.slug.as_str()),
            ("hydra", "hydra/README")
        );
        assert_eq!(nested.title, "hydra/README.md");
    }

    #[test]
    fn the_controller_list_is_read_from_its_source() {
        let src = r#"  @documents ["README.md", "MVP.md"]"#;
        assert_eq!(controller_documents(src).unwrap(), ["README.md", "MVP.md"]);
        assert!(controller_documents("nothing").is_err());
    }

    #[test]
    fn a_long_summary_is_cut_and_links_keep_their_text() {
        let long = format!("# T\n\n{}\n", "word ".repeat(80));
        assert!(summary(&long).ends_with("..."));
        assert!(summary(&long).chars().count() <= 240);
        assert_eq!(summary("See [the ADR](x.md) now.\n"), "See the ADR now.");
    }

    #[test]
    fn an_emoji_heading_answers_to_both_anchors() {
        let html = render(
            "## 🌐 GHL Overview\n\n[x](#ghl-overview)\n",
            "L.md",
            &BTreeMap::new(),
            "b",
        );
        assert!(
            html.contains(r#"<h2 id="-ghl-overview"><span id="ghl-overview"></span>"#),
            "{html}"
        );
    }

    #[test]
    fn sections_split_at_h2_and_keep_the_preamble() {
        let html = "<h1>L</h1>\n<p>pre</p>\n<h2 id=\"a\">A &amp; B</h2>\n<p>one two</p>\n<h2 id=\"b\">B</h2>\n";
        let s = sections(html);
        assert_eq!(s.len(), 3);
        assert_eq!(s[0].id, "");
        assert_eq!((s[1].id.as_str(), s[1].title.as_str()), ("a", "A & B"));
        assert_eq!(s[1].words, 5);
        assert!(s[2].html.starts_with("<h2 id=\"b\">"));
    }

    #[test]
    fn the_inventory_counts_records_words_and_statuses() {
        let a = record("x", "a.md", "a.md", "**Status**: Draft\n\none two\n");
        let b = record("x", "b.md", "b.md", "three\n");
        let c = Collection {
            id: "x".into(),
            label: "X".into(),
            source: "x".into(),
            records: vec![a, b],
            intro: None,
        };
        let inv = inventory(&[c]);
        assert_eq!((inv.records, inv.collections), (2, 1));
        assert_eq!(inv.statuses, [("draft".into(), 1), ("no status".into(), 1)]);
    }

    #[test]
    fn this_repository_has_every_collection() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let all = discover(&root).unwrap();
        assert_eq!(all.len(), SOURCES.len());
        let project = &all[0];
        assert!(project.records.iter().any(|r| r.source == "README.md"));
        assert_eq!(all[4].records.len(), 1);
        assert!(all.iter().all(|c| !c.records.is_empty()));
    }
}
