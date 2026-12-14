//! The Phoenix app's former URLs, each led to where its page lives now. Nothing is listed by
//! hand: the routes are the port record's `routes`, read from `lib/sig_web/router.ex` (`live`
//! and `get` lines under their `scope` prefixes and aliases, a redirecting route given the
//! module it redirected to) when the record was frozen; the module a route names leads to its
//! area in the record, and the area's target says where the page went.
//!
//! * A route without parameters whose area moved to another page of this site gets a static
//!   redirect page at its old path (a `meta refresh` and a link), unless the site already
//!   serves a page there.
//! * Every route becomes a rule of the 404 page, whose script matches a path the site does not
//!   serve (parameters too, `/chat/:channel`) and says where it went: a page of this site, a
//!   `sig` command, or a drop with its reason.
//!
//! port: SigWeb.RedirectController

use crate::pages::escape;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet};

/// A route of the Phoenix router: its path (with `:param` segments) and the module it names.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Route {
    pub path: String,
    pub module: String,
}

/// Where a former route went.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Rule {
    /// The former path, `:param` segments kept.
    pub path: String,
    /// The page of this site, relative to the base (`quality/`), when the area moved to one.
    pub page: Option<String>,
    pub area: String,
    pub title: String,
    pub target_label: String,
    pub kind: String,
    pub reason: String,
}

/// The page that serves a module, when a view names one more precisely than its area's page
/// (`SigWeb.IdeasLive` is `docs/ideas/`, inside the area of `docs/`): the first entry whose
/// module is the route's module or a namespace of it.
pub fn page_of<'a>(module: &str, pages: &'a [(String, String)]) -> Option<&'a str> {
    pages
        .iter()
        .find(|(m, _)| module == m || module.starts_with(&format!("{m}.")))
        .map(|(_, p)| p.as_str())
}

/// The rules of the routes, from the ledger (`sig.port.ledger/v1`): each route's module, its
/// area, the area's target, or the page `pages` names for the module ([`page_of`]). A route
/// whose module the ledger does not know is left out.
pub fn rules(routes: &[Route], ledger: &Value, pages: &[(String, String)]) -> Vec<Rule> {
    let area_of: BTreeMap<&str, &str> = ledger["modules"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|m| Some((m["module"].as_str()?, m["area"].as_str()?)))
        .collect();
    let areas: BTreeMap<&str, &Value> = ledger["areas"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|a| Some((a["id"].as_str()?, a)))
        .collect();
    let mut seen = BTreeSet::new();
    let mut out = vec![];
    for r in routes {
        let Some(area) = area_of.get(r.module.as_str()).and_then(|id| areas.get(id)) else {
            continue;
        };
        if !seen.insert(r.path.clone()) {
            continue;
        }
        let target = &area["target"];
        let kind = target["kind"].as_str().unwrap_or("").to_string();
        let page = (kind == "static-site")
            .then(|| target["page"].as_str())
            .flatten()
            .map(|p| {
                page_of(&r.module, pages)
                    .unwrap_or(p.trim_start_matches('/'))
                    .to_string()
            });
        out.push(Rule {
            path: r.path.clone(),
            page,
            area: area["id"].as_str().unwrap_or("").into(),
            title: area["title"].as_str().unwrap_or("").into(),
            target_label: area["target_label"].as_str().unwrap_or("").into(),
            kind,
            reason: area["reason"].as_str().unwrap_or("").into(),
        });
    }
    out
}

/// The file a static redirect is written to for a rule (`coverage/index.html`), when the rule
/// leads to another page of this site and its path has no parameter.
pub fn redirect_file(rule: &Rule) -> Option<String> {
    let page = rule.page.as_deref()?;
    let old = rule.path.trim_start_matches('/');
    if old.contains(':') || old.is_empty() {
        return None;
    }
    let file = format!("{old}/index.html");
    (format!("{old}/") != page).then_some(file)
}

