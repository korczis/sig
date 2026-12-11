//! Agent societies: a society of agents formed around an investigation query, its channels,
//! its investigations and their reports, its recorded conversation and the semantic search
//! over it, kept on the Blackboard (`share/agents/society.yaml` holds the vocabulary).
//!
//! The coordinator created a society (its agents and channels by society type, its
//! investigation context posted to the society's board), ran an investigation over an OSINT
//! search result (posted results, semantic matches, progress, report, each announced on the
//! society's channels), sent coordination messages to its channels and searched the recorded
//! conversations. Persistence kept the society, its agents (with their memory), channels,
//! investigations and messages. Here every record is a Blackboard document, written through
//! the board's policy and WAL; SIG keeps no database:
//!
//! | record | id | ns |
//! | --- | --- | --- |
//! | society | `society:<id>` | `societies` |
//! | agent | `society_agent:<agent_id>` | `society_agents` |
//! | channel | `society_channel:<name>` | `society_channels` |
//! | investigation | `society_investigation:<id>` | `society_investigations` |
//! | message | `irc_message:<message_id>` | `irc_messages` |
//! | a post on the society's board | generated | `society_board`, kind as posted |
//!
//! Each carries the society id as its board (`bb_id`). The OSINT search itself is the host's
//! (`sig agents society investigate` runs the ported coordinator); this module takes its
//! answer.
//!
//! Deliberate divergences:
//! - The embedding is the Elixir placeholder (the sine of each code point, padded with 0.1 to
//!   768 dimensions); it is derived from the text when needed, not stored, so a society
//!   carries its vector's size and not the vector, and the conversation search computes
//!   cosine similarity in memory where pgvector ranked rows.
//! - An investigation's search is the coordinator's search: the hybrid mode asked the dropped
//!   Meilisearch index, so a result counts as a semantic match only when it carries a
//!   `semantic_score` (or `_semanticScore`) at or above the society's threshold.
//! - A society is live while its documents are on the board (the Elixir coordinator only knew
//!   the societies created since it started); Sig.Chat's channel membership is the channel's
//!   participants, and the recorded message is the chat line.
//! - Ids are given by the caller (`<type>_<n>`) or the board (`msg_<wal seq>`).
//!
//! port: Sig.Orchestration.AgentSocietyCoordinator, Sig.Persistence.SocietyPersistence
//! port: Sig.Persistence.SocietyPersistence.Society, Sig.Persistence.SocietyPersistence.Agent
//! port: Sig.Persistence.SocietyPersistence.IRCChannel, Sig.Persistence.SocietyPersistence.IRCMessage
//! port: Sig.Persistence.SocietyPersistence.Investigation

use crate::prompts::Library;
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};
use sig_blackboard::board::Board;
use sig_blackboard::doc::{Doc, Filter};
use sig_blackboard::store::Store;
use std::collections::BTreeMap;

pub const CONFIG: &str = include_str!("../../../share/agents/society.yaml");

pub const SOCIETIES_NS: &str = "societies";
pub const AGENTS_NS: &str = "society_agents";
pub const CHANNELS_NS: &str = "society_channels";
pub const INVESTIGATIONS_NS: &str = "society_investigations";
pub const MESSAGES_NS: &str = "irc_messages";
pub const BOARD_NS: &str = "society_board";
const RECORD_NS: [&str; 5] = [
    SOCIETIES_NS,
    AGENTS_NS,
    CHANNELS_NS,
    INVESTIGATIONS_NS,
    MESSAGES_NS,
];
const SCAN: usize = 100_000;

#[derive(Debug, Clone, Deserialize)]
pub struct SocietyType {
    pub name: String,
    pub agents: Vec<String>,
    pub capabilities: Vec<String>,
    pub blackboard_schema: String,
}

