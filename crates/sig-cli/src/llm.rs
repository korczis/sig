//! `sig llm`: LLM access ([`sig_llm`]) with the host's effects: HTTP, keys from the
//! environment at run time, the clock, persisted circuit breakers and the interaction log on
//! the Blackboard. Ported from the `mix llm.*` and `mix models.*` tasks.
//!
//! ```text
//! sig llm backends                      the backends (built in, share/llm, $SIG_HOME/llm)
//! sig llm complete [opts] <prompt|->    answer a prompt (JSON; --text prints the answer only)
//! sig llm test [--backend B]            the functional suite against a backend
//! sig llm health [--backend B]          every backend's health, or one's
//! sig llm models [--backend B]          the models a backend lists
//! sig llm cost [opts] <prompt|->        the cost estimate of a prompt
//! sig llm benchmark [--backend B] [-n N]  latency percentiles, throughput, error rate
//! sig llm breakers [--reset NAME]       the persisted circuit breakers
//! sig llm build <model> [--dry-run|--validate-only]   ollama create from models/<model>/Modelfile
//! sig llm smoke [<model>|--all] [--quick]             smoke prompts against local models
//! opts: --backend B --model M --max-tokens N --system S --temperature T
//!       --retry POLICY|--no-retry --log --text
//! ```
//!
//! A key is read from the variable its backend names (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`)
//! when a request is sent, set on that request's header and nowhere else: never printed,
//! logged, persisted or put in evidence. `SIG_LLM_REPLAY=<file.jsonl>` answers requests from
//! recorded replies instead of the network (one `{"status", "body"}` or `{"error"}` per
//! line), and writes the requests it was asked for next to it (`<file>.sent.jsonl`): the
//! end-to-end tests run on it.
//!
//! port: Mix.Tasks.Llm.Health, Mix.Tasks.Llm.Models, Mix.Tasks.Llm.Test
//! port: Mix.Tasks.Llm.Benchmark, Mix.Tasks.Models.Build, Mix.Tasks.Models.Smoke

use serde_json::{json, Value};
use sig_llm::breaker::{Breakers, State};
use sig_llm::client::{Client, ClientConfig, Host};
use sig_llm::http::{decode_body, transport_error, HeaderValue, HttpRequest};
use sig_llm::model::{Context, Health};
use sig_llm::retry::Policies;
use sig_llm::spec::{builtin, Spec};
use sig_llm::testing::Options;
use sig_llm::Error;
use std::collections::{BTreeMap, VecDeque};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const USAGE: &str = "usage: sig llm <backends|complete|test|health|models|cost|benchmark|breakers|build|smoke> \
[--backend B] [--model M] [--max-tokens N] [--system S] [--retry POLICY|--no-retry] [--log] [--text] \
(see crates/sig-cli/src/llm.rs)";

#[derive(Default)]
struct Args {
    positional: Vec<String>,
    backend: Option<String>,
    model: Option<String>,
    max_tokens: Option<u64>,
    temperature: Option<f64>,
    system: Option<String>,
    retry: Option<String>,
    no_retry: bool,
    log: bool,
    text: bool,
    n: usize,
    reset: Option<String>,
    all: bool,
    quick: bool,
    dry_run: bool,
    validate_only: bool,
}

fn parse(args: &[String]) -> Result<Args, String> {
    let mut a = Args {
        n: 5,
        ..Default::default()
    };
    let mut it = args.iter();
    while let Some(arg) = it.next() {
        let mut val = |name: &str| it.next().cloned().ok_or(format!("{name} needs a value"));
        match arg.as_str() {
            "--backend" => a.backend = Some(val("--backend")?),
            "--model" => a.model = Some(val("--model")?),
            "--system" => a.system = Some(val("--system")?),
            "--retry" => a.retry = Some(val("--retry")?),
            "--reset" => a.reset = Some(val("--reset")?),
            "--max-tokens" => {
                a.max_tokens = Some(
                    val("--max-tokens")?
                        .parse()
                        .map_err(|_| "--max-tokens: a number")?,
                )
            }
            "--temperature" => {
                a.temperature = Some(
                    val("--temperature")?
                        .parse()
                        .map_err(|_| "--temperature: a number")?,
                )
            }
            "-n" => a.n = val("-n")?.parse().map_err(|_| "-n: a number")?,
            "--no-retry" => a.no_retry = true,
            "--log" => a.log = true,
            "--text" => a.text = true,
            "--all" => a.all = true,
            "--quick" => a.quick = true,
            "--dry-run" => a.dry_run = true,
            "--validate-only" => a.validate_only = true,
            s if s.starts_with("--") => return Err(format!("unknown option {s}\n{USAGE}")),
            _ => a.positional.push(arg.clone()),
        }
    }
    Ok(a)
}

