//! `sig osint`: the host side of the OSINT core. The core decides (which providers, the
//! strategy's phases, each request, each response's entities, the report); this module reads
//! the provider definitions from `share/osint/providers/`, makes the HTTP exchanges in
//! parallel with timeouts, retries, a rate limit and a cache ([`net`]), and hands the
//! answers back.
//!
//! ```text
//! sig osint providers [--live] [--country CC] [--feature F] [--region R] [--category C]
//! sig osint normalize <query>
//! sig osint search <query> [search flags] [--events]
//! sig osint bulk <query>... [--batch-size N] [--max-concurrency N] [search flags]
//! sig osint report <input|json> [--relationships] [--financial] [--documents]
//!                  [--quick | --investigate] [--max N] [--timeout MS] [--events]
//! sig osint entity|relationships|documents <id> --provider ID [--max N]
//! sig osint health [--provider ID]... [--events]
//! sig osint stats
//! sig osint generate [--check] [--from DIR] | generate --new '<json>'
//! sig osint validate [--strict] [--provider ID]
//!
//! search flags: [--provider ID]... [--max N] [--timeout MS] [--type T]
//!   [--strategy all|any|primary_first|prioritized] [--provider-timeout ID=MS]... [--no-dedup]
//! ```
//!
//! `--events` adds the registry's activities (`search_started`, `search_completed`, ...,
//! what the application broadcast on PubSub) to the answer, oldest first.

pub mod generate;
pub mod net;
pub mod validate;

use serde_json::{json, Value};
use sig_osint::coordinator::{self, Coordinator, Options, Phase};
use sig_osint::merge::ProviderResult;
use sig_osint::registry::{Outcome, Probe, ProviderRegistry};
use sig_osint::search::{self, HttpRequest, Plan};
use sig_osint::unified::{self, ReportOptions};
use sig_osint::{Provider, Registry};
use std::collections::{BTreeMap, HashSet};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::Path;
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

const USAGE: &str = "usage:
  sig osint providers [--live] [--country CC] [--feature F] [--region R] [--category C]
  sig osint normalize <query>
  sig osint search <query> [search flags] [--events]
  sig osint bulk <query>... [--batch-size N] [--max-concurrency N] [search flags]
  sig osint report <input|json> [--relationships] [--financial] [--documents]
                   [--quick | --investigate] [--max N] [--timeout MS] [--events]
  sig osint entity|relationships|documents <id> --provider ID [--max N]
  sig osint health [--provider ID]... [--events]
  sig osint stats
  sig osint generate [--check] [--from DIR] | generate --new '<json>'
  sig osint validate [--strict] [--provider ID]
search flags: [--provider ID]... [--max N] [--timeout MS] [--type T]
  [--strategy all|any|primary_first|prioritized] [--provider-timeout ID=MS]... [--no-dedup]";

const STRATEGIES: [&str; 4] = ["all", "any", "primary_first", "prioritized"];
const SEARCH_TYPES: [&str; 4] = ["all", "entity", "document", "relationship"];

/// One HTTP exchange: the status (0 for a transport failure) and the body (or the failure).
pub type Transport = Arc<dyn Fn(&HttpRequest) -> (u16, String) + Send + Sync>;

/// Where an environment variable's value comes from (the process environment, in the host).
pub type Env = Arc<dyn Fn(&str) -> Option<String> + Send + Sync>;

/// A provider file: YAML with anchors and merge keys (`<<`), as JSON.
pub fn read_yaml(path: &Path) -> Result<Value, String> {
    let text = std::fs::read_to_string(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let mut yaml: serde_yaml::Value =
        serde_yaml::from_str(&text).map_err(|e| format!("{}: {e}", path.display()))?;
    yaml.apply_merge()
        .map_err(|e| format!("{}: {e}", path.display()))?;
    serde_json::to_value(yaml).map_err(|e| format!("{}: {e}", path.display()))
}

/// The provider files under `dir`, sorted.
pub fn files(dir: &Path) -> Result<Vec<std::path::PathBuf>, String> {
    let mut files: Vec<_> = std::fs::read_dir(dir)
        .map_err(|e| format!("{}: {e}", dir.display()))?
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|x| x == "yaml"))
        .collect();
    files.sort();
    Ok(files)
}

