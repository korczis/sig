//! A coordination's task lifecycle on the Blackboard: starting a coordination writes the
//! coordination, one task per work item and the engine's announcements to a board; agents
//! claim, complete or fail their tasks; the coordination's status is derived from its tasks.
//! Every write goes through the board (policy, WAL, store, bus), so the lifecycle replays
//! from the WAL like any other Blackboard data.
//!
//! ```text
//! assigned --claim--> in_progress --complete--> done
//!                                 \--fail-----> failed
//! waiting (a pipeline stage) --previous stage done--> assigned
//! ```
//!
//! Documents: `coordination:<id>` (ns `coordination`), `<id>:<item>` (ns `tasks`, kind
//! `task`, board `<id>`), chat messages (ns `chat`, board `#agents`).

use crate::engine::{announcements, Coordination, Tables};
use serde_json::{json, Value};
use sig_blackboard::board::Board;
use sig_blackboard::doc::{Doc, Filter};
use sig_blackboard::facade::PostOpts;
use sig_blackboard::store::Store;
use std::collections::BTreeMap;

pub const TASKS_NS: &str = "tasks";
pub const COORDINATION_NS: &str = "coordination";
pub const CHAT_NS: &str = "chat";

pub fn task_id(coordination: &str, item: &str) -> String {
    format!("{coordination}:{item}")
}

fn coordination_doc_id(id: &str) -> String {
    format!("coordination:{id}")
}

fn bb_err(e: sig_blackboard::Error) -> String {
    serde_json::to_string(&json!({"error": e.error, "ctx": e.ctx})).unwrap_or_default()
}

/// Write a planned coordination to the board as `subject`: the coordination, its tasks
/// (assigned, or waiting behind a pipeline's previous stage), the messages and the posts.
/// Returns the task ids.
pub fn start<S: Store>(
    board: &mut Board<S>,
    tables: &Tables,
    c: &Coordination,
    subject: &str,
    now: i64,
) -> Result<Vec<String>, String> {
    let (messages, posts) = announcements(tables, &c.id, &c.plan, now);
    board
        .put(
            &json!({"id": coordination_doc_id(&c.id), "bb_id": c.id, "ns": COORDINATION_NS,
                    "kind": "coordination",
                    "value": {"id": c.id, "strategy": c.plan.strategy, "agents": c.agents,
                              "task": c.task, "status": "executing", "started_at": now,
                              "posts": posts}}),
            subject,
            Some(now),
        )
        .map_err(bb_err)?;
    let mut ids = vec![];
    for w in c.plan.work_items() {
        let id = task_id(&c.id, &w.id);
        let status = if w.after.is_some() {
            "waiting"
        } else {
            "assigned"
        };
        board
            .put(
                &json!({"id": id, "bb_id": c.id, "ns": TASKS_NS, "kind": "task",
                        "indexes": {"coordination": c.id, "agent": w.agent, "status": status},
                        "value": {"coordination": c.id, "item": w.id, "description": w.description,
                                  "assigned_agent": w.agent, "priority": w.priority,
                                  "after": w.after.as_ref().map(|a| task_id(&c.id, a)),
                                  "status": status, "assigned_at": now}}),
                subject,
                Some(now),
            )
            .map_err(bb_err)?;
        ids.push(id);
    }
    let opts = PostOpts {
        namespace: Some(CHAT_NS.into()),
        actor: Some(subject.into()),
        indexes: [("sender".to_string(), json!(crate::engine::SENDER))]
            .into_iter()
            .collect(),
        ..Default::default()
    };
    for m in messages {
        board
            .post_message(
                &m.channel,
                json!({"sender": m.sender, "content": m.text, "channel": m.channel}),
                &opts,
                Some(now),
            )
            .map_err(bb_err)?;
    }
    Ok(ids)
}

fn load<S: Store>(board: &mut Board<S>, id: &str, subject: &str, now: i64) -> Result<Doc, String> {
    board
        .get(id, subject, Some(now))
        .map_err(bb_err)?
        .ok_or_else(|| format!("unknown task {id}"))
}

fn field<'a>(d: &'a Doc, k: &str) -> &'a str {
    d.value.get(k).and_then(Value::as_str).unwrap_or("")
}

