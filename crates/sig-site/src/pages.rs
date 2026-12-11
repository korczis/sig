//! The HTML pages of the site, rendered from the Jinja templates in `templates/*.html.jinja`
//! (minijinja;
//! Flowbite Pro marketing navbar and footer around Pro blocks), compiled into the binary.
//!
//! The Phoenix web layer this replaces: `SigWeb` (the `use SigWeb, :live_view` glue) is
//! `environment` and [`write_all`]; `SigWeb.Layouts` is `templates/layout.html.jinja`;
//! `SigWeb.Components.Navigation` is [`nav`] (the navbar with its two menus and the
//! breadcrumbs macro); `SigWeb.Components.MetaTags` is the layout's SEO, Open Graph and Twitter
//! card tags, filled from each [`Page`]; `SigWeb.CoreComponents` is the macros of
//! `templates/components.html.jinja`;
//! `SigWeb.LiveHelpers` (assigns every LiveView received) is the context every page renders
//! from; `SigWeb.PageController` and `SigWeb.PageHTML` are the landing.
//!
//! port: SigWeb, SigWeb.Layouts, SigWeb.CoreComponents
//! port: SigWeb.Components.MetaTags, SigWeb.Components.Navigation
//! port: SigWeb.LiveHelpers, SigWeb.PageController, SigWeb.PageHTML
//!
//! Every internal link is `base + path`, so the site works under any base path: `/sig/` on
//! GitHub Pages, `/` when served locally. Every value from data is HTML-escaped on output
//! (`&`, `<`, `>`, `"`, `'`, as `Plug.HTML.html_escape/1` did); only rendered Markdown and a
//! page's own content are inserted as they are.

use crate::adrs::{self, Adr};
use crate::assets::Wasm;
use crate::facts::Facts;
use crate::fsutil;
use minijinja::syntax::SyntaxConfig;
use minijinja::{context, AutoEscape, Environment, Error, Output, State, Value as Jv};
use serde::Serialize;
use serde_json::Value;
use std::collections::BTreeMap;
use std::path::Path;

const TEMPLATES: [(&str, &str); 12] = [
    ("layout", include_str!("../templates/layout.html.jinja")),
    (
        "components",
        include_str!("../templates/components.html.jinja"),
    ),
    ("landing", include_str!("../templates/landing.html.jinja")),
    (
        "providers",
        include_str!("../templates/providers.html.jinja"),
    ),
    (
        "adrs_index",
        include_str!("../templates/adrs_index.html.jinja"),
    ),
    ("adr", include_str!("../templates/adr.html.jinja")),
    ("api", include_str!("../templates/api.html.jinja")),
    ("rustdoc", include_str!("../templates/rustdoc.html.jinja")),
    ("wasm", include_str!("../templates/wasm.html.jinja")),
    ("port", include_str!("../templates/port.html.jinja")),
    (
        "blackboard",
        include_str!("../templates/blackboard.html.jinja"),
    ),
    (
        "not_found",
        include_str!("../templates/not_found.html.jinja"),
    ),
];

/// What every page renders from.
pub struct Ctx<'a> {
    pub base: String,
    /// What the pages of [`crate::views`] render from.
    pub views: &'a crate::views::Data,
    pub facts: &'a Facts,
    pub adrs: &'a [Adr],
    pub federation: &'a Value,
    pub wasm: &'a Wasm,
    pub ledger: &'a Value,
}

/// A navbar entry: label, path under the base, the page key that marks it active, and the
/// line a menu shows under it.
#[derive(Serialize)]
pub struct Nav {
    pub label: &'static str,
    pub path: &'static str,
    pub key: &'static str,
    pub text: &'static str,
}

/// A navbar menu (the "Features" and "Documentation" menus of the Phoenix navigation): its
/// label, the key that marks it active when one of its pages is, and its entries.
#[derive(Serialize)]
pub struct Menu {
    pub label: &'static str,
    pub key: &'static str,
    pub items: Vec<Nav>,
}

