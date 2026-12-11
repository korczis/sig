//! The labs (`labs/`): the scenario catalogue of `share/labs/labs.yaml`, and a simulator that
//! starts a scenario on the blackboard in `sig_core.wasm` (`assets/js/site/labs.js`).
//!
//! `SigWeb.LabsLive.Index` and `SigWeb.LabsLive.CategoryView` listed six categories of five
//! scenarios each, showed a scenario's details (agents, prerequisites, objectives,
//! parameters) and started a lab: an agent per required role with its capabilities, the
//! scenario context posted to the Blackboard (`lab:<id>`), stopped by deleting it. The page
//! does the same on the board in the browser, the parameters editable before a start, the
//! board's write-ahead log in the URL hash so the running labs survive a reload and a link.
//! `SigWeb.DemoLive.Index` (the persistent-blackboard demo: send a message, reload it from the
//! blackboard, clear, test persistence) is the demo panel of the same page.
//!
//! A started lab holds its context and agents on the board and executes nothing, which is what
//! the Phoenix page's placeholder executions did; running a scenario with LLM agents is
//! `sig agents` on the reader's machine, where the keys are.
//!
//! `SigWeb.TraitsLive.Index` is `labs/traits/` (`assets/js/site/traits.js`): sig-agents' trait
//! catalogue by category, a profile edited, evolved by experiences or reset to a blank slate,
//! and its emergent behaviours, all `agents.traits` and `agents.profile` in `sig_core.wasm`.
//! The Phoenix page held the profile in the node's trait engine and streamed updates over
//! PubSub; here the profile is a pure function of the link's state.
//!
//! port: SigWeb.LabsLive.**, SigWeb.DemoLive.**, SigWeb.TraitsLive.**

use crate::fsutil;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::Path;

/// Where the catalogue is read from, relative to the repository root.
pub const SOURCE: &str = "share/labs/labs.yaml";

#[derive(Debug, Clone, Default, Deserialize, Serialize)]
pub struct Details {
    #[serde(default)]
    pub description: Option<String>,
    #[serde(default)]
    pub duration: Option<String>,
    #[serde(default)]
    pub complexity: Option<String>,
    #[serde(default)]
    pub tags: Option<Vec<String>>,
    #[serde(default)]
    pub agents: Option<Vec<String>>,
    #[serde(default)]
    pub prerequisites: Option<Vec<String>>,
    #[serde(default)]
    pub objectives: Option<Vec<String>>,
    #[serde(default)]
    pub parameters: Option<BTreeMap<String, serde_yaml::Value>>,
}

#[derive(Debug, Clone, Deserialize)]
struct RawScenario {
    id: String,
    #[serde(default)]
    title: Option<String>,
    #[serde(default)]
    preview: Option<String>,
    #[serde(flatten)]
    details: Details,
}

#[derive(Debug, Clone, Deserialize)]
struct RawCategory {
    id: String,
    title: String,
    description: String,
    scenarios: Vec<RawScenario>,
}

#[derive(Debug, Clone, Deserialize)]
struct Raw {
    default_details: Details,
    capabilities: BTreeMap<String, Vec<String>>,
    categories: Vec<RawCategory>,
}

/// An agent role of a scenario with the capabilities it is created with.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Agent {
    pub role: String,
    pub label: String,
    pub capabilities: Vec<String>,
}

/// A scenario with every detail filled from the defaults.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Scenario {
    pub id: String,
    pub title: String,
    pub preview: String,
    pub description: String,
    pub duration: String,
    pub complexity: String,
    pub tags: Vec<String>,
    pub agents: Vec<Agent>,
    pub prerequisites: Vec<String>,
    pub objectives: Vec<String>,
    /// `[name, label, value]`: the value as text, as the page's inputs hold it.
    pub parameters: Vec<(String, String, String)>,
    /// Whether the catalogue describes it, or it takes the defaults.
    pub described: bool,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Category {
    pub id: String,
    pub title: String,
    pub description: String,
    pub scenarios: Vec<Scenario>,
}

/// `hostage_negotiation` -> `Hostage Negotiation` (CategoryView's `format_scenario_name/1`).
pub fn label(id: &str) -> String {
    id.split('_')
        .filter(|w| !w.is_empty())
        .map(|w| {
            let mut c = w.chars();
            c.next()
                .map(|f| f.to_uppercase().collect::<String>() + c.as_str())
                .unwrap_or_default()
        })
        .collect::<Vec<_>>()
        .join(" ")
}

fn text(v: &serde_yaml::Value) -> String {
    match v {
        serde_yaml::Value::String(s) => s.clone(),
        serde_yaml::Value::Number(n) => n.to_string(),
        serde_yaml::Value::Bool(b) => b.to_string(),
        other => serde_yaml::to_string(other)
            .unwrap_or_default()
            .trim()
            .to_string(),
    }
}

