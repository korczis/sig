//! The agent prompt library: prompts per agent type and OSINT role, investigation scenarios,
//! coordination patterns, the contextual prompt an agent gets, and the prompt quality checks.
//! The library is data (`share/agents/prompt_library.yaml`, extracted from the Elixir module's
//! attributes); the caller gives the context and the time.
//!
//! Divergence: the context hash is the SHA-256 of the context's canonical JSON (the Elixir
//! module hashed the Erlang term), 16 upper-case hex digits as before.
//!
//! port: Sig.Agents.PromptLibrary

use serde::Deserialize;
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;

pub const LIBRARY: &str = include_str!("../../../share/agents/prompt_library.yaml");

type Prompts = BTreeMap<String, Value>;

#[derive(Debug, Clone, Deserialize)]
pub struct Quality {
    pub length: Value,
    pub clarity: Value,
    pub specificity: Value,
    pub actionability: Value,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Library {
    pub schema: String,
    pub version: String,
    pub osint_prompts: BTreeMap<String, Prompts>,
    pub agent_prompts: BTreeMap<String, Prompts>,
    pub scenario_prompts: BTreeMap<String, Prompts>,
    pub coordination_patterns: BTreeMap<String, Prompts>,
    pub defaults: BTreeMap<String, Value>,
    pub contextual_system_prompt: String,
    /// Variable: [context key, default].
    pub context_variables: BTreeMap<String, (String, String)>,
    pub quality: Quality,
}

fn text(v: Option<&Value>) -> &str {
    v.and_then(Value::as_str).unwrap_or("")
}

fn obj(v: Value) -> Map<String, Value> {
    match v {
        Value::Object(m) => m,
        _ => Map::new(),
    }
}

/// A context value as text: a string as is, anything else as its JSON.
fn show(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        other => other.to_string(),
    }
}

fn join_by(ctx: &Value, key: &str, field: &str, missing: &str) -> String {
    ctx.get(key)
        .and_then(Value::as_array)
        .map(|items| {
            items
                .iter()
                .map(|i| match i {
                    Value::Object(m) => m.get(field).map_or(missing.to_string(), show),
                    other => show(other),
                })
                .collect::<Vec<_>>()
                .join(", ")
        })
        .unwrap_or_default()
}

impl Library {
    pub fn from_yaml(yaml: &str) -> Result<Library, String> {
        let raw: Value = serde_yaml::from_str(yaml).map_err(|e| e.to_string())?;
        let schema = text(raw.get("schema"));
        if schema != "sig.agents.prompt_library/v1" {
            return Err(format!("unknown prompt library schema {schema:?}"));
        }
        serde_json::from_value(raw).map_err(|e| e.to_string())
    }

    pub fn builtin() -> Library {
        Library::from_yaml(LIBRARY).expect("share/agents/prompt_library.yaml is valid")
    }

    fn default(&self, k: &str) -> Value {
        self.defaults.get(k).cloned().unwrap_or(Value::Null)
    }

    /// `apply_context_variables/2`: the investigation variables, with their defaults.
    pub fn apply_context(&self, template: &str, ctx: &Value) -> String {
        let mut vars: BTreeMap<String, String> = self
            .context_variables
            .iter()
            .map(|(var, (key, default))| (var.clone(), ctx.get(key).map_or(default.clone(), show)))
            .collect();
        vars.insert("providers".into(), join_by(ctx, "providers", "", ""));
        vars.insert(
            "active_agents".into(),
            join_by(ctx, "active_agents", "id", "unknown"),
        );
        vars.insert(
            "current_tasks".into(),
            join_by(ctx, "current_tasks", "description", "task"),
        );
        vars.iter().fold(template.to_string(), |t, (k, v)| {
            t.replace(&format!("{{{k}}}"), v)
        })
    }

    /// `interpolate_prompt_variables/2`: every context key.
    pub fn interpolate(template: &str, ctx: &Value) -> String {
        ctx.as_object()
            .into_iter()
            .flatten()
            .fold(template.to_string(), |t, (k, v)| {
                t.replace(&format!("{{{k}}}"), &show(v))
            })
    }

    fn each_text(prompts: Map<String, Value>, f: impl Fn(&str) -> String) -> Map<String, Value> {
        prompts
            .into_iter()
            .map(|(k, v)| match v {
                Value::String(s) => (k, json!(f(&s))),
                other => (k, other),
            })
            .collect()
    }