fn entries(list: &[(&'static str, &'static str, &'static str, &'static str)]) -> Vec<Nav> {
    list.iter()
        .map(|&(label, path, key, text)| Nav {
            label,
            path,
            key,
            text,
        })
        .collect()
}

/// The navbar entries outside the menus.
pub fn nav() -> Vec<Nav> {
    entries(&[
        ("Home", "", "home", "The landing page"),
        ("Port", "port/", "port", "The ledger of the move to Rust"),
        (
            "Quality",
            "quality/",
            "quality",
            "Tests, coverage and the ledger",
        ),
        ("Search", "search/", "search", "Everything this site holds"),
    ])
}

/// The navbar menus, each page under the menu whose key its `active` names.
pub fn menus() -> Vec<Menu> {
    vec![
        Menu {
            label: "Explore",
            key: "explore",
            items: entries(&[
                (
                    "OSINT search",
                    "osint/",
                    "osint",
                    "Live registries, queried from your browser",
                ),
                (
                    "Providers",
                    "providers/",
                    "providers",
                    "The catalogue, as data",
                ),
                (
                    "Blackboard",
                    "blackboard/",
                    "blackboard",
                    "The agents' board in wasm32",
                ),
                ("Labs", "labs/", "labs", "Scenarios you start on the board"),
                (
                    "wasm demo",
                    "wasm/",
                    "wasm",
                    "sig-core's policy in your browser",
                ),
            ]),
        },
        Menu {
            label: "Docs",
            key: "docs",
            items: entries(&[
                (
                    "Documentation",
                    "docs/",
                    "docs",
                    "Records, requirements, ideas, licence",
                ),
                ("ADRs", "adrs/", "adrs", "Every architecture decision"),
                ("API", "api/", "api", "OpenAPI with Swagger UI"),
                ("Rust API", "docs/api/", "rustdoc", "rustdoc of every crate"),
            ]),
        },
    ]
}

/// The menu key a page's `active` key falls under, or the key itself.
pub fn section(active: &str) -> &str {
    menus()
        .iter()
        .find(|m| m.items.iter().any(|n| n.key == active))
        .map_or(active, |m| m.key)
}

/// A template value from any serialisable one.
fn jv<T: Serialize>(value: T) -> Jv {
    Jv::from(minijinja::value::Serde(value))
}

/// A value as JSON to place inside `<script type="application/json">`: `<`, `>` and `&`
/// become `\u` escapes, so no text of the data can close the element.
pub fn json_script<T: Serialize>(value: &T) -> Jv {
    let text = serde_json::to_string(value)
        .unwrap_or_else(|_| "null".into())
        .replace('<', "\\u003c")
        .replace('>', "\\u003e")
        .replace('&', "\\u0026");
    Jv::from_safe_string(text)
}

/// HTML-escapes text as `Plug.HTML.html_escape/1` does.
pub fn escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            c => out.push(c),
        }
    }
    out
}

/// Values print as Elixir's `to_string/1` would: `nil` and undefined as nothing, the rest
/// escaped unless marked safe.
fn format(out: &mut Output, _state: &mut State, value: &Jv) -> Result<(), Error> {
    if value.is_none() || value.is_undefined() {
        return Ok(());
    }
    let text = match value.kind() {
        // minijinja prints `True`; Elixir printed `true`
        minijinja::value::ValueKind::Bool => value.is_true().to_string(),
        _ => value.to_string(),
    };
    let written = if value.is_safe() { text } else { escape(&text) };
    out.write_str(&written).map_err(Error::from)
}

