//! Authorization (`Blackboard.Policy`) as data: who (`subjects`) may do what (`actions`) on
//! which namespaces (`ns`) and boards (`bb`). Rules are read in order and the first that
//! matches decides; when none does, `default` decides. Every field is a list of globs
//! ([`crate::glob`]); `${subject}` in an `ns` or `bb` pattern stands for the acting subject,
//! so "an agent writes only its own namespace" is one rule. A denial is
//! `forbidden` with a coded reason (the rule's name, or `default`), never a claim.
//!
//! A board without a policy is open, as the application's `policy: nil` is. Match results are
//! shaped, never broadened: a subject sees only the documents it may `get`.
//!
//! port: Blackboard.Policy

use crate::{glob, Code, Error};
use serde::{Deserialize, Serialize};
use serde_json::json;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Effect {
    Allow,
    Deny,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Action {
    Put,
    Update,
    Delete,
    Get,
    Match,
    Subscribe,
}

impl Action {
    pub const ALL: [Action; 6] = [
        Action::Put,
        Action::Update,
        Action::Delete,
        Action::Get,
        Action::Match,
        Action::Subscribe,
    ];
    pub fn as_str(self) -> &'static str {
        match self {
            Action::Put => "put",
            Action::Update => "update",
            Action::Delete => "delete",
            Action::Get => "get",
            Action::Match => "match",
            Action::Subscribe => "subscribe",
        }
    }
}

fn any() -> Vec<String> {
    vec!["*".into()]
}
fn deny() -> Effect {
    Effect::Deny
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Rule {
    pub name: String,
    #[serde(default = "any")]
    pub subjects: Vec<String>,
    #[serde(default = "any")]
    pub actions: Vec<String>,
    #[serde(default = "any")]
    pub ns: Vec<String>,
    #[serde(default = "any")]
    pub bb: Vec<String>,
    pub effect: Effect,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Policy {
    #[serde(default)]
    pub schema: Option<String>,
    #[serde(default = "deny")]
    pub default: Effect,
    #[serde(default)]
    pub rules: Vec<Rule>,
}

/// What an action touches; `None` when the request does not name it (a subscription to every
/// namespace): only a `*` pattern matches an unnamed part.
#[derive(Debug, Clone, Copy, Default)]
pub struct Resource<'a> {
    pub ns: Option<&'a str>,
    pub bb: Option<&'a str>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Decision {
    pub effect: Effect,
    /// The deciding rule's name, or `default`.
    pub reason: String,
}

fn part(patterns: &[String], subject: &str, value: Option<&str>) -> bool {
    patterns.iter().any(|p| {
        let p = p.replace("${subject}", subject);
        match value {
            Some(v) => glob(&p, v),
            None => p == "*",
        }
    })
}

impl Policy {
    /// Unknown actions are refused when the policy is loaded, not silently never matched.
    pub fn validate(&self) -> Result<(), String> {
        for r in &self.rules {
            for a in &r.actions {
                if a != "*" && !Action::ALL.iter().any(|x| x.as_str() == a) {
                    return Err(format!("policy rule {}: unknown action {a}", r.name));
                }
            }
        }
        Ok(())
    }

    pub fn decide(&self, action: Action, subject: &str, res: Resource) -> Decision {
        let hit = self.rules.iter().find(|r| {
            r.subjects.iter().any(|s| glob(s, subject))
                && r.actions.iter().any(|a| a == "*" || a == action.as_str())
                && part(&r.ns, subject, res.ns)
                && part(&r.bb, subject, res.bb)
        });
        match hit {
            Some(r) => Decision {
                effect: r.effect,
                reason: r.name.clone(),
            },
            None => Decision {
                effect: self.default,
                reason: "default".into(),
            },
        }
    }

    pub fn authorize(&self, action: Action, subject: &str, res: Resource) -> Result<(), Error> {
        let d = self.decide(action, subject, res);
        match d.effect {
            Effect::Allow => Ok(()),
            Effect::Deny => Err(Error::new(
                Code::Forbidden,
                json!({"action": action.as_str(), "reason": d.reason}),
            )),
        }
    }
}