    fn base(
        &self,
        table: &BTreeMap<String, Prompts>,
        key: &str,
        default: &str,
        var: &str,
        value: &str,
    ) -> Map<String, Value> {
        match table.get(key) {
            Some(p) => p.iter().map(|(k, v)| (k.clone(), v.clone())).collect(),
            None => Self::each_text(obj(self.default(default)), |s| {
                s.replace(&format!("{{{var}}}"), value)
            }),
        }
    }

    /// `get_agent_prompts/2`.
    pub fn agent_prompts(&self, agent_type: &str, ctx: &Value, now: i64) -> Value {
        let base = self.base(
            &self.agent_prompts,
            agent_type,
            "agent",
            "agent_type",
            agent_type,
        );
        let mut m = Self::each_text(base, |s| self.apply_context(s, ctx));
        m.insert("agent_type".into(), json!(agent_type));
        m.insert("version".into(), json!(self.version));
        m.insert("generated_at".into(), json!(now));
        m.insert("context".into(), ctx.clone());
        Value::Object(m)
    }

    /// `get_osint_agent_prompt/2`.
    pub fn osint_agent_prompt(&self, role: &str, ctx: &Value, now: i64) -> Value {
        let base = self.base(&self.osint_prompts, role, "osint", "role", role);
        let mut m = Self::each_text(base, |s| Self::interpolate(s, ctx));
        m.insert("agent_role".into(), json!(role));
        m.insert("prompt_type".into(), json!("osint"));
        m.insert("version".into(), json!(self.version));
        m.insert("generated_at".into(), json!(now));
        m.insert("context".into(), ctx.clone());
        Value::Object(m)
    }

    fn osint(&self, role: &str, key: &str, default: &str) -> String {
        self.osint_prompts
            .get(role)
            .and_then(|p| p.get(key))
            .and_then(Value::as_str)
            .map_or_else(
                || text(self.defaults.get(default)).to_string(),
                String::from,
            )
    }

    /// `get_search_prompt/2`.
    pub fn search_prompt(&self, role: &str, ctx: &Value, now: i64) -> Value {
        let p = Self::interpolate(&self.osint(role, "search_prompt", "search_prompt"), ctx);
        json!({"search_prompt": p, "role": role,
               "capabilities": ctx.get("capabilities").cloned().unwrap_or(json!([])),
               "context": ctx,
               "metadata": {"generated_at": now, "context_hash": context_hash(ctx)}})
    }

    /// `get_analysis_prompt/3`.
    pub fn analysis_prompt(&self, role: &str, analysis_type: &str, ctx: &Value, now: i64) -> Value {
        let key = format!("{analysis_type}_prompt");
        let p = Self::interpolate(&self.osint(role, &key, "analysis_prompt"), ctx);
        json!({"analysis_prompt": p, "role": role, "analysis_type": analysis_type,
               "data_context": ctx,
               "metadata": {"generated_at": now,
                            "analysis_id": format!("analysis_{role}_{analysis_type}_{now}")}})
    }

    fn versioned(&self, p: &Prompts, key: &str, value: &str, now: i64) -> Value {
        let mut m: Map<String, Value> = p.iter().map(|(k, v)| (k.clone(), v.clone())).collect();
        m.insert(key.into(), json!(value));
        m.insert("version".into(), json!(self.version));
        m.insert("generated_at".into(), json!(now));
        Value::Object(m)
    }

    /// `get_scenario_prompts/1`: an unknown scenario gets the default one.
    pub fn scenario_prompts(&self, scenario: &str, now: i64) -> Value {
        match self.scenario_prompts.get(scenario) {
            Some(p) => self.versioned(p, "scenario_type", scenario, now),
            None => self.default("scenario"),
        }
    }

    /// `get_coordination_prompts/1`: an unknown pattern gets the collaborative one.
    pub fn coordination_prompts(&self, pattern: &str, now: i64) -> Value {
        match self.coordination_patterns.get(pattern) {
            Some(p) => self.versioned(p, "pattern_type", pattern, now),
            None => {
                let d = self.default("coordination_pattern");
                json!(self.coordination_patterns.get(text(Some(&d))))
            }
        }
    }

