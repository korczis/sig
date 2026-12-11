//! The pages that replace the Phoenix app's LiveViews (wave 3 of the port, ADR 0004): each
//! submodule derives what its page shows from the repository and names, in its `port:`
//! marker, the Elixir modules it replaces. [`derive()`] reads the repository once;
//! [`pages`] renders every page and data file from that.

pub mod docs;
pub mod labs;
pub mod osint;
pub mod quality;
pub mod redirects;
pub mod search;

use crate::fsutil;
use crate::pages::{json_script, Ctx, Page, Renderer};
use minijinja::{context, Value as Jv};
use serde::Serialize;
use serde_json::{json, Value};
use std::path::Path;

/// The templates of these pages, added to the site's environment.
pub const TEMPLATES: [(&str, &str); 10] = [
    ("traits", include_str!("../../templates/traits.html.jinja")),
    ("labs", include_str!("../../templates/labs.html.jinja")),
    ("osint", include_str!("../../templates/osint.html.jinja")),
    (
        "quality",
        include_str!("../../templates/quality.html.jinja"),
    ),
    ("search", include_str!("../../templates/search.html.jinja")),
    (
        "docs_hub",
        include_str!("../../templates/docs_hub.html.jinja"),
    ),
    (
        "docs_collection",
        include_str!("../../templates/docs_collection.html.jinja"),
    ),
    (
        "docs_record",
        include_str!("../../templates/docs_record.html.jinja"),
    ),
    (
        "docs_licence",
        include_str!("../../templates/docs_licence.html.jinja"),
    ),
    (
        "docs_board",
        include_str!("../../templates/docs_board.html.jinja"),
    ),
];

fn jv<T: Serialize>(value: T) -> Jv {
    Jv::from(minijinja::value::Serde(value))
}

/// What the pages of this module render from, derived by [`derive()`].
#[derive(Debug, Default)]
pub struct Data {
    /// Where every former Phoenix route went (the 404 page's table and the redirects).
    pub redirects: Vec<redirects::Rule>,
    /// The documentation collections (`docs/`).
    pub collections: Vec<docs::Collection>,
    /// The coverage report of the build, when it has one.
    pub coverage: Option<quality::Coverage>,
    /// The tests declared, per directory and crate.
    pub tests: Vec<quality::TestCount>,
    /// The labs catalogue (`share/labs/labs.yaml`).
    pub labs: Vec<labs::Category>,
}

/// The former routes: the ledger's `routes` (a frozen record holds them), else the router's.
fn routes(root: &Path, ledger: &Value) -> Result<Vec<redirects::Route>, String> {
    if ledger["routes"].is_array() {
        return serde_json::from_value(ledger["routes"].clone())
            .map_err(|e| format!("the port ledger's routes: {e}"));
    }
    let router = fsutil::read(&root.join("lib/sig_web/router.ex"))?;
    let redirector = root.join("lib/sig_web/controllers/redirect_controller.ex");
    let redirector = if redirector.is_file() {
        fsutil::read(&redirector)?
    } else {
        String::new()
    };
    Ok(redirects::resolve(
        redirects::routes(&router),
        "SigWeb.RedirectController",
        &redirector,
    ))
}

/// Reads the repository under `root` for these pages; `ledger` is the port ledger.
pub fn derive(root: &Path, ledger: &Value) -> Result<Data, String> {
    let routes = routes(root, ledger)?;
    Ok(Data {
        redirects: redirects::rules(&routes, ledger, &module_pages()),
        collections: docs::discover(root)?,
        coverage: quality::read(root)?,
        tests: quality::tests(root)?,
        labs: labs::read(root)?,
    })
}