/// The environment with the templates and the link helpers of this build.
fn environment(ctx: &Ctx) -> Result<Environment<'static>, String> {
    let mut env = Environment::new();
    env.set_auto_escape_callback(|_| AutoEscape::Html);
    env.set_formatter(format);
    // EEx's `trim: true`: a line holding only a block tag loses its indentation and keeps
    // its newline; the template's own trailing newline stays
    env.set_syntax(
        SyntaxConfig::builder()
            .lstrip_blocks(true)
            .keep_trailing_newline(true)
            .build()
            .map_err(|e| e.to_string())?,
    );
    for (name, source) in TEMPLATES.into_iter().chain(crate::views::TEMPLATES) {
        env.add_template(name, source)
            .map_err(|e| format!("template {name}: {e}"))?;
    }
    let base = ctx.base.clone();
    env.add_function("u", move |path: &str| format!("{base}{path}"));
    let blob = format!("{}/blob/{}", ctx.facts.repo_url, ctx.facts.revision);
    env.add_function("src", move |path: &str| format!("{blob}/{path}"));
    let tree = format!("{}/tree/{}", ctx.facts.repo_url, ctx.facts.revision);
    env.add_function("tree", move |path: &str| format!("{tree}/{path}"));
    let slugs: Vec<String> = ctx.adrs.iter().map(|a| a.slug.clone()).collect();
    let base = ctx.base.clone();
    env.add_function("adr", move |prefix: &str| -> Result<String, Error> {
        slugs
            .iter()
            .find(|s| s.starts_with(prefix))
            .map(|s| format!("{base}adrs/{s}.html"))
            .ok_or_else(|| {
                Error::new(
                    minijinja::ErrorKind::InvalidOperation,
                    format!("no ADR starts with {prefix}"),
                )
            })
    });
    Ok(env)
}

/// The landing's derived numbers: value, label (`data-stat`) and link.
fn stats(ctx: &Ctx) -> Vec<Jv> {
    let f = ctx.facts;
    let c = f.provider_counts;
    let b = &ctx.base;
    let tree = |p: &str| format!("{}/tree/{}/{p}", f.repo_url, f.revision);
    [
        (c.total, "OSINT providers", format!("{b}providers/")),
        (
            c.live,
            "live providers",
            format!("{b}providers/#status=live"),
        ),
        (
            c.stub,
            "provider stubs",
            format!("{b}providers/#status=stub"),
        ),
        (
            ctx.adrs.len(),
            "architecture decisions",
            format!("{b}adrs/"),
        ),
        (f.api_operations, "API operations", format!("{b}api/")),
        (f.exunit_tests, "ExUnit tests declared", tree("test")),
        (f.rust_tests, "Rust tests declared", tree("crates")),
        (
            f.liveview_routes,
            "LiveView routes",
            tree("lib/sig_web/live"),
        ),
    ]
    .into_iter()
    .map(|(value, label, href)| context! { value, label, href })
    .collect()
}

