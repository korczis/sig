//! The static JSON API: the read side of the Phoenix application's HTTP API, generated as
//! files for GitHub Pages (which serves files, not requests), with an OpenAPI 3.1 document
//! that describes exactly those files.
//!
//! ```text
//! sig api build [--out DIR] [--base PATH] [--revision SHA] [--root DIR]
//! ```
//!
//! | File | Was | Body |
//! | --- | --- | --- |
//! | `api/index.json` | (new) | the API's name, revision and its files |
//! | `api/health.json` | `GET /api/health` | `{status, service, commit}`: the served commit |
//! | `api/osint/providers.json` | `GET /api/osint/providers` | `{providers, total_count, filtered_count, regions}` |
//! | `api/osint/providers/<id>.json` | `GET /api/osint/providers/:id` | one provider's detail |
//! | `api/port.json` | (new) | the port ledger, `sig.port.ledger/v1` |
//! | `api/openapi.json` | `GET /api/openapi.json` | this API, OpenAPI 3.1 |
//!
//! The provider shapes are `SigWeb.API.OSINTController`'s `format_provider/1` and
//! `format_provider_detail/1` over the providers as data (`share/osint/providers`); a request's
//! filters (`country`, `live`, ...) have no static equivalent, so `filtered_count` equals
//! `total_count` and a reader filters the list itself. Everything is derived and
//! deterministic: no clock, only the revision the caller names.
//!
//! `sig site build` ([`crate::site`]) calls [`files`] and [`check`] with the commit it builds
//! and hands the files to the site generator (crate sig-site), which writes them before its
//! link check: the site's `api/` directory is this module's output, and the site's API page
//! renders its `api/openapi.json` in Swagger UI. Live and private data (the Blackboard in
//! `$SIG_HOME`, searches) never land in a static file: they are `sig mcp`'s tools.
//!
//! What it ports from the Phoenix API (area `api-read` of `share/port/map.yaml`):
//!
//! - `SigWeb.ApiSpec`: [`openapi`], the OpenAPI document, now of the files the site serves.
//! - `SigWeb.API.OSINTController`: `list_providers` and `get_provider` are
//!   `api/osint/providers.json` and `api/osint/providers/<id>.json` ([`provider`],
//!   [`provider_detail`]); its search and entity actions need a request and are `sig mcp`'s
//!   `osint_*` tools (`crate::mcp::osint`).
//! - `SigWeb.HealthController`: `GET /api/health` is `api/health.json`, which names the commit
//!   the site was built from; production verification (`e2e/tests/api-files.spec.ts`) proves
//!   that it is the commit Pages serves. `/health/live` and `/health/ready` probed a BEAM
//!   node's database and cache: a static site has neither, and is live when it answers.
//! - `SigWeb.Schemas.API.OSINTSchemas` (`Provider`, `ProviderDetail`, `ProvidersResponse`) and
//!   `SigWeb.Schemas.Health` (`HealthResponse`): the component [`schemas`] every file is
//!   checked against.
//!
//! port: SigWeb.ApiSpec, SigWeb.API.OSINTController, SigWeb.HealthController
//! port: SigWeb.Schemas.API.OSINTSchemas, SigWeb.Schemas.API.OSINTSchemas.Provider
//! port: SigWeb.Schemas.API.OSINTSchemas.ProviderDetail
//! port: SigWeb.Schemas.API.OSINTSchemas.ProvidersResponse
//! port: SigWeb.Schemas.Health, SigWeb.Schemas.Health.HealthResponse

use crate::mcp::schema;
use serde_json::{json, Map, Value};
use sig_osint::{Provider, Registry};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::ExitCode;

pub const USAGE: &str =
    "usage:\n  sig api build [--out DIR] [--base PATH] [--revision SHA] [--root DIR]";

/// What the API is generated from.
pub struct Inputs<'a> {
    /// The providers as data (`share/osint/providers`, [`crate::osint::load`]).
    pub registry: &'a Registry,
    /// The port ledger as JSON (`sig port status --json`).
    pub ledger: &'a Value,
    /// The commit the files describe (40 hex in production).
    pub revision: &'a str,
    /// The site's base path (`/sig/`): the OpenAPI document's server.
    pub base: &'a str,
}