/// Every provider under `dir` (`<id>.yaml`), read at run time: a new provider is a file.
pub fn load(dir: &Path) -> Result<Registry, String> {
    let mut list = vec![];
    for f in &files(dir)? {
        let v = read_yaml(f)?;
        let stem = f.file_stem().unwrap().to_string_lossy();
        if v["id"].as_str() != Some(stem.as_ref()) {
            return Err(format!("{}: id must be {stem}", f.display()));
        }
        list.push(v);
    }
    Registry::from_values(list)
}

fn flag(args: &[String], name: &str) -> Option<String> {
    args.iter()
        .position(|a| a == name)
        .and_then(|i| args.get(i + 1).cloned())
}

fn flags(args: &[String], name: &str) -> Vec<String> {
    args.windows(2)
        .filter(|w| w[0] == name)
        .map(|w| w[1].clone())
        .collect()
}

fn has(args: &[String], name: &str) -> bool {
    args.iter().any(|a| a == name)
}

fn number(args: &[String], name: &str) -> Result<Option<u64>, String> {
    flag(args, name)
        .map(|v| v.parse().map_err(|_| format!("{name} needs a number")))
        .transpose()
}

/// The switches that take no value.
const SWITCHES: [&str; 10] = [
    "--events",
    "--no-dedup",
    "--relationships",
    "--financial",
    "--documents",
    "--quick",
    "--investigate",
    "--live",
    "--strict",
    "--check",
];

/// The positional arguments after the subcommand (flags and their values skipped).
fn positionals(args: &[String]) -> Vec<String> {
    let mut out = vec![];
    let mut i = 1;
    while i < args.len() {
        let a = &args[i];
        if SWITCHES.contains(&a.as_str()) {
            i += 1;
        } else if a.starts_with("--") {
            i += 2;
        } else {
            out.push(a.clone());
            i += 1;
        }
    }
    out
}

/// The real host: the process environment and the layered HTTP transport.
pub fn host(reg: &Registry) -> Arc<Ctx> {
    let transport = net::layered(http(), net::real_sleep(), net::real_clock());
    Ctx::new(reg, transport, Arc::new(|n: &str| std::env::var(n).ok()))
}

pub fn main(share: &Path, args: &[String]) -> Result<Value, String> {
    main_with(share, args, host)
}