/// The landing's capability cards: title, an icon path (Heroicons outline, 24px), the text
/// with its derived numbers, and the links (label, href) that lead to each one.
pub fn capabilities(ctx: &Ctx) -> Result<Vec<Jv>, String> {
    let f = ctx.facts;
    let c = f.provider_counts;
    let live: Vec<&str> = f
        .providers
        .iter()
        .filter(|p| p.live)
        .map(|p| p.name.as_str())
        .collect();
    let b = &ctx.base;
    let tree = |p: &str| format!("{}/tree/{}/{p}", f.repo_url, f.revision);
    let src = |p: &str| format!("{}/blob/{}/{p}", f.repo_url, f.revision);
    let adr = |prefix: &str| -> Result<String, String> {
        ctx.adrs
            .iter()
            .find(|a| a.slug.starts_with(prefix))
            .map(|a| format!("{b}adrs/{}.html", a.slug))
            .ok_or_else(|| format!("no ADR starts with {prefix}"))
    };
    let detectors = ctx.federation["detectors"].as_array().map_or(0, Vec::len);
    let cards = vec![
        (
            "OSINT over Czech registries",
            "M20.25 6.375c0 2.278-3.694 4.125-8.25 4.125S3.75 8.653 3.75 6.375m16.5 0c0-2.278-3.694-4.125-8.25-4.125S3.75 4.097 3.75 6.375m16.5 0v11.25c0 2.278-3.694 4.125-8.25 4.125s-8.25-1.847-8.25-4.125V6.375",
            format!(
                "{} providers as data: {} with a live data source ({}), {} generated \
                 stubs that answer only when named. The coordinator fans a search out over \
                 the live ones in parallel; sig-osint runs them natively and as wasm32.",
                c.total,
                c.live,
                live.join(", "),
                c.stub
            ),
            vec![
                ("Search in your browser", format!("{b}osint/")),
                ("Provider catalogue", format!("{b}providers/")),
                ("ADR-0025", adr("adr-0025-osint")?),
                ("Providers", tree("share/osint/providers")),
                ("Source", tree("crates/sig-osint")),
            ],
        ),
        (
            "Blackboard",
            "M3.75 6A2.25 2.25 0 0 1 6 3.75h2.25A2.25 2.25 0 0 1 10.5 6v2.25a2.25 2.25 0 0 1-2.25 2.25H6a2.25 2.25 0 0 1-2.25-2.25V6ZM3.75 15.75A2.25 2.25 0 0 1 6 13.5h2.25a2.25 2.25 0 0 1 2.25 2.25V18a2.25 2.25 0 0 1-2.25 2.25H6A2.25 2.25 0 0 1 3.75 18v-2.25ZM13.5 6a2.25 2.25 0 0 1 2.25-2.25H18A2.25 2.25 0 0 1 20.25 6v2.25A2.25 2.25 0 0 1 18 10.5h-2.25a2.25 2.25 0 0 1-2.25-2.25V6ZM13.5 15.75a2.25 2.25 0 0 1 2.25-2.25H18a2.25 2.25 0 0 1 2.25 2.25V18A2.25 2.25 0 0 1 18 20.25h-2.25A2.25 2.25 0 0 1 13.5 18v-2.25Z",
            "The multi-agent backbone: envelopes on a bus, policies, a hash-chained \
             write-ahead log with replay, and projections, ported to Rust (sig-blackboard) \
             and live in your browser on the wasm32 core."
                .to_string(),
            vec![
                ("Try it in your browser", format!("{b}blackboard/")),
                ("ADR-0010", adr("adr-0010")?),
                ("Source", tree("crates/sig-blackboard")),
            ],
        ),
        (
            "Agents and LLM backends",
            "M8.25 3v1.5M4.5 8.25H3m18 0h-1.5M4.5 12H3m18 0h-1.5m-15 3.75H3m18 0h-1.5M8.25 19.5V21M12 3v1.5m0 15V21m3.75-18v1.5m0 15V21m-9-1.5h10.5a2.25 2.25 0 0 0 2.25-2.25V6.75a2.25 2.25 0 0 0-2.25-2.25H6.75A2.25 2.25 0 0 0 4.5 6.75v10.5a2.25 2.25 0 0 0 2.25 2.25Z",
            format!(
                "Agents register and are coordinated by one engine, composed from traits. {} \
                 LLM backends ({}) sit behind one client with retries and circuit breakers.",
                f.llm_backends.len(),
                f.llm_backends.join(", ")
            ),
            vec![
                ("ADR-0005", adr("adr-0005")?),
                ("ADR-0003", adr("adr-0003-traits")?),
                ("Source", tree("lib/sig/llm")),
            ],
        ),
        (
            "Labs and agent traits",
            "M9.75 3.104v5.714a2.25 2.25 0 0 1-.659 1.591L5 14.5M9.75 3.104c-.251.023-.501.05-.75.082m.75-.082a24.301 24.301 0 0 1 4.5 0m0 0v5.714c0 .597.237 1.17.659 1.591L19.8 15.3M14.25 3.104c.251.023.501.05.75.082M19.8 15.3l-1.57.393A9.065 9.065 0 0 1 12 15a9.065 9.065 0 0 0-6.23-.693L5 14.5m14.8.8 1.402 1.402c1.232 1.232.65 3.318-1.067 3.611A48.309 48.309 0 0 1 12 21c-2.773 0-5.491-.235-8.135-.687-1.718-.293-2.3-2.379-1.067-3.61L5 14.5",
            format!(
                "{} multi-agent scenarios in {} categories, started on a blackboard in your \
                 browser with an agent per role; an agent's trait profile edited, evolved by \
                 experiences and predicted, on sig-agents in wasm32.",
                ctx.views.labs.iter().map(|c| c.scenarios.len()).sum::<usize>(),
                ctx.views.labs.len()
            ),
            vec![
                ("Labs", format!("{b}labs/")),
                ("Agent traits", format!("{b}labs/traits/")),
                ("Catalogue", src("share/labs/labs.yaml")),
            ],
        ),
        (
            "Documentation and search",
            "M12 6.042A8.967 8.967 0 0 0 6 3.75c-1.052 0-2.062.18-3 .512v14.25A8.987 8.987 0 0 1 6 18c2.305 0 4.408.867 6 2.292m0-14.25a8.966 8.966 0 0 1 6-2.292c1.052 0 2.062.18 3 .512v14.25A8.987 8.987 0 0 0 18 18a8.967 8.967 0 0 0-6 2.292m0-14.25v14.25",
            format!(
                "{} Markdown records in {} collections (project documents, requirements, \
                 ideas, the knowledge garden, the licence) rendered and interlinked, with \
                 boards for the ideas and the garden; one search over every page, decision, \
                 record, provider and port area, run in your browser.",
                ctx.views
                    .collections
                    .iter()
                    .map(|c| c.records.len())
                    .sum::<usize>(),
                ctx.views.collections.len()
            ),
            vec![
                ("Documentation", format!("{b}docs/")),
                ("Search", format!("{b}search/")),
                ("Licence", format!("{b}docs/licence/")),
            ],
        ),
        (
            "Quality",
            "M9 12.75 11.25 15 15 9.75m-3-7.036A11.959 11.959 0 0 1 3.598 6 11.99 11.99 0 0 0 3 9.749c0 5.592 3.824 10.29 9 11.623 5.176-1.332 9-6.03 9-11.622 0-1.31-.21-2.571-.598-3.751h-.152c-3.196 0-6.1-1.248-8.25-3.285Z",
            match &ctx.views.coverage {
                Some(cov) => format!(
                    "{}% of the Elixir lines covered by the suite in CI for this commit; {} \
                     ExUnit and {} Rust tests declared, and the Playwright suite judges this \
                     site after every deploy.",
                    cov.percent, f.exunit_tests, f.rust_tests
                ),
                None => format!(
                    "{} ExUnit and {} Rust tests declared; the coverage of the commit CI \
                     tested, and the Playwright suite judges this site after every deploy.",
                    f.exunit_tests, f.rust_tests
                ),
            },
            vec![
                ("Quality", format!("{b}quality/")),
                ("Port ledger", format!("{b}port/")),
                ("Tests", tree("e2e")),
            ],
        ),
        (
            "Rust agent and wasm32 core",
            "M17.25 6.75 22.5 12l-5.25 5.25m-10.5 0L1.5 12l5.25-5.25m7.5-3-4.5 16.5",
            format!(
                "sig-core is pure policy, draft composition, redaction and plan verification, \
                 native and as wasm32 behind a C ABI; sig-cli is the sig host with a Rhai \
                 engine. {} Rust tests.",
                f.rust_tests
            ),
            vec![
                ("Run it in your browser", format!("{b}wasm/")),
                ("ADR 0001", adr("ai-0001")?),
                ("Source", tree("crates")),
            ],
        ),
        (
            "sig dev federation",
            "M7.5 21 3 16.5m0 0L7.5 12M3 16.5h13.5m0-13.5L21 7.5m0 0L16.5 12M21 7.5H7.5",
            format!(
                "One read-only view of every repository under a development root: toolchains, \
                 tasks, .envrc statements, credential providers, without executing anything. \
                 {detectors} credential and environment providers are detected."
            ),
            vec![
                ("Try dev.envrc", format!("{b}wasm/")),
                ("ADR 0002", adr("ai-0002")?),
                ("Federation data", src("share/dev/federation.yaml")),
            ],
        ),
        (
            "Documented API",
            "M14.25 9.75 16.5 12l-2.25 2.25m-4.5 0L7.5 12l2.25-2.25M6 20.25h12A2.25 2.25 0 0 0 20.25 18V6A2.25 2.25 0 0 0 18 3.75H6A2.25 2.25 0 0 0 3.75 6v12A2.25 2.25 0 0 0 6 20.25Z",
            format!(
                "A static JSON API of {} operations (health with the served commit, the OSINT \
                 providers, the port ledger) generated with the site by sig api build and \
                 described by OpenAPI 3.1; searches and Blackboard writes are tools of the \
                 stdio MCP server sig mcp. Plus the rustdoc reference of every crate.",
                f.api_operations
            ),
            vec![
                ("API reference", format!("{b}api/")),
                ("openapi.json", format!("{b}api/openapi.json")),
                ("Rust API", format!("{b}docs/api/")),
            ],
        ),
    ];
    Ok(cards
        .into_iter()
        .map(|(title, icon, text, links)| {
            let links: Vec<Jv> = links
                .into_iter()
                .map(|(label, href)| context! { label, href })
                .collect();
            context! { title, icon, text, links }
        })
        .collect())
}