/// `format_provider/1`: the provider's fields, the controller's defaults where it has none.
pub fn provider(p: &Provider) -> Value {
    let extra = |k: &str, default: Value| p.extra.get(k).cloned().unwrap_or(default);
    json!({
        "id": p.id,
        "name": p.name,
        "description": p.description,
        "country": p.country,
        "region": p.region,
        "category": p.category,
        "subcategory": extra("subcategory", Value::Null),
        "url": p.url,
        "api_url": extra("api_url", Value::Null),
        "language": extra("language", Value::Null),
        "data_types": extra("data_types", json!([])),
        "entity_types": extra("entity_types", json!([])),
        "primary": p.primary,
        "priority": p.priority,
        "reliability": p.reliability,
        "source_type": extra("source_type", Value::Null),
        "features": p.features,
        "authentication": p.authentication.clone().unwrap_or_else(|| "none".into()),
        "cost": extra("cost", json!("unknown")),
        "rate_limits": extra("rate_limits", json!({})),
        "live": p.live,
        "operations": sig_osint::model::OPERATIONS
            .iter()
            .filter(|op| p.operation(op).ok().flatten().is_some())
            .collect::<Vec<_>>(),
    })
}

/// `format_provider_detail/1`: the provider, its update date, terms and example queries.
pub fn provider_detail(p: &Provider) -> Value {
    let mut v = provider(p);
    for (k, default) in [
        ("last_updated", Value::Null),
        ("terms_url", Value::Null),
        ("example_queries", json!([])),
    ] {
        v[k] = p.extra.get(k).cloned().unwrap_or(default);
    }
    v
}

fn regions(list: &[Value]) -> Value {
    let mut counts: BTreeMap<String, u64> = BTreeMap::new();
    for p in list {
        let r = p["region"].as_str().unwrap_or("unknown").to_string();
        *counts.entry(r).or_default() += 1;
    }
    json!(counts)
}

fn id_ok(id: &str) -> bool {
    !id.is_empty()
        && id
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
}

/// Every file of the API, by its path under the site's root (`api/...`).
pub fn files(i: &Inputs) -> Result<BTreeMap<String, Value>, String> {
    let mut out = BTreeMap::new();
    let providers: Vec<&Provider> = i.registry.providers.values().collect();
    let list: Vec<Value> = providers.iter().map(|p| provider(p)).collect();
    out.insert(
        "api/osint/providers.json".into(),
        json!({
            "providers": list,
            "total_count": list.len(),
            "filtered_count": list.len(),
            "regions": regions(&list),
        }),
    );
    for p in &providers {
        if !id_ok(&p.id) {
            return Err(format!("provider id {:?} cannot name a file", p.id));
        }
        out.insert(
            format!("api/osint/providers/{}.json", p.id),
            provider_detail(p),
        );
    }
    out.insert("api/port.json".into(), i.ledger.clone());
    out.insert(
        "api/health.json".into(),
        json!({"status": "ok", "service": "sig", "commit": i.revision}),
    );
    let doc = openapi(i);
    let mut listed: Vec<String> = out.keys().cloned().collect();
    listed.push("api/openapi.json".into());
    listed.push("api/index.json".into());
    listed.sort();
    out.insert("api/openapi.json".into(), doc);
    out.insert(
        "api/index.json".into(),
        json!({"name": "SIG static JSON API", "revision": i.revision,
               "openapi": "api/openapi.json", "files": listed}),
    );
    Ok(out)
}

/// Write `files` under `out` (the site's root), pretty-printed with a final newline; returns
/// the paths written.
pub fn write(out: &Path, files: &BTreeMap<String, Value>) -> Result<Vec<PathBuf>, String> {
    let mut written = vec![];
    for (rel, v) in files {
        let path = out.join(rel);
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
        }
        let text = serde_json::to_string_pretty(v).map_err(|e| e.to_string())? + "\n";
        std::fs::write(&path, text).map_err(|e| format!("{}: {e}", path.display()))?;
        written.push(path);
    }
    Ok(written)
}

fn nullable(t: &str) -> Value {
    json!({"type": [t, "null"]})
}