/// [`main`] with the host made by `make` (tests give a transport that never leaves the
/// process).
pub fn main_with(
    share: &Path,
    args: &[String],
    make: impl Fn(&Registry) -> Arc<Ctx>,
) -> Result<Value, String> {
    let dir = share.join("osint/providers");
    match args.first().map(String::as_str) {
        Some("providers") => {
            let mut req = json!({"op": "osint.providers",
                "providers": load(&dir)?.providers.values().collect::<Vec<_>>()});
            if has(args, "--live") {
                req["live"] = json!(true);
            }
            for k in ["country", "feature", "region", "category"] {
                if let Some(v) = flag(args, &format!("--{k}")) {
                    req[k] = json!(v);
                }
            }
            sig_osint::eval(&req)
        }
        Some("normalize") => {
            let q = args.get(1).ok_or(USAGE)?;
            Ok(json!(sig_osint::query::normalize(q)))
        }
        Some("search") => {
            let query = args.get(1).filter(|q| !q.starts_with("--")).ok_or(USAGE)?;
            let reg = load(&dir)?;
            let (providers, opts, max) = search_args(&reg, args)?;
            let ctx = make(&reg);
            let mut out = search_with(&ctx, query, providers, opts, max);
            events(&ctx, args, &mut out);
            Ok(out)
        }
        Some("bulk") => {
            let queries = positionals(args);
            let reg = load(&dir)?;
            let (providers, opts, max) = search_args(&reg, args)?;
            let batch = number(args, "--batch-size")?.unwrap_or(10).max(1) as usize;
            let conc = number(args, "--max-concurrency")?.unwrap_or(5).max(1) as usize;
            let ctx = make(&reg);
            let results = bulk(&queries, batch, conc, |q| {
                search_with(&ctx, q, providers.clone(), opts.clone(), max)
            });
            Ok(json!({"count": results.len(), "results": results}))
        }
        Some("report") => {
            let raw = args.get(1).filter(|q| !q.starts_with("--")).ok_or(USAGE)?;
            let input = match serde_json::from_str::<Value>(raw) {
                Ok(v @ Value::Object(_)) => v,
                _ => json!(raw),
            };
            let quick = has(args, "--quick");
            let mut o = if quick {
                ReportOptions::quick()
            } else if has(args, "--investigate") {
                ReportOptions::investigate()
            } else {
                ReportOptions::default()
            };
            o.include_relationships |= has(args, "--relationships");
            o.include_financial |= has(args, "--financial");
            o.include_documents |= has(args, "--documents");
            if let Some(m) = number(args, "--max")? {
                o.max_results = m as usize;
            }
            if let Some(t) = number(args, "--timeout")? {
                o.timeout_ms = t;
            }
            let reg = load(&dir)?;
            let ctx = make(&reg);
            let mut out = report(&ctx, &reg, &input, &o)?;
            if quick {
                out = quick_view(out);
            }
            events(&ctx, args, &mut out);
            Ok(out)
        }
        Some(op @ ("entity" | "relationships" | "documents")) => {
            let id = args.get(1).filter(|q| !q.starts_with("--")).ok_or(USAGE)?;
            let reg = load(&dir)?;
            let p = reg.get(&flag(args, "--provider").ok_or(USAGE)?)?.clone();
            let ctx = make(&reg);
            let results = ctx
                .call(&p, op, id, number(args, "--max")?)
                .map_err(reason)?;
            Ok(if op == "entity" {
                search::single(results)?
            } else {
                json!({"provider": p.id, "id": id, "count": results.len(), op: results})
            })
        }
        Some("health") => {
            let reg = load(&dir)?;
            let ids = flags(args, "--provider");
            for id in &ids {
                reg.get(id)?;
            }
            let ctx = make(&reg);
            let mut out = health(&ctx, &reg, ids);
            events(&ctx, args, &mut out);
            Ok(out)
        }
        Some("stats") => {
            let reg = load(&dir)?;
            Ok(ProviderRegistry::new(&reg, net::now_ms()).statistics())
        }
        Some("generate") => generate::main(share, args),
        Some("validate") => validate::main(share, args),
        _ => Err(USAGE.into()),
    }
}

/// `quick_search/2`'s answer: the query and its first ten entities.
pub fn quick_view(out: Value) -> Value {
    let entities: Vec<Value> = out["entities"]
        .as_array()
        .map(|e| e.iter().take(10).cloned().collect())
        .unwrap_or_default();
    json!({"query": out["query"], "count": entities.len(), "entities": entities})
}

/// An operation's failure as the message a caller sees.
pub fn reason(o: Outcome) -> String {
    match o {
        Outcome::Error(e) | Outcome::Crashed(e) => e,
        Outcome::Ok(n) => format!("{n} results"),
    }
}

fn events(ctx: &Ctx, args: &[String], out: &mut Value) {
    if has(args, "--events") {
        out["activities"] = json!(ctx.registry.lock().unwrap().drain());
    }
}

/// The providers, options and per-request result cap of a search's flags.
fn search_args(
    reg: &Registry,
    args: &[String],
) -> Result<(Vec<Provider>, Options, Option<u64>), String> {
    let named = flags(args, "--provider");
    for id in &named {
        reg.get(id)?;
    }
    let strategy = flag(args, "--strategy").unwrap_or_else(|| "all".into());
    if !STRATEGIES.contains(&strategy.as_str()) {
        return Err(format!("--strategy is one of {}", STRATEGIES.join(", ")));
    }
    let search_type = flag(args, "--type").unwrap_or_else(|| "all".into());
    if !SEARCH_TYPES.contains(&search_type.as_str()) {
        return Err(format!("--type is one of {}", SEARCH_TYPES.join(", ")));
    }
    let max = number(args, "--max")?;
    let mut opts = Options {
        strategy,
        search_type,
        deduplicate: !has(args, "--no-dedup"),
        ..Options::default()
    };
    if let Some(t) = number(args, "--timeout")? {
        opts.timeout_ms = t;
    }
    if let Some(m) = max {
        opts.max_results_per_provider = Some(m as usize);
    }
    for pt in flags(args, "--provider-timeout") {
        let parsed = pt
            .split_once('=')
            .and_then(|(id, ms)| Some((id.to_string(), ms.parse::<u64>().ok()?)));
        let (id, ms) = parsed.ok_or("--provider-timeout is ID=MS")?;
        opts.provider_timeouts.insert(id, ms);
    }
    let named = (!named.is_empty()).then_some(named);
    let providers = coordinator::select(reg, named.as_deref(), &opts.search_type);
    Ok((providers, opts, max))
}

