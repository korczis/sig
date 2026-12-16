//! One run of an intent. Everything specific to an intent is data and script under
//! `share/intents/<kind>.{yaml,rhai}`; this file is generic:
//!
//! 1. the owner's grant for the kind (none: refused before anything runs);
//! 2. the manifest's step graph ordered by AlgoGlyph's topological sort over MCP, the answer
//!    verified independently by `sig_core::plan::verify`;
//! 3. each step run in that order as the Rhai function of the same name (dots become `_`),
//!    with host functions that hold the facts and the draft and enforce the policy, so a
//!    script orders work but cannot bypass a read or flow decision;
//! 4. every invocation and decision recorded as evidence; a task Majordomus started is always
//!    finished, with the outcome that happened.

use crate::config::{self, Config};
use crate::host::{self, algoglyph, majordomus, Evidence, Ran};
use crate::know::{self, ask};
use rhai::{Dynamic, Engine, Map, Scope};
use serde::Deserialize;
use serde_json::{json, Value};
use sig_core::authority::Effect;
use sig_core::{plan, policy, Fact};
use std::cell::RefCell;
use std::path::{Path, PathBuf};
use std::rc::Rc;

/// How many facts an answering intent's reply cites at most.
const ANSWER_FACTS: usize = 5;

#[derive(Debug, Clone, Deserialize)]
pub struct Intent {
    pub kind: String,
    pub summary: String,
    /// Domains the intent asks to read; the owner's grant narrows them.
    pub read: Vec<String>,
    /// The output (by name in the private configuration) the result goes to.
    pub output: String,
    /// The Majordomus task: its title and its write scope (`{run}` is the run id).
    pub task: String,
    pub scope: Vec<String>,
    pub script: String,
    pub steps: Vec<StepSpec>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct StepSpec {
    pub id: String,
    #[serde(default)]
    pub requires: Vec<String>,
}

pub fn load_intent(share: &Path, kind: &str) -> Result<Intent, String> {
    if !kind
        .chars()
        .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '.' || c == '_')
    {
        return Err(format!("intent_kind_invalid: {kind}"));
    }
    let path = share.join("intents").join(format!("{kind}.yaml"));
    let text =
        std::fs::read_to_string(&path).map_err(|e| format!("intent_unknown: {kind} ({e})"))?;
    let intent: Intent = serde_yaml::from_str(&text).map_err(|e| format!("intent_invalid: {e}"))?;
    if intent.kind != kind {
        return Err(format!(
            "intent_invalid: {} declares kind {}",
            path.display(),
            intent.kind
        ));
    }
    Ok(intent)
}

/// The host state behind the Rhai functions.
struct Host {
    cfg: Config,
    home: PathBuf,
    run: String,
    intent: Intent,
    /// The run's text: the request, or the question an answering intent is asked.
    text: String,
    readable: Vec<String>,
    ev: Evidence,
    ledger: PathBuf,
    scope: Vec<String>,
    facts: Vec<Fact>,
    draft: Option<(String, Vec<Fact>)>,
    task: Option<String>,
    finished: bool,
}

impl Host {
    fn mj(&self) -> String {
        self.cfg.capabilities.majordomus.command.clone()
    }
    fn outbox(&self) -> String {
        format!("outbox/{}", self.run)
    }
    fn verify_command(&self) -> String {
        format!("shasum -a 256 -c {}/draft.sha256", self.outbox())
    }
    fn note(&self, outcome: &str, state: &str) -> PathBuf {
        let p = self
            .home
            .join("notes")
            .join(format!("{}-{outcome}.md", self.run));
        let _ = std::fs::create_dir_all(p.parent().unwrap());
        // Majordomus asks every outcome for its sections: Objective, Current State and Next
        // Action for completed, Reason for failed (lib/finish.sh, mj_validate_note).
        let body = format!(
            "# Objective\n{}: {}\n\n# Current State\n{state}\n\n# Reason\n{outcome}: {state}\n\n\
             # Next Action\n{}\n",
            self.intent.kind,
            self.intent.summary,
            "The owner reviews the draft; nothing is sent without approval."
        );
        let _ = std::fs::write(&p, body);
        p
    }
    fn record_ran(&self, step: &str, r: &Ran) {
        let mut v = r.evidence();
        v["step"] = json!(step);
        v["outcome"] = json!(if r.ok() { "ok" } else { "refused" });
        self.ev.record(v);
    }