/// The redirect page: a refresh to `href` and a link to it.
pub fn redirect_html(href: &str, title: &str) -> String {
    let href = escape(href);
    let title = escape(title);
    format!(
        "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n\
         <title>Moved: {title} · SIG</title>\n<meta name=\"robots\" content=\"noindex\">\n\
         <link rel=\"canonical\" href=\"{href}\">\n\
         <meta http-equiv=\"refresh\" content=\"0; url={href}\">\n</head>\n<body>\n\
         <p>This page moved to <a href=\"{href}\">{title}</a>.</p>\n</body>\n</html>\n"
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    /// The routes of a small router, as the record holds them.
    fn routes() -> Vec<Route> {
        [
            ("/", "SigWeb.PageController"),
            ("/coverage", "SigWeb.CoverageLive"),
            ("/coverage/:tab", "SigWeb.CoverageLive"),
            ("/chat/:channel", "SigWeb.RedirectController"),
            ("/osint", "SigWeb.OsintLive.Index"),
            ("/docs", "SigWeb.DocumentationController"),
        ]
        .map(|(path, module)| Route {
            path: path.into(),
            module: module.into(),
        })
        .to_vec()
    }

    fn ledger() -> Value {
        json!({
            "modules": [
                {"module": "SigWeb.CoverageLive", "area": "quality-page"},
                {"module": "SigWeb.RedirectController", "area": "landing"},
                {"module": "SigWeb.OsintLive.Index", "area": "osint-pages"},
                {"module": "SigWeb.DocumentationController", "area": "docs-pages"},
                {"module": "SigWeb.PageController", "area": "landing"},
            ],
            "areas": [
                {"id": "quality-page", "title": "Q", "target_label": "site /quality/",
                 "reason": "r", "target": {"kind": "static-site", "page": "/quality/"}},
                {"id": "osint-pages", "title": "O", "target_label": "site /osint/",
                 "reason": "r", "target": {"kind": "static-site", "page": "/osint/"}},
                {"id": "docs-pages", "title": "D", "target_label": "site /docs/",
                 "reason": "r", "target": {"kind": "static-site", "page": "/docs/"}},
                {"id": "landing", "title": "L", "target_label": "site /",
                 "reason": "r", "target": {"kind": "static-site", "page": "/"}},
            ]
        })
    }

    #[test]
    fn rules_lead_to_the_area_page_and_redirect_only_static_moved_paths() {
        let rules = rules(&routes(), &ledger(), &[]);
        let files: Vec<Option<String>> = rules.iter().map(redirect_file).collect();
        assert_eq!(
            files,
            [
                None, // `/` is the landing itself
                Some("coverage/index.html".into()),
                None, // a parameter
                None, // /chat/:channel: a parameter
                None, // /osint is /osint/
                None, // /docs is /docs/
            ]
        );
        assert_eq!(rules[1].page.as_deref(), Some("quality/"));
        assert_eq!(rules[3].area, "landing");
    }

    #[test]
    fn a_page_named_for_a_module_wins_over_the_area_page() {
        let pages = vec![
            ("SigWeb.OsintLive".to_string(), "osint/search/".to_string()),
            ("SigWeb.Coverage".to_string(), "never/".to_string()),
        ];
        assert_eq!(
            page_of("SigWeb.OsintLive.Index", &pages),
            Some("osint/search/")
        );
        assert_eq!(page_of("SigWeb.OsintLive", &pages), Some("osint/search/"));
        // a namespace is matched whole, not by its prefix
        assert_eq!(page_of("SigWeb.CoverageLive", &pages), None);
        let rules = rules(&routes(), &ledger(), &pages);
        assert_eq!(rules[4].path, "/osint");
        assert_eq!(rules[4].page.as_deref(), Some("osint/search/"));
        assert_eq!(rules[1].page.as_deref(), Some("quality/"));
    }

    #[test]
    fn a_redirect_escapes_and_links_its_target() {
        let html = redirect_html("/sig/quality/", "Q & A");
        assert!(html.contains(r#"content="0; url=/sig/quality/""#));
        assert!(html.contains(r#"<a href="/sig/quality/">Q &amp; A</a>"#));
    }
}