/// Every page and data file of these views. `existing` are the paths the site already writes:
/// a redirect never replaces one.
pub fn pages(ctx: &Ctx, r: &Renderer, existing: &[String]) -> Result<Vec<Page>, String> {
    let mut out: Vec<Page> = docs_pages(ctx, r)?;
    out.extend(quality_pages(ctx, r)?);
    let v = ctx.views;
    let scenarios: Vec<&labs::Scenario> = v.labs.iter().flat_map(|c| &c.scenarios).collect();
    out.push(Page::html(
        "labs/index.html",
        "Labs",
        Some("labs"),
        "Multi-agent lab scenarios started on a blackboard in wasm32, in your browser.",
        r.render(
            "labs",
            context! {
                categories => jv(&v.labs),
                scenarios => scenarios.len(),
                described => scenarios.iter().filter(|s| s.described).count(),
            },
        )?,
    ));
    out.push(Page::html(
        "labs/traits/index.html",
        "Agent traits",
        Some("labs"),
        "An agent's trait profile from sig-agents, edited, evolved and predicted in your browser.",
        r.render("traits", context! {})?,
    ));
    let o = osint::view(ctx);
    out.push(Page::html(
        "osint/index.html",
        "OSINT search",
        Some("osint"),
        "Search the Czech registries from your browser with sig-osint in wasm32.",
        r.render(
            "osint",
            context! {
                total => o.total, live => o.live,
                regions => o.regions, categories => o.categories,
            },
        )?,
    ));
    out.push(Page::html(
        "search/index.html",
        "Search",
        Some("search"),
        "Search every page, decision, record, provider and port area of SIG, in your browser.",
        r.render("search", context! {})?,
    ));
    let taken = |path: &str, out: &[Page]| {
        existing.iter().any(|p| p == path) || out.iter().any(|p| p.path == path)
    };
    for rule in &ctx.views.redirects {
        let (Some(file), Some(page)) = (redirects::redirect_file(rule), rule.page.as_deref())
        else {
            continue;
        };
        if taken(&file, &out) {
            continue;
        }
        let html = redirects::redirect_html(&format!("{}{page}", ctx.base), &rule.title);
        out.push(Page::data(file, html));
    }
    Ok(out)
}

/// `[value, label]` options of a select, from distinct values.
fn options(values: Vec<String>) -> Vec<(String, String)> {
    values.into_iter().map(|v| (v.to_lowercase(), v)).collect()
}