/// The backends: the built-in ones, replaced by `share/llm/backends/*.yaml` (so an edit to
/// the data applies without a rebuild), then by `$SIG_HOME/llm/backends/*.yaml`.
pub fn backends(home: &Path, share: &Path) -> Result<BTreeMap<String, Spec>, String> {
    let mut specs = builtin();
    for dir in [share.join("llm/backends"), home.join("llm/backends")] {
        let Ok(rd) = std::fs::read_dir(&dir) else {
            continue;
        };
        let mut files: Vec<PathBuf> = rd.flatten().map(|e| e.path()).collect();
        files.sort();
        for f in files
            .iter()
            .filter(|f| f.extension().is_some_and(|e| e == "yaml"))
        {
            let text = std::fs::read_to_string(f).map_err(|e| format!("{}: {e}", f.display()))?;
            let spec = Spec::from_yaml(&text).map_err(|e| format!("{}: {e}", f.display()))?;
            specs.insert(spec.name.clone(), spec);
        }
    }
    Ok(specs)
}

pub(crate) fn client_config(home: &Path) -> Result<ClientConfig, String> {
    let path = home.join("llm/config.yaml");
    match std::fs::read_to_string(&path) {
        Ok(text) => serde_yaml::from_str(&text).map_err(|e| format!("{}: {e}", path.display())),
        Err(_) => Ok(ClientConfig::default()),
    }
}

fn breakers_path(home: &Path) -> PathBuf {
    home.join("llm/breakers.json")
}

pub(crate) fn load_breakers(home: &Path) -> Breakers {
    std::fs::read_to_string(breakers_path(home))
        .ok()
        .and_then(|t| serde_json::from_str(&t).ok())
        .unwrap_or_default()
}

pub(crate) fn save_breakers(home: &Path, b: &Breakers) -> Result<(), String> {
    let path = breakers_path(home);
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    }
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, serde_json::to_vec_pretty(b).unwrap()).map_err(|e| e.to_string())?;
    std::fs::rename(&tmp, &path).map_err(|e| e.to_string())
}

/// The host's effects.
pub(crate) struct Cli {
    replay: Option<Replay>,
    seed: u64,
}

struct Replay {
    replies: VecDeque<Value>,
    sent: PathBuf,
}

impl Cli {
    pub(crate) fn new() -> Result<Cli, String> {
        let replay = match std::env::var("SIG_LLM_REPLAY") {
            Ok(p) if !p.is_empty() => {
                let text =
                    std::fs::read_to_string(&p).map_err(|e| format!("SIG_LLM_REPLAY {p}: {e}"))?;
                let replies = text
                    .lines()
                    .filter(|l| !l.trim().is_empty())
                    .map(|l| {
                        serde_json::from_str(l).map_err(|e| format!("SIG_LLM_REPLAY {p}: {e}"))
                    })
                    .collect::<Result<_, _>>()?;
                Some(Replay {
                    replies,
                    sent: PathBuf::from(format!("{p}.sent.jsonl")),
                })
            }
            _ => None,
        };
        let seed = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(1, |d| d.as_nanos() as u64)
            ^ ((std::process::id() as u64) << 32);
        Ok(Cli {
            replay,
            seed: seed | 1,
        })
    }
}

impl Host for Cli {
    fn now_ms(&mut self) -> u64 {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(0, |d| d.as_millis() as u64)
    }