    fn read_sources(&mut self) -> i64 {
        for s in self.cfg.sources.clone() {
            let decision =
                policy::authorize_read(&self.cfg.domains, &self.readable, &s.id, &s.domain);
            let base = json!({"step": "sources.read", "source": s.id, "domain": s.domain});
            if let policy::Decision::Deny { reason } = decision {
                self.ev
                    .record(merge(base, json!({"outcome": "denied", "reason": reason})));
                continue;
            }
            match obtain(&s) {
                Ok(fact) => {
                    let mut e =
                        json!({"outcome": "ok", "fact": fact.key, "obtained": fact.obtained});
                    if let Some(d) = &fact.digest {
                        e["output_sha256"] = json!(d);
                    }
                    self.ev.record(merge(base, e));
                    self.facts.push(fact);
                }
                Err(reason) => {
                    self.ev
                        .record(merge(base, json!({"outcome": "error", "reason": reason})));
                }
            }
        }
        self.facts.len() as i64
    }

    fn compose(&mut self) -> Result<(), String> {
        let out = self.output()?;
        let used_domains: Vec<String> = self.facts.iter().map(|f| f.domain.clone()).collect();
        let template_rel = self
            .cfg
            .templates
            .get(&self.intent.kind)
            .ok_or_else(|| format!("template_missing for {}", self.intent.kind))?;
        let template = std::fs::read_to_string(self.home.join(template_rel))
            .map_err(|e| format!("template_unreadable: {e}"))?;
        let (text, used) = sig_core::draft::compose(&template, &self.facts)
            .map_err(|missing| format!("facts_missing: {}", missing.join(",")))?;
        // The flow is judged on the facts the text actually uses.
        let used_domains_in_text: Vec<String> = used.iter().map(|f| f.domain.clone()).collect();
        let decision =
            policy::authorize_flow(&self.cfg.domains, &used_domains_in_text, &out.domain);
        self.ev
            .record(json!({"step": "policy.flow", "output": self.intent.output,
            "output_domain": out.domain, "fact_domains": used_domains_in_text,
            "retrieved_domains": used_domains, "decision": decision}));
        if let policy::Decision::Deny { reason } = decision {
            return Err(reason);
        }
        self.draft = Some((text, used));
        Ok(())
    }

    /// The facts for the run's question from the knowledge index: only layers the grant lets
    /// the intent read and whose domain flows to the output's (`know::ask`); every refused
    /// domain is evidence. The facts are kept for the reply, each citing its file.
    fn ask(&mut self) -> Result<(usize, usize), String> {
        let out = self.output()?;
        let idx = know::index::read(&self.home)?;
        let bound = ask::Bound {
            domains: &self.cfg.domains,
            audience: &out.domain,
            readable: Some(&self.readable),
        };
        let answer = ask::ask(&bound, &idx, &self.text, ANSWER_FACTS)?;
        self.ev.record(ask::evidence("know.ask", &answer));
        self.facts = answer
            .facts
            .iter()
            .map(|f| Fact {
                key: format!("fact_{}", f.rank),
                value: sig_core::draft::sanitize(&f.fact),
                source: f.path.clone(),
                domain: f.domain.clone(),
                obtained: "indexed".into(),
                digest: None,
            })
            .collect();
        Ok((self.facts.len(), answer.refused.len()))
    }

