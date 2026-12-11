//! `sig osint`: the host side of the OSINT core. The core plans each request and parses
//! each response ([`sig_osint::search`]); this module reads the provider definitions from
//! `share/osint/providers/`, makes the HTTP exchanges in parallel with timeouts, and merges
//! the answers ([`sig_osint::merge`]).
//!
//! ```text
//! sig osint providers [--live] [--country CC] [--feature F]
//! sig osint normalize <query>
//! sig osint search <query> [--provider ID]... [--max N] [--timeout MS] [--strategy all|any]
//! sig osint entity|relationships|documents <id> --provider ID [--max N]
//! sig osint generate [--check] [--from DIR]
//! ```

pub mod generate;

use serde_json::{json, Value};
use sig_osint::merge::ProviderResult;
use sig_osint::search::{self, HttpRequest, Options, Plan};
use sig_osint::{Provider, Registry};
use std::path::Path;
use std::sync::{mpsc, Arc};
use std::time::{Duration, Instant};

const USAGE: &str = "usage:
  sig osint providers [--live] [--country CC] [--feature F]
  sig osint normalize <query>
  sig osint search <query> [--provider ID]... [--max N] [--timeout MS] [--strategy all|any]
  sig osint entity|relationships|documents <id> --provider ID [--max N]
  sig osint generate [--check] [--from DIR]";

/// One HTTP exchange: the status (0 for a transport failure) and the body (or the failure).
pub type Transport = Arc<dyn Fn(&HttpRequest) -> (u16, String) + Send + Sync>;