    fn send(&mut self, request: &HttpRequest) -> Result<(u16, Value), Error> {
        if let Some(r) = &mut self.replay {
            let mut f = std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(&r.sent)
                .map_err(|e| Error::with("replay", e.to_string()))?;
            // The request value holds secret references only, never a key.
            let _ = writeln!(f, "{}", serde_json::to_string(request).unwrap_or_default());
            let reply = r
                .replies
                .pop_front()
                .ok_or_else(|| Error::with("replay", "no recorded reply left"))?;
            if let Some(reason) = reply.get("error").and_then(Value::as_str) {
                return Err(transport_error(reason));
            }
            let status = reply.get("status").and_then(Value::as_u64).unwrap_or(200) as u16;
            return Ok((status, reply.get("body").cloned().unwrap_or(Value::Null)));
        }
        let request = request.clone();
        let deadline = request.timeout_ms + sig_llm::client::CALL_TIMEOUT_MARGIN_MS;
        sig_llm::task::bounded(deadline, move || send_http(&request))
    }

    fn key(&self, env: &str) -> Option<String> {
        std::env::var(env).ok()
    }

    fn roll(&mut self) -> f64 {
        // xorshift64*: jitter and simulated errors need no stronger randomness.
        self.seed ^= self.seed >> 12;
        self.seed ^= self.seed << 25;
        self.seed ^= self.seed >> 27;
        (self.seed.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 11) as f64 / (1u64 << 53) as f64
    }

    fn sleep(&mut self, ms: u64) {
        std::thread::sleep(Duration::from_millis(ms));
    }
}

/// The host of this process, made once: `SIG_LLM_REPLAY`'s recorded replies are consumed
/// in order across every call a long-lived process (`sig mcp`, `sig chat repl`) makes.
pub(crate) fn with_host<T>(f: impl FnOnce(&mut Cli) -> T) -> Result<T, String> {
    static HOST: std::sync::Mutex<Option<Cli>> = std::sync::Mutex::new(None);
    let mut guard = HOST.lock().unwrap_or_else(|p| p.into_inner());
    if guard.is_none() {
        *guard = Some(Cli::new()?);
    }
    Ok(f(guard.as_mut().expect("the host was just made")))
}

/// What may leave the machine, judged before anything is sent (`sig chat` and the LLM tools
/// of `sig mcp`): the in-core test backend sends nothing; a backend with a key is reached
/// only when its key is in the environment, of the provider's form; a keyless backend only
/// on the loopback (a local Ollama or LM Studio). A refusal names the variable, never a
/// value.
pub(crate) fn guard(client: &Client, backend: Option<&str>, host: &dyn Host) -> Result<(), Error> {
    let ctx = Context {
        backend: backend.map(String::from),
        ..Default::default()
    };
    let (spec, cfg) = client.select(&ctx)?;
    if spec.kind == sig_llm::spec::Kind::Test {
        return Ok(());
    }
    match &spec.auth {
        Some(auth) => spec.validate_key(host.key(&auth.env).as_deref()),
        None if loopback(&cfg.base_url) => Ok(()),
        None => Err(Error::with(
            "not_local",
            format!(
                "{} has no key and {} is not on the loopback",
                spec.name, cfg.base_url
            ),
        )),
    }
}

/// The URL's host is `localhost`, `127.0.0.1` or `[::1]` (no user information).
pub(crate) fn loopback(url: &str) -> bool {
    let rest = url.split_once("://").map_or("", |(_, r)| r);
    let authority = rest.split(['/', '?', '#']).next().unwrap_or_default();
    if authority.contains('@') {
        return false;
    }
    let host = if authority.starts_with('[') {
        authority.split_inclusive(']').next().unwrap_or_default()
    } else {
        authority.split(':').next().unwrap_or_default()
    };
    matches!(
        host.to_ascii_lowercase().as_str(),
        "localhost" | "127.0.0.1" | "[::1]"
    )
}

