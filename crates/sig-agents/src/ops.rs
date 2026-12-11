//! The agents behind one JSON request and answer (`agents.*`), which sig-core's `eval`
//! routes to, natively and in wasm32. Every operation is stateless: the pool, the task and
//! the events come in the request, so a browser plans and runs a coordination in-tab.

use crate::chat::{self, Chat, SendOpts};
use crate::engine::{self, Engine, Options, Tables, Task};
use crate::lifecycle;
use crate::registry::{Agent, Registry, Templates};
use crate::traits::{Catalog, Experience, Profile};
use serde_json::{json, Map, Value};
use sig_blackboard::board::Board;
use sig_blackboard::store::MemoryStore;
use std::collections::BTreeMap;

pub const CONTRACT: &str = "sig.agents/1";

pub const OPS: &[(&str, &str)] = &[
    ("agents.contract", "this list and the contract version"),
    (
        "agents.traits",
        "the trait catalogue (a category's traits with `category`)",
    ),
    (
        "agents.templates",
        "the agent templates (capabilities and trait values)",
    ),
    (
        "agents.profile",
        "a trait profile after tabula rasa, evolution and sets, with its emergent behaviours",
    ),
    (
        "agents.requirements",
        "a task's required capabilities, complexity, duration and resources",
    ),
    (
        "agents.assign",
        "the agents a task is assigned and its coordination plan, or why not",
    ),
    (
        "agents.announce",
        "the chat messages and Blackboard posts that start a coordination",
    ),
    (
        "agents.run",
        "a coordination run on an in-memory Blackboard through claim/complete/fail events",
    ),
    (
        "agents.chat",
        "a chat driven through send, join, status, session_end and dm steps",
    ),
    (
        "agents.prompt",
        "a library prompt: kind agent, osint, search, analysis, scenario, coordination, \
contextual or analytics",
    ),
    (
        "agents.prompt_quality",
        "a prompt's length, clarity, specificity and actionability checks",
    ),
];

fn parse<T: serde::de::DeserializeOwned>(v: &Value, what: &str) -> Result<T, String> {
    serde_json::from_value(v.clone()).map_err(|e| format!("{what}: {e}"))
}

fn now(req: &Value) -> i64 {
    req.get("now").and_then(Value::as_i64).unwrap_or(0)
}

/// A pool from a list of agents: each a full agent, or `{id, template, capabilities?,
/// traits?}` composed from a template.
pub fn pool(req: &Value, templates: &Templates, at: i64) -> Result<Registry, String> {
    let mut r = Registry::default();
    for a in req
        .get("pool")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
    {
        let agent: Agent = if let Some(t) = a.get("template").and_then(Value::as_str) {
            let id = a
                .get("id")
                .and_then(Value::as_str)
                .ok_or("pool: an agent needs an id")?;
            let caps: Vec<String> =
                parse(a.get("capabilities").unwrap_or(&json!([])), "capabilities")?;
            let traits: BTreeMap<String, f64> =
                parse(a.get("traits").unwrap_or(&json!({})), "traits")?;
            let mut agent = templates.compose(t, id, &caps, &traits, at)?;
            if let Some(s) = a.get("status") {
                agent.status = parse(s, "status")?;
            }
            agent
        } else {
            let mut full = a.clone();
            if let Value::Object(m) = &mut full {
                m.entry("capabilities").or_insert(json!([]));
            }
            parse(&full, "pool agent")?
        };
        r.register(agent);
    }
    Ok(r)
}

fn experiences(v: Option<&Value>) -> Result<Vec<Experience>, String> {
    match v {
        None => Ok(vec![]),
        Some(v) => parse(v, "experiences"),
    }
}

fn task_and_options(req: &Value) -> Result<(Task, Options), String> {
    let task: Task = parse(req.get("task").ok_or("task needed")?, "task")?;
    let opts: Options = match req.get("options") {
        Some(o) => parse(o, "options")?,
        None => Options::default(),
    };
    Ok((task, opts))
}