    /// The reply: the owner's template with `{{question}}` (the question, sanitised) and
    /// `{{facts}}` (one numbered line per fact, ending with the file it comes from). The flow
    /// of every cited fact to the output's domain is judged again before anything is kept.
    fn compose_reply(&mut self) -> Result<(), String> {
        let out = self.output()?;
        if self.facts.is_empty() {
            return Err("no_facts: nothing to answer from".into());
        }
        let template_rel = self
            .cfg
            .templates
            .get(&self.intent.kind)
            .ok_or_else(|| format!("template_missing for {}", self.intent.kind))?;
        let template = std::fs::read_to_string(self.home.join(template_rel))
            .map_err(|e| format!("template_unreadable: {e}"))?;
        let unknown: Vec<String> = sig_core::draft::placeholders(&template)
            .into_iter()
            .filter(|k| k != "question" && k != "facts")
            .collect();
        if !unknown.is_empty() {
            return Err(format!(
                "template_placeholder_unknown: {}",
                unknown.join(",")
            ));
        }
        let domains: Vec<String> = self.facts.iter().map(|f| f.domain.clone()).collect();
        let decision = policy::authorize_flow(&self.cfg.domains, &domains, &out.domain);
        self.ev
            .record(json!({"step": "policy.flow", "output": self.intent.output,
            "output_domain": out.domain, "fact_domains": domains, "decision": decision}));
        if let policy::Decision::Deny { reason } = decision {
            return Err(reason);
        }
        let lines: Vec<String> = self
            .facts
            .iter()
            .enumerate()
            .map(|(i, f)| format!("{}. {} ({})", i + 1, f.value, f.source))
            .collect();
        let text = template
            .replace("{{question}}", &sig_core::draft::sanitize(&self.text))
            .replace("{{facts}}", &lines.join("\n"));
        self.draft = Some((text, self.facts.clone()));
        Ok(())
    }

    fn output(&self) -> Result<config::Output, String> {
        self.cfg
            .outputs
            .get(&self.intent.output)
            .cloned()
            .ok_or_else(|| format!("output_undeclared: {}", self.intent.output))
    }

    fn write_draft(&mut self) -> Result<String, String> {
        let (text, used) = self.draft.clone().ok_or("no draft composed")?;
        let out = self.output()?;
        let dir = self.ledger.join(self.outbox());
        std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
        let payload = json!({
            "channel_id": out.channel_id,
            "message": text,
            "approved": false,
            "domain": out.domain,
            "intent": self.intent.kind,
            "facts": used.iter().map(|f| json!({"key": f.key, "source": f.source,
                "domain": f.domain, "obtained": f.obtained})).collect::<Vec<_>>(),
        });
        let bytes = serde_json::to_vec_pretty(&payload).unwrap();
        let rel = format!("{}/draft.json", self.outbox());
        std::fs::write(self.ledger.join(&rel), &bytes).map_err(|e| e.to_string())?;
        let digest = sig_core::sha256_hex(&bytes);
        std::fs::write(dir.join("draft.sha256"), format!("{digest}  {rel}\n"))
            .map_err(|e| e.to_string())?;
        self.ev
            .record(json!({"step": "draft.write", "outcome": "ok", "path": rel,
            "sha256": digest, "approved": false}));
        Ok(rel)
    }
}

fn merge(mut a: Value, b: Value) -> Value {
    if let (Value::Object(x), Value::Object(y)) = (&mut a, b) {
        x.extend(y);
    }
    a
}

fn obtain(s: &config::SourceSpec) -> Result<Fact, String> {
    let fact = |value: String, obtained: &str, digest: Option<String>| Fact {
        key: s.fact.clone(),
        value,
        source: s.id.clone(),
        domain: s.domain.clone(),
        obtained: obtained.into(),
        digest,
    };
    match s.kind.as_str() {
        "asserted" => s
            .value
            .clone()
            .map(|v| fact(v, "asserted", None))
            .ok_or("no value".into()),
        "command" if !s.command.is_empty() => {
            let argv: Vec<String> = s
                .command
                .iter()
                .map(|a| config::expand(a).to_string_lossy().into_owned())
                .collect();
            let r = host::run(&argv[0], &argv[1..], Path::new("/"));
            if !r.ok() {
                return Err(format!("exit_status {}", r.exit));
            }
            let value = match &s.pattern {
                None => r.output.trim().to_string(),
                Some(p) => regex::Regex::new(p)
                    .map_err(|e| e.to_string())?
                    .captures(&r.output)
                    .and_then(|c| c.get(1))
                    .map(|m| m.as_str().to_string())
                    .ok_or("pattern_not_matched")?,
            };
            Ok(fact(
                value,
                "command",
                Some(sig_core::sha256_hex(r.output.as_bytes())),
            ))
        }
        other => Err(format!("source_kind_invalid: {other}")),
    }
}