/// Send one request over HTTP. A secret header is resolved here, from the environment,
/// into this request only.
fn send_http(request: &HttpRequest) -> Result<(u16, Value), Error> {
    let agent = ureq::AgentBuilder::new()
        .timeout(Duration::from_millis(request.timeout_ms))
        .build();
    let mut headers = Vec::new();
    for h in &request.headers {
        let value = match &h.value {
            HeaderValue::Text(t) => t.clone(),
            HeaderValue::Secret { env, scheme } => {
                let key = std::env::var(env).map_err(|_| {
                    Error::with("missing_api_key", format!("set {env} in the environment"))
                })?;
                format!("{scheme}{key}")
            }
        };
        headers.push((h.name.clone(), value));
    }
    let mut call = agent.request(&request.method, &request.url);
    for (k, v) in &headers {
        call = call.set(k, v);
    }
    let result = match (request.method.as_str(), &request.body) {
        ("GET", _) => call.call(),
        (_, body) => call.send_bytes(
            &serde_json::to_vec(body.as_ref().unwrap_or(&Value::Null)).unwrap_or_default(),
        ),
    };
    let resp = match result {
        Ok(r) | Err(ureq::Error::Status(_, r)) => r,
        Err(ureq::Error::Transport(t)) => return Err(transport_error(&t.to_string())),
    };
    let status = resp.status();
    let text = resp
        .into_string()
        .map_err(|e| Error::with("invalid_response", e.to_string()))?;
    Ok((status, decode_body(&text)))
}

fn prompt_arg(a: &Args) -> Result<Value, String> {
    let text = match a.positional.get(1).map(String::as_str) {
        None => {
            return Err(format!(
                "a prompt is needed (text, or - for stdin)\n{USAGE}"
            ))
        }
        Some("-") => {
            let mut s = String::new();
            std::io::stdin()
                .read_to_string(&mut s)
                .map_err(|e| e.to_string())?;
            s
        }
        Some(s) => s.to_string(),
    };
    // A JSON list is a conversation; anything else is the prompt text.
    Ok(match serde_json::from_str::<Value>(&text) {
        Ok(v @ Value::Array(_)) => v,
        _ => Value::String(text),
    })
}

fn context(a: &Args) -> Context {
    Context {
        backend: a.backend.clone(),
        model: a.model.clone(),
        max_tokens: a.max_tokens,
        temperature: a.temperature,
        system: a.system.clone(),
        ..Default::default()
    }
}

fn failed(e: &Error) -> Value {
    json!({"outcome": "failed", "error": e, "classified": e.classify()})
}