/// The distinct countries of the provider catalogue, for the filter.
pub fn countries(ctx: &Ctx) -> Vec<String> {
    let mut c: Vec<String> = ctx
        .facts
        .providers
        .iter()
        .filter_map(|p| p.country.clone())
        .collect();
    c.sort();
    c.dedup();
    c
}

/// One row of the provider table: the provider, the text it is searched by, its status.
fn provider_rows(ctx: &Ctx) -> Vec<Jv> {
    ctx.facts
        .providers
        .iter()
        .map(|p| {
            let mut words: Vec<&str> = vec![&p.id, &p.name];
            words.extend(p.country.as_deref());
            words.extend(p.region.as_deref());
            words.extend(p.category.as_deref());
            words.extend(p.features.iter().map(String::as_str));
            let search = words.join(" ").to_lowercase();
            let source_name = p
                .source
                .as_deref()
                .and_then(|s| s.rsplit('/').next())
                .map(str::to_string);
            context! { p => jv(p), search, source_name }
        })
        .collect()
}

/// The ADR collections with their counts, in the order of their names.
fn adr_collections(ctx: &Ctx) -> Vec<Jv> {
    let mut by: BTreeMap<&str, usize> = BTreeMap::new();
    for a in ctx.adrs {
        *by.entry(a.collection.as_str()).or_default() += 1;
    }
    by.into_iter().map(|(dir, n)| context! { dir, n }).collect()
}