pub fn eval(req: &Value) -> Result<Value, String> {
    let op = req.get("op").and_then(Value::as_str).ok_or("op needed")?;
    let tables = Tables::builtin();
    let templates = Templates::builtin();
    match op {
        "agents.contract" => Ok(json!({
            "contract": CONTRACT,
            "ops": OPS.iter().map(|(o, a)| json!({"op": o, "answers": a})).collect::<Vec<_>>(),
        })),
        "agents.traits" => {
            let c = Catalog::builtin();
            let traits: BTreeMap<&String, &crate::traits::TraitDef> =
                match req.get("category").and_then(Value::as_str) {
                    Some(cat) => c.traits.iter().filter(|(_, t)| t.category == cat).collect(),
                    None => c.traits.iter().collect(),
                };
            Ok(
                json!({"categories": c.categories, "count": traits.len(), "traits": traits,
                      "experiences": c.experiences}),
            )
        }
        "agents.templates" => Ok(json!({"templates": templates.templates})),
        "agents.profile" => {
            let c = Catalog::builtin();
            let at = now(req);
            let id = req
                .get("agent_id")
                .and_then(Value::as_str)
                .unwrap_or("agent");
            let mut p = Profile::new(&c, id, at);
            if let Some(e) = req.get("tabula_rasa") {
                p.tabula_rasa(&c, &experiences(Some(e))?, at);
            }
            let ev = experiences(req.get("evolve"))?;
            if !ev.is_empty() {
                p.evolve(&c, &ev, at);
            }
            let mut refused = vec![];
            if let Some(Value::Object(sets)) = req.get("set") {
                for (k, v) in sets {
                    let ok = v.as_f64().map(|x| p.set(&c, k, x));
                    if !matches!(ok, Some(Ok(()))) {
                        refused.push(
                            json!({"trait": k, "value": v, "error": "invalid_trait_or_score"}),
                        );
                    }
                }
            }
            let situation = req.get("situation").cloned().unwrap_or(Value::Null);
            Ok(
                json!({"profile": p.summary(&c), "emergent": p.emergent(&c, &situation),
                      "refused": refused}),
            )
        }
        "agents.requirements" => {
            let (task, _) = task_and_options(req)?;
            Ok(json!({"requirements": engine::requirements(&tables, &task)}))
        }
        "agents.assign" => {
            let (task, opts) = task_and_options(req)?;
            let pool = pool(req, &templates, now(req))?;
            match engine::plan(&tables, &task, &opts, &pool) {
                Ok(plan) => Ok(json!({"ok": true, "agents": plan.agent_ids(),
                    "work": plan.work_items(), "plan": plan})),
                Err(e) => Ok(json!({"ok": false, "error": e})),
            }
        }
        "agents.announce" => {
            let (task, opts) = task_and_options(req)?;
            let pool = pool(req, &templates, now(req))?;
            let id = req.get("id").and_then(Value::as_str).unwrap_or("coord_1");
            match engine::plan(&tables, &task, &opts, &pool) {
                Ok(plan) => {
                    let (m, p) = engine::announcements(&tables, id, &plan, now(req));
                    Ok(json!({"ok": true, "messages": m, "posts": p}))
                }
                Err(e) => Ok(json!({"ok": false, "error": e})),
            }
        }
        "agents.run" => run(req, &tables, &templates),
        "agents.chat" => chat_steps(req),
        "agents.prompt" => prompt(req),
        "agents.prompt_quality" => {
            let content = req
                .get("content")
                .and_then(Value::as_str)
                .ok_or("content needed")?;
            Ok(crate::prompts::Library::builtin().validate_quality(content))
        }
        _ => Err(format!("unknown op {op}")),
    }
}

/// `agents.prompt`: one of the prompt library's answers, with `context` and `now`.
fn prompt(req: &Value) -> Result<Value, String> {
    let lib = crate::prompts::Library::builtin();
    let ctx = req.get("context").cloned().unwrap_or_else(|| json!({}));
    let t = now(req);
    let s = |k: &str| {
        req.get(k)
            .and_then(Value::as_str)
            .ok_or(format!("{k} needed"))
    };
    let kind = s("kind")?;
    Ok(match kind {
        "agent" => lib.agent_prompts(s("agent_type")?, &ctx, t),
        "osint" => lib.osint_agent_prompt(s("role")?, &ctx, t),
        "search" => lib.search_prompt(s("role")?, &ctx, t),
        "analysis" => lib.analysis_prompt(s("role")?, s("analysis_type")?, &ctx, t),
        "scenario" => lib.scenario_prompts(s("scenario")?, t),
        "coordination" => {
            let pattern = req.get("pattern").and_then(Value::as_str);
            lib.coordination_prompts(pattern.unwrap_or("collaborative"), t)
        }
        "contextual" => lib.contextual_prompt(s("agent_type")?, &ctx, t),
        "analytics" => lib.analytics(t),
        k => return Err(format!("unknown prompt kind {k}")),
    })
}