fn transition<S: Store>(
    board: &mut Board<S>,
    id: &str,
    agent: &str,
    subject: &str,
    (from, to): (&str, &str),
    extra: Value,
    now: i64,
) -> Result<Doc, String> {
    let d = load(board, id, subject, now)?;
    if field(&d, "assigned_agent") != agent {
        return Err(format!(
            "task {id} is assigned to {}, not {agent}",
            field(&d, "assigned_agent")
        ));
    }
    let status = field(&d, "status");
    if status != from {
        return Err(format!("task {id} is {status}; {to} needs {from}"));
    }
    let mut value = json!({"status": to, format!("{to}_at"): now});
    if let (Value::Object(v), Value::Object(e)) = (&mut value, extra) {
        v.extend(e);
    }
    let patch = json!({"value": value, "indexes": {"status": to}});
    board
        .update(id, &patch, Some(d.meta.rev), subject, Some(now))
        .map(|w| w.doc)
        .map_err(bb_err)
}

/// `assigned -> in_progress`, by the assigned agent only.
pub fn claim<S: Store>(
    board: &mut Board<S>,
    id: &str,
    agent: &str,
    subject: &str,
    now: i64,
) -> Result<Doc, String> {
    transition(
        board,
        id,
        agent,
        subject,
        ("assigned", "in_progress"),
        json!({}),
        now,
    )
}

/// `in_progress -> done` with the agent's result; a pipeline's next stage becomes assigned.
pub fn complete<S: Store>(
    board: &mut Board<S>,
    id: &str,
    agent: &str,
    result: Value,
    subject: &str,
    now: i64,
) -> Result<Doc, String> {
    let d = transition(
        board,
        id,
        agent,
        subject,
        ("in_progress", "done"),
        json!({"result": result}),
        now,
    )?;
    let coordination = field(&d, "coordination").to_string();
    for t in tasks(board, &coordination, subject, now) {
        if t.value.get("after").and_then(Value::as_str) == Some(id)
            && field(&t, "status") == "waiting"
        {
            let patch = json!({"value": {"status": "assigned", "assigned_at": now},
                               "indexes": {"status": "assigned"}});
            board
                .update(&t.id, &patch, Some(t.meta.rev), subject, Some(now))
                .map_err(bb_err)?;
        }
    }
    Ok(d)
}

/// `in_progress -> failed` with the reason.
pub fn fail<S: Store>(
    board: &mut Board<S>,
    id: &str,
    agent: &str,
    reason: &str,
    subject: &str,
    now: i64,
) -> Result<Doc, String> {
    transition(
        board,
        id,
        agent,
        subject,
        ("in_progress", "failed"),
        json!({"reason": reason}),
        now,
    )
}

/// The coordination's tasks, in item order.
pub fn tasks<S: Store>(
    board: &mut Board<S>,
    coordination: &str,
    subject: &str,
    now: i64,
) -> Vec<Doc> {
    let filters = [
        Filter::Ns(TASKS_NS.into()),
        Filter::BbId(coordination.into()),
    ];
    let mut t = board.find(&filters, Some(10_000), subject, Some(now));
    t.sort_by(|a, b| a.id.cmp(&b.id));
    t
}

/// The status a coordination's tasks give it: `completed` when every task is done,
/// `failed` when one failed, `active` once one is claimed or done, else `executing`.
pub fn derive_status(counts: &BTreeMap<String, usize>) -> &'static str {
    let n = |k: &str| counts.get(k).copied().unwrap_or(0);
    let total: usize = counts.values().sum();
    if n("failed") > 0 {
        "failed"
    } else if total > 0 && n("done") == total {
        "completed"
    } else if n("in_progress") + n("done") > 0 {
        "active"
    } else {
        "executing"
    }
}

/// The coordination's tasks, their counts by status and its derived status.
pub fn status<S: Store>(
    board: &mut Board<S>,
    coordination: &str,
    subject: &str,
    now: i64,
) -> Value {
    let t = tasks(board, coordination, subject, now);
    let mut counts: BTreeMap<String, usize> = BTreeMap::new();
    for d in &t {
        *counts.entry(field(d, "status").to_string()).or_default() += 1;
    }
    json!({
        "coordination": coordination,
        "status": derive_status(&counts),
        "counts": counts,
        "tasks": t.iter().map(|d| json!({"id": d.id, "agent": field(d, "assigned_agent"),
            "status": field(d, "status"), "description": field(d, "description"),
            "after": d.value.get("after")})).collect::<Vec<_>>(),
    })
}
