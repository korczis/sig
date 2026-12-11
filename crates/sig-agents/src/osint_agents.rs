//! OSINT agents: agents created by role with their library prompt, investigations that assign
//! roles to idle agents (or create them), a shared knowledge base per investigation, and
//! agent-enhanced search, in which each agent's search answer is analysed from its role's
//! perspective and the answers are aggregated. Everything lives on the Blackboard:
//!
//! | record | id | ns |
//! | --- | --- | --- |
//! | agent (with its registration) | `osint_agent:<id>` | `osint_agents` |
//! | investigation | `investigation:<id>` | `osint_investigations` |
//! | its knowledge base | `investigation_kb:<id>` | `osint_investigations` |
//! | a search's results | `search_results:<md5>` | `osint_searches` |
//!
//! The searches themselves are the host's (each agent's runs through the ported coordinator);
//! [`enhanced_search`] takes their answers. The capability registry is built from the
//! provider categories the caller gives (the registry's).
//!
//! Deliberate divergences: a structured query's search key is the MD5 of its canonical JSON
//! (the Elixir module hashed the Erlang term; a string query's key is unchanged); ids are the
//! caller's; the role analyses are the Elixir module's fixed placeholder values.
//!
//! port: Sig.OSINT.AgentIntegration

use crate::prompts::Library;
use md5::{Digest, Md5};
use serde_json::{json, Value};
use sig_blackboard::board::Board;
use sig_blackboard::doc::{Doc, Filter};
use sig_blackboard::store::Store;

pub const AGENTS_NS: &str = "osint_agents";
pub const INVESTIGATIONS_NS: &str = "osint_investigations";
pub const SEARCHES_NS: &str = "osint_searches";

pub const CAPABILITIES: &[&str] = &[
    "multi_source_intelligence",
    "cross_reference_analysis",
    "pattern_recognition",
    "threat_assessment",
    "compliance_monitoring",
    "entity_relationship_mapping",
    "temporal_analysis",
    "geospatial_analysis",
];

/// The platform's OSINT capabilities as registered with the society, the provider categories
/// given.
pub fn platform_capabilities(provider_categories: &[String]) -> Value {
    let mut cats: Vec<&String> = vec![];
    for c in provider_categories {
        if !cats.contains(&c) {
            cats.push(c);
        }
    }
    json!({
        "intelligence_gathering": CAPABILITIES,
        "provider_integration": cats,
        "semantic_analysis": ["entity_extraction", "relationship_mapping", "sentiment_analysis"],
        "threat_analysis": ["risk_scoring", "anomaly_detection", "pattern_matching"],
        "compliance_monitoring": ["regulatory_checking", "sanctions_screening", "audit_support"],
    })
}

/// The roles an investigation of `type` needs.
pub fn required_roles(investigation_type: Option<&str>) -> Vec<&'static str> {
    match investigation_type {
        Some("comprehensive_investigation") => vec![
            "intelligence_gatherer",
            "semantic_analyzer",
            "pattern_recognizer",
            "threat_analyst",
        ],
        Some("entity_investigation") => vec!["intelligence_gatherer", "semantic_analyzer"],
        Some("threat_analysis") => {
            vec![
                "intelligence_gatherer",
                "threat_analyst",
                "pattern_recognizer",
            ]
        }
        _ => vec!["intelligence_gatherer"],
    }
}

pub fn default_capabilities(role: &str) -> Vec<&'static str> {
    match role {
        "intelligence_gatherer" => vec![
            "multi_source_intelligence",
            "cross_reference_analysis",
            "entity_relationship_mapping",
        ],
        "semantic_analyzer" => vec![
            "pattern_recognition",
            "semantic_analysis",
            "temporal_analysis",
        ],
        "pattern_recognizer" => vec![
            "pattern_recognition",
            "anomaly_detection",
            "geospatial_analysis",
        ],
        "threat_analyst" => vec!["threat_assessment", "risk_scoring", "compliance_monitoring"],
        _ => vec![],
    }
}

fn metrics() -> Value {
    json!({"searches_conducted": 0, "entities_analyzed": 0, "relationships_discovered": 0,
           "accuracy_score": 1.0, "response_time_avg": 0, "collaboration_score": 1.0})
}

fn bb_err(e: sig_blackboard::Error) -> String {
    serde_json::to_string(&json!({"error": e.error, "ctx": e.ctx})).unwrap_or_default()
}

fn put<S: Store>(
    b: &mut Board<S>,
    id: &str,
    ns: &str,
    kind: &str,
    value: Value,
    subject: &str,
    now: i64,
) -> Result<Doc, String> {
    b.put(
        &json!({"id": id, "ns": ns, "kind": kind, "value": value}),
        subject,
        Some(now),
    )
    .map(|w| w.doc)
    .map_err(bb_err)
}

fn read<S: Store>(b: &mut Board<S>, id: &str, subject: &str, now: i64) -> Option<Value> {
    b.get(id, subject, Some(now))
        .ok()
        .flatten()
        .map(|d| d.value)
}