/// The component schemas, inline (no `$ref`), so the files can be checked against them.
pub fn schemas() -> Map<String, Value> {
    let provider = json!({
        "type": "object",
        "required": ["id", "name", "country", "primary", "priority", "reliability", "features",
                     "authentication", "live", "operations"],
        "properties": {
            "id": {"type": "string"}, "name": {"type": "string"},
            "description": nullable("string"), "country": {"type": "string"},
            "region": nullable("string"), "category": nullable("string"),
            "subcategory": nullable("string"), "url": nullable("string"),
            "api_url": nullable("string"), "language": nullable("string"),
            "data_types": {"type": "array"}, "entity_types": {"type": "array"},
            "primary": {"type": "boolean"}, "priority": {"type": "integer"},
            "reliability": {"type": "number"}, "source_type": nullable("string"),
            "features": {"type": "array", "items": {"type": "string"}},
            "authentication": {"type": "string"}, "cost": {"type": ["string", "object"]},
            "rate_limits": {"type": ["object", "array", "string", "null"]},
            "live": {"type": "boolean", "description": "Results come from a real data source."},
            "operations": {"type": "array", "items": {"type": "string",
                "enum": ["search", "entity", "relationships", "documents"]}},
        },
    });
    let mut detail = provider.clone();
    for (k, s) in [
        ("last_updated", nullable("string")),
        ("terms_url", nullable("string")),
        (
            "example_queries",
            json!({"type": "array", "items": {"type": "object", "required": ["query"],
                "properties": {"type": {"type": "string"}, "query": {"type": "string"},
                               "description": {"type": "string"}}}}),
        ),
    ] {
        detail["properties"][k] = s;
    }
    let list = json!({
        "type": "object",
        "required": ["providers", "total_count", "filtered_count", "regions"],
        "properties": {
            "providers": {"type": "array", "items": provider},
            "total_count": {"type": "integer"},
            "filtered_count": {"type": "integer", "description": "Equals total_count: a static file has no query."},
            "regions": {"type": "object", "description": "Providers per region (unknown when none)."},
        },
    });
    let health = json!({
        "type": "object", "required": ["status", "service", "commit"],
        "properties": {"status": {"type": "string", "enum": ["ok"]},
                       "service": {"type": "string"},
                       "commit": {"type": "string", "description": "The commit the site was built from."}},
    });
    let ledger = json!({
        "type": "object", "required": ["schema", "totals", "waves", "areas", "check"],
        "properties": {"schema": {"type": "string", "enum": ["sig.port.ledger/v1"]},
                       "totals": {"type": "object"}, "waves": {"type": "array"},
                       "areas": {"type": "array"}, "modules": {"type": "array"},
                       "markers": {"type": "array"}, "check": {"type": "object"}},
    });
    let index = json!({
        "type": "object", "required": ["name", "revision", "openapi", "files"],
        "properties": {"name": {"type": "string"}, "revision": {"type": "string"},
                       "openapi": {"type": "string"},
                       "files": {"type": "array", "items": {"type": "string"}}},
    });
    let openapi = json!({"type": "object", "required": ["openapi", "info", "paths"]});
    [
        ("Provider", provider),
        ("ProviderDetail", detail),
        ("ProviderList", list),
        ("Health", health),
        ("PortLedger", ledger),
        ("Index", index),
        ("OpenAPI", openapi),
    ]
    .into_iter()
    .map(|(k, v)| (k.to_string(), v))
    .collect()
}

/// The schema of each path: (OpenAPI path, component, summary).
pub const PATHS: &[(&str, &str, &str)] = &[
    ("/api/index.json", "Index", "The API's files and revision"),
    (
        "/api/health.json",
        "Health",
        "The commit the site serves (was GET /api/health)",
    ),
    (
        "/api/osint/providers.json",
        "ProviderList",
        "Every OSINT provider (was GET /api/osint/providers)",
    ),
    (
        "/api/osint/providers/{id}.json",
        "ProviderDetail",
        "One OSINT provider (was GET /api/osint/providers/:provider_id)",
    ),
    (
        "/api/port.json",
        "PortLedger",
        "The derived Elixir-to-Rust port ledger",
    ),
    ("/api/openapi.json", "OpenAPI", "This document"),
];

