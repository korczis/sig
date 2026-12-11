//! The HTML pages of the site, rendered from the Jinja templates in `templates/*.html.jinja`
//! (minijinja;
//! Flowbite Pro marketing navbar and footer around Pro blocks), compiled into the binary.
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

const TEMPLATES: [(&str, &str); 10] = [
    ("layout", include_str!("../templates/layout.html.jinja")),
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
    pub facts: &'a Facts,
    pub adrs: &'a [Adr],
    pub federation: &'a Value,
    pub wasm: &'a Wasm,
    pub ledger: &'a Value,
}

/// A navbar entry: label, path under the base, and the page key that marks it active.
#[derive(Serialize)]
pub struct Nav {
    pub label: &'static str,
    pub path: &'static str,
    pub key: &'static str,
}

/// The navbar entries.
pub fn nav() -> Vec<Nav> {
    [
        ("Home", "", "home"),
        ("Providers", "providers/", "providers"),
        ("ADRs", "adrs/", "adrs"),
        ("API", "api/", "api"),
        ("Docs", "docs/api/", "docs"),
        ("wasm demo", "wasm/", "wasm"),
        ("Blackboard", "blackboard/", "blackboard"),
        ("Port", "port/", "port"),
    ]
    .into_iter()
    .map(|(label, path, key)| Nav { label, path, key })
    .collect()
}

/// A template value from any serialisable one.
fn jv<T: Serialize>(value: T) -> Jv {
    Jv::from(minijinja::value::Serde(value))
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
    for (name, source) in TEMPLATES {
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
            "LiveView labs",
            "M9.75 3.104v5.714a2.25 2.25 0 0 1-.659 1.591L5 14.5M9.75 3.104c-.251.023-.501.05-.75.082m.75-.082a24.301 24.301 0 0 1 4.5 0m0 0v5.714c0 .597.237 1.17.659 1.591L19.8 15.3M14.25 3.104c.251.023.501.05.75.082M19.8 15.3l-1.57.393A9.065 9.065 0 0 1 12 15a9.065 9.065 0 0 0-6.23-.693L5 14.5m14.8.8 1.402 1.402c1.232 1.232.65 3.318-1.067 3.611A48.309 48.309 0 0 1 12 21c-2.773 0-5.491-.235-8.135-.687-1.718-.293-2.3-2.379-1.067-3.61L5 14.5",
            format!(
                "{} LiveView routes in the Phoenix app: labs, OSINT search, the blackboard, \
                 chat and dashboards. The app runs locally; it has no public host now.",
                f.liveview_routes
            ),
            vec![("Source", tree("lib/sig_web/live"))],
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
                 stdio MCP server sig mcp. Plus the ExDoc reference of every module.",
                f.api_operations
            ),
            vec![
                ("API reference", format!("{b}api/")),
                ("openapi.json", format!("{b}api/openapi.json")),
                ("ExDoc", format!("{b}docs/api/")),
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

/// Writes every page into `out`: the landing, the provider catalogue, the ADR index and one
/// page per ADR, the API page, the wasm demo, the blackboard, the port ledger and the 404
/// page. Returns their paths, relative to `out`.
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
        port => jv(crate::port::view(ctx.ledger, &blob)),
    };
    let render = |name: &str, extra: Jv| -> Result<String, String> {
        env.get_template(name)
            .and_then(|t| t.render(context! { ..extra, ..common.clone() }))
            .map_err(|e| format!("template {name}: {e:#}"))
    };
    let mut pages: Vec<(String, String, Option<&str>, String)> = vec![
        (
            "index.html".into(),
            "SIG: OSINT over Czech public registries".into(),
            Some("home"),
            render(
                "landing",
                context! { stats => stats(ctx), capabilities => capabilities(ctx)? },
            )?,
        ),
        (
            "providers/index.html".into(),
            "OSINT providers".into(),
            Some("providers"),
            render(
                "providers",
                context! { countries => countries(ctx), rows => provider_rows(ctx) },
            )?,
        ),
        (
            "adrs/index.html".into(),
            "Architecture decisions".into(),
            Some("adrs"),
            render(
                "adrs_index",
                context! { collections => adr_collections(ctx) },
            )?,
        ),
        (
            "api/index.html".into(),
            "API reference".into(),
            Some("api"),
            render("api", context! {})?,
        ),
        (
            "wasm/index.html".into(),
            "sig-core in your browser".into(),
            Some("wasm"),
            render("wasm", context! {})?,
        ),
        (
            "blackboard/index.html".into(),
            "Blackboard in your browser".into(),
            Some("blackboard"),
            render("blackboard", context! {})?,
        ),
        (
            "port/index.html".into(),
            "Port to Rust".into(),
            Some("port"),
            render("port", context! {})?,
        ),
        (
            "404.html".into(),
            "Page not found".into(),
            None,
            render("not_found", context! {})?,
        ),
    ];
    for adr in ctx.adrs {
        let body = adrs::render(adr, ctx.adrs, &blob);
        pages.push((
            format!("adrs/{}.html", adr.slug),
            adr.title.clone(),
            Some("adrs"),
            render(
                "adr",
                context! { adr => jv(adr), body => Jv::from_safe_string(body) },
            )?,
        ));
    }
    let mut written = vec![];
    for (path, title, active, content) in pages {
        let html = render(
            "layout",
            context! { title, active, content => Jv::from_safe_string(content) },
        )?;
        fsutil::write(&out.join(&path), html)?;
        written.push(path);
    }
    Ok(written)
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
    fn every_nav_entry_has_a_distinct_key() {
        let n = nav();
        let mut keys: Vec<&str> = n.iter().map(|e| e.key).collect();
        keys.sort();
        keys.dedup();
        assert_eq!(keys.len(), n.len());
    }
}