fn map(pairs: &[(&str, Dynamic)]) -> Map {
    pairs
        .iter()
        .map(|(k, v)| ((*k).into(), v.clone()))
        .collect()
}

/// Order the manifest's steps with AlgoGlyph and verify the order. Returns step ids in order.
pub fn plan_steps(cfg: &Config, intent: &Intent, ev: &Evidence) -> Result<Vec<String>, String> {
    let steps: Vec<plan::Step> = intent
        .steps
        .iter()
        .map(|s| (s.id.clone(), s.requires.clone()))
        .collect();
    let edges = plan::edges(&steps)?;
    let cap = &cfg.capabilities.algoglyph;
    if let Some(m) = &cap.manifest {
        match algoglyph::verify_install(&config::expand(m)) {
            Ok(v) => ev.record(
                json!({"step": "algoglyph.install_verified", "outcome": "ok", "install": v}),
            ),
            Err(e) => {
                ev.record(json!({"step": "algoglyph.install_verified", "outcome": "refused", "reason": e}));
                return Err(e);
            }
        };
    }
    let args: Vec<String> = cap
        .args
        .iter()
        .map(|a| config::expand(a).to_string_lossy().into_owned())
        .collect();
    let request = json!({"vertices": steps.len(), "edges": edges});
    let call = algoglyph::call(
        &config::expand(&cap.command).to_string_lossy(),
        &args,
        algoglyph::TOPOLOGICAL_SORT,
        request.clone(),
    );
    let (server, result) = match call {
        Ok(x) => x,
        Err(e) => {
            ev.record(
                json!({"step": "algoglyph.call", "tool": algoglyph::TOPOLOGICAL_SORT,
                "outcome": "error", "reason": e}),
            );
            return Err(e);
        }
    };
    let order: Vec<usize> = result["order"]
        .as_array()
        .map(|a| {
            a.iter()
                .filter_map(|x| x.as_u64().map(|n| n as usize))
                .collect()
        })
        .unwrap_or_default();
    let verified = if result["acyclic"] == json!(false) {
        Err(format!("cycle: {}", result["cycle"]))
    } else {
        plan::verify(&order, steps.len(), &edges)
    };
    let names: Vec<String> = order
        .iter()
        .filter_map(|&i| steps.get(i).map(|s| s.0.clone()))
        .collect();
    ev.record(json!({
        "step": "algoglyph.call", "tool": algoglyph::TOPOLOGICAL_SORT, "server": server,
        "request": request, "request_sha256": sig_core::sha256_hex(request.to_string().as_bytes()),
        "result": {"order": result["order"], "acyclic": result["acyclic"],
                   "backward": result["backward"], "edges_examined": result["edges_examined"]},
        "result_sha256": sig_core::sha256_hex(result.to_string().as_bytes()),
        "independent_check": match &verified { Ok(()) => json!("pass"), Err(e) => json!(e) },
        "order_names": names,
        "outcome": if verified.is_ok() { "ok" } else { "refused" },
    }));
    verified.map(|_| names)
}