/// The OpenAPI 3.1 document of the files [`files`] writes.
pub fn openapi(i: &Inputs) -> Value {
    let mut paths = Map::new();
    let ids: Vec<&String> = i.registry.providers.keys().collect();
    for (path, component, summary) in PATHS {
        let mut get = json!({
            "summary": summary,
            "operationId": component.to_lowercase(),
            "tags": [if path.contains("/osint/") { "osint" } else { "site" }],
            "responses": {
                "200": {"description": summary,
                        "content": {"application/json": {"schema":
                            {"$ref": format!("#/components/schemas/{component}")}}}},
            },
        });
        if path.contains("{id}") {
            get["parameters"] = json!([{"name": "id", "in": "path", "required": true,
                "description": "A provider id.", "schema": {"type": "string", "enum": ids}}]);
            get["responses"]["404"] =
                json!({"description": "No provider has that id (Pages' 404 page)."});
        }
        paths.insert(path.to_string(), json!({"get": get}));
    }
    json!({
        "openapi": "3.1.0",
        "info": {
            "title": "SIG static JSON API",
            "version": env!("CARGO_PKG_VERSION"),
            "description": "The read side of SIG's HTTP API as static files on GitHub Pages, \
                generated by `sig api build` (crates/sig-cli/src/api). Writes, searches and \
                the Blackboard are tools of the stdio MCP server `sig mcp`.",
        },
        "servers": [{"url": i.base.trim_end_matches('/').to_string() + "/"}],
        "paths": paths,
        "components": {"schemas": schemas()},
        "x-revision": i.revision,
    })
}

/// The component a file conforms to, by its path.
pub fn component_of(rel: &str) -> Option<&'static str> {
    let path = format!("/{rel}");
    PATHS
        .iter()
        .find_map(|(p, c, _)| match p.split_once("{id}") {
            Some((pre, post)) => (path.starts_with(pre)
                && path.ends_with(post)
                && id_ok(&path[pre.len()..path.len() - post.len()]))
            .then_some(*c),
            None => (*p == path).then_some(*c),
        })
}

/// Check every file against its component schema; the first violation.
pub fn check(files: &BTreeMap<String, Value>) -> Result<(), String> {
    let schemas = schemas();
    for (rel, v) in files {
        let c = component_of(rel).ok_or_else(|| format!("{rel}: no OpenAPI path"))?;
        schema::check(&schemas[c], v, rel)?;
    }
    Ok(())
}

fn revision(root: &Path) -> String {
    if let Ok(sha) = std::env::var("GITHUB_SHA") {
        if !sha.is_empty() {
            return sha;
        }
    }
    std::process::Command::new("git")
        .args(["rev-parse", "HEAD"])
        .current_dir(root)
        .output()
        .ok()
        .filter(|o| o.status.success())
        .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
        .unwrap_or_else(|| "unknown".into())
}

