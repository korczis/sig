//! Parity of the prompt library with `Sig.Agents.PromptLibrary`: the expected answers in
//! `fixtures/prompt_library.golden.json` were recorded by running the Elixir module itself on
//! the same inputs (times, analysis ids and context hashes left out: the clock differs, and the
//! hash is a declared divergence, SHA-256 of canonical JSON rather than of the Erlang term).

use serde_json::{json, Value};
use sig_agents::prompts::{context_hash, Library};

const GOLDEN: &str = include_str!("fixtures/prompt_library.golden.json");

/// Drop what the clock or the hash decides; numbers compared as f64.
fn norm(v: &Value) -> Value {
    match v {
        Value::Object(m) => Value::Object(
            m.iter()
                .filter(|(k, _)| {
                    !matches!(k.as_str(), "generated_at" | "analysis_id" | "context_hash")
                })
                .map(|(k, x)| (k.clone(), norm(x)))
                .collect(),
        ),
        Value::Array(a) => Value::Array(a.iter().map(norm).collect()),
        Value::Number(n) => json!(n.as_f64().unwrap()),
        other => other.clone(),
    }
}

fn ctx() -> Value {
    json!({"investigation_query": "Acme s.r.o.", "priority": "high", "providers": ["ares", "isir"],
           "active_agents": [{"id": "a1"}, "a2"], "current_tasks": [{"description": "collect"}, "write"],
           "current_phase": "analysis"})
}

#[test]
fn every_answer_matches_the_elixir_module() {
    let golden: Value = serde_json::from_str(GOLDEN).unwrap();
    let l = Library::builtin();
    let good =
        "Analyze, identify, evaluate and assess the data; deliver the output as a result table. "
            .repeat(3);
    let vague = "It might maybe possibly be unclear, could be anything. ".repeat(4);
    let mut contextual = ctx();
    contextual["scenario_type"] = json!("compliance_monitoring");
    contextual["coordination_pattern"] = json!("sequential");
    let cases = [
        ("agent_known", l.agent_prompts("coordinator", &ctx(), 1)),
        ("agent_default", l.agent_prompts("auditor", &json!({}), 1)),
        (
            "osint_known",
            l.osint_agent_prompt("intelligence_gatherer", &json!({"query": "Acme"}), 1),
        ),
        (
            "osint_default",
            l.osint_agent_prompt("watcher", &json!({"query": "Acme", "data": "rows"}), 1),
        ),
        (
            "search_known",
            l.search_prompt(
                "intelligence_gatherer",
                &json!({"query": "Acme", "capabilities": ["ares"]}),
                1,
            ),
        ),
        (
            "search_default",
            l.search_prompt("nobody", &json!({"query": "Acme"}), 1),
        ),
        (
            "analysis_known",
            l.analysis_prompt("semantic_analyzer", "analysis", &json!({"data": "rows"}), 1),
        ),
        (
            "analysis_default",
            l.analysis_prompt("semantic_analyzer", "nothing", &json!({"data": "rows"}), 1),
        ),
        ("scenario_known", l.scenario_prompts("threat_analysis", 1)),
        ("scenario_default", l.scenario_prompts("nope", 1)),
        ("coordination_known", l.coordination_prompts("parallel", 1)),
        ("coordination_default", l.coordination_prompts("nope", 1)),
        (
            "contextual",
            l.contextual_prompt("threat_hunter", &contextual, 1),
        ),
        (
            "contextual_defaults",
            l.contextual_prompt("auditor", &json!({}), 1),
        ),
        ("quality_short", l.validate_quality("maybe possibly")),
        ("quality_good", l.validate_quality(&good)),
        ("quality_vague", l.validate_quality(&vague)),
        ("analytics", l.analytics(1)),
    ];
    assert_eq!(cases.len(), golden.as_object().unwrap().len());
    for (name, got) in cases {
        assert_eq!(norm(&got), norm(&golden[name]), "{name}");
    }
}

#[test]
fn the_context_hash_is_stable_and_order_free() {
    let a = context_hash(&json!({"query": "Acme", "n": 1}));
    assert_eq!(a, context_hash(&json!({"n": 1, "query": "Acme"})));
    assert_eq!(a.len(), 16);
    assert!(a
        .chars()
        .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_lowercase()));
    assert_ne!(a, context_hash(&json!({"query": "Acme", "n": 2})));
}

#[test]
fn the_ops_answer_every_prompt_kind() {
    use sig_agents::ops::eval;
    let ok = |req: Value| eval(&req).unwrap();
    let c = ok(
        json!({"op": "agents.prompt", "kind": "contextual", "agent_type": "reporter", "now": 7}),
    );
    assert!(c["system_prompt"]
        .as_str()
        .unwrap()
        .contains("Coordination Approach:"));
    assert_eq!(c["metadata"]["generated_at"], 7);
    assert_eq!(
        ok(
            json!({"op": "agents.prompt", "kind": "analysis", "role": "r", "analysis_type": "x", "now": 3})
        )["metadata"]["analysis_id"],
        "analysis_r_x_3"
    );
    assert_eq!(
        ok(json!({"op": "agents.prompt", "kind": "coordination"}))["pattern_type"],
        "collaborative"
    );
    for kind in ["agent", "osint", "search", "scenario", "analytics"] {
        let req = json!({"op": "agents.prompt", "kind": kind, "agent_type": "coordinator",
                         "role": "threat_analyst", "scenario": "osint_investigation"});
        assert!(ok(req).is_object(), "{kind}");
    }
    assert!(eval(&json!({"op": "agents.prompt", "kind": "nope"}))
        .unwrap_err()
        .contains("unknown prompt kind"));
    assert!(eval(&json!({"op": "agents.prompt", "kind": "agent"}))
        .unwrap_err()
        .contains("agent_type needed"));
    assert!(eval(&json!({"op": "agents.prompt"}))
        .unwrap_err()
        .contains("kind needed"));
    assert_eq!(
        ok(json!({"op": "agents.prompt_quality", "content": "x"}))["is_valid"],
        false
    );
    assert!(eval(&json!({"op": "agents.prompt_quality"})).is_err());
}

#[test]
fn a_library_with_another_schema_is_refused() {
    assert!(Library::from_yaml("schema: other/v1")
        .unwrap_err()
        .contains("schema"));
}