/// The agent `id`, as stored.
pub fn agent<S: Store>(b: &mut Board<S>, id: &str, subject: &str, now: i64) -> Option<Value> {
    read(b, &format!("osint_agent:{id}"), subject, now)
}

/// Every agent, oldest first.
pub fn agents<S: Store>(b: &mut Board<S>, subject: &str, now: i64) -> Vec<Value> {
    let mut d = b.find(
        &[Filter::Ns(AGENTS_NS.into())],
        Some(100_000),
        subject,
        Some(now),
    );
    d.sort_by_key(|d| (d.inserted_at, d.seq));
    d.into_iter().map(|d| d.value).collect()
}

/// `create_osint_agent/3`: an idle agent of `role`, registered with its library prompt.
#[allow(clippy::too_many_arguments)]
pub fn create_agent<S: Store>(
    b: &mut Board<S>,
    lib: &Library,
    id: &str,
    role: &str,
    capabilities: &[String],
    investigation_type: &str,
    subject: &str,
    now: i64,
) -> Result<Value, String> {
    let prompt = lib.osint_agent_prompt(
        role,
        &json!({"role": role, "capabilities": capabilities, "investigation_type": investigation_type}),
        now,
    );
    let value = json!({
        "agent_id": id, "role": role, "capabilities": capabilities,
        "current_investigation": null, "active_providers": [],
        "performance_metrics": metrics(), "last_activity": now, "knowledge_graph": {},
        "coordination_state": "idle",
        "registration": {"type": "osint_specialist", "role": role, "capabilities": capabilities,
                         "prompt": prompt, "integration_module": "Sig.OSINT.AgentIntegration"},
    });
    put(
        b,
        &format!("osint_agent:{id}"),
        AGENTS_NS,
        "osint_agent",
        value.clone(),
        subject,
        now,
    )?;
    Ok(value)
}

fn patch_agent<S: Store>(
    b: &mut Board<S>,
    id: &str,
    patch: Value,
    subject: &str,
    now: i64,
) -> Result<(), String> {
    b.update(
        &format!("osint_agent:{id}"),
        &json!({"value": patch}),
        None,
        subject,
        Some(now),
    )
    .map(|_| ())
    .map_err(bb_err)
}

/// `start_investigation/2`: each required role assigned an idle agent of that role, else a
/// new agent (`new_agent_id(role)` names it); the investigation and its empty knowledge base
/// posted. Returns the coordination.
pub fn start_investigation<S: Store>(
    b: &mut Board<S>,
    lib: &Library,
    id: &str,
    spec: &Value,
    mut new_agent_id: impl FnMut(&str) -> String,
    subject: &str,
    now: i64,
) -> Result<Value, String> {
    let roles = required_roles(spec.get("type").and_then(Value::as_str));
    let mut assignments = vec![];
    for role in roles {
        let idle = agents(b, subject, now).into_iter().find(|a| {
            a["role"] == role
                && a["coordination_state"] == "idle"
                && !assignments
                    .iter()
                    .any(|x: &Value| x["agent_id"] == a["agent_id"])
        });
        let (agent_id, status) = match idle {
            Some(a) => (a["agent_id"].as_str().unwrap_or("").to_string(), "assigned"),
            None => {
                let aid = new_agent_id(role);
                let caps: Vec<String> = default_capabilities(role)
                    .iter()
                    .map(|s| s.to_string())
                    .collect();
                create_agent(b, lib, &aid, role, &caps, "general", subject, now)?;
                (aid, "created")
            }
        };
        assignments.push(json!({"agent_id": agent_id, "role": role, "status": status}));
    }
    for a in &assignments {
        patch_agent(
            b,
            a["agent_id"].as_str().unwrap_or(""),
            json!({"current_investigation": id, "coordination_state": "investigating",
                   "last_activity": now}),
            subject,
            now,
        )?;
    }
    let context = json!({"id": id, "spec": spec, "start_time": now, "status": "active",
        "assigned_agents": [], "findings": [], "intelligence_graph": {},
        "coordination_metadata": {}});
    let coordination = json!({
        "investigation_id": id, "agents": assignments,
        "coordination_channel": format!("osint_coordination:{id}"),
        "shared_knowledge_base": format!("investigation_kb:{id}"),
        "status": "coordinating", "started_at": now,
    });
    put(
        b,
        &format!("investigation:{id}"),
        INVESTIGATIONS_NS,
        "investigation",
        json!({"investigation": context, "agents": coordination["agents"],
               "coordination_channel": coordination["coordination_channel"],
               "coordination": coordination}),
        subject,
        now,
    )?;
    put(
        b,
        &format!("investigation_kb:{id}"),
        INVESTIGATIONS_NS,
        "knowledge_base",
        json!({"entities": {}, "relationships": {}, "intelligence": {}, "analysis_results": {},
               "coordination_log": []}),
        subject,
        now,
    )?;
    Ok(coordination)
}