    /// `generate_contextual_prompt/2`: the agent's system prompt in its scenario and
    /// coordination pattern, its investigation and coordination prompts.
    pub fn contextual_prompt(&self, agent_type: &str, ctx: &Value, now: i64) -> Value {
        let base = self.agent_prompts(agent_type, ctx, now);
        let scenario_type = ctx
            .get("scenario_type")
            .and_then(Value::as_str)
            .map_or_else(
                || text(self.defaults.get("scenario_type")).to_string(),
                String::from,
            );
        let pattern = ctx
            .get("coordination_pattern")
            .and_then(Value::as_str)
            .map_or_else(
                || text(self.defaults.get("coordination_pattern")).to_string(),
                String::from,
            );
        let scenario = self.scenario_prompts(&scenario_type, now);
        let coordination = self.coordination_prompts(&pattern, now);
        let system = self
            .contextual_system_prompt
            .replace("{system}", text(base.get("system_prompt")))
            .replace("{scenario}", text(scenario.get("scenario_description")))
            .replace("{coordination}", text(coordination.get("description")));
        json!({
            "system_prompt": system,
            "investigation_prompt": self.apply_context(text(base.get("investigation_prompt")), ctx),
            "coordination_prompt": self.apply_context(text(coordination.get("coordination_prompt")), ctx),
            "scenario_context": scenario,
            "metadata": {"agent_type": agent_type, "scenario_type": scenario_type,
                         "coordination_pattern": pattern, "context_hash": context_hash(ctx),
                         "generated_at": now},
        })
    }

    /// `get_prompt_analytics/1`: nothing is tracked yet, as in the Elixir module.
    pub fn analytics(&self, now: i64) -> Value {
        json!({"usage_statistics": {"total_prompts": 0, "by_type": {}},
               "performance_metrics": {"avg_response_time": 0, "success_rate": 0},
               "optimization_recommendations": [], "generated_at": now})
    }

    /// `validate_prompt_quality/1`: length, clarity, specificity, actionability.
    pub fn validate_quality(&self, content: &str) -> Value {
        let q = &self.quality;
        let lower = content.to_lowercase();
        let words = |v: &Value, k: &str| -> Vec<String> {
            serde_json::from_value(v[k].clone()).unwrap_or_default()
        };
        let num = |v: &Value, k: &str| v[k].as_f64().unwrap_or(0.0);
        let len = content.chars().count() as f64;
        let vague = words(&q.clarity, "vague")
            .iter()
            .filter(|w| lower.contains(w.as_str()))
            .count() as f64;
        let actions = words(&q.specificity, "actions")
            .iter()
            .filter(|w| lower.contains(w.as_str()))
            .count() as f64;
        let deliver = words(&q.actionability, "deliverables")
            .iter()
            .any(|w| lower.contains(w.as_str()));
        let checks = [
            (
                "length",
                len >= num(&q.length, "min") && len <= num(&q.length, "max"),
                ((len - 100.0) / 39.0).clamp(0.0, 100.0),
                &q.length,
            ),
            (
                "clarity",
                vague <= num(&q.clarity, "max_vague"),
                (100.0 - vague * 20.0).max(0.0),
                &q.clarity,
            ),
            (
                "specificity",
                actions >= num(&q.specificity, "min_actions"),
                (actions * 20.0).min(100.0),
                &q.specificity,
            ),
            (
                "actionability",
                deliver,
                if deliver { 100.0 } else { 0.0 },
                &q.actionability,
            ),
        ];
        let validations: Vec<Value> = checks
            .iter()
            .map(|(c, passed, score, spec)| {
                json!({"check": c, "passed": passed, "score": score,
                                                   "message": spec["message"]})
            })
            .collect();
        let overall = checks.iter().map(|c| c.2).sum::<f64>() / checks.len() as f64;
        json!({
            "is_valid": checks.iter().all(|c| c.1),
            "validations": validations,
            "overall_score": overall,
            "recommendations": checks.iter().filter(|c| !c.1).map(|c| c.3["message"].clone()).collect::<Vec<_>>(),
        })
    }
}

/// `calculate_context_hash/1`: 16 upper-case hex digits of the context's SHA-256.
pub fn context_hash(ctx: &Value) -> String {
    let canon = sig_blackboard::project::canonical(ctx);
    sig_blackboard::sha256_hex(canon.as_bytes())[..16].to_uppercase()
}