/// Run one intent end to end. Returns the summary; the evidence file holds every step.
pub fn run(home: &Path, kind: &str, text: &str) -> Result<Value, String> {
    let cfg = config::load(home)?;
    let run_id = host::run_id();
    let ev = Evidence::open(home, &run_id);
    let intent = match load_intent(&cfg.share_dir(), kind) {
        Ok(i) => i,
        Err(e) => {
            ev.record(json!({"step": "intent", "outcome": "refused", "reason": e}));
            return Err(e);
        }
    };
    ev.record(json!({"step": "identity", "outcome": "ok", "identity": cfg.identity.handle}));
    ev.record(json!({"step": "intent", "outcome": "ok", "kind": kind,
        "text_sha256": sig_core::sha256_hex(text.as_bytes()), "read_requested": intent.read}));

    let Some(granted) = cfg.grants.get(kind) else {
        let reason = format!("no_grant: {kind}");
        ev.record(json!({"step": "policy.grant", "outcome": "denied", "reason": reason}));
        return Err(reason);
    };
    let readable = policy::effective_read(&cfg.domains, &intent.read, granted);
    ev.record(
        json!({"step": "policy.grant", "outcome": "ok", "granted": granted, "readable": readable}),
    );

    let order = plan_steps(&cfg, &intent, &ev)?;

    let ledger = home.join("ledger");
    match majordomus::ensure_ledger(&cfg.capabilities.majordomus.command, &ledger) {
        Ok(steps) => steps.iter().for_each(|r| {
            let mut v = r.evidence();
            v["step"] = json!("ledger.ensure");
            v["outcome"] = json!("ok");
            ev.record(v);
        }),
        Err(r) => {
            let mut v = r.evidence();
            v["step"] = json!("ledger.ensure");
            v["outcome"] = json!("refused");
            ev.record(v);
            return Err("ledger could not be created".into());
        }
    }

    let script_path = cfg.share_dir().join("intents").join(&intent.script);
    let script = std::fs::read_to_string(&script_path).map_err(|e| format!("script: {e}"))?;
    let scope = intent
        .scope
        .iter()
        .map(|s| s.replace("{run}", &run_id))
        .collect();
    let host = Rc::new(RefCell::new(Host {
        cfg,
        home: home.to_path_buf(),
        run: run_id.clone(),
        intent,
        text: text.to_string(),
        readable,
        ev: ev.clone(),
        ledger,
        scope,
        facts: vec![],
        draft: None,
        task: None,
        finished: false,
    }));

    let engine = engine(&host);
    let ast = engine
        .compile(&script)
        .map_err(|e| format!("script: {e}"))?;
    let mut scope = Scope::new();
    let mut ctx = Dynamic::from_map(map(&[
        ("run", run_id.clone().into()),
        ("kind", kind.into()),
    ]));
    let mut failure = None;
    for step in &order {
        let f = step.replace('.', "_");
        if !ast.iter_functions().any(|m| m.name == f) {
            failure = Some(format!("step {step} has no Rhai function {f}"));
            break;
        }
        match engine.call_fn::<Dynamic>(&mut scope, &ast, &f, (ctx.clone(),)) {
            Ok(next) => {
                ctx = next;
                ev.record(json!({"step": format!("rhai.{step}"), "outcome": "ok"}));
            }
            Err(e) => {
                let reason = e.to_string();
                ev.record(
                    json!({"step": format!("rhai.{step}"), "outcome": "failed", "reason": reason}),
                );
                failure = Some(reason);
                break;
            }
        }
    }

    // A task Majordomus started is always closed, with what happened.
    let h = host.borrow();
    if h.task.is_some() && !h.finished {
        let state = failure.clone().unwrap_or_default();
        let r = majordomus::finish(
            &h.mj(),
            &h.ledger,
            "failed",
            &h.verify_command(),
            &h.note("failed", &state),
        );
        h.record_ran("majordomus.finish", &r);
    }
    let outcome = if failure.is_none() {
        "completed"
    } else {
        "failed"
    };
    let summary = json!({
        "run": run_id, "kind": kind, "outcome": outcome, "failure": failure,
        "majordomus_task": h.task, "order": order,
        "draft": h.ledger.join(h.outbox()).join("draft.json"),
        "evidence": h.ev.path,
    });
    h.ev.record(json!({"step": "run", "outcome": outcome, "failure": summary["failure"]}));
    Ok(sig_core::redact::value(
        &summary,
        std::env::var("HOME").ok().as_deref(),
    ))
}

/// Every host function the Rhai engine offers an intent, with its effect (ADR 0009): `read`
/// reads, `draft` writes only SIG's own home (the outbox, the ledger, the evidence). No `act`
/// function exists until rule `project.sig-acts-only-within-delegation` is in force (I049), and
/// then only one that calls `delegation.judge` first.
pub const HOST_FUNCTIONS: &[(&str, Effect)] = &[
    ("read_sources", Effect::Read),
    ("ask_knowledge", Effect::Read),
    ("mj_start", Effect::Draft),
    ("compose_draft", Effect::Draft),
    ("compose_reply", Effect::Draft),
    ("write_draft", Effect::Draft),
    ("mj_finish", Effect::Draft),
    ("mj_commit", Effect::Draft),
];