/// The catalogue from its YAML text.
pub fn parse(yaml: &str) -> Result<Vec<Category>, String> {
    let raw: Raw = serde_yaml::from_str(yaml).map_err(|e| format!("{SOURCE}: {e}"))?;
    let d = &raw.default_details;
    let caps = |role: &str| -> Vec<String> {
        raw.capabilities
            .get(role)
            .or_else(|| raw.capabilities.get("default"))
            .cloned()
            .unwrap_or_default()
    };
    Ok(raw
        .categories
        .into_iter()
        .map(|c| Category {
            scenarios: c
                .scenarios
                .into_iter()
                .map(|s| {
                    let x = &s.details;
                    let pick = |a: &Option<Vec<String>>, b: &Option<Vec<String>>| {
                        a.clone().or_else(|| b.clone()).unwrap_or_default()
                    };
                    let described = s.title.is_some();
                    Scenario {
                        title: s.title.clone().unwrap_or_else(|| label(&s.id)),
                        preview: s
                            .preview
                            .clone()
                            .or_else(|| d.description.clone())
                            .unwrap_or_default(),
                        description: x
                            .description
                            .clone()
                            .or_else(|| d.description.clone())
                            .unwrap_or_default(),
                        duration: x
                            .duration
                            .clone()
                            .or_else(|| d.duration.clone())
                            .unwrap_or_default(),
                        complexity: x
                            .complexity
                            .clone()
                            .or_else(|| d.complexity.clone())
                            .unwrap_or_default(),
                        tags: pick(&x.tags, &d.tags),
                        agents: pick(&x.agents, &d.agents)
                            .into_iter()
                            .map(|role| Agent {
                                label: label(&role),
                                capabilities: caps(&role),
                                role,
                            })
                            .collect(),
                        prerequisites: pick(&x.prerequisites, &d.prerequisites),
                        objectives: pick(&x.objectives, &d.objectives),
                        parameters: x
                            .parameters
                            .clone()
                            .or_else(|| d.parameters.clone())
                            .unwrap_or_default()
                            .iter()
                            .map(|(k, v)| (k.clone(), label(k), text(v)))
                            .collect(),
                        described,
                        id: s.id,
                    }
                })
                .collect(),
            id: c.id,
            title: c.title,
            description: c.description,
        })
        .collect())
}

/// The catalogue under `root`.
pub fn read(root: &Path) -> Result<Vec<Category>, String> {
    parse(&fsutil::read(&root.join(SOURCE))?)
}

#[cfg(test)]
mod tests {
    use super::*;
    use regex::Regex;

    #[test]
    fn labels_capitalise_every_word() {
        assert_eq!(label("hostage_negotiation"), "Hostage Negotiation");
        assert_eq!(label("subject_agent_1"), "Subject Agent 1");
    }

    #[test]
    fn a_scenario_without_details_takes_the_defaults() {
        let yaml = "default_details: {description: D, duration: 30 min, complexity: medium, \
                    tags: [T], agents: [], prerequisites: [], objectives: [], parameters: {}}\n\
                    capabilities: {a: [x], default: [g]}\n\
                    categories:\n  - id: c\n    title: C\n    description: CD\n    scenarios:\n\
                    \x20     - id: plain_one\n      - id: rich\n        title: Rich\n        \
                    agents: [a, b]\n        parameters: {rounds: 10, mode: fast}\n";
        let c = parse(yaml).unwrap();
        let (plain, rich) = (&c[0].scenarios[0], &c[0].scenarios[1]);
        assert_eq!(plain.title, "Plain One");
        assert_eq!((plain.description.as_str(), plain.tags.len()), ("D", 1));
        assert!(!plain.described && rich.described);
        assert_eq!(rich.agents[0].capabilities, ["x"]);
        assert_eq!(rich.agents[1].capabilities, ["g"]);
        assert_eq!(
            rich.parameters,
            [
                ("mode".into(), "Mode".into(), "fast".into()),
                ("rounds".into(), "Rounds".into(), "10".into())
            ]
        );
    }

    /// The catalogue holds exactly the categories and scenarios the Phoenix page declared,
    /// while its source exists.
    #[test]
    fn the_catalogue_matches_the_phoenix_page() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let cats = read(&root).unwrap();
        let ex = root.join("lib/sig_web/live/labs_live/index.ex");
        let Ok(source) = fsutil::read(&ex) else {
            return;
        };
        let block = &source[source.find("@lab_categories [").unwrap()..];
        let block = &block[..block.find("\n  ]\n").unwrap()];
        let ids = Regex::new(r"id: :(\w+)").unwrap();
        let scenario = Regex::new(r"(?m)^\s+:(\w+),?$").unwrap();
        let declared: Vec<String> = ids.captures_iter(block).map(|c| c[1].into()).collect();
        let ours: Vec<String> = cats.iter().map(|c| c.id.clone()).collect();
        assert_eq!(ours, declared);
        let declared: Vec<String> = scenario.captures_iter(block).map(|c| c[1].into()).collect();
        let ours: Vec<String> = cats
            .iter()
            .flat_map(|c| c.scenarios.iter().map(|s| s.id.clone()))
            .collect();
        assert_eq!(ours, declared);
        assert_eq!(
            cats.iter()
                .flat_map(|c| &c.scenarios)
                .filter(|s| s.described)
                .count(),
            3
        );
    }
}
