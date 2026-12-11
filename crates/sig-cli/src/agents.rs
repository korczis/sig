//! `sig agents`: the agents ([`sig_agents`]) with the host's effects: the agent pool and the
//! coordinations persisted in `$SIG_HOME/agents/engine.json`, a coordination's tasks on the
//! Blackboard's WAL (`sig bb` sees them), the clock and the ids.
//!
//! ```text
//! sig agents traits [--category C]          the trait catalogue
//! sig agents templates                      agent templates (share/agents, $SIG_HOME/agents)
//! sig agents register <id> [--template T] [--capability C]... [--trait K=V]...
//! sig agents list                           the pool
//! sig agents coordinate <task-json|-> [--strategy S] [--max-agents N]
//! sig agents status <coordination>          its tasks and the status they give it
//! sig agents claim|complete|fail <task-id> --as <agent> [--result JSON] [--reason TEXT]
//! sig agents society|osint ...              agent societies and OSINT agents (`society.rs`)
//! common: --board NAME (default `default`)
//! ```
//!
//! An agent acts on the board as `agent:<id>`, so the Blackboard policy decides what it may
//! write (by default: its own namespace and the tasks it claims). A refusal exits 10.

use serde_json::{json, Value};
use sig_agents::engine::{Engine, Options, Strategy, Tables, Task};
use sig_agents::lifecycle;
use sig_agents::registry::{Agent, Personality, Templates};
use std::collections::BTreeMap;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

const USAGE: &str =
    "usage: sig agents <traits|templates|register|list|coordinate|status|claim|complete|fail|society|osint> \
(see crates/sig-cli/src/agents.rs)";

#[derive(Default)]
struct Args {
    positional: Vec<String>,
    template: Option<String>,
    capabilities: Vec<String>,
    traits: BTreeMap<String, f64>,
    category: Option<String>,
    strategy: Option<String>,
    max_agents: Option<usize>,
    agent: Option<String>,
    result: Option<String>,
    reason: Option<String>,
    board: Option<String>,
}

fn parse(args: &[String]) -> Result<Args, String> {
    let mut a = Args::default();
    let mut it = args.iter();
    while let Some(arg) = it.next() {
        let mut val = |n: &str| it.next().cloned().ok_or(format!("{n} needs a value"));
        match arg.as_str() {
            "--template" => a.template = Some(val("--template")?),
            "--capability" => a.capabilities.push(val("--capability")?),
            "--trait" => {
                let kv = val("--trait")?;
                let (k, v) = kv.split_once('=').ok_or("--trait needs K=V")?;
                let v: f64 = v.parse().map_err(|_| format!("--trait {k}: a number"))?;
                a.traits.insert(k.into(), v);
            }
            "--category" => a.category = Some(val("--category")?),
            "--strategy" => a.strategy = Some(val("--strategy")?),
            "--max-agents" => {
                a.max_agents = Some(
                    val("--max-agents")?
                        .parse()
                        .map_err(|_| "--max-agents: a number")?,
                )
            }
            "--as" => a.agent = Some(val("--as")?),
            "--result" => a.result = Some(val("--result")?),
            "--reason" => a.reason = Some(val("--reason")?),
            "--board" => a.board = Some(val("--board")?),
            s if s.starts_with("--") => return Err(format!("unknown option {s}\n{USAGE}")),
            _ => a.positional.push(arg.clone()),
        }
    }
    Ok(a)
}

pub(crate) fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}

fn engine_path(home: &Path) -> PathBuf {
    home.join("agents/engine.json")
}

fn load(home: &Path) -> Result<Engine, String> {
    match std::fs::read_to_string(engine_path(home)) {
        Ok(t) => {
            serde_json::from_str(&t).map_err(|e| format!("{}: {e}", engine_path(home).display()))
        }
        Err(_) => Ok(Engine::default()),
    }
}

fn save(home: &Path, e: &Engine) -> Result<(), String> {
    let p = engine_path(home);
    std::fs::create_dir_all(p.parent().unwrap()).map_err(|e| e.to_string())?;
    let tmp = p.with_extension("json.tmp");
    std::fs::write(&tmp, serde_json::to_vec_pretty(e).unwrap()).map_err(|e| e.to_string())?;
    std::fs::rename(&tmp, &p).map_err(|e| e.to_string())
}

fn templates(home: &Path) -> Result<Templates, String> {
    let mut t = Templates::builtin();
    let private = home.join("agents/agents.yaml");
    if let Ok(text) = std::fs::read_to_string(&private) {
        t.extend(Templates::from_yaml(&text).map_err(|e| format!("{}: {e}", private.display()))?);
    }
    Ok(t)
}

fn failed(e: String) -> Value {
    json!({"outcome": "failed", "error": e})
}

fn json_arg(arg: Option<&String>, what: &str) -> Result<Value, String> {
    let text = match arg.map(String::as_str) {
        None => return Err(format!("{what} needed (JSON, or - for stdin)")),
        Some("-") => {
            let mut s = String::new();
            std::io::stdin()
                .read_to_string(&mut s)
                .map_err(|e| e.to_string())?;
            s
        }
        Some(s) => s.to_string(),
    };
    serde_json::from_str(&text).map_err(|e| format!("{what}: {e}"))
}

/// The trait catalogue, or one category of it.
pub(crate) fn traits(category: Option<&str>) -> Result<Value, String> {
    let mut req = json!({"op": "agents.traits"});
    if let Some(c) = category {
        req["category"] = json!(c);
    }
    sig_agents::ops::eval(&req)
}