/// The documentation hub, each collection's index, a page per record, and the licence reader.
fn docs_pages(ctx: &Ctx, r: &Renderer) -> Result<Vec<Page>, String> {
    let cols = &ctx.views.collections;
    let blob = format!("{}/blob/{}", ctx.facts.repo_url, ctx.facts.revision);
    let map = docs::page_map(cols, ctx.adrs, &ctx.base);
    let summaries: Vec<Value> = cols
        .iter()
        .map(|c| {
            json!({"id": c.id, "label": c.label, "source": c.source, "records": c.records,
                   "words": c.records.iter().map(|r| r.words).sum::<usize>()})
        })
        .collect();
    let mut out = vec![Page::html(
        "docs/index.html",
        "Documentation",
        Some("docs"),
        "The Markdown records of SIG: project documents, requirements, ideas, the knowledge \
         garden and the licence, rendered and interlinked.",
        r.render(
            "docs_hub",
            context! { collections => jv(summaries), inventory => jv(docs::inventory(cols)) },
        )?,
    )];
    for c in cols {
        let col = jv(json!({"id": c.id, "label": c.label, "source": c.source,
                            "records": c.records}));
        if c.id == "licence" {
            let rec = &c.records[0];
            let html = docs::render(&rec.markdown, &rec.source, &map, &blob);
            out.push(Page::html(
                "docs/licence/index.html",
                rec.title.clone(),
                Some("docs"),
                format!("The licence of SIG ({}), section by section.", rec.source),
                r.render(
                    "docs_licence",
                    context! { col, r => jv(rec), sections => jv(docs::sections(&html)) },
                )?,
            ));
            continue;
        }
        let intro = c.intro.as_ref().map(|(src, text)| {
            let body = crate::adrs::strip_frontmatter(text);
            (docs::summary(&body), docs::render(&body, src, &map, &blob))
        });
        let lead = match &intro {
            Some((summary, _)) if !summary.is_empty() => summary.clone(),
            _ => format!("{} records read from {}.", c.records.len(), c.source),
        };
        let board = board(c);
        out.push(Page::html(
            format!("docs/{}/index.html", c.id),
            c.label.clone(),
            Some("docs"),
            format!(
                "{}: {} records of SIG, searchable and filtered.",
                c.label,
                c.records.len()
            ),
            r.render(
                "docs_collection",
                context! {
                    col => col.clone(),
                    lead,
                    intro => intro.map(|(_, html)| Jv::from_safe_string(html)),
                    statuses => options(docs::distinct(&c.records, |r| &r.status)),
                    categories => options(docs::distinct(&c.records, |r| &r.category)),
                    groups => docs::distinct(&c.records, |r| &r.group)
                        .into_iter()
                        .map(|g| (g.clone(), g))
                        .collect::<Vec<_>>(),
                    board,
                },
            )?,
        ));
        for (i, rec) in c.records.iter().enumerate() {
            let html = docs::render(&rec.markdown, &rec.source, &map, &blob);
            let toc: Vec<docs::Section> = docs::sections(&html)
                .into_iter()
                .filter(|s| !s.id.is_empty())
                .collect();
            out.push(Page::html(
                rec.href.clone(),
                rec.title.clone(),
                Some("docs"),
                if rec.summary.is_empty() {
                    format!("{} ({})", rec.title, c.label)
                } else {
                    rec.summary.clone()
                },
                r.render(
                    "docs_record",
                    context! {
                        col => col.clone(),
                        r => jv(rec),
                        body => Jv::from_safe_string(html),
                        toc => jv(toc),
                        prev => i.checked_sub(1).map(|j| jv(&c.records[j])),
                        next => c.records.get(i + 1).map(jv),
                    },
                )?,
            ));
        }
    }
    Ok(out)
}

/// The interactive board of a collection (ideas and garden), or none.
fn board(c: &docs::Collection) -> Option<Jv> {
    let (title, text, field, facet, add, verb) = match c.id.as_str() {
        "ideas" => (
            "Ideas board",
            "Propose an idea and vote on any, as the Phoenix ideas lab did.",
            "Idea",
            "Category",
            "Propose",
            "Vote",
        ),
        "garden" => (
            "Garden board",
            "Plant a seed and water it through its growth stages (seed, sprout, growing, \
             flowering, mature, wisdom), as the Phoenix garden did; the records are mature \
             plants.",
            "Seed",
            "Type",
            "Plant",
            "Water",
        ),
        _ => return None,
    };
    let kind = |r: &docs::Record| -> String {
        if c.id == "garden" {
            r.group.clone()
        } else if r.category.is_empty() {
            "uncategorised".into()
        } else {
            r.category.to_lowercase()
        }
    };
    let seed: Vec<Value> = c
        .records
        .iter()
        .map(|r| {
            json!({"id": r.slug.replace('/', "--"), "title": r.title, "kind": kind(r),
                        "href": r.href})
        })
        .collect();
    let mut opts: Vec<String> = c.records.iter().map(kind).collect();
    opts.sort();
    opts.dedup();
    Some(context! {
        kind => c.id.clone(), title, text, field, facet, add, verb,
        options => opts, seed => json_script(&seed),
    })
}