/// Plan, start on an in-memory board, then apply the events in order.
fn run(req: &Value, tables: &Tables, templates: &Templates) -> Result<Value, String> {
    let (task, opts) = task_and_options(req)?;
    let at = now(req);
    let mut engine = Engine {
        pool: pool(req, templates, at)?,
        ..Default::default()
    };
    let id = req
        .get("id")
        .and_then(Value::as_str)
        .unwrap_or("coord_1")
        .to_string();
    let c = match engine.coordinate(tables, &id, task, &opts, at) {
        Ok(c) => c.clone(),
        Err(e) => return Ok(json!({"ok": false, "error": e})),
    };
    let mut board: Board<MemoryStore> = Board::new(MemoryStore::new(), None);
    let tasks = lifecycle::start(&mut board, tables, &c, "owner", at)?;
    let mut steps = vec![];
    for (i, e) in req
        .get("events")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .enumerate()
    {
        let t = e
            .get("at")
            .and_then(Value::as_i64)
            .unwrap_or(at + 1 + i as i64);
        let item = e.get("item").and_then(Value::as_str).unwrap_or("");
        let agent = e.get("agent").and_then(Value::as_str).unwrap_or("");
        let tid = lifecycle::task_id(&id, item);
        let r = match e.get("op").and_then(Value::as_str).unwrap_or("") {
            "claim" => lifecycle::claim(&mut board, &tid, agent, "owner", t),
            "complete" => lifecycle::complete(
                &mut board,
                &tid,
                agent,
                e.get("result").cloned().unwrap_or(Value::Null),
                "owner",
                t,
            ),
            "fail" => lifecycle::fail(
                &mut board,
                &tid,
                agent,
                e.get("reason").and_then(Value::as_str).unwrap_or("failed"),
                "owner",
                t,
            ),
            other => Err(format!("unknown event {other}")),
        };
        let st = lifecycle::status(&mut board, &id, "owner", t);
        steps.push(json!({"event": e, "ok": r.is_ok(), "error": r.err(), "status": st["status"]}));
    }
    let status = lifecycle::status(&mut board, &id, "owner", at + steps.len() as i64 + 1);
    engine.set_status(&id, status["status"].as_str().unwrap_or("executing"))?;
    Ok(
        json!({"ok": true, "coordination": id, "agents": c.agents, "tasks": tasks,
              "steps": steps, "final": status, "metrics": engine.metrics,
              "wal_records": board.wal.last_seq()}),
    )
}

fn chat_steps(req: &Value) -> Result<Value, String> {
    let spec = chat::Spec::builtin();
    let mut c = Chat::new(&spec, now(req));
    let mut out = vec![];
    for (i, s) in req
        .get("steps")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .enumerate()
    {
        let at = s
            .get("at")
            .and_then(Value::as_i64)
            .unwrap_or(now(req) + 1 + i as i64);
        let g = |k: &str| s.get(k).and_then(Value::as_str).unwrap_or("").to_string();
        let id = format!("m{}", i + 1);
        let answer = match g("op").as_str() {
            "send" => {
                let opts: SendOpts = parse(s.get("opts").unwrap_or(&json!({})), "opts")?;
                let m = c.send_message(&id, &g("sender"), &g("content"), &g("channel"), &opts, at);
                json!({"message": m, "llm": c.answering_backend(&spec, &g("channel"), &g("sender"), &opts)})
            }
            "dm" => {
                json!({"message": c.send_direct_message(&id, &g("sender"), &g("recipient"), &g("content"), at)})
            }
            "join" => {
                c.join_channel(&g("user"), &g("channel"), at);
                json!({"channels": c.list_channels()})
            }
            "status" => {
                let meta: Map<String, Value> = parse(s.get("meta").unwrap_or(&json!({})), "meta")?;
                let session = s.get("session").and_then(Value::as_str);
                json!({"events": c.agent_status(&g("name"), &g("status"), meta, session, at)})
            }
            "session_end" => json!({"events": c.session_ended(&g("session"), at)}),
            "prompt" => json!({"prompt": c.channel_prompt(&spec, &g("channel"), &g("content"))}),
            other => return Err(format!("unknown chat step {other}")),
        };
        out.push(answer);
    }
    let user = req.get("user").and_then(Value::as_str).unwrap_or("");
    Ok(
        json!({"steps": out, "channels": c.list_channels(), "online": c.online_agents(),
              "agents": c.list_agents(), "dm_conversations": c.dm_conversations(user)}),
    )
}