/// The host of one invocation: how requests are made, where secrets come from, and the
/// registry that keeps statistics and activities.
pub struct Ctx {
    pub transport: Transport,
    pub env: Env,
    pub registry: Mutex<ProviderRegistry>,
}

fn panic_message(e: Box<dyn std::any::Any + Send>) -> String {
    e.downcast_ref::<&str>()
        .map(|s| s.to_string())
        .or_else(|| e.downcast_ref::<String>().cloned())
        .unwrap_or_else(|| "panic".into())
}

impl Ctx {
    pub fn new(reg: &Registry, transport: Transport, env: Env) -> Arc<Ctx> {
        Arc::new(Ctx {
            transport,
            env,
            registry: Mutex::new(ProviderRegistry::new(reg, net::now_ms())),
        })
    }

    fn options(&self, p: &Provider, max_results: Option<u64>) -> search::Options {
        search::Options {
            max_results,
            env: p
                .env_names()
                .into_iter()
                .filter_map(|n| (self.env)(&n).map(|v| (n, v)))
                .collect(),
        }
    }

    /// One provider operation without bookkeeping: plan, exchange, parse. A panic is a crash.
    fn exchange(
        &self,
        p: &Provider,
        op: &str,
        query: &str,
        max: Option<u64>,
    ) -> Result<Vec<Value>, Outcome> {
        let opts = self.options(p, max);
        let run = || match search::plan(p, op, query, &opts) {
            Plan::Done { results } => Ok(results),
            Plan::Error { error } => Err(error),
            Plan::Request(req) => {
                let (status, body) = (self.transport)(&req);
                search::parse(p, op, query, &opts, status, &body)
            }
        };
        match catch_unwind(AssertUnwindSafe(run)) {
            Ok(Ok(r)) => Ok(r),
            Ok(Err(e)) => Err(Outcome::Error(e)),
            Err(panic) => Err(Outcome::Crashed(panic_message(panic))),
        }
    }

    /// One provider operation through the registry, which records it.
    pub fn call(
        &self,
        p: &Provider,
        op: &str,
        query: &str,
        max: Option<u64>,
    ) -> Result<Vec<Value>, Outcome> {
        let lookup = op != "search";
        {
            let mut r = self.registry.lock().unwrap();
            let now = net::now_ms();
            let started = if lookup {
                r.lookup_started(&p.id, query, now)
            } else {
                r.search_started(&p.id, query, now)
            };
            started.map_err(Outcome::Error)?;
        }
        let t = Instant::now();
        let out = self.exchange(p, op, query, max);
        let ms = t.elapsed().as_secs_f64() * 1_000.0;
        let outcome = match &out {
            Ok(r) => Outcome::Ok(r.len()),
            Err(o) => o.clone(),
        };
        let mut r = self.registry.lock().unwrap();
        if lookup {
            r.lookup_ended(&p.id, query, &outcome, ms, net::now_ms());
        } else {
            r.search_ended(&p.id, query, &outcome, ms, net::now_ms());
        }
        out
    }
}