#[derive(Debug, Clone, Deserialize)]
pub struct ChannelSpec {
    pub purpose: String,
    pub description: String,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Semantic {
    pub vector_dimensions: usize,
    pub pad: f64,
    pub threshold: f64,
    pub search_strategy: String,
    pub model: String,
    pub priority_boost: BTreeMap<String, f64>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct SearchDefaults {
    pub sources: Vec<String>,
    pub similarity_threshold: f64,
    pub limit: usize,
}

#[derive(Debug, Clone, Deserialize)]
pub struct History {
    pub limit: usize,
    pub blackboard_restore_limit: usize,
    pub agent_relevance: f64,
    pub relevance_threshold: f64,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Config {
    pub schema: String,
    pub society_types: BTreeMap<String, SocietyType>,
    pub default_society_type: String,
    pub default_priority: String,
    pub default_providers: Vec<String>,
    pub agent_capabilities: BTreeMap<String, Vec<String>>,
    pub default_agent_capabilities: Vec<String>,
    pub channels: Vec<ChannelSpec>,
    pub semantic: Semantic,
    pub search: SearchDefaults,
    pub history: History,
}

impl Config {
    pub fn from_yaml(yaml: &str) -> Result<Config, String> {
        let raw: Value = serde_yaml::from_str(yaml).map_err(|e| e.to_string())?;
        let schema = raw.get("schema").and_then(Value::as_str).unwrap_or("");
        if schema != "sig.agents.society/v1" {
            return Err(format!("unknown society schema {schema:?}"));
        }
        serde_json::from_value(raw).map_err(|e| e.to_string())
    }

    pub fn builtin() -> Config {
        Config::from_yaml(CONFIG).expect("share/agents/society.yaml is valid")
    }

    pub fn agent_capabilities(&self, agent_type: &str) -> Vec<String> {
        self.agent_capabilities
            .get(agent_type)
            .unwrap_or(&self.default_agent_capabilities)
            .clone()
    }

    /// The text placeholder embedding: the sine of each code point, padded with `pad`.
    pub fn embedding(&self, text: &str) -> Vec<f64> {
        let dims = self.semantic.vector_dimensions;
        let mut v: Vec<f64> = text
            .chars()
            .take(dims)
            .map(|c| (c as u32 as f64).sin())
            .collect();
        v.resize(dims, self.semantic.pad);
        v
    }
}

/// Cosine similarity; 0 when either vector is zero.
pub fn cosine(a: &[f64], b: &[f64]) -> f64 {
    let (mut dot, mut na, mut nb) = (0.0, 0.0, 0.0);
    for (x, y) in a.iter().zip(b) {
        dot += x * y;
        na += x * x;
        nb += y * y;
    }
    if na == 0.0 || nb == 0.0 {
        0.0
    } else {
        dot / (na.sqrt() * nb.sqrt())
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Spec {
    pub query: String,
    pub society_type: String,
    pub priority: String,
    pub capabilities: Vec<String>,
    pub providers: Vec<String>,
    pub semantic_search: bool,
    pub real_time_coordination: bool,
}

#[derive(Debug, Clone, Default, Deserialize)]
pub struct SpecOptions {
    pub society_type: Option<String>,
    pub priority: Option<String>,
    pub providers: Option<Vec<String>>,
    pub semantic_search: Option<bool>,
}

impl Spec {
    /// `create_investigation_society/2`'s spec: the type's capabilities, defaults for the rest.
    pub fn new(cfg: &Config, query: &str, o: &SpecOptions) -> Spec {
        let society_type = o
            .society_type
            .clone()
            .unwrap_or_else(|| cfg.default_society_type.clone());
        Spec {
            query: query.into(),
            capabilities: cfg
                .society_types
                .get(&society_type)
                .map(|t| t.capabilities.clone())
                .unwrap_or_default(),
            society_type,
            priority: o
                .priority
                .clone()
                .unwrap_or_else(|| cfg.default_priority.clone()),
            providers: o
                .providers
                .clone()
                .unwrap_or_else(|| cfg.default_providers.clone()),
            semantic_search: o.semantic_search.unwrap_or(true),
            real_time_coordination: true,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct SocietyAgent {
    pub id: String,
    #[serde(rename = "type")]
    pub agent_type: String,
    pub society_id: String,
    pub capabilities: Vec<String>,
    pub blackboard_id: String,
    pub prompt_library: Value,
    pub semantic_model: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Channel {
    pub channel_name: String,
    pub society_id: String,
    pub agents: Vec<String>,
    pub purpose: String,
    pub semantic_logging: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Society {
    pub society_id: String,
    pub name: String,
    pub investigation_spec: Spec,
    pub blackboard_id: String,
    pub agents: Vec<SocietyAgent>,
    pub irc_channels: Vec<Channel>,
    pub semantic_context: Value,
    pub coordination_state: String,
    pub created_at: i64,
    pub updated_at: i64,
}

pub fn channel_name(society_id: &str, purpose: &str) -> String {
    format!("#{society_id}_{purpose}")
}

/// A society of `spec`'s type, named `id`, as the coordinator formed it: one agent per type
/// the society type names (its capabilities and library prompts), the society's channels
/// with every agent, the semantic context.
pub fn form(
    cfg: &Config,
    lib: &Library,
    spec: Spec,
    id: &str,
    now: i64,
) -> Result<Society, String> {
    let t = cfg
        .society_types
        .get(&spec.society_type)
        .ok_or_else(|| format!("Unknown society type: {}", spec.society_type))?;
    let agents: Vec<SocietyAgent> = t
        .agents
        .iter()
        .map(|a| SocietyAgent {
            id: format!("{id}_{a}"),
            agent_type: a.clone(),
            society_id: id.into(),
            capabilities: cfg.agent_capabilities(a),
            blackboard_id: id.into(),
            prompt_library: lib.agent_prompts(a, &json!({}), now),
            semantic_model: cfg.semantic.model.clone(),
        })
        .collect();
    let ids: Vec<String> = agents.iter().map(|a| a.id.clone()).collect();
    let irc_channels = cfg
        .channels
        .iter()
        .map(|c| Channel {
            channel_name: channel_name(id, &c.purpose),
            society_id: id.into(),
            agents: ids.clone(),
            purpose: c.description.clone(),
            semantic_logging: true,
        })
        .collect();
    let boost = cfg
        .semantic
        .priority_boost
        .get(&spec.priority)
        .copied()
        .ok_or_else(|| format!("Unknown priority: {}", spec.priority))?;
    Ok(Society {
        society_id: id.into(),
        name: t.name.clone(),
        semantic_context: json!({
            "query_embedding_dimensions": cfg.embedding(&spec.query).len(),
            "semantic_threshold": cfg.semantic.threshold,
            "vector_dimensions": cfg.semantic.vector_dimensions,
            "search_strategy": cfg.semantic.search_strategy,
            "similarity_boost": boost,
        }),
        investigation_spec: spec,
        blackboard_id: id.into(),
        agents,
        irc_channels,
        coordination_state: "initialized".into(),
        created_at: now,
        updated_at: now,
    })
}

fn bb_err(e: sig_blackboard::Error) -> String {
    serde_json::to_string(&json!({"error": e.error, "ctx": e.ctx})).unwrap_or_default()
}

fn put<S: Store>(b: &mut Board<S>, doc: Value, subject: &str, now: i64) -> Result<Doc, String> {
    b.put(&doc, subject, Some(now))
        .map(|w| w.doc)
        .map_err(bb_err)
}

/// A post on the society's board (`Blackboard.post_message(society_id, value, kind:, actor:)`).
pub fn post<S: Store>(
    b: &mut Board<S>,
    society_id: &str,
    kind: &str,
    actor: &str,
    value: Value,
    subject: &str,
    now: i64,
) -> Result<Doc, String> {
    put(
        b,
        json!({"bb_id": society_id, "ns": BOARD_NS, "kind": kind,
               "indexes": {"actor": actor}, "value": value}),
        subject,
        now,
    )
}

fn get<S: Store>(
    b: &mut Board<S>,
    id: &str,
    subject: &str,
    now: i64,
) -> Result<Option<Doc>, String> {
    b.get(id, subject, Some(now)).map_err(bb_err)
}

fn all<S: Store>(b: &mut Board<S>, filters: &[Filter], subject: &str, now: i64) -> Vec<Doc> {
    b.find(filters, Some(SCAN), subject, Some(now))
}

fn text(v: &Value, k: &str) -> Option<String> {
    v.get(k)
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map(String::from)
}

fn required(v: &Value, keys: &[&str], what: &str) -> Result<(), String> {
    let missing: Vec<&str> = keys
        .iter()
        .copied()
        .filter(|k| text(v, k).is_none())
        .collect();
    if missing.is_empty() {
        Ok(())
    } else {
        Err(format!("{what}: {} can't be blank", missing.join(", ")))
    }
}

/// `persist_society/1`: the society, its agents, channels and investigations, every record
/// checked before any is written (the Elixir transaction's all or nothing). An existing record
/// is updated in place: its first insertion time is kept.
///
/// `data`: `society_id`, `society_type` (required), `name`, `investigation_spec`,
/// `coordination_state`, `semantic_context`, `status`, `created_by`, `metadata`, and the lists
/// `agents` (`agent_id`, `agent_type` required), `irc_channels` (`channel_name` required),
/// `investigations` (`investigation_id`, `query` required).
pub fn persist<S: Store>(
    b: &mut Board<S>,
    data: &Value,
    subject: &str,
    now: i64,
) -> Result<Value, String> {
    required(data, &["society_id", "society_type"], "society")?;
    let sid = text(data, "society_id").unwrap();
    let list = |k: &str| {
        data.get(k)
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default()
    };
    let (agents, channels, investigations) =
        (list("agents"), list("irc_channels"), list("investigations"));
    for a in &agents {
        required(a, &["agent_id", "agent_type"], "agent")?;
    }
    for c in &channels {
        required(c, &["channel_name"], "irc_channel")?;
    }
    for i in &investigations {
        required(i, &["investigation_id", "query"], "investigation")?;
    }
    let record =
        |id: String, ns: &str, kind: &str, defaults: Value, given: &Value, b: &mut Board<S>| {
            let existing = get(b, &id, subject, now)?;
            let mut value = existing
                .as_ref()
                .map(|d| d.value.clone())
                .unwrap_or(defaults);
            let m = value.as_object_mut().unwrap();
            for (k, v) in given.as_object().into_iter().flatten() {
                if !matches!(k.as_str(), "agents" | "irc_channels" | "investigations") {
                    m.insert(k.clone(), v.clone());
                }
            }
            m.insert("society_id".into(), json!(sid));
            m.entry("inserted_at").or_insert(json!(now));
            m.insert("updated_at".into(), json!(now));
            put(
                b,
                json!({"id": id, "bb_id": sid, "ns": ns, "kind": kind,
                   "indexes": {"society_id": sid}, "value": value}),
                subject,
                now,
            )
            .map(|d| d.value)
        };
    let society = record(
        format!("society:{sid}"),
        SOCIETIES_NS,
        "society",
        json!({"status": "active", "metadata": {}}),
        data,
        b,
    )?;
    let mut out =
        json!({"society": society, "agents": [], "irc_channels": [], "investigations": []});
    for a in &agents {
        let id = text(a, "agent_id").unwrap();
        let v = record(
            format!("society_agent:{id}"),
            AGENTS_NS,
            "society_agent",
            json!({"status": "active", "performance_metrics": {}, "memory_context": null,
                   "conversation_history": null, "semantic_embeddings": null,
                   "last_active_at": null, "capabilities": null}),
            a,
            b,
        )?;
        out["agents"].as_array_mut().unwrap().push(v);
    }
    for c in &channels {
        let id = text(c, "channel_name").unwrap();
        let v = record(
            format!("society_channel:{id}"),
            CHANNELS_NS,
            "society_channel",
            json!({"settings": {}, "message_count": 0, "last_activity": null,
                   "semantic_logging_enabled": true, "status": "active"}),
            c,
            b,
        )?;
        out["irc_channels"].as_array_mut().unwrap().push(v);
    }
    for i in &investigations {
        let id = text(i, "investigation_id").unwrap();
        let v = record(
            format!("society_investigation:{id}"),
            INVESTIGATIONS_NS,
            "society_investigation",
            json!({"status": "active", "progress_percentage": 0.0}),
            i,
            b,
        )?;
        out["investigations"].as_array_mut().unwrap().push(v);
    }
    Ok(out)
}

/// The persistence record of a formed society (`persist_society_state/2`).
pub fn record_of(s: &Society, created_by: &str) -> Value {
    json!({
        "society_id": s.society_id, "name": s.name,
        "society_type": s.investigation_spec.society_type,
        "investigation_spec": s.investigation_spec,
        "coordination_state": s.coordination_state,
        "semantic_context": s.semantic_context, "created_by": created_by,
        "society": s,
        "agents": s.agents.iter().map(|a| json!({"agent_id": a.id, "agent_type": a.agent_type,
            "capabilities": a.capabilities, "prompt_library": a.prompt_library})).collect::<Vec<_>>(),
        "irc_channels": s.irc_channels.iter().map(|c| json!({"channel_name": c.channel_name,
            "purpose": c.purpose, "participants": c.agents,
            "semantic_logging_enabled": c.semantic_logging})).collect::<Vec<_>>(),
        "investigations": [],
    })
}

/// `create_investigation_society/2`: form the society, post its investigation context to its
/// board, persist it with its agents and channels.
pub fn create<S: Store>(
    b: &mut Board<S>,
    cfg: &Config,
    lib: &Library,
    spec: Spec,
    id: &str,
    subject: &str,
    now: i64,
) -> Result<Society, String> {
    let s = form(cfg, lib, spec, id, now)?;
    let t = &cfg.society_types[&s.investigation_spec.society_type];
    post(
        b,
        id,
        "investigation_context",
        "system",
        json!({"society_type": t.name, "blackboard_schema": t.blackboard_schema,
               "capabilities": t.capabilities, "agents": t.agents, "created_at": now,
               "status": "active"}),
        subject,
        now,
    )?;
    persist(b, &record_of(&s, "agent_society_coordinator"), subject, now)?;
    Ok(s)
}

/// The society as it was formed, from its persisted record.
pub fn society<S: Store>(
    b: &mut Board<S>,
    id: &str,
    subject: &str,
    now: i64,
) -> Result<Society, String> {
    let doc = get(b, &format!("society:{id}"), subject, now)?.ok_or("Society not found")?;
    serde_json::from_value(doc.value["society"].clone()).map_err(|_| "Society not found".into())
}

#[derive(Debug, Clone, Default, Deserialize)]
pub struct MessageOpts {
    pub sender_type: Option<String>,
    pub message_type: Option<String>,
    pub metadata: Option<Value>,
    pub timestamp: Option<i64>,
    pub reply_to: Option<String>,
}

/// `persist_irc_message/4`: a message on a persisted channel, threaded into the conversation
/// of the message it replies to (else opening a thread), the channel's count and activity
/// updated. A channel that was never persisted is refused.
pub fn record_message<S: Store>(
    b: &mut Board<S>,
    channel: &str,
    sender: &str,
    content: &str,
    o: &MessageOpts,
    subject: &str,
    now: i64,
) -> Result<Value, String> {
    let ch_id = format!("society_channel:{channel}");
    let ch = get(b, &ch_id, subject, now)?
        .ok_or_else(|| format!("irc_message: channel_name {channel} does not exist"))?;
    let sid = ch.bb_id.clone();
    let message_id = format!("msg_{}", b.wal.last_seq() + 1);
    let thread = match &o.reply_to {
        Some(r) => get(b, &format!("irc_message:{r}"), subject, now)?
            .and_then(|d| text(&d.value["conversation_context"], "thread_id")),
        None => None,
    }
    .unwrap_or_else(|| format!("thread_{message_id}"));
    let ts = o.timestamp.unwrap_or(now);
    let value = json!({
        "message_id": message_id, "channel_name": channel, "sender_id": sender,
        "sender_type": o.sender_type.as_deref().unwrap_or("human"), "content": content,
        "message_type": o.message_type.as_deref().unwrap_or("chat"),
        "metadata": o.metadata.clone().unwrap_or_else(|| json!({})),
        "semantic_indexed": false,
        "conversation_context": {"thread_id": thread, "topic": "general_conversation",
                                 "participants": [], "context_summary": "Ongoing conversation"},
        "reply_to_message_id": o.reply_to, "timestamp": ts, "society_id": sid,
    });
    put(
        b,
        json!({"id": format!("irc_message:{message_id}"), "bb_id": sid, "ns": MESSAGES_NS,
               "kind": "irc_message",
               "indexes": {"channel_name": channel, "sender_id": sender, "thread_id": thread},
               "value": value}),
        subject,
        now,
    )?;
    let count = ch.value["message_count"].as_u64().unwrap_or(0) + 1;
    b.update(
        &ch_id,
        &json!({"value": {"message_count": count, "last_activity": ts}}),
        None,
        subject,
        Some(now),
    )
    .map_err(bb_err)?;
    Ok(value)
}

fn messages<S: Store>(
    b: &mut Board<S>,
    society: Option<&str>,
    subject: &str,
    now: i64,
) -> Vec<Value> {
    let mut f = vec![Filter::Ns(MESSAGES_NS.into())];
    if let Some(s) = society {
        f.push(Filter::BbId(s.into()));
    }
    all(b, &f, subject, now)
        .into_iter()
        .map(|d| d.value)
        .collect()
}

fn msg_number(v: &Value) -> u64 {
    v["message_id"]
        .as_str()
        .and_then(|m| m.strip_prefix("msg_"))
        .and_then(|n| n.parse().ok())
        .unwrap_or(0)
}

/// `get_conversation_history/2`: the society's latest `limit` messages (newest first, of one
/// channel, or those an agent sent or that mention it in `metadata.mentioned_agents`), by
/// thread.
pub fn history<S: Store>(
    b: &mut Board<S>,
    society_id: &str,
    limit: usize,
    channel: Option<&str>,
    agent: Option<&str>,
    subject: &str,
    now: i64,
) -> BTreeMap<String, Vec<Value>> {
    let mut ms: Vec<Value> = messages(b, Some(society_id), subject, now)
        .into_iter()
        .filter(|m| channel.is_none_or(|c| m["channel_name"] == c))
        .filter(|m| {
            agent.is_none_or(|a| {
                m["sender_id"] == a
                    || m["metadata"]["mentioned_agents"]
                        .as_array()
                        .is_some_and(|l| l.iter().any(|x| x == a))
            })
        })
        .collect();
    ms.sort_by(|x, y| {
        (y["timestamp"].as_i64(), msg_number(y)).cmp(&(x["timestamp"].as_i64(), msg_number(x)))
    });
    ms.truncate(limit);
    let mut threads: BTreeMap<String, Vec<Value>> = BTreeMap::new();
    for m in ms {
        let t = text(&m["conversation_context"], "thread_id").unwrap_or_default();
        threads.entry(t).or_default().push(m);
    }
    threads
}

/// `semantic_search_conversations/2`: messages ranked by the cosine similarity of their
/// text's embedding to `query`, at or above `threshold`, most similar first, at most `limit`.
#[allow(clippy::too_many_arguments)]
pub fn search_conversations<S: Store>(
    b: &mut Board<S>,
    cfg: &Config,
    query: &[f64],
    society: Option<&str>,
    channel: Option<&str>,
    threshold: f64,
    limit: usize,
    subject: &str,
    now: i64,
) -> Vec<Value> {
    let mut found: Vec<(f64, u64, Value)> = messages(b, society, subject, now)
        .into_iter()
        .filter(|m| channel.is_none_or(|c| m["channel_name"] == c))
        .map(|m| {
            let s = cosine(query, &cfg.embedding(m["content"].as_str().unwrap_or("")));
            (s, msg_number(&m), m)
        })
        .filter(|(s, _, _)| *s >= threshold)
        .collect();
    found.sort_by(|a, b| b.0.total_cmp(&a.0).then(a.1.cmp(&b.1)));
    found
        .into_iter()
        .take(limit)
        .map(|(s, _, m)| json!({"message": m, "similarity": s}))
        .collect()
}

fn deep_merge(cur: &mut Value, upd: &Value) {
    match (cur, upd) {
        (Value::Object(c), Value::Object(u)) => {
            for (k, v) in u {
                match c.get_mut(k) {
                    Some(old) if old.is_object() && v.is_object() => deep_merge(old, v),
                    _ => {
                        c.insert(k.clone(), v.clone());
                    }
                }
            }
        }
        (c, u) => *c = u.clone(),
    }
}

/// `update_agent_memory/2`: the update deep-merged into the agent's memory (nested maps
/// merge, any other value replaces the stored one).
pub fn update_agent_memory<S: Store>(
    b: &mut Board<S>,
    agent_id: &str,
    update: &Value,
    subject: &str,
    now: i64,
) -> Result<Value, String> {
    let id = format!("society_agent:{agent_id}");
    let doc = get(b, &id, subject, now)?.ok_or_else(|| format!("Agent not found: {agent_id}"))?;
    let mut memory = match &doc.value["memory_context"] {
        Value::Object(m) => Value::Object(m.clone()),
        _ => json!({}),
    };
    deep_merge(&mut memory, update);
    let w = b
        .update(
            &id,
            &json!({"value": {"memory_context": memory, "last_active_at": now}}),
            None,
            subject,
            Some(now),
        )
        .map_err(bb_err)?;
    Ok(w.doc.value)
}

/// The society's persisted agents, by agent id.
pub fn agents<S: Store>(b: &mut Board<S>, society_id: &str, subject: &str, now: i64) -> Vec<Value> {
    let mut a: Vec<Value> = all(
        b,
        &[
            Filter::Ns(AGENTS_NS.into()),
            Filter::BbId(society_id.into()),
        ],
        subject,
        now,
    )
    .into_iter()
    .map(|d| d.value)
    .collect();
    a.sort_by(|x, y| x["agent_id"].as_str().cmp(&y["agent_id"].as_str()));
    a
}

/// `get_relevant_agents_for_message/2`: the society's agents whose relevance to the message
/// is above the threshold (every agent scored the same, as in the Elixir module).
pub fn relevant_agents<S: Store>(
    b: &mut Board<S>,
    cfg: &Config,
    society_id: &str,
    subject: &str,
    now: i64,
) -> Vec<Value> {
    if cfg.history.agent_relevance > cfg.history.relevance_threshold {
        agents(b, society_id, subject, now)
    } else {
        vec![]
    }
}

/// `restore_blackboard_context/1`: the society's board posts, oldest first, at most the
/// restore limit (the persistence records are not posts).
pub fn board_context<S: Store>(
    b: &mut Board<S>,
    cfg: &Config,
    society_id: &str,
    subject: &str,
    now: i64,
) -> Vec<Doc> {
    let mut d: Vec<Doc> = all(b, &[Filter::BbId(society_id.into())], subject, now)
        .into_iter()
        .filter(|d| !RECORD_NS.contains(&d.ns.as_str()))
        .collect();
    d.sort_by_key(|d| (d.inserted_at, d.seq));
    d.truncate(cfg.history.blackboard_restore_limit);
    d
}

/// `restore_society/1`: the society with its agents, channels, investigations, board and
/// conversation; a restoration notice is posted on its board.
pub fn restore<S: Store>(
    b: &mut Board<S>,
    cfg: &Config,
    society_id: &str,
    subject: &str,
    now: i64,
) -> Result<Value, String> {
    let s = get(b, &format!("society:{society_id}"), subject, now)?
        .ok_or_else(|| format!("Society not found: {society_id}"))?
        .value;
    let of = |b: &mut Board<S>, ns: &str| -> Vec<Value> {
        let mut v: Vec<Value> = all(
            b,
            &[Filter::Ns(ns.into()), Filter::BbId(society_id.into())],
            subject,
            now,
        )
        .into_iter()
        .map(|d| d.value)
        .collect();
        v.sort_by_key(|x| x.to_string());
        v
    };
    let channels = of(b, CHANNELS_NS);
    let investigations = of(b, INVESTIGATIONS_NS);
    let agents = agents(b, society_id, subject, now);
    let context: Vec<Value> = board_context(b, cfg, society_id, subject, now)
        .into_iter()
        .map(
            |d| json!({"id": d.id, "kind": d.kind, "value": d.value, "inserted_at": d.inserted_at}),
        )
        .collect();
    let conversation = history(b, society_id, 1000, None, None, subject, now);
    post(
        b,
        society_id,
        "system",
        "system",
        json!({"type": "system", "message": "Society infrastructure reactivated", "timestamp": now}),
        subject,
        now,
    )?;
    let mut out = Map::new();
    for k in [
        "society_id",
        "name",
        "society_type",
        "investigation_spec",
        "coordination_state",
        "semantic_context",
        "status",
    ] {
        out.insert(k.into(), s.get(k).cloned().unwrap_or(Value::Null));
    }
    out.insert("agents".into(), json!(agents));
    out.insert("irc_channels".into(), json!(channels));
    out.insert("investigations".into(), json!(investigations));
    out.insert("blackboard_context".into(), json!(context));
    out.insert("conversation_history".into(), json!(conversation));
    out.insert("created_at".into(), s["inserted_at"].clone());
    out.insert("updated_at".into(), s["updated_at"].clone());
    Ok(Value::Object(out))
}

/// A system message on one of the society's channels.
fn announce<S: Store>(
    b: &mut Board<S>,
    s: &Society,
    purpose: &str,
    content: &str,
    subject: &str,
    now: i64,
) -> Result<Value, String> {
    record_message(
        b,
        &channel_name(&s.society_id, purpose),
        "system",
        content,
        &MessageOpts {
            sender_type: Some("system".into()),
            message_type: Some("system".into()),
            metadata: Some(json!({})),
            ..Default::default()
        },
        subject,
        now,
    )
}

fn score(r: &Value) -> f64 {
    r.get("semantic_score")
        .or_else(|| r.get("_semanticScore"))
        .and_then(Value::as_f64)
        .unwrap_or(0.0)
}

fn entity(r: &Value) -> &Value {
    r.get("entity").unwrap_or(r)
}

/// `execute_investigation/2` over the host's OSINT search answer (`{results: [...]}`, or the
/// error): the results and their semantic matches posted, the progress posted and announced,
/// the report posted and announced. A failed search is the report's `search_error`; a message
/// that cannot be recorded fails the investigation.
#[allow(clippy::too_many_arguments)]
pub fn investigate<S: Store>(
    b: &mut Board<S>,
    s: &Society,
    plan: &Value,
    search: Result<Value, String>,
    duration_ms: i64,
    subject: &str,
    now: i64,
) -> Result<Value, String> {
    let sid = &s.society_id;
    let threshold = s.semantic_context["semantic_threshold"]
        .as_f64()
        .unwrap_or(0.75);
    let results: Vec<Value> = match &search {
        Ok(r) => r["results"].as_array().cloned().unwrap_or_default(),
        Err(_) => vec![],
    };
    let mut matches = 0;
    if let Ok(r) = &search {
        post(
            b,
            sid,
            "intelligence_results",
            "osint_coordinator",
            json!({"results": r, "metadata": {"providers": s.investigation_spec.providers,
                                              "search_type": "enhanced"}}),
            subject,
            now,
        )?;
        let m: Vec<Value> = results
            .iter()
            .filter(|r| score(r) >= threshold)
            .map(|r| entity(r).clone())
            .collect();
        matches = m.len();
        post(
            b,
            sid,
            "correlation_analysis",
            "semantic_analyzer",
            json!({"match_count": m.len(), "similarity_threshold": threshold, "matches": m}),
            subject,
            now,
        )?;
    }
    let found = results.len();
    post(
        b,
        sid,
        "investigation_update",
        "communication_system",
        json!({"society_id": sid, "investigation_status": "in_progress", "plan": plan,
               "results_found": found, "timestamp": now}),
        subject,
        now,
    )?;
    announce(
        b,
        s,
        "coordination",
        &format!("Investigation update: intelligence gathering returned {found} results"),
        subject,
        now,
    )?;
    let findings: Vec<Value> = results
        .iter()
        .take(10)
        .map(|r| {
            let e = entity(r);
            e.get("name")
                .filter(|v| !v.is_null())
                .or_else(|| e.get("id"))
                .cloned()
                .unwrap_or(Value::Null)
        })
        .collect();
    let report = json!({
        "society_id": sid, "investigation_query": s.investigation_spec.query,
        "report_generated_at": now,
        "intelligence_summary": {"providers_queried": s.investigation_spec.providers.len(),
            "results_found": found, "semantic_matches": matches,
            "search_error": search.as_ref().err()},
        "key_findings": findings,
        "performance_metrics": {"investigation_duration_ms": duration_ms.max(0)},
    });
    post(
        b,
        sid,
        "final_report",
        "reporting_system",
        report.clone(),
        subject,
        now,
    )?;
    announce(
        b,
        s,
        "reporting",
        "Investigation completed. Final report generated.",
        subject,
        now,
    )?;
    Ok(report)
}

/// `coordinate_real_time_communication/3`: the message from the society's coordinator on the
/// channels of `purposes` (all of which must be the society's), recorded on each.
#[allow(clippy::too_many_arguments)]
pub fn communicate<S: Store>(
    b: &mut Board<S>,
    s: &Society,
    message: &str,
    purposes: &[String],
    message_type: &str,
    priority: &str,
    subject: &str,
    now: i64,
) -> Result<Vec<Value>, String> {
    let names: Vec<String> = purposes
        .iter()
        .map(|p| channel_name(&s.society_id, p))
        .collect();
    let unknown: Vec<&String> = purposes
        .iter()
        .zip(&names)
        .filter(|(_, n)| !s.irc_channels.iter().any(|c| &c.channel_name == *n))
        .map(|(p, _)| p)
        .collect();
    if !unknown.is_empty() {
        return Err(format!(
            "Society {} has no {unknown:?} channels",
            s.society_id
        ));
    }
    let o = MessageOpts {
        sender_type: Some("agent".into()),
        message_type: Some(message_type.into()),
        metadata: Some(json!({"priority": priority})),
        ..Default::default()
    };
    let sender = format!("{}_coordinator", s.society_id);
    names
        .iter()
        .map(|n| record_message(b, n, &sender, message, &o, subject, now))
        .collect()
}

/// The sources a cross-system search names, checked against the searchable ones.
pub fn sources(cfg: &Config, requested: Option<&[String]>) -> Result<Vec<String>, String> {
    let r = requested.map_or_else(|| cfg.search.sources.clone(), |r| r.to_vec());
    let bad: Vec<&String> = r
        .iter()
        .filter(|s| !cfg.search.sources.contains(s))
        .collect();
    if bad.is_empty() {
        Ok(r)
    } else {
        Err(format!(
            "Cannot search {bad:?}; searchable: {:?}",
            cfg.search.sources
        ))
    }
}

/// `semantic_search_across_systems/2`'s conversation part: the societies' recorded messages
/// (every conversation without societies) most similar to `query`.
#[allow(clippy::too_many_arguments)]
pub fn search_recorded<S: Store>(
    b: &mut Board<S>,
    cfg: &Config,
    query: &str,
    societies: &[String],
    threshold: f64,
    limit: usize,
    subject: &str,
    now: i64,
) -> Vec<Value> {
    let e = cfg.embedding(query);
    let scopes: Vec<Option<&str>> = if societies.is_empty() {
        vec![None]
    } else {
        societies.iter().map(|s| Some(s.as_str())).collect()
    };
    let mut all: Vec<Value> = scopes
        .into_iter()
        .flat_map(|sc| search_conversations(b, cfg, &e, sc, None, threshold, limit, subject, now))
        .collect();
    all.sort_by(|x, y| {
        y["similarity"]
            .as_f64()
            .unwrap_or(0.0)
            .total_cmp(&x["similarity"].as_f64().unwrap_or(0.0))
    });
    all.truncate(limit);
    all
}

/// The providers of the given societies (for the OSINT part of a cross-system search), in
/// order, once each; unknown societies give none.
pub fn providers_of<S: Store>(
    b: &mut Board<S>,
    societies: &[String],
    subject: &str,
    now: i64,
) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    for s in societies {
        if let Ok(soc) = society(b, s, subject, now) {
            for p in soc.investigation_spec.providers {
                if !out.contains(&p) {
                    out.push(p);
                }
            }
        }
    }
    out
}