/// The pool, the coordinations' ids and the metrics.
pub(crate) fn list(home: &Path) -> Result<Value, String> {
    let e = load(home)?;
    Ok(
        json!({"agents": e.pool.list(), "coordinations": e.coordinations.keys().collect::<Vec<_>>(),
               "metrics": e.metrics}),
    )
}

/// Where a coordination's tasks live and who writes them.
pub(crate) struct Place<'a> {
    pub home: &'a Path,
    pub share: &'a Path,
    pub board: &'a str,
    pub subject: &'a str,
}

/// Plan a task over the pool and post its work on the board; `outcome: failed` when no
/// agent fits.
pub(crate) fn coordinate(
    at: &Place,
    task: Value,
    strategy: Option<&str>,
    max_agents: Option<usize>,
    now: i64,
) -> Result<Value, String> {
    let task: Task = serde_json::from_value(task).map_err(|e| format!("task: {e}"))?;
    let strategy: Option<Strategy> = match strategy {
        Some(s) => {
            Some(serde_json::from_value(json!(s)).map_err(|_| format!("unknown strategy {s}"))?)
        }
        None => None,
    };
    let opts = Options {
        strategy,
        max_agents,
        deadline: None,
    };
    let tables = Tables::builtin();
    let id = format!(
        "coord_{}{}",
        sig_blackboard::base36(now.max(0) as u64),
        sig_blackboard::base36(std::process::id() as u64)
    );
    let mut e = load(at.home)?;
    let c = match e.coordinate(&tables, &id, task, &opts, now) {
        Ok(c) => c.clone(),
        Err(err) => return Ok(failed(err)),
    };
    let tasks = crate::bb::with_board(at.home, at.share, at.board, |b| {
        lifecycle::start(b, &tables, &c, at.subject, now)
    })?;
    save(at.home, &e)?;
    Ok(
        json!({"coordination": id, "strategy": c.plan.strategy, "agents": c.agents,
               "tasks": tasks, "work": c.plan.work_items(), "board": at.board}),
    )
}

/// A coordination's tasks on the board and the status they give it.
pub(crate) fn status(at: &Place, id: &str, now: i64) -> Result<Value, String> {
    let st = crate::bb::with_board(at.home, at.share, at.board, |b| {
        Ok(lifecycle::status(b, id, at.subject, now))
    })?;
    let mut e = load(at.home)?;
    if e.status(id).is_some() {
        e.set_status(id, st["status"].as_str().unwrap_or("executing"))?;
        save(at.home, &e)?;
    }
    Ok(st)
}

pub fn main(home: &Path, share: &Path, args: &[String]) -> Result<Value, String> {
    if let Some(kind @ ("society" | "osint")) = args.first().map(String::as_str) {
        let search = crate::society::osint_search(share);
        return crate::society::main(home, share, kind, &args[1..], &search);
    }
    let a = parse(args)?;
    let cmd = a.positional.first().map(String::as_str).ok_or(USAGE)?;
    let board = a.board.clone().unwrap_or_else(|| "default".into());
    let now = now_ms();
    let arg = |i: usize, what: &str| {
        a.positional
            .get(i)
            .cloned()
            .ok_or(format!("{what} needed; {USAGE}"))
    };
    let answer = match cmd {
        "traits" => traits(a.category.as_deref())?,
        "templates" => json!({"templates": templates(home)?.templates}),
        "register" => {
            let id = arg(1, "agent id")?;
            let agent = match &a.template {
                Some(t) => templates(home)?.compose(t, &id, &a.capabilities, &a.traits, now)?,
                None => {
                    if let Some((k, v)) = a
                        .traits
                        .iter()
                        .find(|(_, v)| !sig_agents::traits::valid_score(**v))
                    {
                        return Err(format!("trait {k} = {v} outside [0, 1]"));
                    }
                    Agent::new(
                        &id,
                        a.capabilities.clone(),
                        Personality {
                            traits: a.traits.clone(),
                        },
                        now,
                    )
                }
            };
            let mut e = load(home)?;
            e.pool.register(agent.clone());
            save(home, &e)?;
            json!({"registered": agent})
        }
        "list" => list(home)?,
        "coordinate" => {
            let task = json_arg(a.positional.get(1), "task")?;
            let at = Place {
                home,
                share,
                board: &board,
                subject: "owner",
            };
            coordinate(&at, task, a.strategy.as_deref(), a.max_agents, now)?
        }
        "status" => {
            let id = arg(1, "coordination id")?;
            let at = Place {
                home,
                share,
                board: &board,
                subject: "owner",
            };
            status(&at, &id, now)?
        }
        "claim" | "complete" | "fail" => {
            let task_id = arg(1, "task id")?;
            let agent = a.agent.clone().ok_or("--as <agent> needed")?;
            let subject = format!("agent:{agent}");
            let result = match &a.result {
                Some(r) => serde_json::from_str(r).unwrap_or_else(|_| json!(r)),
                None => Value::Null,
            };
            let reason = a.reason.clone().unwrap_or_else(|| "failed".into());
            let r = crate::bb::with_board(home, share, &board, |b| {
                Ok(match cmd {
                    "claim" => lifecycle::claim(b, &task_id, &agent, &subject, now),
                    "complete" => lifecycle::complete(b, &task_id, &agent, result, &subject, now),
                    _ => lifecycle::fail(b, &task_id, &agent, &reason, &subject, now),
                })
            })?;
            match r {
                Ok(doc) => {
                    json!({"task": doc.id, "status": doc.value["status"], "rev": doc.meta.rev})
                }
                Err(e) => failed(e),
            }
        }
        _ => return Err(USAGE.into()),
    };
    Ok(answer)
}