/// Run one phase: its providers in parallel, each until its own timeout, all until the
/// phase's deadline (or, when the phase says so, the first provider with results). A
/// provider still running at the deadline is left out; the coordinator reports it. Its
/// thread finishes on its own and its answer is dropped.
pub fn run_phase(
    ctx: &Arc<Ctx>,
    query: &str,
    phase: &Phase,
    by_id: &BTreeMap<String, Provider>,
    max: Option<u64>,
) -> Vec<ProviderResult> {
    let start = Instant::now();
    let (tx, rx) = mpsc::channel();
    for (id, _) in &phase.providers {
        let p = by_id[id].clone();
        let (tx, ctx, query) = (tx.clone(), ctx.clone(), query.to_string());
        std::thread::spawn(move || {
            let t = Instant::now();
            let out = ctx.call(&p, "search", &query, max);
            let ms = t.elapsed().as_millis() as u64;
            let answer = match out {
                Ok(results) => ProviderResult {
                    provider: p.id.clone(),
                    status: "ok".into(),
                    results,
                    error: None,
                    execution_time_ms: ms,
                },
                Err(Outcome::Crashed(m)) => coordinator::crash_result(&p.id, &m),
                Err(other) => ProviderResult {
                    provider: p.id.clone(),
                    status: "error".into(),
                    results: vec![],
                    error: Some(reason(other)),
                    execution_time_ms: ms,
                },
            };
            let _ = tx.send(answer);
        });
    }
    drop(tx);
    let mut answers = vec![];
    let mut open = phase.providers.clone();
    while !open.is_empty() {
        let now = start.elapsed().as_millis() as u64;
        open.retain(|(id, t)| {
            let own = *t < phase.timeout_ms && now >= *t;
            if own {
                answers.push(coordinator::provider_timeout_result(id, *t));
            }
            !own
        });
        if open.is_empty() || now >= phase.timeout_ms {
            break;
        }
        let next = open
            .iter()
            .map(|(_, t)| *t)
            .filter(|t| *t < phase.timeout_ms)
            .min()
            .unwrap_or(phase.timeout_ms);
        match rx.recv_timeout(Duration::from_millis(next.saturating_sub(now))) {
            Ok(a) => {
                let Some(i) = open.iter().position(|(id, _)| *id == a.provider) else {
                    continue;
                };
                open.remove(i);
                let stop = phase.stop_at_first_results && a.status == "ok" && !a.results.is_empty();
                answers.push(a);
                if stop {
                    break;
                }
            }
            Err(RecvTimeoutError::Timeout) => continue,
            Err(RecvTimeoutError::Disconnected) => break,
        }
    }
    answers
}

/// A coordinated search: the coordinator's phases, run in turn, assembled.
pub fn search_with(
    ctx: &Arc<Ctx>,
    query: &str,
    providers: Vec<Provider>,
    opts: Options,
    max: Option<u64>,
) -> Value {
    let start = Instant::now();
    let by_id: BTreeMap<String, Provider> = providers
        .iter()
        .map(|p| (p.id.clone(), p.clone()))
        .collect();
    let mut c = Coordinator::new(providers, opts);
    while let Some(phase) = c.next(start.elapsed().as_millis() as u64) {
        let answers = run_phase(ctx, query, &phase, &by_id, max);
        c.record(answers);
    }
    let mut out = c.finish(start.elapsed().as_millis() as u64);
    out["query"] = json!(query);
    out["metadata"]["timestamp"] = json!(net::now_ms());
    out
}

/// `bulk_search/2`: the queries in batches of `batch`, up to `conc` batches at once, every
/// query of a batch in parallel; the results in the queries' order.
pub fn bulk<F: Fn(&str) -> Value + Sync>(
    queries: &[String],
    batch: usize,
    conc: usize,
    search: F,
) -> Vec<Value> {
    let mut out = vec![Value::Null; queries.len()];
    let indexed: Vec<(usize, &String)> = queries.iter().enumerate().collect();
    let batches: Vec<&[(usize, &String)]> = indexed.chunks(batch).collect();
    for group in batches.chunks(conc) {
        let done: Vec<(usize, Value)> = std::thread::scope(|s| {
            let search = &search;
            let handles: Vec<_> = group
                .iter()
                .flat_map(|b| b.iter())
                .map(|(i, q)| s.spawn(move || (*i, search(q))))
                .collect();
            handles.into_iter().map(|h| h.join().unwrap()).collect()
        });
        for (i, v) in done {
            out[i] = v;
        }
    }
    out
}