/// `get_investigation_status/1`: the investigation, its agents' state (unknown for an agent
/// no longer there), its coordination channel, its findings.
pub fn investigation_status<S: Store>(
    b: &mut Board<S>,
    id: &str,
    subject: &str,
    now: i64,
) -> Result<Value, String> {
    let inv = read(b, &format!("investigation:{id}"), subject, now).ok_or("not_found")?;
    let agents: Vec<Value> = inv["agents"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|a| {
            let aid = a["agent_id"].as_str().unwrap_or("");
            match agent(b, aid, subject, now) {
                Some(g) => json!({"agent_id": aid, "role": a["role"],
                    "state": g["coordination_state"], "last_activity": g["last_activity"],
                    "performance": g["performance_metrics"]}),
                None => json!({"agent_id": aid, "role": a["role"], "state": "unknown",
                    "last_activity": null, "performance": {}}),
            }
        })
        .collect();
    let context = &inv["investigation"];
    Ok(json!({
        "investigation": context, "agents": agents,
        "coordination": inv.get("coordination_channel").filter(|c| c.is_string())
            .cloned().unwrap_or(json!("unknown")),
        "findings": context["findings"].as_array().map_or(0, Vec::len),
        "active_since": context["start_time"],
    }))
}

/// The analysis of a search answer from a role's perspective (the Elixir placeholders).
pub fn analysis(role: &str) -> Value {
    match role {
        "intelligence_gatherer" => json!({"information_quality": 0.8, "source_reliability": 0.7,
                                          "completeness": 0.6}),
        "semantic_analyzer" => json!({"semantic_patterns": [], "entity_relationships": {},
                                      "temporal_patterns": {}}),
        "pattern_recognizer" => json!({"anomalies": [], "patterns": [], "correlations": []}),
        "threat_analyst" => json!({"risk_indicators": [], "threat_level": "low",
                                   "mitigation_suggestions": []}),
        _ => json!({"information_quality": 0.8, "completeness": 0.6}),
    }
}

/// The blackboard key part of a search: the upper-case MD5 of a string query, or of a
/// structured query's canonical JSON.
pub fn search_key(query: &Value) -> String {
    let bytes = match query {
        Value::String(s) => s.clone().into_bytes(),
        other => sig_blackboard::project::canonical(other).into_bytes(),
    };
    Md5::digest(&bytes)
        .iter()
        .map(|b| format!("{b:02X}"))
        .collect()
}

/// `agent_enhanced_search/3` over the agents' search answers (`answers[i]` is agent
/// `agent_ids[i]`'s; agents the board does not know are left out): each success analysed
/// from its agent's role, the successes aggregated and enhanced, the agents' metrics updated
/// (a search counted, or accuracy lowered by 0.1 down to 0.1 when none succeeded), the results
/// posted (best effort: a failed post is reported in `post_error`). No success is
/// `no_successful_searches`.
pub fn enhanced_search<S: Store>(
    b: &mut Board<S>,
    query: &Value,
    agent_ids: &[String],
    answers: &[Result<Value, String>],
    subject: &str,
    now: i64,
) -> Result<Value, String> {
    let mut results = vec![];
    for (aid, ans) in agent_ids.iter().zip(answers) {
        let Some(a) = agent(b, aid, subject, now) else {
            continue;
        };
        if let Ok(r) = ans {
            let role = a["role"].as_str().unwrap_or("");
            results.push(json!({"agent_id": aid, "role": role, "results": r,
                                "analysis": analysis(role), "timestamp": now}));
        }
    }
    let ok = !results.is_empty();
    for aid in agent_ids {
        if let Some(a) = agent(b, aid, subject, now) {
            let mut m = a["performance_metrics"].clone();
            if ok {
                m["searches_conducted"] = json!(m["searches_conducted"].as_u64().unwrap_or(0) + 1);
            } else {
                let acc = m["accuracy_score"].as_f64().unwrap_or(1.0);
                m["accuracy_score"] = json!((((acc - 0.1) * 1e9).round() / 1e9).max(0.1));
            }
            patch_agent(b, aid, json!({"performance_metrics": m}), subject, now)?;
        }
    }
    if !ok {
        return Err("no_successful_searches".into());
    }
    let mut out = json!({
        "query": query, "agent_results": results, "combined_entities": [],
        "cross_references": [], "confidence_matrix": {}, "timestamp": now,
        "semantic_metadata": {"cross_agent_consensus": 0.5, "semantic_clustering": [],
                              "knowledge_gaps": [], "follow_up_queries": []},
        "enhancement_agents": agent_ids, "processing_time": now,
    });
    let key = format!("search_results:{}", search_key(query));
    let posted = put(
        b,
        &key,
        SEARCHES_NS,
        "search_results",
        json!({"query": query, "results": out, "agents": agent_ids, "timestamp": now,
               "enhancement_metadata": {"semantic_analysis": out["semantic_metadata"],
                   "cross_references": out["cross_references"],
                   "confidence_scores": out["confidence_matrix"]}}),
        subject,
        now,
    );
    out["search_key"] = json!(key);
    if let Err(e) = posted {
        out["post_error"] = json!(e);
    }
    Ok(out)
}