/// The name under which a host function is registered: it must be declared in
/// [`HOST_FUNCTIONS`] with an effect that needs no Delegation, or the engine is never built.
fn host_fn(name: &'static str) -> &'static str {
    declared(HOST_FUNCTIONS, name)
}

fn declared(table: &[(&str, Effect)], name: &'static str) -> &'static str {
    match table.iter().find(|(n, _)| *n == name) {
        Some((_, Effect::Act)) => {
            panic!("{name}: an act host function needs delegation.judge (rule I049)")
        }
        Some(_) => name,
        None => panic!("{name}: a host function must declare its effect in HOST_FUNCTIONS"),
    }
}

fn engine(host: &Rc<RefCell<Host>>) -> Engine {
    let mut e = Engine::new();
    e.set_max_operations(200_000);
    e.disable_symbol("eval");

    let h = host.clone();
    e.register_fn(host_fn("read_sources"), move || {
        h.borrow_mut().read_sources()
    });

    let h = host.clone();
    e.register_fn(host_fn("mj_start"), move || -> Map {
        let mut s = h.borrow_mut();
        let title = s.intent.task.replace("{run}", &s.run);
        let r = majordomus::start(&s.mj(), &s.ledger, &title, &s.scope);
        s.record_ran("majordomus.start", &r);
        s.task = majordomus::task_id(&r);
        map(&[
            ("exit", (r.exit as i64).into()),
            ("task", s.task.clone().unwrap_or_default().into()),
        ])
    });

    let h = host.clone();
    e.register_fn(host_fn("compose_draft"), move || -> Map {
        match h.borrow_mut().compose() {
            Ok(()) => map(&[("ok", true.into())]),
            Err(reason) => map(&[("ok", false.into()), ("reason", reason.into())]),
        }
    });

    let h = host.clone();
    e.register_fn(host_fn("ask_knowledge"), move || -> Map {
        match h.borrow_mut().ask() {
            Ok((facts, refused)) => map(&[
                ("ok", true.into()),
                ("facts", (facts as i64).into()),
                ("refused", (refused as i64).into()),
            ]),
            Err(reason) => map(&[("ok", false.into()), ("reason", reason.into())]),
        }
    });

    let h = host.clone();
    e.register_fn(host_fn("compose_reply"), move || -> Map {
        match h.borrow_mut().compose_reply() {
            Ok(()) => map(&[("ok", true.into())]),
            Err(reason) => map(&[("ok", false.into()), ("reason", reason.into())]),
        }
    });

    let h = host.clone();
    e.register_fn(host_fn("write_draft"), move || -> Map {
        match h.borrow_mut().write_draft() {
            Ok(path) => map(&[("ok", true.into()), ("path", path.into())]),
            Err(reason) => map(&[("ok", false.into()), ("reason", reason.into())]),
        }
    });

    let h = host.clone();
    e.register_fn(host_fn("mj_finish"), move || -> Map {
        let mut s = h.borrow_mut();
        let note = s.note(
            "completed",
            "Draft composed from policy-cleared facts and written to the outbox.",
        );
        let r = majordomus::finish(&s.mj(), &s.ledger, "completed", &s.verify_command(), &note);
        s.record_ran("majordomus.finish", &r);
        s.finished = r.ok();
        map(&[("exit", (r.exit as i64).into())])
    });

    let h = host.clone();
    e.register_fn(host_fn("mj_commit"), move || -> Map {
        let s = h.borrow();
        let r = majordomus::commit(
            &s.ledger,
            &[s.outbox()],
            &format!("sig: {} {}", s.intent.kind, s.run),
        );
        s.record_ran("ledger.commit", &r);
        map(&[("exit", (r.exit as i64).into())])
    });
    e
}

#[cfg(test)]
mod tests {
    //! The answering host functions without Majordomus or AlgoGlyph: an invented index in a
    //! temporary home, the example configuration, and the functions called through Rhai as the
    //! intent's script calls them. `tests/e2e.rs` runs the whole intent with both.

    use super::*;
    use crate::know::index::{Body, Entry, Index, Layer};

    const SHARE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../share");

    fn layer(repo: &str, domain: &str, marker: &str) -> Layer {
        let doc = format!(
            "---\nid: {marker}\ntitle: Receptionist {marker}\n\
             description: The receptionist answers with {marker}.\n---\n"
        );
        Layer {
            root: "/r".into(),
            repo: repo.into(),
            domain: domain.into(),
            records: vec![Entry {
                domain: domain.into(),
                record: sig_core::know::parse(".ai/repo/README.md", &doc).unwrap(),
            }],
            ..Default::default()
        }
    }

    /// A home with the example configuration and template, and an index of a public, a
    /// personal and a client layer.
    fn host(home: &Path, template: &str) -> Rc<RefCell<Host>> {
        let cfg: Config = serde_yaml::from_str(
            &std::fs::read_to_string(Path::new(SHARE).join("config.example.yaml")).unwrap(),
        )
        .unwrap();
        std::fs::create_dir_all(home.join("templates")).unwrap();
        std::fs::write(home.join("templates/receptionist.answer.md"), template).unwrap();
        let body = Body {
            layers: vec![
                layer("site", "public", "publicmarker"),
                layer("notes", "personal", "personalmarker"),
                layer("clients/x", "client", "clientmarker"),
            ],
            ..Default::default()
        };
        let idx = Index {
            generated_at: "t".into(),
            digest: crate::dev::registry::digest(&body),
            body,
        };
        know::index::write(home, &idx).unwrap();
        let intent = load_intent(Path::new(SHARE), "receptionist.answer").unwrap();
        let readable =
            policy::effective_read(&cfg.domains, &intent.read, &cfg.grants[&intent.kind]);
        Rc::new(RefCell::new(Host {
            cfg,
            home: home.into(),
            run: "sig-test".into(),
            intent,
            text: "Who is the receptionist?\n<!channel>".into(),
            readable,
            ev: Evidence::open(home, "sig-test"),
            ledger: home.join("ledger"),
            scope: vec![],
            facts: vec![],
            draft: None,
            task: None,
            finished: false,
        }))
    }

    fn call(h: &Rc<RefCell<Host>>, f: &str) -> Map {
        engine(h).eval::<Map>(&format!("{f}()")).unwrap()
    }

    fn template() -> String {
        std::fs::read_to_string(Path::new(SHARE).join("templates/receptionist.answer.example.md"))
            .unwrap()
    }

    /// ADR 0009: no host function acts, every registration declares its effect, and the
    /// engine builds with exactly the declared functions.
    #[test]
    fn every_host_function_declares_an_effect_and_none_acts() {
        assert!(
            HOST_FUNCTIONS.iter().all(|(_, e)| *e != Effect::Act),
            "an act host function exists before rule I049"
        );
        // The engine's source, before this test module: every registration names its function
        // through host_fn, and the names are exactly the declared ones.
        let full = include_str!("run.rs");
        let src = &full[..full.find("#[cfg(test)]").unwrap()];
        let reg = "e.register_fn(";
        let registered: Vec<&str> = src
            .match_indices(reg)
            .map(|(i, _)| &src[i + reg.len()..])
            .collect();
        let mut through: Vec<&str> = registered
            .iter()
            .filter_map(|r| r.strip_prefix("host_fn(\""))
            .map(|r| &r[..r.find('"').unwrap()])
            .collect();
        assert_eq!(
            through.len(),
            registered.len(),
            "a register_fn bypasses host_fn"
        );
        let mut names: Vec<&str> = HOST_FUNCTIONS.iter().map(|(n, _)| *n).collect();
        names.sort_unstable();
        through.sort_unstable();
        assert_eq!(through, names);
        let tmp = tempfile::tempdir().unwrap();
        let h = host(tmp.path(), &template());
        let map = call(&h, "ask_knowledge");
        assert!(map.contains_key("facts"), "{map:?}");
    }

    #[test]
    #[should_panic(expected = "must declare its effect")]
    fn an_undeclared_host_function_is_refused() {
        host_fn("send_mail");
    }

    #[test]
    #[should_panic(expected = "needs delegation.judge")]
    fn an_act_host_function_is_refused() {
        declared(&[("send_mail", Effect::Act)], "send_mail");
    }

    #[test]
    fn the_reply_cites_only_what_flows_to_its_audience() {
        let tmp = tempfile::tempdir().unwrap();
        let h = host(tmp.path(), &template());
        let asked = call(&h, "ask_knowledge");
        assert_eq!(asked["ok"].as_bool(), Ok(true));
        assert_eq!(asked["facts"].as_int(), Ok(1));
        assert_eq!(asked["refused"].as_int(), Ok(2));
        assert_eq!(call(&h, "compose_reply")["ok"].as_bool(), Ok(true));
        assert_eq!(call(&h, "write_draft")["ok"].as_bool(), Ok(true));
        let draft: Value = serde_json::from_slice(
            &std::fs::read(tmp.path().join("ledger/outbox/sig-test/draft.json")).unwrap(),
        )
        .unwrap();
        assert_eq!(
            (draft["approved"].clone(), draft["domain"].clone()),
            (json!(false), json!("public"))
        );
        let message = draft["message"].as_str().unwrap();
        assert!(
            message.contains("\"Who is the receptionist?\"."),
            "{message}"
        );
        assert!(
            message.contains(
                "1. The receptionist answers with publicmarker. (site/.ai/repo/README.md)"
            ),
            "{message}"
        );
        assert!(!message.contains("personalmarker") && !message.contains("clientmarker"));
        assert!(!message.contains("<!channel>") && !message.contains("{{"));
        assert_eq!(
            draft["facts"],
            json!([{"key": "fact_1", "source": "site/.ai/repo/README.md", "domain": "public",
                "obtained": "indexed"}])
        );
        let ev = h.borrow().ev.read();
        let asked = ev.iter().find(|e| e["step"] == "know.ask").unwrap();
        let refused: Vec<&str> = asked["refused"]
            .as_array()
            .unwrap()
            .iter()
            .map(|r| r["domain"].as_str().unwrap())
            .collect();
        assert_eq!(refused, ["client", "personal"]);
        let flow = ev.iter().find(|e| e["step"] == "policy.flow").unwrap();
        assert_eq!(flow["decision"]["decision"], "allow");
    }

    #[test]
    fn a_reply_is_refused_without_facts_a_template_or_a_clear_flow() {
        let tmp = tempfile::tempdir().unwrap();
        let h = host(tmp.path(), &template());
        // nothing asked yet: nothing to answer from
        let r = call(&h, "compose_reply");
        assert_eq!(r["ok"].as_bool(), Ok(false));
        assert!(r["reason"].to_string().starts_with("no_facts"), "{r:?}");
        // a fact that may not flow to the audience is refused at composition too
        call(&h, "ask_knowledge");
        h.borrow_mut().facts[0].domain = "personal".into();
        let r = call(&h, "compose_reply");
        assert_eq!(
            r["reason"].to_string(),
            "flow_denied: personal may not flow to public"
        );
        assert!(h.borrow().draft.is_none());
        // a placeholder the reply does not fill
        let h = host(tmp.path(), "{{question}} {{facts}} {{secret}}");
        call(&h, "ask_knowledge");
        let r = call(&h, "compose_reply");
        assert_eq!(
            r["reason"].to_string(),
            "template_placeholder_unknown: secret"
        );
        // no template configured, or none on disk
        h.borrow_mut().cfg.templates.clear();
        assert!(call(&h, "compose_reply")["reason"]
            .to_string()
            .starts_with("template_missing"));
        let h = host(tmp.path(), "");
        call(&h, "ask_knowledge");
        std::fs::remove_file(tmp.path().join("templates/receptionist.answer.md")).unwrap();
        assert!(call(&h, "compose_reply")["reason"]
            .to_string()
            .starts_with("template_unreadable"));
        // no output, or no index
        h.borrow_mut().cfg.outputs.clear();
        assert!(call(&h, "compose_reply")["reason"]
            .to_string()
            .starts_with("output_undeclared"));
        let empty = tempfile::tempdir().unwrap();
        let h = host(empty.path(), "");
        std::fs::remove_file(empty.path().join("know/index.json")).unwrap();
        let r = call(&h, "ask_knowledge");
        assert_eq!(r["ok"].as_bool(), Ok(false));
        assert!(r["reason"].to_string().starts_with("no index"), "{r:?}");
    }
}
