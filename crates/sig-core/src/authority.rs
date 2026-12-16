//! The owner's authority as data (ADR 0009): a [`Persona`] (whom SIG represents and the
//! disclosure every message for someone else opens with), [`Capability`] records (one
//! operation on one channel, with its domain and its [`Effect`]), [`Delegation`] records (one
//! capability, the domain and counterparts it may reach, limits and an expiry), the revocation
//! list, and the counterpart rules that put a counterpart into a domain.
//!
//! [`check`] judges the whole set without I/O and names every refused object. It does not
//! decide an action: whether a Delegation's signature holds and whether it covers one action
//! is `delegation.judge` (issue I050). Two names are fixed here rather than configured:
//! [`OWNER`], the audience in which the owner reads every domain and which is never a
//! destination, and [`UNKNOWN_COUNTERPART`], the domain of a counterpart no rule names.

use crate::policy::{self, Domains};
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

/// The owner's own reading audience: never a domain, an output, or a Delegation's reach.
pub const OWNER: &str = "owner";

/// The domain of a counterpart no rule names (never `personal`).
pub const UNKNOWN_COUNTERPART: &str = "public";

/// What a capability or a host function does to the world. `read` reads; `draft` writes only
/// SIG's own home (the outbox, the ledger, the evidence); `act` reaches someone on the owner's
/// behalf and needs a Delegation or an approval.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Effect {
    Read,
    Draft,
    Act,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Persona {
    /// Whom SIG represents, as the disclosure names them.
    #[serde(default)]
    pub represents: String,
    /// The first line of every message SIG writes for someone else: one line that names SIG,
    /// so that nobody takes SIG for the owner.
    #[serde(default)]
    pub disclosure: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Capability {
    #[serde(default)]
    pub id: String,
    /// The channel it works on (`gmail`, `calendar`, `slack`, ...).
    #[serde(default)]
    pub channel: String,
    /// The operation on that channel (`read`, `reply`, `answer_invitation`, `post`, ...).
    #[serde(default)]
    pub operation: String,
    /// The domain whose items it handles.
    #[serde(default)]
    pub domain: String,
    pub effect: Effect,
}

/// A daily window in local time, `HH:MM`, `from` before `to`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Window {
    pub from: String,
    pub to: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Delegation {
    /// Immutable: a revoked id stays on the revocation list and is never reused.
    #[serde(default)]
    pub id: Option<String>,
    #[serde(default)]
    pub capability: String,
    /// The domain every recipient of a delegated action must be in.
    #[serde(default)]
    pub domain: String,
    /// Exact counterparts or `*@host` patterns; empty is any counterpart of the domain.
    #[serde(default)]
    pub counterparts: Vec<String>,
    #[serde(default)]
    pub window: Option<Window>,
    #[serde(default)]
    pub max_per_day: Option<u32>,
    /// `YYYY-MM-DD`, the last day it holds.
    #[serde(default)]
    pub expires: Option<String>,
    /// The owner-presence signature over the record's SHA-256, verified by `delegation.judge`.
    #[serde(default)]
    pub signature: Option<String>,
}

/// Counterparts matching `pattern` (exact, or `*@host`) are in `domain`; the first rule wins.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CounterpartRule {
    pub pattern: String,
    pub domain: String,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Authority {
    #[serde(default)]
    pub persona: Option<Persona>,
    #[serde(default)]
    pub capabilities: Vec<Capability>,
    #[serde(default)]
    pub delegations: Vec<Delegation>,
    /// Ids of revoked Delegations, kept so a past action can still be explained.
    #[serde(default)]
    pub revoked: Vec<String>,
    #[serde(default)]
    pub counterparts: Vec<CounterpartRule>,
}

/// One refused object: which kind, which one, and why.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Finding {
    pub object: &'static str,
    pub id: String,
    pub reason: String,
}

/// A Delegation's standing: `live`, `revoked`, `expired` or `refused`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Standing {
    pub id: String,
    pub capability: String,
    pub state: &'static str,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Report {
    pub ok: bool,
    pub refused: Vec<Finding>,
    pub delegations: Vec<Standing>,
}

fn is_id(s: &str) -> bool {
    let mut c = s.chars();
    matches!(c.next(), Some('a'..='z'))
        && c.all(|x| matches!(x, 'a'..='z' | '0'..='9' | '_' | '-' | '.'))
}

