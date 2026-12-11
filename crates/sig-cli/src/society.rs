//! `sig agents society` and `sig agents osint`: agent societies and OSINT agents
//! ([`sig_agents::society`], [`sig_agents::osint_agents`]) with the host's effects: their
//! records on the Blackboard's WAL (`sig bb` sees them), the clock, the ids, and the OSINT
//! searches, made by the ported coordinator over `share/osint/providers` (`sig osint`).
//!
//! ```text
//! sig agents society create <query> [--type T] [--priority P] [--provider ID]...
//! sig agents society investigate <society> [--plan JSON] [--max N]
//! sig agents society say <society> <message> [--channel PURPOSE]... [--type T] [--priority P]
//! sig agents society record <channel> <sender> <content> [--reply-to MSG]
//! sig agents society search <query> [--society ID]... [--source S]... [--threshold X] [--limit N]
//! sig agents society history <society> [--channel C] [--agent A] [--limit N]
//! sig agents society memory <agent> <json>
//! sig agents society restore <society>
//! sig agents osint agent <role> [--capability C]... [--investigation-type T]
//! sig agents osint investigate <spec-json>
//! sig agents osint search <query> --agent ID... [--provider ID]... [--max N]
//! sig agents osint status <investigation>
//! common: --board NAME (default `default`)
//! ```
//!
//! A refusal (unknown society, channel or agent, a failed persistence) exits 10.

use serde_json::{json, Value};
use sig_agents::osint_agents as oa;
use sig_agents::prompts::Library;
use sig_agents::society::{self as so, Config, MessageOpts, Spec, SpecOptions};
use std::path::Path;
use std::time::{Instant, SystemTime, UNIX_EPOCH};

const OWNER: &str = "owner";
const USAGE: &str =
    "usage: sig agents society <create|investigate|say|record|search|history|memory|restore> | \
sig agents osint <agent|investigate|search|status> (see crates/sig-cli/src/society.rs)";

/// An OSINT search: the query, the providers by id (`None`: every live provider), the cap per
/// provider. The answer is the coordinator's, or why it failed.
pub type Search<'a> = &'a dyn Fn(&str, Option<&[String]>, Option<u64>) -> Result<Value, String>;

/// The real search: the ported coordinator over the repository's providers. An unknown
/// provider, or a search in which every provider failed, is an error.
pub fn osint_search(
    share: &Path,
) -> impl Fn(&str, Option<&[String]>, Option<u64>) -> Result<Value, String> + '_ {
    move |query, providers, max| {
        let reg = crate::osint::load(&share.join("osint/providers"))?;
        for p in providers.unwrap_or(&[]) {
            reg.get(p)?;
        }
        let opts = sig_osint::coordinator::Options {
            max_results_per_provider: max.map(|m| m as usize),
            ..Default::default()
        };
        let chosen = sig_osint::coordinator::select(&reg, providers, &opts.search_type);
        let ctx = crate::osint::host(&reg);
        let out = crate::osint::search_with(&ctx, query, chosen, opts, max);
        failed(&out).map_or(Ok(out), Err)
    }
}

/// Why a search failed: every provider it asked answered an error.
fn failed(out: &Value) -> Option<String> {
    let p = out["providers"].as_object()?;
    if p.is_empty() || p.values().any(|v| v["status"] == "ok") {
        return None;
    }
    Some(
        p.iter()
            .map(|(id, v)| format!("{id}: {}", v["error"].as_str().unwrap_or("failed")))
            .collect::<Vec<_>>()
            .join("; "),
    )
}

#[derive(Default)]
struct Args {
    positional: Vec<String>,
    flags: Vec<(String, String)>,
}