/// The unified search's intelligence report.
pub fn report(
    ctx: &Arc<Ctx>,
    reg: &Registry,
    input: &Value,
    o: &ReportOptions,
) -> Result<Value, String> {
    let start = Instant::now();
    let q = unified::input(input)?;
    let providers = unified::select(reg, &q);
    let opts = Options {
        timeout_ms: o.timeout_ms,
        max_results_per_provider: Some(o.max_results),
        ..Options::default()
    };
    let found = search_with(
        ctx,
        &unified::search_value(&q),
        providers,
        opts,
        Some(o.max_results as u64),
    );
    let entities = unified::entities(found["results"].as_array().map_or(&[], |v| v));
    let mut relationships = BTreeMap::new();
    let mut failed = HashSet::new();
    if o.include_relationships {
        for (i, pid, id) in unified::lookups(&entities) {
            let Ok(p) = reg.get(&pid) else { continue };
            let detail = ctx
                .call(p, "entity", &id, None)
                .ok()
                .and_then(|list| list.into_iter().next());
            match detail {
                Some(d) => {
                    let rels = d["relationships"].as_array().cloned().unwrap_or_default();
                    relationships.insert(i, rels);
                }
                None => {
                    failed.insert(i);
                }
            }
        }
    }
    let entities = unified::enrich(entities, &relationships, &failed, o);
    let queried = found["metadata"]["provider_count"].as_u64().unwrap_or(0) as usize;
    let elapsed = start.elapsed().as_millis() as u64;
    let mut out = unified::report(&q, entities, queried, elapsed, o);
    out["metadata"]["timestamp"] = json!(net::now_ms());
    Ok(out)
}

/// The health of `ids` (every provider when empty): a stub at once, a live provider by a
/// probe search within its timeout, all probes in parallel.
pub fn health(ctx: &Arc<Ctx>, reg: &Registry, ids: Vec<String>) -> Value {
    let ids: Vec<String> = if ids.is_empty() {
        reg.providers.keys().cloned().collect()
    } else {
        ids
    };
    let mut out = BTreeMap::new();
    let mut probes = vec![];
    for id in ids {
        let probe = ctx.registry.lock().unwrap().probe(&id, net::now_ms());
        match probe {
            Ok(Probe::Known(h)) => {
                out.insert(id, h);
            }
            Ok(Probe::Search { query, timeout_ms }) => {
                let (tx, rx) = mpsc::channel();
                let (p, c) = (reg.providers[&id].clone(), ctx.clone());
                let t = Instant::now();
                std::thread::spawn(move || {
                    let _ = tx.send(c.exchange(&p, "search", &query, None));
                });
                probes.push((id, rx, t, timeout_ms));
            }
            Err(e) => {
                out.insert(id, json!({"status": "error", "message": e}));
            }
        }
    }
    for (id, rx, t, timeout_ms) in probes {
        let left = Duration::from_millis(timeout_ms).saturating_sub(t.elapsed());
        let outcome = match rx.recv_timeout(left) {
            Ok(Ok(r)) => Outcome::Ok(r.len()),
            Ok(Err(o)) => o,
            Err(_) => Outcome::Error("timeout".into()),
        };
        let ms = t.elapsed().as_secs_f64() * 1_000.0;
        let h = ctx
            .registry
            .lock()
            .unwrap()
            .health(&id, &outcome, ms, net::now_ms());
        out.insert(id, h);
    }
    let mut summary: BTreeMap<String, usize> = BTreeMap::new();
    for h in out.values() {
        *summary
            .entry(h["status"].as_str().unwrap_or("unknown").to_string())
            .or_default() += 1;
    }
    json!({"summary": summary, "providers": out})
}

/// The real transport: one attempt with the request's own timeout, the body read whole;
/// [`net::layered`] adds retries, the rate limit and the cache.
fn http() -> Transport {
    Arc::new(|req: &HttpRequest| {
        let agent = ureq::AgentBuilder::new()
            .timeout(Duration::from_millis(req.timeout_ms))
            .build();
        let mut call = agent.request(&req.method, &req.url);
        for (k, v) in &req.headers {
            call = call.set(k, v);
        }
        let answer = match &req.body {
            Some(b) => call.send_string(b),
            None => call.call(),
        };
        match answer {
            Ok(r) => (r.status(), r.into_string().unwrap_or_default()),
            Err(ureq::Error::Status(code, r)) => (code, r.into_string().unwrap_or_default()),
            Err(ureq::Error::Transport(t)) => (0, t.to_string()),
        }
    })
}

#[cfg(test)]
mod tests;