/// `YYYY-MM-DD` with a month of 1-12 and a day of 1-31.
pub fn is_date(s: &str) -> bool {
    let b = s.as_bytes();
    let num = |r: std::ops::Range<usize>| s[r].parse::<u32>().ok();
    b.len() == 10
        && b[4] == b'-'
        && b[7] == b'-'
        && b.iter()
            .enumerate()
            .all(|(i, c)| i == 4 || i == 7 || c.is_ascii_digit())
        && matches!(num(5..7), Some(1..=12))
        && matches!(num(8..10), Some(1..=31))
}

/// The `YYYY-MM-DD` (UTC) of a day counted from 1970-01-01, so the host can hand the core
/// today's date without the core reading a clock.
pub fn civil_date(days: i64) -> String {
    // Howard Hinnant's days_from_civil, inverted.
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!("{y:04}-{m:02}-{d:02}")
}

/// `HH:MM` within a day, as minutes.
fn minutes(s: &str) -> Option<u32> {
    let (h, m) = s.split_once(':')?;
    if h.len() != 2 || m.len() != 2 {
        return None;
    }
    let (h, m) = (h.parse::<u32>().ok()?, m.parse::<u32>().ok()?);
    (h < 24 && m < 60).then_some(h * 60 + m)
}

/// The domain of a counterpart: the first rule whose pattern matches it, else
/// [`UNKNOWN_COUNTERPART`]. A pattern is the counterpart itself or `*@host`; case is ignored.
pub fn counterpart_domain<'a>(rules: &'a [CounterpartRule], who: &str) -> &'a str {
    let who = who.to_lowercase();
    rules
        .iter()
        .find(|r| {
            let p = r.pattern.to_lowercase();
            match p.strip_prefix("*@") {
                Some(host) => who.rsplit_once('@').is_some_and(|(_, h)| h == host),
                None => p == who,
            }
        })
        .map_or(UNKNOWN_COUNTERPART, |r| r.domain.as_str())
}

