//! The OSINT tools of `sig mcp`, over the host API of `sig osint` ([`crate::osint`]): the
//! providers read from `share/osint/providers`, the real host ([`crate::osint::host`]: the
//! process environment and the layered HTTP transport with retries, a rate limit and a cache)
//! made once per call, and the coordinator, unified report, health probes, statistics and
//! contract check called with structured options, so an argument is never read as a flag.
//!
//! The live operations of `SigWeb.API.OSINTController` are these tools: `POST /api/osint/search`
//! is `osint_search`, whose input schema is `SearchRequest`'s (`query`, `providers`, and the
//! options `timeout` as `timeout_ms`, `max_results` as `max`, `search_type` as `type`; an object
//! query such as `{"ico": ...}` is `osint_report`'s input), and `GET /api/osint/entity/:id`,
//! `/relationships` and `/documents` are `osint_entity`, `osint_relationships` and
//! `osint_documents`. Its read endpoints are the static API's files ([`crate::api`]).
//!
//! port: SigWeb.Schemas.API.OSINTSchemas.SearchRequest

use super::tools::Refusal;
use super::Ctx;
use crate::osint as host;
use serde_json::{json, Value};
use sig_osint::coordinator::{self, Options};
use sig_osint::registry::ProviderRegistry;
use sig_osint::unified::ReportOptions;
use sig_osint::Registry;

fn registry(ctx: &Ctx) -> Result<Registry, Refusal> {
    Ok(host::load(&ctx.share.join("osint/providers"))?)
}

fn ids(a: &Value, k: &str) -> Vec<String> {
    a[k].as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(String::from)
        .collect()
}

fn text(a: &Value, k: &str) -> String {
    a[k].as_str().unwrap_or_default().to_string()
}

/// Every named provider exists (an unknown one is refused, as `sig osint` refuses it).
fn known(reg: &Registry, ids: &[String]) -> Result<(), Refusal> {
    for id in ids {
        reg.get(id)?;
    }
    Ok(())
}

pub fn run(ctx: &Ctx, name: &str, a: &Value) -> Result<Value, Refusal> {
    match name {
        "osint_providers" => {
            let reg = registry(ctx)?;
            let mut req = json!({"op": "osint.providers",
                "providers": reg.providers.values().collect::<Vec<_>>()});
            for k in ["live", "country", "feature", "region", "category"] {
                if !a[k].is_null() {
                    req[k] = a[k].clone();
                }
            }
            Ok(sig_osint::eval(&req)?)
        }
        "osint_normalize" => Ok(json!(sig_osint::query::normalize(&text(a, "query")))),
        "osint_search" => {
            let reg = registry(ctx)?;
            let named = ids(a, "providers");
            known(&reg, &named)?;
            let max = a["max"].as_u64();
            let mut opts = Options {
                strategy: a["strategy"].as_str().unwrap_or("all").into(),
                search_type: a["type"].as_str().unwrap_or("all").into(),
                deduplicate: a["dedup"].as_bool().unwrap_or(true),
                ..Options::default()
            };
            if let Some(t) = a["timeout_ms"].as_u64() {
                opts.timeout_ms = t;
            }
            if let Some(m) = max {
                opts.max_results_per_provider = Some(m as usize);
            }
            let named = (!named.is_empty()).then_some(named);
            let providers = coordinator::select(&reg, named.as_deref(), &opts.search_type);
            let h = host::host(&reg);
            Ok(host::search_with(
                &h,
                &text(a, "query"),
                providers,
                opts,
                max,
            ))
        }
        "osint_entity" | "osint_relationships" | "osint_documents" => {
            let op = name.trim_start_matches("osint_");
            let reg = registry(ctx)?;
            let p = reg.get(&text(a, "provider"))?.clone();
            let id = text(a, "id");
            let results = host::host(&reg)
                .call(&p, op, &id, a["max"].as_u64())
                .map_err(host::reason)?;
            Ok(if op == "entity" {
                sig_osint::search::single(results)?
            } else {
                json!({"provider": p.id, "id": id, "count": results.len(), op: results})
            })
        }
        "osint_report" => {
            let reg = registry(ctx)?;
            let mode = a["mode"].as_str().unwrap_or("default");
            let mut o = match mode {
                "quick" => ReportOptions::quick(),
                "investigate" => ReportOptions::investigate(),
                _ => ReportOptions::default(),
            };
            o.include_relationships |= a["relationships"] == json!(true);
            o.include_financial |= a["financial"] == json!(true);
            o.include_documents |= a["documents"] == json!(true);
            if let Some(m) = a["max"].as_u64() {
                o.max_results = m as usize;
            }
            if let Some(t) = a["timeout_ms"].as_u64() {
                o.timeout_ms = t;
            }
            let out = host::report(&host::host(&reg), &reg, &a["input"], &o)?;
            Ok(if mode == "quick" {
                host::quick_view(out)
            } else {
                out
            })
        }
        "osint_health" => {
            let reg = registry(ctx)?;
            let named = ids(a, "providers");
            known(&reg, &named)?;
            Ok(host::health(&host::host(&reg), &reg, named))
        }
        "osint_stats" => {
            let reg = registry(ctx)?;
            Ok(ProviderRegistry::new(&reg, host::net::now_ms()).statistics())
        }
        "osint_validate" => {
            let root = ctx
                .share
                .parent()
                .ok_or("share has no parent".to_string())?;
            let only = a["provider"].as_str();
            let strict = a["strict"] == json!(true);
            let from = root.join("lib/sig/osint/providers");
            Ok(host::validate::report(&ctx.share, &from, only, strict)?)
        }
        other => Err(format!("unknown tool {other}").into()),
    }
}