/// One file the site writes: an HTML page (wrapped in the layout, with its title, the navbar
/// key it marks active and the description its meta tags carry) or a data file
/// (`layout: false`, written as it is).
pub struct Page {
    pub path: String,
    pub title: String,
    pub active: Option<&'static str>,
    pub description: String,
    pub content: String,
    pub layout: bool,
}

impl Page {
    /// An HTML page wrapped in the layout.
    pub fn html(
        path: impl Into<String>,
        title: impl Into<String>,
        active: Option<&'static str>,
        description: impl Into<String>,
        content: String,
    ) -> Page {
        Page {
            path: path.into(),
            title: title.into(),
            active,
            description: description.into(),
            content,
            layout: true,
        }
    }

    /// A data file, written as it is.
    pub fn data(path: impl Into<String>, content: String) -> Page {
        Page {
            path: path.into(),
            title: String::new(),
            active: None,
            description: String::new(),
            content,
            layout: false,
        }
    }
}

/// Renders a template with the page's own values over the context every page shares.
pub struct Renderer<'e> {
    env: Environment<'e>,
    common: Jv,
}

impl Renderer<'_> {
    pub fn render(&self, name: &str, extra: Jv) -> Result<String, String> {
        self.env
            .get_template(name)
            .and_then(|t| t.render(context! { ..extra, ..self.common.clone() }))
            .map_err(|e| format!("template {name}: {e:#}"))
    }
}