impl Args {
    fn one(&self, k: &str) -> Option<String> {
        self.flags
            .iter()
            .rev()
            .find(|(n, _)| n == k)
            .map(|(_, v)| v.clone())
    }
    fn many(&self, k: &str) -> Vec<String> {
        self.flags
            .iter()
            .filter(|(n, _)| n == k)
            .map(|(_, v)| v.clone())
            .collect()
    }
    fn number(&self, k: &str) -> Result<Option<u64>, String> {
        self.one(k)
            .map(|v| v.parse().map_err(|_| format!("--{k}: a number")))
            .transpose()
    }
    fn pos(&self, i: usize, what: &str) -> Result<String, String> {
        self.positional
            .get(i)
            .cloned()
            .ok_or(format!("{what} needed; {USAGE}"))
    }
}

const FLAGS: &[&str] = &[
    "type",
    "priority",
    "provider",
    "plan",
    "max",
    "channel",
    "reply-to",
    "society",
    "source",
    "threshold",
    "limit",
    "agent",
    "capability",
    "investigation-type",
    "board",
];

fn parse(args: &[String]) -> Result<Args, String> {
    let mut a = Args::default();
    let mut it = args.iter();
    while let Some(arg) = it.next() {
        match arg.strip_prefix("--") {
            Some(k) if FLAGS.contains(&k) => {
                let v = it.next().ok_or(format!("--{k} needs a value"))?;
                a.flags.push((k.into(), v.clone()));
            }
            Some(k) => return Err(format!("unknown option --{k}\n{USAGE}")),
            None => a.positional.push(arg.clone()),
        }
    }
    Ok(a)
}

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}

fn unique(now: i64) -> String {
    format!(
        "{}{}",
        sig_blackboard::base36(now.max(0) as u64),
        sig_blackboard::base36(std::process::id() as u64)
    )
}

fn failed_answer(e: String) -> Value {
    json!({"outcome": "failed", "error": e})
}

fn json_arg(a: &Args, i: usize, what: &str) -> Result<Value, String> {
    serde_json::from_str(&a.pos(i, what)?).map_err(|e| format!("{what}: {e}"))
}

