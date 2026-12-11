//! The trait catalogue and an agent's trait profile: scores in [0, 1], evolution by
//! experience, categories, emergent behaviours. The catalogue is data
//! (`share/agents/traits.yaml`); a profile is a value the caller keeps, with the time it is
//! given, so the same calls give the same profile natively, in wasm32 and in tests.
//!
//! port: Sig.Traits.Engine

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::BTreeMap;

pub const BUILTIN: &str = include_str!("../../../share/agents/traits.yaml");

/// How many evolution entries a profile keeps (the newest first).
pub const HISTORY_LIMIT: usize = 100;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct TraitDef {
    pub category: String,
    pub default: f64,
    pub description: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Emergence {
    pub when: BTreeMap<String, f64>,
    pub strong: f64,
    pub weak: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Catalog {
    pub schema: String,
    pub categories: Vec<String>,
    pub traits: BTreeMap<String, TraitDef>,
    pub experiences: BTreeMap<String, BTreeMap<String, f64>>,
    pub interactions: BTreeMap<String, BTreeMap<String, f64>>,
    pub emergence: BTreeMap<String, Emergence>,
    pub dominant_above: f64,
    pub dominant_top: usize,
    pub behaviors: BTreeMap<String, Vec<String>>,
}

impl Catalog {
    pub fn from_yaml(text: &str) -> Result<Catalog, String> {
        let c: Catalog = serde_yaml::from_str(text).map_err(|e| e.to_string())?;
        if c.schema != "sig.agents.traits/v1" {
            return Err(format!("unknown traits schema {}", c.schema));
        }
        for (name, t) in &c.traits {
            if !c.categories.contains(&t.category) {
                return Err(format!("trait {name}: unknown category {}", t.category));
            }
            if !valid_score(t.default) {
                return Err(format!(
                    "trait {name}: default {} outside [0, 1]",
                    t.default
                ));
            }
        }
        Ok(c)
    }

    pub fn builtin() -> Catalog {
        Catalog::from_yaml(BUILTIN).expect("share/agents/traits.yaml is valid")
    }

    pub fn is_trait(&self, name: &str) -> bool {
        self.traits.contains_key(name)
    }

    /// Every trait at its default (`init/1`).
    pub fn defaults(&self) -> BTreeMap<String, f64> {
        self.traits
            .iter()
            .map(|(n, t)| (n.clone(), t.default))
            .collect()
    }
}

pub fn valid_score(v: f64) -> bool {
    v.is_finite() && (0.0..=1.0).contains(&v)
}

fn clamp(v: f64) -> f64 {
    v.clamp(0.0, 1.0)
}

/// One experience: its kind (`social_success`, `conflict_resolved`, `learning_achievement`,
/// `failure`, or any other, which changes nothing) and its data.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Experience {
    pub kind: String,
    #[serde(default)]
    pub data: Value,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct HistoryEntry {
    pub at: i64,
    pub event: String,
    pub experiences: Vec<Experience>,
}

/// An agent's trait state.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Profile {
    pub agent_id: String,
    pub scores: BTreeMap<String, f64>,
    /// Newest first, at most [`HISTORY_LIMIT`].
    pub evolution_history: Vec<HistoryEntry>,
    pub initialized_at: i64,
}

impl Profile {
    /// A new profile with every trait at its default.
    pub fn new(catalog: &Catalog, agent_id: &str, now: i64) -> Profile {
        Profile {
            agent_id: agent_id.into(),
            scores: catalog.defaults(),
            evolution_history: vec![],
            initialized_at: now,
        }
    }

    /// `initialize_tabula_rasa/2`: every trait at 0.5, then the experiences applied; the
    /// history becomes this one initialisation.
    pub fn tabula_rasa(&mut self, catalog: &Catalog, experiences: &[Experience], now: i64) {
        let blank = catalog.traits.keys().map(|n| (n.clone(), 0.5)).collect();
        self.scores = apply(catalog, blank, experiences);
        self.evolution_history = vec![HistoryEntry {
            at: now,
            event: "tabula_rasa_initialization".into(),
            experiences: experiences.to_vec(),
        }];
    }

    /// `get_trait/2`: 0.5 for a trait the profile does not hold.
    pub fn get(&self, name: &str) -> f64 {
        self.scores.get(name).copied().unwrap_or(0.5)
    }

    /// `set_trait/3`: only a catalogue trait, only a score in [0, 1].
    pub fn set(&mut self, catalog: &Catalog, name: &str, value: f64) -> Result<(), String> {
        if !catalog.is_trait(name) || !valid_score(value) {
            return Err("invalid_trait_or_score".into());
        }
        self.scores.insert(name.into(), value);
        Ok(())
    }

    /// `evolve_traits/2`.
    pub fn evolve(&mut self, catalog: &Catalog, experiences: &[Experience], now: i64) {
        self.scores = apply(catalog, std::mem::take(&mut self.scores), experiences);
        self.evolution_history.insert(
            0,
            HistoryEntry {
                at: now,
                event: "trait_evolution".into(),
                experiences: experiences.to_vec(),
            },
        );
        self.evolution_history.truncate(HISTORY_LIMIT);
    }

    /// `get_traits_by_category/2`: the category's catalogue traits with their scores.
    pub fn by_category(&self, catalog: &Catalog, category: &str) -> BTreeMap<String, f64> {
        catalog
            .traits
            .iter()
            .filter(|(_, t)| t.category == category)
            .map(|(n, _)| (n.clone(), self.get(n)))
            .collect()
    }

    /// The traits above the dominance threshold, strongest first, at most the top N.
    pub fn dominant(&self, catalog: &Catalog) -> Vec<(String, f64)> {
        let mut d: Vec<(String, f64)> = self
            .scores
            .iter()
            .filter(|(_, s)| **s > catalog.dominant_above)
            .map(|(n, s)| (n.clone(), *s))
            .collect();
        d.sort_by(|a, b| b.1.total_cmp(&a.1).then(a.0.cmp(&b.0)));
        d.truncate(catalog.dominant_top);
        d
    }

    /// `calculate_emergent_behaviors/2`: each emergent pattern (strong when every trait in
    /// it is above its threshold), the dominant traits and the behaviours they predict.
    pub fn emergent(&self, catalog: &Catalog, situation: &Value) -> Value {
        let mut out = serde_json::Map::new();
        for (name, e) in &catalog.emergence {
            let strong = e.when.iter().all(|(t, min)| self.get(t) > *min);
            out.insert(name.clone(), json!(if strong { e.strong } else { e.weak }));
        }
        let dominant = self.dominant(catalog);
        let none = vec![];
        let predictions: Vec<Value> = dominant
            .iter()
            .map(|(t, s)| {
                let behaviors = catalog
                    .behaviors
                    .get(t)
                    .or_else(|| catalog.behaviors.get("default"))
                    .unwrap_or(&none);
                json!({"trait": t, "strength": s, "predicted_behaviors":
                    behaviors.iter().map(|b| json!({"behavior": b, "intensity": s})).collect::<Vec<_>>()})
            })
            .collect();
        out.insert("situation_context".into(), situation.clone());
        out.insert(
            "primary_traits".into(),
            json!(dominant
                .iter()
                .map(|(t, s)| json!([t, s]))
                .collect::<Vec<_>>()),
        );
        out.insert("behavioral_predictions".into(), json!(predictions));
        Value::Object(out)
    }

    /// `get_trait_profile/1`.
    pub fn summary(&self, catalog: &Catalog) -> Value {
        let categories: BTreeMap<&String, BTreeMap<String, f64>> = catalog
            .categories
            .iter()
            .map(|c| (c, self.by_category(catalog, c)))
            .collect();
        json!({
            "agent_id": self.agent_id,
            "trait_scores": self.scores,
            "categories": categories,
            "initialized_at": self.initialized_at,
            "evolution_count": self.evolution_history.len(),
            "last_evolution": self.evolution_history.first().map(|h| h.at),
        })
    }
}

fn apply(
    catalog: &Catalog,
    mut scores: BTreeMap<String, f64>,
    experiences: &[Experience],
) -> BTreeMap<String, f64> {
    for e in experiences {
        if let Some(deltas) = catalog.experiences.get(&e.kind) {
            for (t, d) in deltas {
                let cur = scores.get(t).copied().unwrap_or(0.5);
                scores.insert(t.clone(), clamp(cur + d));
            }
        }
    }
    scores
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_catalogue_holds_the_sixty_eight_traits_in_three_categories() {
        let c = Catalog::builtin();
        assert_eq!(c.traits.len(), 68);
        assert_eq!(c.categories.len(), 14);
        let p = Profile::new(&c, "a", 0);
        assert_eq!(p.by_category(&c, "cognitive").len(), 24);
        assert_eq!(p.by_category(&c, "emotional").len(), 22);
        assert_eq!(p.by_category(&c, "social").len(), 22);
        assert!(p.by_category(&c, "ethical").is_empty());
        assert_eq!(p.get("curiosity_intensity"), 0.6);
        assert_eq!(p.get("bias_awareness"), 0.3);
    }

    #[test]
    fn a_bad_catalogue_is_refused() {
        let bad = BUILTIN.replace(
            "category: cognitive, default: 0.5",
            "category: nope, default: 0.5",
        );
        assert!(Catalog::from_yaml(&bad)
            .unwrap_err()
            .contains("unknown category"));
        let bad = BUILTIN.replace(
            "default: 0.6, description: \"Drive",
            "default: 1.6, description: \"Drive",
        );
        assert!(Catalog::from_yaml(&bad).unwrap_err().contains("outside"));
        let bad = BUILTIN.replace("sig.agents.traits/v1", "x/v9");
        assert!(Catalog::from_yaml(&bad).is_err());
        assert!(Catalog::from_yaml("{").is_err());
    }
}