pub fn main(share: &Path, args: &[String]) -> ExitCode {
    let run = || -> Result<String, String> {
        if args.first().map(String::as_str) != Some("build") {
            return Err(USAGE.into());
        }
        let (mut out, mut base, mut rev) = (PathBuf::from("_site"), "/sig/".to_string(), None);
        let mut root = crate::port::default_root();
        let mut it = args[1..].iter();
        while let Some(a) = it.next() {
            let mut value = || {
                it.next()
                    .cloned()
                    .ok_or_else(|| format!("{a} needs a value\n{USAGE}"))
            };
            match a.as_str() {
                "--out" => out = value()?.into(),
                "--base" => base = value()?,
                "--revision" => rev = Some(value()?),
                "--root" => root = value()?.into(),
                _ => return Err(format!("unknown argument {a}\n{USAGE}")),
            }
        }
        let registry = crate::osint::load(&share.join("osint/providers"))?;
        let ledger = crate::port::status(&root, &root.join("share/port/map.yaml"))?;
        let ledger = serde_json::to_value(&ledger).map_err(|e| e.to_string())?;
        let revision = rev.unwrap_or_else(|| revision(&root));
        let all = files(&Inputs {
            registry: &registry,
            ledger: &ledger,
            revision: &revision,
            base: &base,
        })?;
        check(&all)?;
        let written = write(&out, &all)?;
        Ok(format!(
            "{} files under {} (revision {revision})\n",
            written.len(),
            out.join("api").display()
        ))
    };
    match run() {
        Ok(report) => {
            print!("{report}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("sig: {e}");
            ExitCode::from(2)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn registry() -> Registry {
        crate::osint::load(
            &Path::new(env!("CARGO_MANIFEST_DIR")).join("../../share/osint/providers"),
        )
        .unwrap()
    }

    fn ledger() -> Value {
        json!({"schema": "sig.port.ledger/v1", "totals": {}, "waves": [], "areas": [],
               "check": {"ok": true}})
    }

    fn build(reg: &Registry) -> BTreeMap<String, Value> {
        files(&Inputs {
            registry: reg,
            ledger: &ledger(),
            revision: "0123456789abcdef0123456789abcdef01234567",
            base: "/sig/",
        })
        .unwrap()
    }

    #[test]
    fn every_file_conforms_to_its_openapi_schema() {
        let reg = registry();
        let all = build(&reg);
        check(&all).unwrap();
        assert_eq!(all.len(), reg.providers.len() + 5);
        let list = &all["api/osint/providers.json"];
        assert_eq!(list["total_count"], reg.providers.len());
        assert_eq!(list["filtered_count"], list["total_count"]);
        let regions: u64 = list["regions"]
            .as_object()
            .unwrap()
            .values()
            .map(|n| n.as_u64().unwrap())
            .sum();
        assert_eq!(regions as usize, reg.providers.len());
        let ares = &all["api/osint/providers/ares.json"];
        assert_eq!(
            (ares["live"].as_bool(), ares["country"].as_str()),
            (Some(true), Some("CZ"))
        );
        assert_eq!(ares["operations"], json!(["search", "entity"]));
        assert_eq!(ares["authentication"], "none");
        assert_eq!(ares["example_queries"], json!([]));
        let business = &all["api/osint/providers/ares_business.json"];
        assert_eq!(business["example_queries"][0]["query"], "70994226");
        assert_eq!(business["example_queries"][1]["type"], "name_search");
        assert_eq!(all["api/health.json"]["commit"].as_str().unwrap().len(), 40);
        let index = &all["api/index.json"];
        let listed: Vec<&str> = index["files"]
            .as_array()
            .unwrap()
            .iter()
            .map(|f| f.as_str().unwrap())
            .collect();
        assert_eq!(listed, all.keys().map(String::as_str).collect::<Vec<_>>());
    }

    #[test]
    fn the_openapi_document_names_every_file_and_nothing_else() {
        let reg = registry();
        let all = build(&reg);
        let doc = &all["api/openapi.json"];
        assert_eq!(doc["openapi"], "3.1.0");
        // the OAS 3.1 base dialect (2020-12): Swagger UI renders no other and warns on one
        assert!(doc.get("jsonSchemaDialect").is_none());
        assert_eq!(doc["servers"][0]["url"], "/sig/");
        let paths = doc["paths"].as_object().unwrap();
        for p in paths.keys() {
            assert!(
                all.keys().any(|f| component_of(f).is_some()
                    && PATHS
                        .iter()
                        .any(|(x, c, _)| x == p && Some(*c) == component_of(f))),
                "{p} has no file"
            );
            let schema_ref = &paths[p]["get"]["responses"]["200"]["content"]["application/json"]
                ["schema"]["$ref"];
            let name = schema_ref.as_str().unwrap().rsplit('/').next().unwrap();
            assert!(doc["components"]["schemas"].get(name).is_some(), "{name}");
        }
        let ids =
            &paths["/api/osint/providers/{id}.json"]["get"]["parameters"][0]["schema"]["enum"];
        assert_eq!(ids.as_array().unwrap().len(), reg.providers.len());
        let mut bad = vec![];
        for (k, s) in schemas() {
            schema::unsupported(&s, &k, &mut bad);
        }
        assert!(bad.is_empty(), "{bad:?}");
    }

    #[test]
    fn deterministic_and_path_safe() {
        let reg = registry();
        assert_eq!(build(&reg), build(&reg));
        assert_eq!(
            component_of("api/osint/providers/x.json"),
            Some("ProviderDetail")
        );
        assert_eq!(component_of("api/osint/providers/../x.json"), None);
        assert_eq!(component_of("api/nope.json"), None);
        let bad = Registry::from_values(vec![json!({"id": "a b", "name": "A", "country": "CZ"})])
            .unwrap();
        let err = files(&Inputs {
            registry: &bad,
            ledger: &ledger(),
            revision: "r",
            base: "/",
        })
        .unwrap_err();
        assert!(err.contains("cannot name a file"), "{err}");
        let mut wrong = build(&reg);
        wrong.insert("api/health.json".into(), json!({"status": "down"}));
        assert!(check(&wrong).unwrap_err().starts_with("api/health.json"));
        wrong.insert("api/extra.json".into(), json!({}));
        assert_eq!(
            check(&wrong).unwrap_err(),
            "api/extra.json: no OpenAPI path"
        );
    }

    #[test]
    fn writes_the_files() {
        let tmp = tempfile::tempdir().unwrap();
        let reg = registry();
        let written = write(tmp.path(), &build(&reg)).unwrap();
        assert_eq!(written.len(), reg.providers.len() + 5);
        let text = std::fs::read_to_string(tmp.path().join("api/health.json")).unwrap();
        assert!(text.ends_with("}\n"));
    }
}