/// `sig agents society ...` (`kind` `society`) and `sig agents osint ...` (`osint`).
pub fn main(
    home: &Path,
    share: &Path,
    kind: &str,
    args: &[String],
    search: Search,
) -> Result<Value, String> {
    let a = parse(args)?;
    let board = a.one("board").unwrap_or_else(|| "default".into());
    let cmd = a.pos(0, "a subcommand")?;
    let cfg = Config::builtin();
    let lib = Library::builtin();
    let now = now_ms();
    let on_board = |f: &mut dyn FnMut(
        &mut sig_blackboard::Board<sig_blackboard::store::MemoryStore>,
    ) -> Result<Value, String>| {
        crate::bb::with_board(home, share, &board, |b| Ok(f(b)))?.or_else(|e| Ok(failed_answer(e)))
    };
    match (kind, cmd.as_str()) {
        ("society", "create") => {
            let query = a.pos(1, "a query")?;
            let providers = a.many("provider");
            let o = SpecOptions {
                society_type: a.one("type"),
                priority: a.one("priority"),
                providers: (!providers.is_empty()).then_some(providers),
                semantic_search: None,
            };
            let spec = Spec::new(&cfg, &query, &o);
            let id = format!("{}_{}", spec.society_type, unique(now));
            on_board(&mut |b| {
                so::create(b, &cfg, &lib, spec.clone(), &id, OWNER, now).map(|s| json!(s))
            })
        }
        ("society", "investigate") => {
            let id = a.pos(1, "a society id")?;
            let plan: Value = match a.one("plan") {
                Some(p) => serde_json::from_str(&p).map_err(|e| format!("--plan: {e}"))?,
                None => json!({}),
            };
            let max = a.number("max")?.or(Some(50));
            let soc = crate::bb::with_board(home, share, &board, |b| {
                Ok(so::society(b, &id, OWNER, now))
            })?;
            let soc = match soc {
                Ok(s) => s,
                Err(e) => return Ok(failed_answer(e)),
            };
            let started = Instant::now();
            let result = search(
                &soc.investigation_spec.query,
                Some(&soc.investigation_spec.providers),
                max,
            );
            let took = started.elapsed().as_millis() as i64;
            on_board(&mut |b| {
                so::investigate(b, &soc, &plan, result.clone(), took, OWNER, now_ms())
            })
        }
        ("society", "say") => {
            let id = a.pos(1, "a society id")?;
            let message = a.pos(2, "a message")?;
            let mut channels = a.many("channel");
            if channels.is_empty() {
                channels.push("coordination".into());
            }
            let t = a.one("type").unwrap_or_else(|| "coordination".into());
            let p = a.one("priority").unwrap_or_else(|| "medium".into());
            on_board(&mut |b| {
                let s = so::society(b, &id, OWNER, now)?;
                so::communicate(b, &s, &message, &channels, &t, &p, OWNER, now)
                    .map(|m| json!({"messages": m}))
            })
        }
        ("society", "record") => {
            let (channel, sender, content) = (
                a.pos(1, "a channel")?,
                a.pos(2, "a sender")?,
                a.pos(3, "content")?,
            );
            let o = MessageOpts {
                reply_to: a.one("reply-to"),
                ..Default::default()
            };
            on_board(&mut |b| so::record_message(b, &channel, &sender, &content, &o, OWNER, now))
        }
        ("society", "search") => {
            let query = a.pos(1, "a query")?;
            let req = a.many("source");
            let sources = so::sources(&cfg, (!req.is_empty()).then_some(req.as_slice()))?;
            let societies = a.many("society");
            let threshold = match a.one("threshold") {
                Some(t) => t.parse::<f64>().map_err(|_| "--threshold: a number")?,
                None => cfg.search.similarity_threshold,
            };
            let limit = a.number("limit")?.map_or(cfg.search.limit, |l| l as usize);
            let mut out = serde_json::Map::new();
            let (found, providers) = crate::bb::with_board(home, share, &board, |b| {
                Ok((
                    so::search_recorded(b, &cfg, &query, &societies, threshold, limit, OWNER, now),
                    so::providers_of(b, &societies, OWNER, now),
                ))
            })?;
            if sources.iter().any(|s| s == "irc_messages") {
                out.insert("irc_messages".into(), json!(found));
            }
            if sources.iter().any(|s| s == "osint_data") {
                // without societies no provider is named, and nothing is searched
                let results = if providers.is_empty() {
                    vec![]
                } else {
                    match search(&query, Some(&providers), Some(limit as u64)) {
                        Ok(r) => r["results"].as_array().cloned().unwrap_or_default(),
                        Err(e) => return Ok(failed_answer(format!("osint_data: {e}"))),
                    }
                };
                out.insert(
                    "osint_data".into(),
                    json!(results.into_iter().take(limit).collect::<Vec<_>>()),
                );
            }
            Ok(Value::Object(out))
        }
        ("society", "history") => {
            let id = a.pos(1, "a society id")?;
            let limit = a.number("limit")?.map_or(cfg.history.limit, |l| l as usize);
            let (ch, ag) = (a.one("channel"), a.one("agent"));
            on_board(&mut |b| {
                Ok(json!(so::history(
                    b,
                    &id,
                    limit,
                    ch.as_deref(),
                    ag.as_deref(),
                    OWNER,
                    now
                )))
            })
        }
        ("society", "memory") => {
            let agent = a.pos(1, "an agent id")?;
            let update = json_arg(&a, 2, "a memory update")?;
            on_board(&mut |b| so::update_agent_memory(b, &agent, &update, OWNER, now))
        }
        ("society", "restore") => {
            let id = a.pos(1, "a society id")?;
            on_board(&mut |b| so::restore(b, &cfg, &id, OWNER, now))
        }
        ("osint", "agent") => {
            let role = a.pos(1, "a role")?;
            let id = format!("osint_{role}_{}", unique(now));
            let caps = a.many("capability");
            let t = a
                .one("investigation-type")
                .unwrap_or_else(|| "general".into());
            on_board(&mut |b| oa::create_agent(b, &lib, &id, &role, &caps, &t, OWNER, now))
        }
        ("osint", "investigate") => {
            let spec = json_arg(&a, 1, "an investigation spec")?;
            let id = format!("inv_{}", unique(now));
            let mut k = 0;
            on_board(&mut |b| {
                oa::start_investigation(
                    b,
                    &lib,
                    &id,
                    &spec,
                    |role| {
                        k += 1;
                        format!("osint_{role}_{}_{k}", unique(now))
                    },
                    OWNER,
                    now,
                )
            })
        }
        ("osint", "search") => {
            let query = a.pos(1, "a query")?;
            let agents = a.many("agent");
            if agents.is_empty() {
                return Err(format!("--agent needed\n{USAGE}"));
            }
            let providers = a.many("provider");
            let named = (!providers.is_empty()).then_some(providers.as_slice());
            let max = a.number("max")?.or(Some(50));
            // every agent searches from its own perspective, as each did in its own task
            let answers: Vec<Result<Value, String>> =
                agents.iter().map(|_| search(&query, named, max)).collect();
            on_board(&mut |b| oa::enhanced_search(b, &json!(query), &agents, &answers, OWNER, now))
        }
        ("osint", "status") => {
            let id = a.pos(1, "an investigation id")?;
            on_board(&mut |b| oa::investigation_status(b, &id, OWNER, now))
        }
        _ => Err(USAGE.into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(home: &Path, kind: &str, args: &[&str], search: Search) -> Value {
        let share = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../share");
        let args: Vec<String> = args.iter().map(|s| s.to_string()).collect();
        main(home, &share, kind, &args, search).unwrap()
    }

    fn hits(_: &str, providers: Option<&[String]>, _: Option<u64>) -> Result<Value, String> {
        Ok(
            json!({"results": [{"id": "1", "name": "Acme AI s.r.o.", "semantic_score": 0.9}],
                  "providers": providers}),
        )
    }

    fn down(_: &str, _: Option<&[String]>, _: Option<u64>) -> Result<Value, String> {
        Err("ares: connection refused".into())
    }

    #[test]
    fn a_society_investigates_through_the_search_and_its_records_persist() {
        let tmp = tempfile::tempdir().unwrap();
        let h = tmp.path();
        let s = run(
            h,
            "society",
            &["create", "Acme AI", "--provider", "ares"],
            &hits,
        );
        let id = s["society_id"].as_str().unwrap().to_string();
        assert!(id.starts_with("osint_investigation_"));
        let r = run(
            h,
            "society",
            &["investigate", &id, "--plan", r#"{"phases": ["x"]}"#],
            &hits,
        );
        assert_eq!(r["intelligence_summary"]["semantic_matches"], 1);
        assert_eq!(r["key_findings"], json!(["Acme AI s.r.o."]));
        let r = run(h, "society", &["investigate", &id], &down);
        assert_eq!(
            r["intelligence_summary"]["search_error"],
            "ares: connection refused"
        );
        let said = run(
            h,
            "society",
            &[
                "say",
                &id,
                "focus",
                "--channel",
                "analysis",
                "--priority",
                "high",
            ],
            &hits,
        );
        assert_eq!(said["messages"][0]["metadata"]["priority"], "high");
        let found = run(h, "society", &["search", "focus", "--society", &id], &hits);
        assert_eq!(found["irc_messages"][0]["message"]["content"], "focus");
        assert_eq!(found["osint_data"][0]["name"], "Acme AI s.r.o.");
        let none = run(
            h,
            "society",
            &["search", "focus", "--source", "osint_data"],
            &down,
        );
        assert_eq!(none["osint_data"], json!([]));
        let fails = run(
            h,
            "society",
            &[
                "search",
                "focus",
                "--society",
                &id,
                "--source",
                "osint_data",
            ],
            &down,
        );
        assert_eq!(fails["outcome"], "failed");
        let hist = run(h, "society", &["history", &id, "--limit", "2"], &hits);
        assert_eq!(
            hist.as_object()
                .unwrap()
                .values()
                .map(|v| v.as_array().unwrap().len())
                .sum::<usize>(),
            2
        );
        let mem = run(
            h,
            "society",
            &["memory", &format!("{id}_reporter"), r#"{"k": 1}"#],
            &hits,
        );
        assert_eq!(mem["memory_context"]["k"], 1);
        let restored = run(h, "society", &["restore", &id], &hits);
        assert_eq!(restored["irc_channels"].as_array().unwrap().len(), 4);
        let ch = format!("#{id}_analysis");
        let rec = run(h, "society", &["record", &ch, "ann", "hello"], &hits);
        assert_eq!(rec["sender_id"], "ann");
        let gone = run(h, "society", &["investigate", "nope"], &hits);
        assert_eq!(gone["error"], "Society not found");
    }

    #[test]
    fn osint_agents_investigate_and_search() {
        let tmp = tempfile::tempdir().unwrap();
        let h = tmp.path();
        let a = run(
            h,
            "osint",
            &["agent", "threat_analyst", "--capability", "risk_scoring"],
            &hits,
        );
        let aid = a["agent_id"].as_str().unwrap().to_string();
        let c = run(
            h,
            "osint",
            &["investigate", r#"{"type": "threat_analysis"}"#],
            &hits,
        );
        assert_eq!(c["agents"].as_array().unwrap().len(), 3);
        assert!(c["agents"]
            .as_array()
            .unwrap()
            .iter()
            .any(|x| x["agent_id"] == aid.as_str()));
        let st = run(
            h,
            "osint",
            &["status", c["investigation_id"].as_str().unwrap()],
            &hits,
        );
        assert_eq!(st["findings"], 0);
        let r = run(
            h,
            "osint",
            &["search", "Acme", "--agent", &aid, "--provider", "ares"],
            &hits,
        );
        assert_eq!(
            r["agent_results"][0]["results"]["providers"],
            json!(["ares"])
        );
        let f = run(h, "osint", &["search", "Acme", "--agent", &aid], &down);
        assert_eq!(f["error"], "no_successful_searches");
    }

    #[test]
    fn bad_input_is_refused() {
        let tmp = tempfile::tempdir().unwrap();
        let share = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../share");
        let bad = |kind: &str, args: &[&str]| {
            let args: Vec<String> = args.iter().map(|s| s.to_string()).collect();
            main(tmp.path(), &share, kind, &args, &hits).unwrap_err()
        };
        assert!(bad("society", &["create"]).contains("a query needed"));
        assert!(bad("society", &["create", "q", "--colour", "x"]).contains("--colour"));
        assert!(bad("society", &["create", "q", "--type"]).contains("needs a value"));
        assert!(bad("society", &["investigate", "x", "--plan", "{"]).contains("--plan"));
        assert!(bad("society", &["search", "q", "--source", "email"]).contains("Cannot search"));
        assert!(bad("society", &["search", "q", "--threshold", "x"]).contains("--threshold"));
        assert!(bad("society", &["history", "x", "--limit", "x"]).contains("--limit"));
        assert!(bad("society", &["memory", "a", "{"]).contains("a memory update"));
        assert!(bad("osint", &["search", "q"]).contains("--agent needed"));
        assert!(bad("osint", &["nope"]).contains("usage"));
    }

    #[test]
    fn a_search_fails_only_when_every_provider_failed() {
        assert_eq!(failed(&json!({"providers": {}})), None);
        assert_eq!(
            failed(&json!({"providers": {"a": {"status": "ok"}, "b": {"status": "error"}}})),
            None
        );
        assert_eq!(
            failed(
                &json!({"providers": {"a": {"status": "error", "error": "down"}, "b": {"status": "timeout"}}})
            ),
            Some("a: down; b: failed".into())
        );
        let share = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../share");
        let s = osint_search(&share);
        assert!(s("q", Some(&["no_such_provider".into()]), None)
            .unwrap_err()
            .contains("no_such_provider"));
        // a stub answers without the network
        assert_eq!(
            s("q", Some(&["bisnode".into()]), Some(5)).unwrap()["results"],
            json!([])
        );
    }
}
