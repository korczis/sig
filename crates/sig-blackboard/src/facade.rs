//! The multi-agent helpers of the `Blackboard` facade module: messages, tasks agents claim,
//! agent status. Each is a [`Board`] write with the document shape the facade built. The
//! acting subject (for the policy) is the actor, `system` by default. The facade's other
//! functions are [`Board`]'s own (`get_message` is `get`, `find_messages` is `find`,
//! `subscribe`, `stats`), and `write`/`read`/`delete` are [`crate::log`]'s keyed values.
//! `hot_swap` and its helpers load BEAM code at run time; a Rust binary has nothing to swap.
//!
//! port: Blackboard

use crate::board::{Board, Written};
use crate::doc::Filter;
use crate::store::Store;
use crate::Error;
use serde_json::{json, Map, Value};

/// `post_message/3`'s options.
#[derive(Debug, Clone, Default)]
pub struct PostOpts {
    /// Default `default`.
    pub namespace: Option<String>,
    /// Default `message`.
    pub kind: Option<String>,
    pub tags: Vec<String>,
    pub indexes: Map<String, Value>,
    /// Absolute expiry, Unix seconds.
    pub ttl: Option<i64>,
    /// Recorded in the provenance; default `system`.
    pub actor: Option<String>,
}

impl PostOpts {
    pub fn ns(ns: &str) -> Self {
        PostOpts {
            namespace: Some(ns.into()),
            ..Default::default()
        }
    }
    fn actor(&self) -> &str {
        self.actor.as_deref().unwrap_or("system")
    }
    fn meta(&self, now: i64) -> Value {
        json!({"ttl": self.ttl, "tags": self.tags,
               "provenance": {"origin": "blackboard_api", "actor": self.actor(), "timestamp": now}})
    }
}

fn merged(base: Value, extra: Value) -> Value {
    match (base, extra) {
        (Value::Object(mut b), Value::Object(e)) => {
            b.extend(e);
            Value::Object(b)
        }
        (b, _) => b,
    }
}

impl<S: Store> Board<S> {
    /// `post_message/3`.
    pub fn post_message(
        &mut self,
        blackboard: &str,
        content: Value,
        opts: &PostOpts,
        now: Option<i64>,
    ) -> Result<Written, Error> {
        let t = now.unwrap_or(self.now()).max(self.now());
        let doc = json!({
            "bb_id": blackboard,
            "ns": opts.namespace.as_deref().unwrap_or("default"),
            "kind": opts.kind.as_deref().unwrap_or("message"),
            "value": content,
            "indexes": opts.indexes,
            "meta": opts.meta(t),
        });
        self.put(&doc, opts.actor(), Some(t))
    }

    /// `post_task/3`: the task with `status: pending`, `assigned_to: null`, `created_at`;
    /// kind `task`.
    pub fn post_task(
        &mut self,
        blackboard: &str,
        task: Value,
        opts: &PostOpts,
        now: Option<i64>,
    ) -> Result<Written, Error> {
        let t = now.unwrap_or(self.now()).max(self.now());
        let content = merged(
            task,
            json!({"status": "pending", "assigned_to": null, "created_at": t}),
        );
        let opts = PostOpts {
            kind: Some("task".into()),
            ..opts.clone()
        };
        self.post_message(blackboard, content, &opts, Some(t))
    }

    /// `claim_task/2`: `status: in_progress`, `assigned_to`, `claimed_at`; rev + 1.
    pub fn claim_task(
        &mut self,
        task_id: &str,
        agent_id: &str,
        now: Option<i64>,
    ) -> Result<Written, Error> {
        let t = now.unwrap_or(self.now()).max(self.now());
        let patch =
            json!({"value": {"status": "in_progress", "assigned_to": agent_id, "claimed_at": t}});
        self.update(task_id, &patch, None, agent_id, Some(t))
    }

    /// `update_agent_status/3`: one document per agent (`agent_status_<id>`), ns and kind
    /// `agent_status`, on board `system` unless another is given.
    pub fn update_agent_status(
        &mut self,
        agent_id: &str,
        status: Value,
        blackboard: Option<&str>,
        now: Option<i64>,
    ) -> Result<Written, Error> {
        let t = now.unwrap_or(self.now()).max(self.now());
        let opts = PostOpts {
            actor: Some(agent_id.into()),
            ..Default::default()
        };
        let doc = json!({
            "id": format!("agent_status_{agent_id}"),
            "bb_id": blackboard.unwrap_or("system"),
            "ns": "agent_status",
            "kind": "agent_status",
            "value": merged(status, json!({"agent_id": agent_id})),
            "meta": opts.meta(t),
        });
        self.put(&doc, agent_id, Some(t))
    }

    /// `get_active_agents/1`: the status values of every agent.
    pub fn active_agents(
        &mut self,
        limit: Option<usize>,
        subject: &str,
        now: Option<i64>,
    ) -> Vec<Value> {
        let filters = [
            Filter::Ns("agent_status".into()),
            Filter::Kind("agent_status".into()),
        ];
        self.find(&filters, limit, subject, now)
            .into_iter()
            .map(|d| d.value)
            .collect()
    }
}