/// `api/search.json`: every page of the site (`pages`, after every other page was made), one
/// document per provider, per port area and per licence section.
pub fn search_index(ctx: &Ctx, pages: &[Page]) -> Page {
    let mut entries = search::from_pages(pages);
    for p in &ctx.facts.providers {
        let mut words = vec![p.id.as_str(), p.name.as_str()];
        words.extend(p.country.as_deref());
        words.extend(p.region.as_deref());
        words.extend(p.category.as_deref());
        words.extend(p.features.iter().map(String::as_str));
        words.push(if p.live { "live" } else { "stub" });
        entries.push(search::Entry {
            id: format!("provider:{}", p.id),
            index: "providers".into(),
            title: format!("{} (provider)", p.name),
            text: words.join(" "),
            href: format!("providers/#q={}", p.id),
        });
    }
    for a in ctx.ledger["areas"].as_array().into_iter().flatten() {
        let id = a["id"].as_str().unwrap_or("");
        entries.push(search::Entry {
            id: format!("area:{id}"),
            index: "port".into(),
            title: format!("{} (port area {id})", a["title"].as_str().unwrap_or("")),
            text: format!(
                "{} {} {}",
                a["target_label"].as_str().unwrap_or(""),
                a["status"].as_str().unwrap_or(""),
                a["reason"].as_str().unwrap_or("")
            ),
            href: format!("port/#area={id}"),
        });
    }
    let blob = format!("{}/blob/{}", ctx.facts.repo_url, ctx.facts.revision);
    let map = docs::page_map(&ctx.views.collections, ctx.adrs, &ctx.base);
    for c in ctx.views.collections.iter().filter(|c| c.id == "licence") {
        for rec in &c.records {
            let html = docs::render(&rec.markdown, &rec.source, &map, &blob);
            for s in docs::sections(&html)
                .into_iter()
                .filter(|s| !s.id.is_empty())
            {
                entries.push(search::Entry {
                    id: format!("licence:{}", s.id),
                    index: "docs".into(),
                    title: format!("{} ({})", s.title, rec.title),
                    text: search::text(&s.html)
                        .chars()
                        .take(search::MAX_TEXT)
                        .collect(),
                    href: format!("docs/licence/#s={}", s.id),
                });
            }
        }
    }
    let data = search::json(entries, &ctx.facts.revision);
    Page::data(
        "api/search.json",
        serde_json::to_string(&data).unwrap_or_default(),
    )
}

/// The quality page and `api/quality.json`.
fn quality_pages(ctx: &Ctx, r: &Renderer) -> Result<Vec<Page>, String> {
    let v = ctx.views;
    let bands: Vec<(&str, &str)> = ["excellent", "good", "fair", "poor"]
        .into_iter()
        .map(|b| (b, b))
        .collect();
    let data = json!({
        "schema": "sig.quality/v1",
        "revision": ctx.facts.revision,
        "coverage": v.coverage,
        "report": quality::REPORT,
        "tests": {"rust": ctx.facts.rust_tests, "places": v.tests},
        "port": {"done_percent": ctx.ledger["totals"]["done_percent"]},
    });
    Ok(vec![
        Page::html(
            "quality/index.html",
            "Quality",
            Some("quality"),
            "Test coverage, declared tests and the port ledger of SIG, read at build time.",
            r.render(
                "quality",
                context! {
                    coverage => jv(&v.coverage),
                    report => quality::REPORT,
                    bands,
                    tests => jv(&v.tests),
                },
            )?,
        ),
        Page::data(
            "api/quality.json",
            serde_json::to_string_pretty(&data).unwrap_or_default(),
        ),
    ])
}

/// The pages that serve a Phoenix module more precisely than its port area's page: each
/// documentation collection, the ADR index, the traits page, and the blackboard page, which
/// holds the demo's messages and persistence test.
pub fn module_pages() -> Vec<(String, String)> {
    let mut out: Vec<(String, String)> = docs::SOURCES
        .iter()
        .flat_map(|s| {
            s.modules
                .iter()
                .map(|m| (m.to_string(), format!("docs/{}/", s.id)))
        })
        .collect();
    for (m, p) in [
        ("SigWeb.AdrsLive", "adrs/"),
        ("SigWeb.TraitsLive", "labs/traits/"),
        ("SigWeb.DemoLive", "blackboard/"),
    ] {
        out.push((m.into(), p.into()));
    }
    out
}