pub fn main(home: &Path, share: &Path, args: &[String]) -> Result<Option<Value>, String> {
    let a = parse(args)?;
    let cmd = a.positional.first().map(String::as_str).ok_or(USAGE)?;
    let specs = backends(home, share)?;
    let mut config = client_config(home)?;
    if a.log {
        config.interaction_log.enabled = true;
    }
    let client = Client::new(&specs, &config);
    let mut host = Cli::new()?;
    match cmd {
        "backends" => Ok(Some(json!({
            "backends": specs.values().map(|s| {
                let mut v = s.summary();
                v["key_present"] = s.auth.as_ref().map(|a| std::env::var(&a.env).is_ok_and(|k| !k.is_empty())).into();
                v
            }).collect::<Vec<_>>(),
            "default_backend": config.default_backend,
        }))),
        "complete" => {
            let prompt = prompt_arg(&a)?;
            let policies = Policies::builtin();
            let policy = if a.no_retry {
                None
            } else {
                Some(
                    policies
                        .get(a.retry.as_deref())
                        .map_err(|e| e.to_string())?,
                )
            };
            let mut breakers = load_breakers(home);
            let result = client.generate(
                &mut host,
                &mut breakers,
                &prompt,
                &context(&a),
                &Options::default(),
                policy,
            );
            save_breakers(home, &breakers)?;
            match result {
                Ok(done) => {
                    if let Some(i) = &done.interaction {
                        log_interaction(home, share, i)?;
                    }
                    if a.text {
                        println!("{}", done.response.content);
                        return Ok(None);
                    }
                    Ok(Some(json!({"outcome": "ok", "request_id": done.request_id,
                        "attempts": done.attempts, "response": done.response,
                        "logged": done.interaction.is_some()})))
                }
                Err(e) => Ok(Some(failed(&e))),
            }
        }
        "cost" => {
            let prompt = prompt_arg(&a)?;
            match client.estimate_cost(&prompt, &context(&a)) {
                Ok(e) => Ok(Some(json!({"outcome": "ok", "estimate": e}))),
                Err(e) => Ok(Some(failed(&e))),
            }
        }
        "health" => {
            let names: Vec<String> = match &a.backend {
                Some(b) => vec![b.clone()],
                None => specs.keys().cloned().collect(),
            };
            let mut report = serde_json::Map::new();
            let mut any_error = false;
            for n in &names {
                let h = client.health_check(&mut host, Some(n));
                let v = match h {
                    Ok(Health::Error { .. }) | Err(_) => {
                        any_error = a.backend.is_some();
                        json!(h.map_err(|e| e.to_string()))
                    }
                    other => json!(other.map_err(|e| e.to_string())),
                };
                report.insert(n.clone(), v);
            }
            Ok(Some(
                json!({"outcome": if any_error { "failed" } else { "ok" }, "health": report}),
            ))
        }
        "models" => match client.list_models(&mut host, a.backend.as_deref()) {
            Ok(models) => Ok(Some(
                json!({"outcome": "ok", "backend": a.backend.clone().unwrap_or(config.default_backend.clone()), "models": models}),
            )),
            Err(e) => Ok(Some(failed(&e))),
        },
        "test" => functional(&client, &mut host, home, &a),
        "benchmark" => benchmark(&client, &mut host, home, &a),
        "breakers" => {
            let mut b = load_breakers(home);
            if let Some(name) = &a.reset {
                b.reset(name);
                save_breakers(home, &b)?;
            }
            let now = host.now_ms();
            let stats: Vec<Value> = b
                .breakers
                .values()
                .cloned()
                .map(|mut x| x.stats(now))
                .collect();
            Ok(Some(
                json!({"breakers": stats, "file": breakers_path(home)}),
            ))
        }
        "build" => build(&a),
        "smoke" => smoke(&client, &mut host, home, &a),
        _ => Err(USAGE.into()),
    }
}

/// Post an interaction to the Blackboard (`sig bb put` on the default board, as the owner;
/// the agent stays the provenance actor).
pub(crate) fn log_interaction(
    home: &Path,
    share: &Path,
    i: &sig_llm::client::Interaction,
) -> Result<(), String> {
    let doc = json!({"bb_id": i.blackboard_id, "ns": i.namespace, "kind": i.kind,
        "value": i.entry, "indexes": i.indexes,
        "meta": {"provenance": {"origin": "sig llm", "actor": i.actor}}});
    crate::bb::main(home, share, &["put".into(), doc.to_string()]).map(|_| ())
}