/// A provider file: YAML with anchors and merge keys (`<<`), as JSON.
pub fn read_yaml(path: &Path) -> Result<Value, String> {
    let text = std::fs::read_to_string(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let mut yaml: serde_yaml::Value =
        serde_yaml::from_str(&text).map_err(|e| format!("{}: {e}", path.display()))?;
    yaml.apply_merge()
        .map_err(|e| format!("{}: {e}", path.display()))?;
    serde_json::to_value(yaml).map_err(|e| format!("{}: {e}", path.display()))
}

/// Every provider under `dir` (`<id>.yaml`), read at run time: a new provider is a file.
pub fn load(dir: &Path) -> Result<Registry, String> {
    let mut files: Vec<_> = std::fs::read_dir(dir)
        .map_err(|e| format!("{}: {e}", dir.display()))?
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|x| x == "yaml"))
        .collect();
    files.sort();
    let mut list = vec![];
    for f in &files {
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

fn number(args: &[String], name: &str) -> Result<Option<u64>, String> {
    flag(args, name)
        .map(|v| v.parse().map_err(|_| format!("{name} needs a number")))
        .transpose()
}

pub fn main(share: &Path, args: &[String]) -> Result<Value, String> {
    let dir = share.join("osint/providers");
    match args.first().map(String::as_str) {
        Some("providers") => {
            let mut req = json!({"op": "osint.providers",
                "providers": load(&dir)?.providers.values().collect::<Vec<_>>()});
            if args.iter().any(|a| a == "--live") {
                req["live"] = json!(true);
            }
            for k in ["country", "feature"] {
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
            let named = flags(args, "--provider");
            let providers: Vec<Provider> = if named.is_empty() {
                reg.live().cloned().collect()
            } else {
                named
                    .iter()
                    .map(|id| reg.get(id).cloned())
                    .collect::<Result<_, _>>()?
            };
            let strategy = flag(args, "--strategy").unwrap_or_else(|| "all".into());
            if !["all", "any"].contains(&strategy.as_str()) {
                return Err("--strategy is all or any".into());
            }
            let settings = Settings {
                max_results: number(args, "--max")?,
                timeout: Duration::from_millis(number(args, "--timeout")?.unwrap_or(30_000)),
                strategy,
                env: |name: &str| std::env::var(name).ok(),
            };
            Ok(fan_out(query, providers, &settings, http()))
        }
        Some(op @ ("entity" | "relationships" | "documents")) => {
            let id = args.get(1).filter(|q| !q.starts_with("--")).ok_or(USAGE)?;
            let reg = load(&dir)?;
            let p = reg.get(&flag(args, "--provider").ok_or(USAGE)?)?.clone();
            let opts = options(&p, number(args, "--max")?, |n: &str| std::env::var(n).ok());
            let results = one(&p, op, id, &opts, &http())?;
            Ok(if op == "entity" {
                search::single(results)?
            } else {
                json!({"provider": p.id, "id": id, "count": results.len(), op: results})
            })
        }
        Some("generate") => generate::main(share, args),
        _ => Err(USAGE.into()),
    }
}

/// How a search runs: the result cap per provider, the deadline of the whole search, the
/// strategy (`all` waits for every provider, `any` stops at the first with results) and
/// where an environment variable's value comes from.
pub struct Settings<E: Fn(&str) -> Option<String>> {
    pub max_results: Option<u64>,
    pub timeout: Duration,
    pub strategy: String,
    pub env: E,
}

fn result(
    provider: &str,
    status: &str,
    outcome: Result<Vec<Value>, String>,
    ms: u64,
) -> ProviderResult {
    let (results, error) = match outcome {
        Ok(r) => (r, None),
        Err(e) => (vec![], Some(e)),
    };
    ProviderResult {
        provider: provider.into(),
        status: if error.is_some() && status == "ok" {
            "error"
        } else {
            status
        }
        .into(),
        results,
        error,
        execution_time_ms: ms,
    }
}

/// The options of one provider: the result cap and the environment variables it declares,
/// read from `env` (the process environment, in the real host).
fn options(
    p: &Provider,
    max_results: Option<u64>,
    env: impl Fn(&str) -> Option<String>,
) -> Options {
    Options {
        max_results,
        env: p
            .env_names()
            .into_iter()
            .filter_map(|n| env(&n).map(|v| (n, v)))
            .collect(),
    }
}

/// One provider operation: plan, exchange, parse.
fn one(
    p: &Provider,
    op: &str,
    query: &str,
    opts: &Options,
    transport: &Transport,
) -> Result<Vec<Value>, String> {
    match search::plan(p, op, query, opts) {
        Plan::Done { results } => Ok(results),
        Plan::Error { error } => Err(error),
        Plan::Request(req) => {
            let (status, body) = transport(&req);
            search::parse(p, op, query, opts, status, &body)
        }
    }
}

/// Search `providers` in parallel and merge their answers. A provider still running at the
/// deadline (or, with `any`, when another has answered with results) is reported as timed
/// out; its thread is left to finish on its own and its answer is dropped.
pub fn fan_out<E: Fn(&str) -> Option<String>>(
    query: &str,
    providers: Vec<Provider>,
    s: &Settings<E>,
    transport: Transport,
) -> Value {
    let start = Instant::now();
    let (tx, rx) = mpsc::channel();
    let ids: Vec<String> = providers.iter().map(|p| p.id.clone()).collect();
    for p in providers {
        let opts = options(&p, s.max_results, &s.env);
        let (tx, query, transport) = (tx.clone(), query.to_string(), transport.clone());
        std::thread::spawn(move || {
            let t = Instant::now();
            let outcome = one(&p, "search", &query, &opts, &transport);
            let _ = tx.send(result(&p.id, "ok", outcome, t.elapsed().as_millis() as u64));
        });
    }
    drop(tx);
    let mut answers: Vec<ProviderResult> = vec![];
    while answers.len() < ids.len() {
        let left = s.timeout.saturating_sub(start.elapsed());
        match rx.recv_timeout(left) {
            Ok(a) => {
                let done = s.strategy == "any" && a.status == "ok" && !a.results.is_empty();
                answers.push(a);
                if done {
                    break;
                }
            }
            Err(_) => break,
        }
    }
    for id in ids {
        if !answers.iter().any(|a| a.provider == id) {
            answers.push(result(&id, "timeout", Err("Search timed out".into()), 0));
        }
    }
    let mut merged = sig_osint::merge::merge(
        answers,
        s.max_results.map(|n| n as usize),
        &s.strategy,
        start.elapsed().as_millis() as u64,
    );
    merged["query"] = json!(query);
    merged
}

/// The real transport: one attempt (a 4xx is an answer, not a transient failure), the
/// request's own timeout, the body read whole.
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
mod tests {
    use super::*;
    use std::sync::Mutex;

    fn share() -> std::path::PathBuf {
        concat!(env!("CARGO_MANIFEST_DIR"), "/../../share").into()
    }

    fn settings(strategy: &str, timeout_ms: u64) -> Settings<impl Fn(&str) -> Option<String>> {
        Settings {
            max_results: None,
            timeout: Duration::from_millis(timeout_ms),
            strategy: strategy.into(),
            env: |_: &str| None,
        }
    }

    const SUBJECT: &str =
        r#"{"ico":"00177041","obchodniJmeno":"Škoda Auto a.s.","dic":"CZ00177041"}"#;

    #[test]
    fn the_share_registry_loads_and_matches_the_embedded_one() {
        let reg = load(&share().join("osint/providers")).unwrap();
        let embedded = Registry::embedded();
        assert_eq!(
            reg.providers.keys().collect::<Vec<_>>(),
            embedded.providers.keys().collect::<Vec<_>>()
        );
        assert!(reg.live().count() >= 1);
    }

    #[test]
    fn fans_out_merges_and_reports_failures() {
        let reg = load(&share().join("osint/providers")).unwrap();
        let seen = Arc::new(Mutex::new(vec![]));
        let log = seen.clone();
        let transport: Transport = Arc::new(move |req: &HttpRequest| {
            log.lock().unwrap().push(req.url.clone());
            (200, SUBJECT.to_string())
        });
        let providers = vec![reg.get("ares").unwrap().clone()];
        let out = fan_out("00177041", providers, &settings("all", 5_000), transport);
        assert_eq!(out["results"][0]["ico"], "00177041");
        assert_eq!(out["results"][0]["__provider__"], "ares");
        assert_eq!(out["metadata"]["providers_successful"], 1);
        assert_eq!(seen.lock().unwrap().len(), 1);

        let failing: Transport = Arc::new(|_: &HttpRequest| (0, "refused".into()));
        let out = fan_out(
            "Škoda",
            vec![reg.get("ares").unwrap().clone()],
            &settings("all", 5_000),
            failing,
        );
        assert_eq!(out["providers"]["ares"]["status"], "error");
        assert_eq!(out["providers"]["ares"]["error"], "transport: refused");
    }

    #[test]
    fn a_slow_provider_times_out() {
        let reg = load(&share().join("osint/providers")).unwrap();
        let slow: Transport = Arc::new(|_: &HttpRequest| {
            std::thread::sleep(Duration::from_millis(400));
            (200, SUBJECT.into())
        });
        let out = fan_out(
            "00177041",
            vec![reg.get("ares").unwrap().clone()],
            &settings("any", 50),
            slow,
        );
        assert_eq!(out["providers"]["ares"]["status"], "timeout");
        assert_eq!(out["metadata"]["providers_failed"], 1);
    }

    #[test]
    fn the_command_line() {
        let s = share();
        let a = |v: &[&str]| v.iter().map(|x| x.to_string()).collect::<Vec<_>>();
        let listed = main(&s, &a(&["providers", "--live", "--country", "CZ"])).unwrap();
        assert!(listed["providers"]
            .as_array()
            .unwrap()
            .iter()
            .all(|p| p["live"] == true));
        let n = main(&s, &a(&["normalize", "00177041"])).unwrap();
        assert_eq!(n["ico_checksum"], true);
        assert!(main(&s, &a(&["search"])).is_err());
        assert!(main(&s, &a(&["search", "x", "--strategy", "nope"])).is_err());
        assert!(main(&s, &a(&["search", "x", "--provider", "nope"])).is_err());
        assert!(main(&s, &a(&["nope"])).is_err());
        assert!(main(&s, &a(&["entity", "00177041"])).is_err());
        assert!(main(&s, &a(&["entity", "x", "--provider", "nope"])).is_err());
    }
}