/// The production URL of the site, from the repository's: GitHub Pages serves
/// `github.com/<owner>/<repo>` at `<owner>.github.io/<repo>/`. Canonical links name it.
///
/// ```
/// assert_eq!(
///     sig_site::pages::pages_url("https://github.com/korczis/sig"),
///     "https://korczis.github.io/sig/"
/// );
/// ```
pub fn pages_url(repo_url: &str) -> String {
    let path = repo_url
        .trim_start_matches("https://github.com/")
        .trim_end_matches('/');
    match path.split_once('/') {
        Some((owner, repo)) => format!("https://{owner}.github.io/{repo}/"),
        None => format!("{repo_url}/"),
    }
}

/// The description of a page the meta tags carry when the page names none.
pub const DESCRIPTION: &str = "SIG: an open-source OSINT platform for Czech public registries, \
    a blackboard multi-agent system and a Rust agent core that also runs as wasm32.";

/// The distinct ADR statuses, lowercase, as `[value, label]` options.
fn adr_statuses(ctx: &Ctx) -> Vec<(String, String)> {
    let mut s: Vec<String> = ctx.adrs.iter().map(|a| a.status.to_lowercase()).collect();
    s.sort();
    s.dedup();
    s.into_iter().map(|v| (v.clone(), v)).collect()
}

/// Writes every page into `out`: the landing, the provider catalogue, the ADR index and one
/// page per ADR, the API page, the wasm demo, the blackboard, the port ledger and the 404
/// page, then the pages of [`crate::views`]. Returns their paths, relative to `out`.
pub fn write_all(ctx: &Ctx, out: &Path) -> Result<Vec<String>, String> {
    let env = environment(ctx)?;
    let facts = jv(ctx.facts);
    let blob = format!("{}/blob/{}", ctx.facts.repo_url, ctx.facts.revision);
    let common = context! {
        base => ctx.base.clone(),
        facts => facts,
        repo_host => ctx.facts.repo_url.trim_start_matches("https://"),
        adrs => jv(ctx.adrs),
        wasm => jv(ctx.wasm),
        nav => jv(nav()),
        menus => jv(menus()),
        port => jv(crate::port::view(ctx.ledger, &blob)),
    };
    let r = Renderer { env, common };
    let render = |name: &str, extra: Jv| r.render(name, extra);
    let d = DESCRIPTION;
    let mut pages: Vec<Page> = vec![
        Page::html(
            "index.html",
            "SIG: OSINT over Czech public registries",
            Some("home"),
            d,
            render(
                "landing",
                context! { stats => stats(ctx), capabilities => capabilities(ctx)? },
            )?,
        ),
        Page::html(
            "providers/index.html",
            "OSINT providers",
            Some("providers"),
            "The OSINT provider catalogue of SIG, read from share/osint/providers.",
            render(
                "providers",
                context! { countries => countries(ctx), rows => provider_rows(ctx) },
            )?,
        ),
        Page::html(
            "adrs/index.html",
            "Architecture decisions",
            Some("adrs"),
            "Every architecture decision of SIG, searchable and filtered by status.",
            render(
                "adrs_index",
                context! {
                    collections => adr_collections(ctx),
                    statuses => adr_statuses(ctx),
                    collection_options => adr_collections(ctx)
                        .iter()
                        .map(|c| {
                            let dir = c.get_attr("dir").unwrap_or_default();
                            (dir.clone(), dir)
                        })
                        .collect::<Vec<_>>(),
                },
            )?,
        ),
        Page::html(
            "api/index.html",
            "API reference",
            Some("api"),
            "The OpenAPI document of SIG with Swagger UI.",
            render("api", context! {})?,
        ),
        Page::html(
            "docs/api/index.html",
            "Rust API reference",
            Some("rustdoc"),
            "The rustdoc of every crate of SIG's Rust workspace.",
            render("rustdoc", context! {})?,
        ),
        Page::html(
            "wasm/index.html",
            "sig-core in your browser",
            Some("wasm"),
            "sig-core, SIG's policy core, compiled to wasm32 and run in your browser.",
            render("wasm", context! {})?,
        ),
        blackboard_page(&render)?,
        Page::html(
            "port/index.html",
            "Port to Rust",
            Some("port"),
            "The ledger of SIG's move from Elixir to Rust, derived from the code.",
            render("port", context! {})?,
        ),
        Page::html(
            "404.html",
            "Page not found",
            None,
            d,
            render(
                "not_found",
                context! { redirects => json_script(&ctx.views.redirects) },
            )?,
        ),
    ];
    for adr in ctx.adrs {
        let body = adrs::render(adr, ctx.adrs, &blob);
        pages.push(Page::html(
            format!("adrs/{}.html", adr.slug),
            adr.title.clone(),
            Some("adrs"),
            format!("{}: {} ({})", adr.number, adr.title, adr.status),
            render(
                "adr",
                context! { adr => jv(adr), body => Jv::from_safe_string(body) },
            )?,
        ));
    }
    let paths: Vec<String> = pages.iter().map(|p| p.path.clone()).collect();
    pages.extend(crate::views::pages(ctx, &r, &paths)?);
    pages.push(crate::views::search_index(ctx, &pages));
    let canonical_base = pages_url(&ctx.facts.repo_url);
    let mut written = vec![];
    for page in pages {
        let data = if page.layout {
            let canonical = format!(
                "{canonical_base}{}",
                page.path.trim_end_matches("index.html")
            );
            r.render(
                "layout",
                context! {
                    title => page.title,
                    active => page.active,
                    section => page.active.map(section),
                    description => page.description,
                    canonical,
                    content => Jv::from_safe_string(page.content),
                },
            )?
        } else {
            page.content
        };
        fsutil::write(&out.join(&page.path), data)?;
        written.push(page.path);
    }
    Ok(written)
}