/// Judge the whole authority set against the declared domains and the destinations (the
/// domain of every configured output). `today` (`YYYY-MM-DD`) marks an expired Delegation.
pub fn check(
    a: &Authority,
    domains: &Domains,
    destinations: &[String],
    today: Option<&str>,
) -> Report {
    let mut refused = vec![];
    let mut no = |object: &'static str, id: &str, reason: String| {
        refused.push(Finding {
            object,
            id: id.to_string(),
            reason,
        })
    };
    // A domain an object names must be declared, and never the owner's audience.
    let domain_problem = |d: &str| -> Option<String> {
        if d == OWNER {
            Some(format!(
                "owner_not_a_destination: {OWNER} is the owner's reading audience"
            ))
        } else if !domains.contains_key(d) {
            Some(format!("domain_undeclared: {d:?}"))
        } else {
            None
        }
    };

    if domains.contains_key(OWNER) {
        no(
            "domain",
            OWNER,
            format!("owner_reserved: {OWNER} is the owner's reading audience, not a domain"),
        );
    }
    for d in destinations {
        if d == OWNER {
            no(
                "output",
                d,
                format!("owner_not_a_destination: no message goes to the {OWNER} audience"),
            );
        }
    }

    match &a.persona {
        None if !a.capabilities.is_empty() || !a.delegations.is_empty() => no(
            "persona",
            "",
            "persona_missing: capabilities and delegations need whom SIG represents".into(),
        ),
        None => {}
        Some(p) => {
            if p.represents.trim().is_empty() {
                no("persona", "", "represents_empty".into());
            }
            let d = p.disclosure.trim();
            if d.is_empty() || d.contains('\n') || !d.contains("SIG") {
                no(
                    "persona",
                    "",
                    "disclosure_invalid: one line that names SIG".into(),
                );
            }
        }
    }

    let mut caps = std::collections::BTreeMap::new();
    for c in &a.capabilities {
        if !is_id(&c.id) {
            no("capability", &c.id, "id_invalid: [a-z][a-z0-9_.-]*".into());
        } else if caps.insert(c.id.as_str(), c).is_some() {
            no("capability", &c.id, "id_duplicate".into());
        }
        if c.channel.trim().is_empty() || c.operation.trim().is_empty() {
            no("capability", &c.id, "channel_or_operation_empty".into());
        }
        if let Some(r) = domain_problem(&c.domain) {
            no("capability", &c.id, r);
        }
    }

    for r in &a.counterparts {
        if r.pattern.trim().is_empty() {
            no("counterpart", &r.pattern, "pattern_empty".into());
        }
        if let Some(p) = domain_problem(&r.domain) {
            no("counterpart", &r.pattern, p);
        }
    }

    let revoked: BTreeSet<&str> = a.revoked.iter().map(String::as_str).collect();
    let mut seen = BTreeSet::new();
    let mut delegations = vec![];
    for d in &a.delegations {
        let id = d.id.as_deref().unwrap_or("");
        let before = refused.len();
        let mut bad = |reason: String| {
            refused.push(Finding {
                object: "delegation",
                id: id.to_string(),
                reason,
            })
        };
        if id.is_empty() {
            bad("id_missing: a Delegation's id is immutable and required".into());
        } else if !is_id(id) {
            bad("id_invalid: [a-z][a-z0-9_.-]*".into());
        } else if !seen.insert(id) {
            bad("id_duplicate".into());
        }
        match caps.get(d.capability.as_str()) {
            None => bad(format!("capability_unknown: {:?}", d.capability)),
            Some(c) if c.effect != Effect::Act => bad(format!(
                "capability_not_act: {:?} only reads or drafts and needs no Delegation",
                c.id
            )),
            Some(c) => {
                if let Some(p) = domain_problem(&d.domain) {
                    bad(p);
                } else if !policy::authorize_flow(
                    domains,
                    std::slice::from_ref(&c.domain),
                    &d.domain,
                )
                .allowed()
                {
                    bad(format!(
                        "flow_widened: {:?} facts may not reach {:?}",
                        c.domain, d.domain
                    ));
                }
            }
        }
        if d.counterparts.iter().any(|x| x.trim().is_empty()) {
            bad("counterpart_empty".into());
        }
        if let Some(w) = &d.window {
            match (minutes(&w.from), minutes(&w.to)) {
                (Some(f), Some(t)) if f < t => {}
                _ => bad("window_invalid: HH:MM, from before to".into()),
            }
        }
        if d.max_per_day == Some(0) {
            bad("max_per_day_zero".into());
        }
        let expires = d.expires.as_deref().unwrap_or("");
        if expires.is_empty() {
            bad("expires_missing: every Delegation ends".into());
        } else if !is_date(expires) {
            bad("expires_invalid: YYYY-MM-DD".into());
        }
        let state = if refused.len() > before {
            "refused"
        } else if revoked.contains(id) {
            "revoked"
        } else if today.is_some_and(|t| expires < t) {
            "expired"
        } else {
            "live"
        };
        delegations.push(Standing {
            id: id.to_string(),
            capability: d.capability.clone(),
            state,
        });
    }

    Report {
        ok: refused.is_empty(),
        refused,
        delegations,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::policy::Domain;

    fn domains() -> Domains {
        let d = |f: &[&str], class: Option<&str>| Domain {
            flows_to: f.iter().map(|s| s.to_string()).collect(),
            class: class.map(str::to_string),
        };
        [
            ("public".into(), d(&["public", "personal", "client"], None)),
            ("personal".into(), d(&["personal"], None)),
            ("client".into(), d(&["client"], Some("client"))),
        ]
        .into()
    }

    fn authority(yaml: &str) -> Authority {
        serde_yaml::from_str(yaml).expect("authority parses")
    }

    const BASE: &str = r#"
persona: { represents: "Owner Name", disclosure: "I am SIG, the assistant of Owner Name." }
capabilities:
  - { id: mail.read, channel: gmail, operation: read, domain: client, effect: read }
  - { id: mail.reply, channel: gmail, operation: reply, domain: client, effect: act }
  - { id: slack.post, channel: slack, operation: post, domain: public, effect: act }
counterparts:
  - { pattern: "*@client.example", domain: client }
delegations:
  - { id: d1, capability: mail.reply, domain: client, counterparts: ["*@client.example"],
      window: { from: "09:00", to: "17:00" }, max_per_day: 5, expires: "2027-01-31" }
"#;

    fn reasons(r: &Report) -> Vec<String> {
        r.refused
            .iter()
            .map(|f| format!("{}:{}:{}", f.object, f.id, f.reason))
            .collect()
    }

    #[test]
    fn a_valid_set_holds_and_its_delegation_is_live() {
        let r = check(
            &authority(BASE),
            &domains(),
            &["public".into()],
            Some("2026-12-16"),
        );
        assert!(r.ok, "{:?}", reasons(&r));
        assert_eq!(r.delegations[0].state, "live");
        assert_eq!(r.delegations[0].capability, "mail.reply");
    }

    #[test]
    fn expired_and_revoked_delegations_are_reported() {
        let a = authority(BASE);
        let r = check(&a, &domains(), &[], Some("2027-02-01"));
        assert!(r.ok);
        assert_eq!(r.delegations[0].state, "expired");
        let mut a = a;
        a.revoked.push("d1".into());
        let r = check(&a, &domains(), &[], Some("2026-12-16"));
        assert_eq!(r.delegations[0].state, "revoked");
        let r = check(&a, &domains(), &[], None);
        assert_eq!(r.delegations[0].state, "revoked");
    }

    #[test]
    fn a_delegation_without_id_or_expiry_is_refused() {
        let a = authority(
            r#"
persona: { represents: "O", disclosure: "SIG, the assistant of O" }
capabilities: [{ id: p, channel: slack, operation: post, domain: public, effect: act }]
delegations:
  - { capability: p, domain: public }
  - { id: "Bad Id", capability: p, domain: public, expires: "2027-13-01" }
  - { id: x, capability: p, domain: public, expires: "2027-01-01" }
  - { id: x, capability: p, domain: public, expires: "27-01-01" }
"#,
        );
        let r = check(&a, &domains(), &[], None);
        let got = reasons(&r);
        assert!(!r.ok);
        assert!(
            got.iter().any(|x| x.starts_with("delegation::id_missing")),
            "{got:?}"
        );
        assert!(
            got.iter()
                .any(|x| x.starts_with("delegation::expires_missing")),
            "{got:?}"
        );
        assert!(
            got.iter()
                .any(|x| x.starts_with("delegation:Bad Id:id_invalid")),
            "{got:?}"
        );
        assert!(
            got.iter()
                .any(|x| x.starts_with("delegation:Bad Id:expires_invalid")),
            "{got:?}"
        );
        assert!(
            got.iter().any(|x| x == "delegation:x:id_duplicate"),
            "{got:?}"
        );
        assert!(
            got.iter()
                .any(|x| x == "delegation:x:expires_invalid: YYYY-MM-DD"),
            "{got:?}"
        );
        assert_eq!(r.delegations[0].state, "refused");
        assert_eq!(r.delegations[2].state, "live");
    }

    #[test]
    fn a_delegation_naming_an_unknown_or_non_act_capability_is_refused() {
        let mut a = authority(BASE);
        a.delegations[0].capability = "nope".into();
        let got = reasons(&check(&a, &domains(), &[], None));
        assert!(
            got.iter().any(|x| x.contains("capability_unknown")),
            "{got:?}"
        );
        a.delegations[0].capability = "mail.read".into();
        let got = reasons(&check(&a, &domains(), &[], None));
        assert!(
            got.iter().any(|x| x.contains("capability_not_act")),
            "{got:?}"
        );
    }

    #[test]
    fn a_delegation_that_widens_a_flow_or_names_the_owner_is_refused() {
        let mut a = authority(BASE);
        a.delegations[0].domain = "personal".into();
        let got = reasons(&check(&a, &domains(), &[], None));
        assert!(got.iter().any(|x| x.contains("flow_widened")), "{got:?}");
        a.delegations[0].domain = OWNER.into();
        let got = reasons(&check(&a, &domains(), &[], None));
        assert!(
            got.iter().any(|x| x.contains("owner_not_a_destination")),
            "{got:?}"
        );
        a.delegations[0].domain = "elsewhere".into();
        let got = reasons(&check(&a, &domains(), &[], None));
        assert!(
            got.iter().any(|x| x.contains("domain_undeclared")),
            "{got:?}"
        );
    }

    #[test]
    fn limits_and_counterparts_are_checked() {
        let mut a = authority(BASE);
        a.delegations[0].window = Some(Window {
            from: "17:00".into(),
            to: "09:00".into(),
        });
        a.delegations[0].max_per_day = Some(0);
        a.delegations[0].counterparts.push(" ".into());
        let got = reasons(&check(&a, &domains(), &[], None));
        for want in ["window_invalid", "max_per_day_zero", "counterpart_empty"] {
            assert!(got.iter().any(|x| x.contains(want)), "{want}: {got:?}");
        }
        a.delegations[0].window = Some(Window {
            from: "9:00".into(),
            to: "25:00".into(),
        });
        let got = reasons(&check(&a, &domains(), &[], None));
        assert!(got.iter().any(|x| x.contains("window_invalid")), "{got:?}");
    }

    #[test]
    fn the_owner_audience_is_never_a_domain_or_a_destination() {
        let mut d = domains();
        d.insert(
            OWNER.into(),
            Domain {
                flows_to: vec![],
                class: None,
            },
        );
        let r = check(&Authority::default(), &d, &[OWNER.into()], None);
        let got = reasons(&r);
        assert!(
            got.iter()
                .any(|x| x.starts_with("domain:owner:owner_reserved")),
            "{got:?}"
        );
        assert!(
            got.iter()
                .any(|x| x.starts_with("output:owner:owner_not_a_destination")),
            "{got:?}"
        );
    }

    #[test]
    fn persona_and_capabilities_are_checked() {
        let a = authority(
            r#"
capabilities:
  - { id: a, channel: gmail, operation: read, domain: client, effect: read }
  - { id: a, channel: "", operation: read, domain: owner, effect: read }
  - { id: "A", channel: gmail, operation: read, domain: client, effect: read }
counterparts:
  - { pattern: "", domain: nowhere }
"#,
        );
        let got = reasons(&check(&a, &domains(), &[], None));
        for want in [
            "persona::persona_missing",
            "capability:a:id_duplicate",
            "capability:a:channel_or_operation_empty",
            "capability:a:owner_not_a_destination",
            "capability:A:id_invalid",
            "counterpart::pattern_empty",
            "counterpart::domain_undeclared",
        ] {
            assert!(got.iter().any(|x| x.starts_with(want)), "{want}: {got:?}");
        }
        let a = authority("persona: { represents: ' ', disclosure: 'the assistant' }\n");
        let got = reasons(&check(&a, &domains(), &[], None));
        assert!(
            got.iter().any(|x| x.contains("represents_empty")),
            "{got:?}"
        );
        assert!(
            got.iter().any(|x| x.contains("disclosure_invalid")),
            "{got:?}"
        );
        assert!(check(&Authority::default(), &domains(), &[], None).ok);
    }

    #[test]
    fn an_unknown_key_is_refused() {
        let e = serde_yaml::from_str::<Authority>("persona: { represents: o, voice: owner }\n");
        assert!(e.unwrap_err().to_string().contains("unknown field `voice`"));
    }

    #[test]
    fn an_unknown_counterpart_is_public() {
        let a = authority(BASE);
        assert_eq!(
            counterpart_domain(&a.counterparts, "Ann@Client.Example"),
            "client"
        );
        assert_eq!(
            counterpart_domain(&a.counterparts, "ann@client.example.evil"),
            "public"
        );
        assert_eq!(
            counterpart_domain(&a.counterparts, "nobody"),
            UNKNOWN_COUNTERPART
        );
        let exact = [CounterpartRule {
            pattern: "boss@x.example".into(),
            domain: "personal".into(),
        }];
        assert_eq!(counterpart_domain(&exact, "boss@x.example"), "personal");
        assert_eq!(counterpart_domain(&exact, "other@x.example"), "public");
    }

    #[test]
    fn civil_dates_follow_the_calendar() {
        assert_eq!(civil_date(0), "1970-01-01");
        assert_eq!(civil_date(20_803), "2026-12-16");
        assert_eq!(civil_date(11_016), "2000-02-29");
        assert_eq!(civil_date(-1), "1969-12-31");
        assert!(is_date(&civil_date(30_000)));
    }

    #[test]
    fn dates_are_strict() {
        assert!(is_date("2026-12-16"));
        for bad in [
            "2026-00-10",
            "2026-12-32",
            "2026/12/16",
            "2026-1-160",
            "abcd-12-16",
        ] {
            assert!(!is_date(bad), "{bad}");
        }
    }
}
