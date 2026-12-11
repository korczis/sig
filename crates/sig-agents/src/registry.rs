//! The agent registry: agents by id, each composed of capabilities and traits, with the
//! status, current tasks and performance history the coordination engine reads. Agent
//! templates (`share/agents/agents.yaml`) compose an agent from named trait values.
//!
//! port: Sig.Agents.Registry

use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::BTreeMap;

pub const TEMPLATES: &str = include_str!("../../../share/agents/agents.yaml");

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "snake_case")]
pub enum Status {
    #[default]
    Available,
    Busy,
    Offline,
}

/// One past performance: the engine reads `success_rate` of the last five.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Performance {
    #[serde(default = "half")]
    pub success_rate: f64,
    #[serde(flatten)]
    pub rest: BTreeMap<String, Value>,
}

fn half() -> f64 {
    0.5
}

/// The personality the engine reads: trait scores (free-form names, the catalogue's and the
/// engine's own such as `leadership`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct Personality {
    #[serde(default)]
    pub traits: BTreeMap<String, f64>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Agent {
    pub id: String,
    /// `None` stands for capabilities that are not a list (the engine's 0.5 match).
    pub capabilities: Option<Vec<String>>,
    #[serde(default)]
    pub personality: Personality,
    #[serde(default)]
    pub status: Status,
    #[serde(default)]
    pub current_tasks: Vec<String>,
    #[serde(default)]
    pub performance_history: Vec<Performance>,
    #[serde(default)]
    pub registered_at: i64,
}

impl Agent {
    pub fn new(id: &str, capabilities: Vec<String>, personality: Personality, now: i64) -> Agent {
        Agent {
            id: id.into(),
            capabilities: Some(capabilities),
            personality,
            status: Status::Available,
            current_tasks: vec![],
            performance_history: vec![],
            registered_at: now,
        }
    }

    pub fn trait_value(&self, name: &str) -> Option<f64> {
        self.personality.traits.get(name).copied()
    }

    pub fn has(&self, capability: &str) -> bool {
        self.capabilities
            .as_ref()
            .is_some_and(|c| c.iter().any(|x| x == capability))
    }
}

/// Agents by id. Registering an id again replaces it, as the GenServer's `Map.put/3`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct Registry {
    pub agents: BTreeMap<String, Agent>,
}

impl Registry {
    pub fn register(&mut self, agent: Agent) {
        self.agents.insert(agent.id.clone(), agent);
    }

    pub fn get(&self, id: &str) -> Option<&Agent> {
        self.agents.get(id)
    }

    pub fn get_mut(&mut self, id: &str) -> Option<&mut Agent> {
        self.agents.get_mut(id)
    }

    pub fn list(&self) -> Vec<&Agent> {
        self.agents.values().collect()
    }

    pub fn set_status(&mut self, id: &str, status: Status) -> Result<(), String> {
        let a = self
            .agents
            .get_mut(id)
            .ok_or_else(|| format!("unknown agent {id}"))?;
        a.status = status;
        Ok(())
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Template {
    pub capabilities: Vec<String>,
    #[serde(default)]
    pub traits: BTreeMap<String, f64>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Templates {
    pub schema: String,
    pub templates: BTreeMap<String, Template>,
}

impl Templates {
    pub fn from_yaml(text: &str) -> Result<Templates, String> {
        let t: Templates = serde_yaml::from_str(text).map_err(|e| e.to_string())?;
        if t.schema != "sig.agents.templates/v1" {
            return Err(format!("unknown templates schema {}", t.schema));
        }
        for (name, tpl) in &t.templates {
            if let Some((k, v)) = tpl
                .traits
                .iter()
                .find(|(_, v)| !crate::traits::valid_score(**v))
            {
                return Err(format!("template {name}: trait {k} = {v} outside [0, 1]"));
            }
        }
        Ok(t)
    }

    pub fn builtin() -> Templates {
        Templates::from_yaml(TEMPLATES).expect("share/agents/agents.yaml is valid")
    }

    /// Another file's templates over these (same name replaces).
    pub fn extend(&mut self, other: Templates) {
        self.templates.extend(other.templates);
    }

    /// An agent composed from a template, with extra capabilities and trait values over it.
    pub fn compose(
        &self,
        template: &str,
        id: &str,
        extra_capabilities: &[String],
        traits: &BTreeMap<String, f64>,
        now: i64,
    ) -> Result<Agent, String> {
        let t = self
            .templates
            .get(template)
            .ok_or_else(|| format!("unknown template {template}"))?;
        let mut caps = t.capabilities.clone();
        for c in extra_capabilities {
            if !caps.contains(c) {
                caps.push(c.clone());
            }
        }
        let mut tr = t.traits.clone();
        for (k, v) in traits {
            if !crate::traits::valid_score(*v) {
                return Err(format!("trait {k} = {v} outside [0, 1]"));
            }
            tr.insert(k.clone(), *v);
        }
        Ok(Agent::new(id, caps, Personality { traits: tr }, now))
    }
}