/// The blackboard page (`blackboard/`): the board of `bb.*` in `sig_core.wasm` with the
/// Phoenix page's message posting (`bb.emit`, `bb.fetch`), its live updates (a subscription
/// drained after each action, where PubSub pushed) and its statistics (`bb.stats`). The BEAM's
/// process count, memory and uptime have no counterpart in a browser tab and are left out.
///
/// port: SigWeb.BlackboardLive.**
fn blackboard_page(render: &dyn Fn(&str, Jv) -> Result<String, String>) -> Result<Page, String> {
    Ok(Page::html(
        "blackboard/index.html",
        "Blackboard in your browser",
        Some("blackboard"),
        "SIG's multi-agent blackboard running in your browser on sig_core.wasm.",
        render("blackboard", context! {})?,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn escaping_matches_plug() {
        assert_eq!(
            escape(r#"<a href="x">Tom & Jerry's</a>"#),
            "&lt;a href=&quot;x&quot;&gt;Tom &amp; Jerry&#39;s&lt;/a&gt;"
        );
    }

    #[test]
    fn the_formatter_prints_nil_as_nothing_and_keeps_safe_strings() {
        let mut env = Environment::new();
        env.set_auto_escape_callback(|_| AutoEscape::Html);
        env.set_formatter(format);
        let out = env
            .render_str(
                "[{{ none }}][{{ missing }}][{{ s }}][{{ raw }}][{{ n }}][{{ t }}]",
                context! { s => "a/b'", raw => Jv::from_safe_string("<b>".into()), n => 3, t => true },
            )
            .unwrap();
        assert_eq!(out, "[][][a/b&#39;][<b>][3][true]");
    }

    #[test]
    fn json_in_a_script_cannot_close_it() {
        let v = json_script(&serde_json::json!({"t": "</script><b>&"}));
        assert_eq!(
            v.to_string(),
            r#"{"t":"\u003c/script\u003e\u003cb\u003e\u0026"}"#
        );
    }

    #[test]
    fn every_nav_entry_has_a_distinct_key() {
        let n = nav();
        let m = menus();
        let mut keys: Vec<&str> = n.iter().map(|e| e.key).collect();
        keys.extend(m.iter().flat_map(|m| m.items.iter().map(|e| e.key)));
        let all = keys.len();
        keys.sort();
        keys.dedup();
        assert_eq!(keys.len(), all);
        assert_eq!(section("osint"), "explore");
        assert_eq!(section("rustdoc"), "docs");
        assert_eq!(section("quality"), "quality");
    }
}