/// One functional check: its name, the prompt, and what the answer must satisfy.
type Case = (&'static str, Value, fn(&str) -> bool);

/// The functional suite of `mix llm.test`: fixed prompts, each answer checked.
fn functional(
    client: &Client,
    host: &mut Cli,
    home: &Path,
    a: &Args,
) -> Result<Option<Value>, String> {
    let mut breakers = load_breakers(home);
    let ctx = context(a);
    let cases: [Case; 4] = [
        ("answers a prompt", json!("hello"), |c| !c.is_empty()),
        (
            "answers a conversation",
            json!([{"role": "user", "content": "Who are you?"}]),
            |c| !c.is_empty(),
        ),
        (
            "keeps a system prompt apart",
            json!([{"role": "system", "content": "Answer in one word."}, "Say hi."]),
            |c| !c.is_empty(),
        ),
        (
            "respects max_tokens",
            json!("Count from one to one hundred in words."),
            |c| c.len() <= 4 * 16 + 64,
        ),
    ];
    let mut results = Vec::new();
    let mut failures = 0;
    for (i, (name, prompt, check)) in cases.iter().enumerate() {
        let mut c = ctx.clone();
        if i == 3 {
            c.max_tokens = Some(16);
        }
        let started = Instant::now();
        let r = client.generate(host, &mut breakers, prompt, &c, &Options::default(), None);
        let ms = started.elapsed().as_millis() as u64;
        let (ok, detail) = match &r {
            Ok(done) => (
                check(&done.response.content),
                json!({"finish_reason": done.response.metadata.finish_reason, "tokens": done.response.metadata.tokens_used}),
            ),
            Err(e) => (false, json!(e)),
        };
        failures += usize::from(!ok);
        results.push(json!({"test": name, "ok": ok, "ms": ms, "detail": detail}));
    }
    save_breakers(home, &breakers)?;
    let backend = ctx
        .backend
        .clone()
        .unwrap_or(client.config.default_backend.clone());
    Ok(Some(
        json!({"outcome": if failures == 0 { "ok" } else { "failed" }, "backend": backend,
        "passed": results.len() - failures, "failed": failures, "results": results}),
    ))
}

fn percentile(sorted: &[u64], p: f64) -> u64 {
    if sorted.is_empty() {
        return 0;
    }
    let i = ((p / 100.0) * (sorted.len() - 1) as f64).round() as usize;
    sorted[i.min(sorted.len() - 1)]
}

/// `mix llm.benchmark`'s performance suite: N sequential requests, latency percentiles,
/// throughput in requests and tokens per second, error rate and cost.
fn benchmark(
    client: &Client,
    host: &mut Cli,
    home: &Path,
    a: &Args,
) -> Result<Option<Value>, String> {
    let mut breakers = load_breakers(home);
    let ctx = context(a);
    let prompt = a.positional.get(1).map(|p| json!(p)).unwrap_or(json!(
        "Explain in one sentence what a circuit breaker does."
    ));
    let started = Instant::now();
    let (mut lat, mut errors, mut tokens, mut cost) = (Vec::new(), 0usize, 0u64, 0f64);
    let mut codes: BTreeMap<String, usize> = BTreeMap::new();
    for _ in 0..a.n.max(1) {
        let t = Instant::now();
        match client.generate(
            host,
            &mut breakers,
            &prompt,
            &ctx,
            &Options::default(),
            None,
        ) {
            Ok(done) => {
                lat.push(t.elapsed().as_millis() as u64);
                tokens += done.response.metadata.tokens_used;
                cost += done.response.metadata.estimated_cost_usd.unwrap_or(0.0);
            }
            Err(e) => {
                errors += 1;
                *codes.entry(e.code).or_default() += 1;
            }
        }
    }
    save_breakers(home, &breakers)?;
    let secs = started.elapsed().as_secs_f64().max(1e-9);
    lat.sort_unstable();
    let n = a.n.max(1);
    Ok(Some(json!({
        "outcome": if errors == n { "failed" } else { "ok" },
        "backend": ctx.backend.clone().unwrap_or(client.config.default_backend.clone()),
        "requests": n, "errors": errors, "error_rate": errors as f64 / n as f64, "error_codes": codes,
        "latency_ms": {"p50": percentile(&lat, 50.0), "p95": percentile(&lat, 95.0), "p99": percentile(&lat, 99.0),
            "min": lat.first(), "max": lat.last()},
        "throughput": {"requests_per_s": (n - errors) as f64 / secs, "tokens_per_s": tokens as f64 / secs},
        "cost_usd": cost,
    })))
}

/// The repository's `models/` directory.
fn models_dir() -> PathBuf {
    match std::env::var("SIG_ROOT") {
        Ok(r) if !r.is_empty() => PathBuf::from(r).join("models"),
        _ => PathBuf::from(concat!(env!("CARGO_MANIFEST_DIR"), "/../../models")),
    }
}

/// `mix models.build`: validate `models/<model>/Modelfile`, then `ollama create`.
fn build(a: &Args) -> Result<Option<Value>, String> {
    let name = a
        .positional
        .get(1)
        .ok_or("usage: sig llm build <model> [--dry-run|--validate-only]")?;
    if name.contains('/') || name.contains("..") {
        return Err(format!("not a model name: {name}"));
    }
    let dir = models_dir().join(name);
    let modelfile = dir.join("Modelfile");
    let text =
        std::fs::read_to_string(&modelfile).map_err(|e| format!("{}: {e}", modelfile.display()))?;
    let from = text
        .lines()
        .find_map(|l| l.trim().strip_prefix("FROM ").map(|s| s.trim().to_string()));
    let Some(from) = from else {
        return Ok(Some(
            json!({"outcome": "failed", "model": name, "error": "the Modelfile has no FROM line"}),
        ));
    };
    let command = format!("ollama create {name} -f Modelfile");
    if a.validate_only || a.dry_run {
        return Ok(Some(
            json!({"outcome": "ok", "model": name, "from": from, "modelfile": modelfile,
            "would_run": if a.dry_run { Some(command) } else { None }}),
        ));
    }
    let status = std::process::Command::new("ollama")
        .args(["create", name, "-f", "Modelfile"])
        .current_dir(&dir)
        .status()
        .map_err(|e| format!("ollama: {e} (install it from https://ollama.com/)"))?;
    Ok(Some(
        json!({"outcome": if status.success() { "ok" } else { "failed" }, "model": name,
        "from": from, "ran": command, "exit": status.code()}),
    ))
}

/// `mix models.smoke`: smoke prompts against local models over the Ollama backend.
fn smoke(client: &Client, host: &mut Cli, home: &Path, a: &Args) -> Result<Option<Value>, String> {
    let models: Vec<String> = if a.all {
        let mut v: Vec<String> = std::fs::read_dir(models_dir())
            .map_err(|e| e.to_string())?
            .flatten()
            .filter(|e| e.path().join("Modelfile").exists())
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        v.sort();
        v
    } else {
        vec![a
            .positional
            .get(1)
            .cloned()
            .ok_or("usage: sig llm smoke <model>|--all [--quick]")?]
    };
    let prompts: &[&str] = if a.quick {
        &["Reply with the single word: ready."]
    } else {
        &[
            "Reply with the single word: ready.",
            "What is 2 + 2? Answer with a number.",
            "Name one Czech public registry.",
        ]
    };
    let mut breakers = load_breakers(home);
    let mut report = Vec::new();
    let mut failures = 0;
    for m in &models {
        for p in prompts {
            let ctx = Context {
                backend: Some(a.backend.clone().unwrap_or_else(|| "ollama".into())),
                model: Some(m.clone()),
                max_tokens: Some(64),
                ..Default::default()
            };
            let r = client.generate(
                host,
                &mut breakers,
                &json!(p),
                &ctx,
                &Options::default(),
                None,
            );
            let ok = r
                .as_ref()
                .is_ok_and(|d| !d.response.content.trim().is_empty());
            failures += usize::from(!ok);
            report.push(json!({"model": m, "prompt": p, "ok": ok,
                "answer": r.as_ref().ok().map(|d| d.response.content.clone()),
                "error": r.err()}));
        }
    }
    save_breakers(home, &breakers)?;
    let now = host.now_ms();
    let state: Vec<(String, State)> = breakers
        .breakers
        .iter_mut()
        .map(|(k, b)| (k.clone(), b.state(now)))
        .collect();
    Ok(Some(
        json!({"outcome": if failures == 0 { "ok" } else { "failed" },
        "passed": report.len() - failures, "failed": failures, "results": report, "breakers": state}),
    ))
}

#[cfg(test)]
mod tests {
    use super::loopback;

    #[test]
    fn only_the_loopback_is_local() {
        for url in [
            "http://localhost:11434",
            "http://127.0.0.1:1234/v1",
            "http://[::1]:8080",
            "https://LOCALHOST",
        ] {
            assert!(loopback(url), "{url}");
        }
        for url in [
            "https://api.example.com",
            "http://localhost.example.com:11434",
            "http://user@localhost:11434",
            "http://10.0.0.1",
            "localhost",
        ] {
            assert!(!loopback(url), "{url}");
        }
    }
}
