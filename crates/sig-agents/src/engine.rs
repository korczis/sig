//! The coordination engine: a multi-agent task is analysed (required capabilities,
//! complexity, duration, resources), assigned agents (exactly the named ones, when it names
//! them; otherwise the available agents whose suitability passes the threshold, best
//! first), and planned by strategy (hierarchical, specialist, consensus, swarm, pipeline).
//! The vocabulary is data (`share/agents/coordination.yaml`); the clock and the ids are the
//! caller's, so a plan is the same natively, in wasm32 and in a test.
//!
//! Deliberate divergences: a task without subtasks is planned with its description as the
//! one subtask (the Elixir engine passed the whole task map and could not render it), the
//! announcements carry no emoji, and `coordinations_started` counts.
//!
//! port: Sig.Agents.CoordinationEngine

use crate::registry::{Agent, Personality, Registry, Status};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::BTreeMap;

pub const TABLES: &str = include_str!("../../../share/agents/coordination.yaml");

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Keyed {
    #[serde(alias = "need")]
    pub capability: String,
    pub any: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Band {
    pub below: f64,
    pub is: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Complexity {
    pub weights: BTreeMap<String, f64>,
    pub bands: Vec<Band>,
    pub otherwise: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Handoff {
    pub base: Vec<String>,
    pub data_words: Vec<String>,
    pub data: Vec<String>,
    pub other: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Rule {
    pub condition: String,
    pub action: String,
    pub timeout: u64,
}

/// The engine's vocabulary.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Tables {
    pub schema: String,
    pub default_strategy: Strategy,
    pub max_agents: usize,
    pub min_suitability: f64,
    pub suitability: BTreeMap<String, f64>,
    pub capability_match_fallback: f64,
    pub personality_fit: BTreeMap<String, Vec<String>>,
    pub leader_trait: String,
    pub capabilities: BTreeMap<String, Vec<String>>,
    pub keyword_capabilities: Vec<Keyed>,
    pub complexity: Complexity,
    pub duration_minutes: BTreeMap<String, u64>,
    pub resources: BTreeMap<String, Vec<String>>,
    pub external_resources: Vec<Keyed>,
    pub urgent_words: Vec<String>,
    pub priority_cycle: Vec<String>,
    pub responsibilities: BTreeMap<String, String>,
    pub approach_options: BTreeMap<String, Vec<String>>,
    pub consensus_minimum_agreement: f64,
    pub handoff: Handoff,
    pub escalation: BTreeMap<String, Vec<Rule>>,
    pub channels: BTreeMap<String, String>,
}

impl Tables {
    pub fn from_yaml(text: &str) -> Result<Tables, String> {
        let t: Tables = serde_yaml::from_str(text).map_err(|e| e.to_string())?;
        if t.schema != "sig.agents.coordination/v1" {
            return Err(format!("unknown coordination schema {}", t.schema));
        }
        if t.priority_cycle.is_empty() {
            return Err("priority_cycle is empty".into());
        }
        Ok(t)
    }

    pub fn builtin() -> Tables {
        Tables::from_yaml(TABLES).expect("share/agents/coordination.yaml is valid")
    }

    fn weight(&self, k: &str) -> f64 {
        self.suitability.get(k).copied().unwrap_or(0.0)
    }

    fn primary(&self) -> &str {
        self.channels
            .get("primary")
            .map_or("#agents", String::as_str)
    }
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Strategy {
    Hierarchical,
    Specialist,
    Consensus,
    Swarm,
    Pipeline,
}

impl Strategy {
    pub fn name(self) -> &'static str {
        match self {
            Strategy::Hierarchical => "hierarchical",
            Strategy::Specialist => "specialist",
            Strategy::Consensus => "consensus",
            Strategy::Swarm => "swarm",
            Strategy::Pipeline => "pipeline",
        }
    }
}

/// A multi-agent task, as `coordinate_multi_agent_task/2` takes it.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct Task {
    /// `analysis`, `research`, `creative`, `coordination`, `technical`, or another (general).
    #[serde(default, rename = "type")]
    pub kind: Option<String>,
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub subtasks: Vec<String>,
    #[serde(default)]
    pub dependencies: Vec<Value>,
    #[serde(default)]
    pub requires_consensus: bool,
    /// The agents to assign, exactly; when absent or empty the engine chooses.
    #[serde(default)]
    pub agents: Vec<String>,
    #[serde(default)]
    pub success_criteria: Option<String>,
}

impl Task {
    fn kind(&self) -> &str {
        self.kind.as_deref().unwrap_or("general")
    }
    /// The subtasks, or the description as the one subtask.
    fn units(&self) -> Vec<String> {
        if self.subtasks.is_empty() {
            vec![self.description.clone()]
        } else {
            self.subtasks.clone()
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct Options {
    #[serde(default)]
    pub strategy: Option<Strategy>,
    #[serde(default)]
    pub max_agents: Option<usize>,
    #[serde(default)]
    pub deadline: Option<Value>,
}

fn contains_any(text: &str, words: &[String]) -> bool {
    words.iter().any(|w| text.contains(w.as_str()))
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Requirements {
    pub capabilities: Vec<String>,
    pub complexity: String,
    pub suggested_strategy: Strategy,
    pub estimated_duration: u64,
    pub resource_requirements: Value,
}

/// `analyze_task_requirements/1`.
pub fn requirements(t: &Tables, task: &Task) -> Requirements {
    let complexity = complexity(t, task);
    let units = task.subtasks.len() as u64;
    let base = t.duration_minutes.get(&complexity).copied().unwrap_or(0);
    let per = t.duration_minutes.get("per_subtask").copied().unwrap_or(0);
    let d = &task.description;
    let mut external: Vec<&str> = vec![];
    for k in &t.external_resources {
        if contains_any(d, &k.any) {
            external.push(&k.capability);
        }
    }
    let n = task.subtasks.len();
    let collaboration = if task.requires_consensus || n > 5 {
        "high"
    } else if n > 2 {
        "medium"
    } else {
        "low"
    };
    let r = |k: &str| contains_any(d, t.resources.get(k).map_or(&[][..], Vec::as_slice));
    Requirements {
        capabilities: required_capabilities(t, task),
        suggested_strategy: suggest_strategy(task),
        estimated_duration: base + units * per,
        resource_requirements: json!({
            "memory_intensive": r("memory_intensive"),
            "computation_heavy": r("computation_heavy"),
            "external_resources": external,
            "collaboration_level": collaboration,
        }),
        complexity,
    }
}

/// `extract_required_capabilities/1`: the type's, then the keyword groups', unique.
pub fn required_capabilities(t: &Tables, task: &Task) -> Vec<String> {
    let mut caps = t
        .capabilities
        .get(task.kind())
        .or_else(|| t.capabilities.get("default"))
        .cloned()
        .unwrap_or_default();
    for k in &t.keyword_capabilities {
        if contains_any(&task.description, &k.any) && !caps.contains(&k.capability) {
            caps.push(k.capability.clone());
        }
    }
    caps
}

/// `estimate_task_complexity/1`.
pub fn complexity(t: &Tables, task: &Task) -> String {
    let w = |k: &str| t.complexity.weights.get(k).copied().unwrap_or(0.0);
    let score = task.description.chars().count() as f64 / 100.0 * w("per_100_chars")
        + task.subtasks.len() as f64 * w("subtask")
        + task.dependencies.len() as f64 * w("dependency");
    t.complexity
        .bands
        .iter()
        .find(|b| score < b.below)
        .map_or(t.complexity.otherwise.clone(), |b| b.is.clone())
}

/// `suggest_coordination_strategy/1`.
pub fn suggest_strategy(task: &Task) -> Strategy {
    if task.requires_consensus {
        Strategy::Consensus
    } else if task.kind() == "creative" {
        Strategy::Swarm
    } else if task.subtasks.len() > 3 {
        Strategy::Pipeline
    } else if task.kind() == "analysis" {
        Strategy::Specialist
    } else {
        Strategy::Hierarchical
    }
}

/// `calculate_agent_suitability/2`: capability match, personality fit and recent
/// performance, weighted.
pub fn suitability(t: &Tables, agent: &Agent, req: &Requirements) -> f64 {
    let cap = match &agent.capabilities {
        Some(have) => {
            let mut required = req.capabilities.clone();
            required.sort();
            required.dedup();
            if required.is_empty() {
                0.0
            } else {
                let matched = required.iter().filter(|c| have.contains(c)).count();
                matched as f64 / required.len() as f64
            }
        }
        None => t.capability_match_fallback,
    };
    let fit = personality_fit(t, &agent.personality, &req.complexity);
    let recent: Vec<f64> = agent
        .performance_history
        .iter()
        .rev()
        .take(5)
        .map(|p| p.success_rate)
        .collect();
    let perf = if recent.is_empty() {
        0.5
    } else {
        recent.iter().sum::<f64>() / recent.len() as f64
    };
    cap * t.weight("capability") + fit * t.weight("personality") + perf * t.weight("performance")
}

fn personality_fit(t: &Tables, p: &Personality, complexity: &str) -> f64 {
    let Some(traits) = t.personality_fit.get(complexity) else {
        return 0.5;
    };
    let sum: f64 = traits
        .iter()
        .map(|k| p.traits.get(k).copied().unwrap_or(0.5))
        .sum();
    sum.min(1.0)
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Assigned {
    pub id: String,
    pub suitability_score: f64,
}

/// `select_agents/4`: a task that names agents gets exactly those, each registered and
/// available; otherwise the suitable available agents.
pub fn select_agents(
    t: &Tables,
    task: &Task,
    req: &Requirements,
    pool: &Registry,
    max_agents: usize,
) -> Result<Vec<Assigned>, String> {
    if !task.agents.is_empty() {
        let missing: Vec<&str> = task
            .agents
            .iter()
            .filter(|id| !pool.get(id).is_some_and(|a| a.status == Status::Available))
            .map(String::as_str)
            .collect();
        if !missing.is_empty() {
            return Err(format!(
                "Agents not registered with the coordination engine: {}",
                missing.join(", ")
            ));
        }
        return Ok(task
            .agents
            .iter()
            .map(|id| Assigned {
                id: id.clone(),
                suitability_score: suitability(t, pool.get(id).unwrap(), req),
            })
            .collect());
    }
    let mut scored: Vec<Assigned> = pool
        .list()
        .into_iter()
        .filter(|a| a.status == Status::Available)
        .map(|a| Assigned {
            id: a.id.clone(),
            suitability_score: suitability(t, a, req),
        })
        .filter(|a| a.suitability_score > t.min_suitability)
        .collect();
    // stable: equal scores keep the registry's order
    scored.sort_by(|a, b| b.suitability_score.total_cmp(&a.suitability_score));
    scored.truncate(max_agents);
    Ok(scored)
}

/// The first element with the greatest key (`Enum.max_by/2`).
fn first_max<T>(items: &[T], key: impl Fn(&T) -> f64) -> Option<&T> {
    let mut best: Option<(&T, f64)> = None;
    for i in items {
        let k = key(i);
        if best.is_none_or(|(_, b)| k > b) {
            best = Some((i, k));
        }
    }
    best.map(|(i, _)| i)
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Subtask {
    pub id: String,
    pub description: String,
    pub assigned_agent: String,
    pub dependencies: Vec<String>,
    pub priority: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct SpecialistAssignment {
    pub capability: String,
    pub assigned_agent: String,
    pub responsibility: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct ConsensusTask {
    #[serde(rename = "type")]
    pub kind: String,
    pub topic: String,
    pub options: Vec<String>,
    pub minimum_agreement: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct SwarmTask {
    pub id: String,
    pub description: String,
    pub agent: String,
    pub autonomy_level: String,
    pub coordination_frequency: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Stage {
    pub stage: usize,
    pub task: String,
    pub assigned_agent: String,
    pub next_agent: Option<String>,
    pub handoff_criteria: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(tag = "coordination_pattern", rename_all = "snake_case")]
pub enum Decomposition {
    TopDown {
        leader: String,
        subtasks: Vec<Subtask>,
    },
    PeerToPeer {
        specialist_assignments: Vec<SpecialistAssignment>,
    },
    Democratic {
        consensus_tasks: Vec<ConsensusTask>,
        voting_mechanism: String,
    },
    Emergent {
        autonomous_tasks: Vec<SwarmTask>,
    },
    Sequential {
        pipeline_stages: Vec<Stage>,
    },
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Plan {
    pub strategy: Strategy,
    pub assigned_agents: Vec<Assigned>,
    pub requirements: Requirements,
    pub task_decomposition: Decomposition,
    pub communication_plan: Value,
    pub monitoring_plan: Value,
    pub escalation_rules: Vec<Rule>,
    pub success_criteria: Value,
    pub deadline: Option<Value>,
    pub resource_allocation: Value,
}

/// `determine_subtask_priority/2`.
pub fn priority(t: &Tables, subtask: &str, index: usize) -> String {
    if contains_any(subtask, &t.urgent_words) {
        "high".into()
    } else {
        t.priority_cycle[index % t.priority_cycle.len()].clone()
    }
}

fn fill(template: &str, vars: &[(&str, &str)]) -> String {
    vars.iter().fold(template.to_string(), |s, (k, v)| {
        s.replace(&format!("{{{k}}}"), v)
    })
}

/// `generate_capability_responsibility/2`.
pub fn responsibility(t: &Tables, capability: &str, task: &Task) -> String {
    let tpl = t
        .responsibilities
        .get(capability)
        .or_else(|| t.responsibilities.get("default"))
        .map_or("", String::as_str);
    fill(
        tpl,
        &[
            ("description", &task.description),
            ("capability", capability),
        ],
    )
}

/// `generate_approach_options/1`.
pub fn approach_options(t: &Tables, task: &Task) -> Vec<String> {
    let mut o = t.approach_options.get("base").cloned().unwrap_or_default();
    if task.kind() != "base" {
        if let Some(extra) = t.approach_options.get(task.kind()) {
            o.extend(extra.iter().cloned());
        }
    }
    o
}

/// `generate_handoff_criteria/1`.
pub fn handoff_criteria(t: &Tables, subtask: &str) -> Vec<String> {
    let mut c = t.handoff.base.clone();
    if contains_any(subtask, &t.handoff.data_words) {
        c.extend(t.handoff.data.iter().cloned());
    } else {
        c.extend(t.handoff.other.iter().cloned());
    }
    c
}

fn decompose(t: &Tables, task: &Task, strategy: Strategy, agents: &[&Agent]) -> Decomposition {
    let at = |i: usize| agents[i % agents.len()].id.clone();
    match strategy {
        Strategy::Hierarchical => {
            let leader = first_max(agents, |a| a.trait_value(&t.leader_trait).unwrap_or(0.0))
                .map(|a| a.id.clone())
                .unwrap_or_default();
            let subtasks = task
                .units()
                .iter()
                .enumerate()
                .map(|(i, s)| Subtask {
                    id: format!("subtask_{i}"),
                    description: s.clone(),
                    assigned_agent: at(i),
                    dependencies: vec![],
                    priority: priority(t, s, i),
                })
                .collect();
            Decomposition::TopDown { leader, subtasks }
        }
        Strategy::Specialist => Decomposition::PeerToPeer {
            specialist_assignments: required_capabilities(t, task)
                .iter()
                .map(|c| SpecialistAssignment {
                    capability: c.clone(),
                    assigned_agent: first_max(agents, |a| if a.has(c) { 1.0 } else { 0.0 })
                        .map(|a| a.id.clone())
                        .unwrap_or_default(),
                    responsibility: responsibility(t, c, task),
                })
                .collect(),
        },
        Strategy::Consensus => Decomposition::Democratic {
            consensus_tasks: vec![ConsensusTask {
                kind: "consensus_decision".into(),
                topic: task.description.clone(),
                options: approach_options(t, task),
                minimum_agreement: t.consensus_minimum_agreement,
            }],
            voting_mechanism: "majority".into(),
        },
        Strategy::Swarm => Decomposition::Emergent {
            autonomous_tasks: agents
                .iter()
                .enumerate()
                .map(|(i, a)| SwarmTask {
                    id: format!("swarm_task_{i}"),
                    description: format!("{} - autonomous exploration {}", task.description, i + 1),
                    agent: a.id.clone(),
                    autonomy_level: "high".into(),
                    coordination_frequency: "periodic".into(),
                })
                .collect(),
        },
        Strategy::Pipeline => {
            let units = task.units();
            Decomposition::Sequential {
                pipeline_stages: units
                    .iter()
                    .enumerate()
                    .map(|(i, s)| Stage {
                        stage: i,
                        task: s.clone(),
                        assigned_agent: at(i),
                        next_agent: (i + 1 < units.len()).then(|| at(i + 1)),
                        handoff_criteria: handoff_criteria(t, s),
                    })
                    .collect(),
            }
        }
    }
}

/// `plan_multi_agent_coordination/3`.
pub fn plan(t: &Tables, task: &Task, opts: &Options, pool: &Registry) -> Result<Plan, String> {
    let strategy = opts.strategy.unwrap_or(t.default_strategy);
    let max_agents = opts.max_agents.unwrap_or(t.max_agents);
    let req = requirements(t, task);
    let chosen = select_agents(t, task, &req, pool, max_agents)?;
    if chosen.is_empty() {
        return Err("No suitable agents available for task requirements".into());
    }
    let agents: Vec<&Agent> = chosen.iter().map(|a| pool.get(&a.id).unwrap()).collect();
    let ids: Vec<&str> = agents.iter().map(|a| a.id.as_str()).collect();
    let hierarchical = strategy == Strategy::Hierarchical;
    Ok(Plan {
        strategy,
        task_decomposition: decompose(t, task, strategy, &agents),
        communication_plan: json!({
            "primary_channel": t.primary(),
            "coordination_frequency": if hierarchical { "regular" } else { "frequent" },
            "escalation_channel": t.channels.get("escalation"),
            "reporting_schedule": if hierarchical { "hourly" } else { "continuous" },
        }),
        monitoring_plan: json!({
            "progress_checkpoints": (req.estimated_duration / 30).max(1),
            "performance_metrics": ["completion_rate", "quality_score"],
            "intervention_triggers": ["timeout", "quality_drop", "agent_failure"],
            "success_tracking": ["milestone_tracking", "quality_assessment"],
        }),
        escalation_rules: t
            .escalation
            .get(if hierarchical {
                "hierarchical"
            } else {
                "default"
            })
            .cloned()
            .unwrap_or_default(),
        success_criteria: json!({
            "completion_criteria": [task.success_criteria.as_deref().unwrap_or("Task completed")],
            "quality_thresholds": {"minimum_score": 0.7},
            "timeline_adherence": {"acceptable_delay": 20},
            "resource_efficiency": {"max_resource_usage": 1.2},
        }),
        deadline: opts.deadline.clone(),
        resource_allocation: json!({
            "computational": ids.iter().map(|i| json!([i, 1.0])).collect::<Vec<_>>(),
            "memory": ids.iter().map(|i| json!([i, "1GB"])).collect::<Vec<_>>(),
            "external": req.resource_requirements,
        }),
        assigned_agents: chosen,
        requirements: req,
    })
}

/// One unit of work an agent is given, whatever the strategy: the lifecycle's task.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct WorkItem {
    pub id: String,
    pub agent: String,
    pub description: String,
    pub priority: Option<String>,
    /// The item that must be done first (a pipeline's previous stage).
    pub after: Option<String>,
}

impl Plan {
    pub fn agent_ids(&self) -> Vec<String> {
        self.assigned_agents.iter().map(|a| a.id.clone()).collect()
    }

    /// The plan's work, one item per agent assignment (a consensus asks every agent to vote).
    pub fn work_items(&self) -> Vec<WorkItem> {
        let item = |id: String, agent: &str, description: &str| WorkItem {
            id,
            agent: agent.into(),
            description: description.into(),
            priority: None,
            after: None,
        };
        match &self.task_decomposition {
            Decomposition::TopDown { subtasks, .. } => subtasks
                .iter()
                .map(|s| WorkItem {
                    priority: Some(s.priority.clone()),
                    ..item(s.id.clone(), &s.assigned_agent, &s.description)
                })
                .collect(),
            Decomposition::PeerToPeer {
                specialist_assignments,
            } => specialist_assignments
                .iter()
                .map(|a| {
                    item(
                        format!("specialist_{}", a.capability),
                        &a.assigned_agent,
                        &a.responsibility,
                    )
                })
                .collect(),
            Decomposition::Democratic {
                consensus_tasks, ..
            } => consensus_tasks
                .iter()
                .flat_map(|c| {
                    self.assigned_agents.iter().map(move |a| {
                        item(
                            format!("vote_{}", a.id),
                            &a.id,
                            &format!("Vote on: {} ({})", c.topic, c.options.join(", ")),
                        )
                    })
                })
                .collect(),
            Decomposition::Emergent { autonomous_tasks } => autonomous_tasks
                .iter()
                .map(|s| item(s.id.clone(), &s.agent, &s.description))
                .collect(),
            Decomposition::Sequential { pipeline_stages } => pipeline_stages
                .iter()
                .map(|s| WorkItem {
                    after: (s.stage > 0).then(|| format!("stage_{}", s.stage - 1)),
                    ..item(format!("stage_{}", s.stage), &s.assigned_agent, &s.task)
                })
                .collect(),
        }
    }
}

/// A chat message the engine sends.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Message {
    pub channel: String,
    pub sender: String,
    pub text: String,
}

/// A Blackboard record the engine posts.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Post {
    pub key: String,
    pub value: Value,
}

pub const SENDER: &str = "CoordinationEngine";

/// `execute_coordination_plan/2`: the messages and posts that start a coordination.
pub fn announcements(t: &Tables, id: &str, plan: &Plan, now: i64) -> (Vec<Message>, Vec<Post>) {
    let msg = |text: String| Message {
        channel: t.primary().into(),
        sender: SENDER.into(),
        text,
    };
    let mut m = vec![msg(format!(
        "**Multi-Agent Coordination Started**\n\n**Coordination ID**: {id}\n**Strategy**: {}\n\
         **Agents**: {}\n\nAll agents, please prepare for coordinated task execution!\n",
        plan.strategy.name().to_uppercase(),
        plan.agent_ids().join(", ")
    ))];
    let mut p = vec![Post {
        key: format!("active_coordinations:{id}"),
        value: json!({"id": id, "plan": plan, "status": "executing", "started_at": now}),
    }];
    match &plan.task_decomposition {
        Decomposition::TopDown { leader, subtasks } => {
            let list: Vec<String> = subtasks
                .iter()
                .map(|s| {
                    format!(
                        "- **{}**: {} (assigned to {})",
                        s.id, s.description, s.assigned_agent
                    )
                })
                .collect();
            m.push(msg(format!(
                "@{leader} You are the **coordination leader** for task {id}.\n\n\
                 **Your responsibilities:**\n- Oversee task execution and agent coordination\n\
                 - Monitor progress and resolve conflicts\n\
                 - Ensure all subtasks are completed successfully\n\n**Subtasks assigned:**\n{}\n\n\
                 Please acknowledge and begin coordination!\n",
                list.join("\n")
            )));
            for s in subtasks {
                m.push(msg(format!(
                    "@{} **Subtask Assignment**\n\n**Task ID**: {}\n**Description**: {}\n\
                     **Priority**: {}\n**Leader**: {leader}\n\n\
                     Please acknowledge and provide estimated completion time.\n",
                    s.assigned_agent, s.id, s.description, s.priority
                )));
                p.push(Post {
                    key: format!("coordination_tasks:{id}:{}", s.id),
                    value: json!({"subtask": s, "status": "assigned", "assigned_at": now}),
                });
            }
        }
        Decomposition::PeerToPeer {
            specialist_assignments: a,
        } => {
            let list: Vec<String> = a
                .iter()
                .map(|x| format!("- **{}**: {}", x.capability, x.assigned_agent))
                .collect();
            m.push(msg(format!(
                "**Specialist Coordination Mode**\n\nEach agent will handle their area of expertise. \
                 Coordinate peer-to-peer as needed.\n\n**Specialist Assignments:**\n{}\n\n\
                 Begin when ready and report progress regularly!\n",
                list.join("\n")
            )));
            for x in a {
                m.push(msg(format!(
                    "@{} **Specialist Role Assignment**\n\n**Expertise Area**: {}\n\
                     **Responsibility**: {}\n\nYou are the primary specialist for this capability. \
                     Other agents may consult you.\n",
                    x.assigned_agent, x.capability, x.responsibility
                )));
            }
        }
        Decomposition::Democratic {
            consensus_tasks, ..
        } => {
            for c in consensus_tasks {
                m.push(msg(format!(
                    "**Consensus Decision Required**\n\n**Topic**: {}\n**Options**: {}\n\
                     **Minimum Agreement**: {}%\n\n\
                     All agents, please discuss and vote on the best approach!\n",
                    c.topic,
                    c.options.join(", "),
                    c.minimum_agreement * 100.0
                )));
                p.push(Post {
                    key: format!("consensus_voting:{id}"),
                    value: json!({"task": c, "votes": {}, "discussion": [], "status": "open",
                                  "started_at": now}),
                });
            }
        }
        Decomposition::Emergent { autonomous_tasks } => {
            let list: Vec<String> = autonomous_tasks
                .iter()
                .map(|s| format!("- **{}**: {}", s.agent, s.description))
                .collect();
            m.push(msg(format!(
                "**Swarm Intelligence Mode**\n\nEach agent will work autonomously with periodic \
                 coordination.\n\n**Autonomous Tasks:**\n{}\n\n\
                 Begin exploration and share discoveries as you find them!\n",
                list.join("\n")
            )));
            for s in autonomous_tasks {
                m.push(msg(format!(
                    "@{} **Autonomous Task Assignment**\n\n**Task**: {}\n**Autonomy Level**: {}\n\
                     **Coordination**: {}\n\nProceed independently and share findings when significant!\n",
                    s.agent, s.description, s.autonomy_level, s.coordination_frequency
                )));
            }
        }
        Decomposition::Sequential { pipeline_stages } => {
            let list: Vec<String> = pipeline_stages
                .iter()
                .map(|s| {
                    let next = s
                        .next_agent
                        .as_ref()
                        .map_or(" -> END".to_string(), |n| format!(" -> {n}"));
                    format!("- **Stage {}**: {}{next}", s.stage, s.assigned_agent)
                })
                .collect();
            m.push(msg(format!(
                "**Pipeline Processing Mode**\n\n**Processing Stages:**\n{}\n\n\
                 Stage 0 agent, please begin! Others, prepare for handoffs.\n",
                list.join("\n")
            )));
            if let Some(s) = pipeline_stages.iter().find(|s| s.stage == 0) {
                m.push(msg(format!(
                    "@{} **Pipeline Stage 0 - START**\n\n**Your Task**: {}\n**Next Agent**: {}\n\
                     **Handoff Criteria**: {}\n\nBegin processing and handoff when criteria are met!\n",
                    s.assigned_agent,
                    s.task,
                    s.next_agent.as_deref().unwrap_or("FINAL"),
                    s.handoff_criteria.join(", ")
                )));
            }
        }
    }
    (m, p)
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Conflict {
    pub conflict_id: String,
    #[serde(rename = "type")]
    pub kind: String,
    #[serde(rename = "resolved?")]
    pub resolved: bool,
    pub resolution: String,
    pub message: String,
    pub resolved_at: Option<i64>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Coordination {
    pub id: String,
    pub task: Task,
    pub plan: Plan,
    /// `planning`, then `active`, `conflict`, `completed` or `failed`.
    pub status: String,
    pub started_at: i64,
    pub agents: Vec<String>,
    pub progress: BTreeMap<String, Value>,
    pub conflicts: Vec<Conflict>,
}

/// The engine's state: the agent pool, the coordinations, the metrics.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct Engine {
    pub pool: Registry,
    pub coordinations: BTreeMap<String, Coordination>,
    pub metrics: BTreeMap<String, u64>,
}

impl Engine {
    /// `register_agent/3`: available, no tasks, no history.
    pub fn register_agent(
        &mut self,
        id: &str,
        capabilities: Vec<String>,
        personality: Personality,
        now: i64,
    ) {
        self.pool
            .register(Agent::new(id, capabilities, personality, now));
    }

    /// `coordinate_multi_agent_task/2`: the plan recorded under `id` (the caller's), status
    /// `planning`; or the reason no plan could be made.
    pub fn coordinate(
        &mut self,
        t: &Tables,
        id: &str,
        task: Task,
        opts: &Options,
        now: i64,
    ) -> Result<&Coordination, String> {
        let plan = plan(t, &task, opts, &self.pool)?;
        let c = Coordination {
            id: id.into(),
            agents: plan.agent_ids(),
            task,
            plan,
            status: "planning".into(),
            started_at: now,
            progress: BTreeMap::new(),
            conflicts: vec![],
        };
        *self
            .metrics
            .entry("coordinations_started".into())
            .or_default() += 1;
        self.metrics
            .entry("coordinations_completed".into())
            .or_default();
        self.coordinations.insert(id.into(), c);
        Ok(&self.coordinations[id])
    }

    /// `get_coordination_status/1`.
    pub fn status(&self, id: &str) -> Option<&Coordination> {
        self.coordinations.get(id)
    }

    /// `resolve_conflict/2`: with no resolution rule, every conflict goes to a human and the
    /// coordination is in `conflict`.
    pub fn resolve_conflict(
        &mut self,
        id: &str,
        conflict_id: &str,
        _data: &Value,
    ) -> Result<Conflict, String> {
        let c = self
            .coordinations
            .get_mut(id)
            .ok_or("coordination_not_found")?;
        let r = Conflict {
            conflict_id: conflict_id.into(),
            kind: "general".into(),
            resolved: false,
            resolution: "escalated_to_human".into(),
            message: "Conflict requires human intervention".into(),
            resolved_at: None,
        };
        c.conflicts.insert(0, r.clone());
        c.status = if r.resolved { "active" } else { "conflict" }.into();
        Ok(r)
    }

    /// Record a coordination's status as the lifecycle derived it; `completed` counts once.
    pub fn set_status(&mut self, id: &str, status: &str) -> Result<(), String> {
        let c = self
            .coordinations
            .get_mut(id)
            .ok_or("coordination_not_found")?;
        if status == "completed" && c.status != "completed" {
            *self
                .metrics
                .entry("coordinations_completed".into())
                .or_default() += 1;
        }
        c.status = status.into();
        Ok(())
    }
}
