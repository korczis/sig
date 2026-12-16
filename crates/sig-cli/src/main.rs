//! `sig`: the SIG host.
//!
//! ```text
//! sig setup                         create $SIG_HOME from share/ (config, template, ledger)
//! sig check                         configuration, capability integrity, every intent's graph
//! sig run <kind> --text "<intent>"  run an intent end to end; prints the summary JSON
//! sig record <run> <step> <outcome> [key=value ...]   append an operator-side outcome
//! sig evidence <run>                print a run's evidence
//! sig dev <scan|list|inspect|doctor|diff|capabilities|activate|verify|rollback>
//!                                   the SIG Dev Federation (see `dev/mod.rs`)
//! sig know <scan|layers|rollback>   the knowledge base from the `.ai/repo` layers (see `know/mod.rs`)
//! sig ask <question> [--audience DOMAIN] [--limit N]
//!                                   the top facts with their files, bounded by the audience
//! sig mcp [--audience DOMAIN]       the knowledge base as an MCP server over stdio (`mcp/mod.rs`)
//! ```

mod config;
mod dev;
mod host;
mod know;
mod mcp;
mod run;

use serde_json::{json, Value};
use std::path::Path;
use std::process::ExitCode;

const USAGE: &str = "usage:
  sig setup
  sig check
  sig run <kind> --text \"<intent>\"
  sig record <run> <step> <outcome> [key=value ...]
  sig evidence <run>
  sig dev <scan|list|inspect|doctor|diff|capabilities|activate|verify|rollback>
  sig know <scan|layers|rollback>
  sig ask <question> [--audience DOMAIN] [--limit N]
  sig mcp [--audience DOMAIN]";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let home = config::home();
    let result = match args.first().map(String::as_str) {
        Some("setup") => setup(&home),
        Some("check") => check(&home),
        Some("run") => run_cmd(&home, &args[1..]),
        Some("record") => record(&home, &args[1..]),
        Some("evidence") => evidence(&home, &args[1..]),
        Some("dev") => dev::main(&home, &share(), &args[1..]),
        Some("know") => know::main(&home, &share(), &args[1..]),
        Some("ask") => know::ask_cmd(&home, &args[1..]),
        // a server: it speaks JSON-RPC on stdout until stdin closes, so nothing follows it
        Some("mcp") => return mcp::serve(&home, &args[1..]),
        _ => Err(USAGE.into()),
    };
    match result {
        Ok(v) => {
            println!("{}", serde_json::to_string_pretty(&v).unwrap());
            if v["outcome"] == json!("failed") {
                ExitCode::from(10)
            } else {
                ExitCode::SUCCESS
            }
        }
        Err(e) => {
            eprintln!("sig: {e}");
            ExitCode::from(2)
        }
    }
}

fn share() -> std::path::PathBuf {
    match std::env::var("SIG_SHARE") {
        Ok(s) if !s.is_empty() => s.into(),
        _ => concat!(env!("CARGO_MANIFEST_DIR"), "/../../share").into(),
    }
}

fn setup(home: &Path) -> Result<Value, String> {
    let mut created = vec![];
    for (from, to) in [
        ("config.example.yaml", "config.yaml"),
        (
            "templates/slack.proposal.example.md",
            "templates/slack.proposal.md",
        ),
        (
            "templates/receptionist.answer.example.md",
            "templates/receptionist.answer.md",
        ),
    ] {
        let dest = home.join(to);
        if !dest.exists() {
            std::fs::create_dir_all(dest.parent().unwrap()).map_err(|e| e.to_string())?;
            std::fs::copy(share().join(from), &dest).map_err(|e| format!("{from}: {e}"))?;
            created.push(to);
        }
    }
    let cfg = config::load(home)?;
    let ledger = home.join("ledger");
    let steps = host::majordomus::ensure_ledger(&cfg.capabilities.majordomus.command, &ledger)
        .map_err(|r| format!("ledger: {}", r.output))?;
    Ok(
        json!({"home": home, "created": created, "ledger_steps": steps.len(),
        "next": "edit config.yaml and templates/, then `sig check`"}),
    )
}

/// Today (UTC) as `YYYY-MM-DD`, from the host's clock.
fn today() -> String {
    let secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_secs());
    sig_core::authority::civil_date((secs / 86_400) as i64)
}

/// The owner's authority set judged by the core: every refused object named, or the standing
/// of every Delegation and the effect of every host function.
fn authority(cfg: &config::Config) -> Result<Value, String> {
    let destinations: Vec<String> = cfg.outputs.values().map(|o| o.domain.clone()).collect();
    let report =
        sig_core::authority::check(&cfg.authority, &cfg.domains, &destinations, Some(&today()));
    if !report.ok {
        let refused: Vec<String> = report
            .refused
            .iter()
            .map(|f| format!("{} {:?}: {}", f.object, f.id, f.reason))
            .collect();
        return Err(format!("authority_refused: {}", refused.join("; ")));
    }
    Ok(json!({
        "persona": cfg.authority.persona.as_ref().map(|p| &p.represents),
        "capabilities": cfg.authority.capabilities.len(),
        "delegations": report.delegations,
        "host_functions": run::HOST_FUNCTIONS
            .iter()
            .map(|(name, effect)| json!({"name": name, "effect": effect}))
            .collect::<Vec<_>>(),
    }))
}

fn check(home: &Path) -> Result<Value, String> {
    let cfg = config::load(home)?;
    let authority = authority(&cfg)?;
    let mj = host::run(
        &cfg.capabilities.majordomus.command,
        &["--version".into()],
        home,
    );
    let install = match &cfg.capabilities.algoglyph.manifest {
        Some(m) => host::algoglyph::verify_install(&config::expand(m))
            .map_err(|e| format!("algoglyph: {e}"))?,
        None => json!("no manifest declared"),
    };
    let mut intents = vec![];
    let dir = cfg.share_dir().join("intents");
    for entry in std::fs::read_dir(&dir)
        .map_err(|e| format!("{}: {e}", dir.display()))?
        .flatten()
    {
        let p = entry.path();
        if p.extension().is_some_and(|x| x == "yaml") {
            let kind = p.file_stem().unwrap().to_string_lossy().into_owned();
            let intent = run::load_intent(&cfg.share_dir(), &kind)?;
            let steps: Vec<_> = intent
                .steps
                .iter()
                .map(|s| (s.id.clone(), s.requires.clone()))
                .collect();
            sig_core::plan::edges(&steps)?;
            intents.push(json!({"kind": kind, "steps": steps.len(),
                "granted": cfg.grants.get(&kind)}));
        }
    }
    Ok(
        json!({"majordomus": mj.output.trim(), "majordomus_exit": mj.exit,
        "algoglyph_install": install, "intents": intents, "authority": authority,
        "domains": cfg.domains.keys().collect::<Vec<_>>()}),
    )
}

fn run_cmd(home: &Path, args: &[String]) -> Result<Value, String> {
    let kind = args
        .first()
        .ok_or("usage: sig run <kind> --text \"<intent>\"")?;
    let text = match args.iter().position(|a| a == "--text") {
        Some(i) => args.get(i + 1).cloned().ok_or("--text needs a value")?,
        None => return Err("usage: sig run <kind> --text \"<intent>\"".into()),
    };
    run::run(home, kind, &text)
}

fn record(home: &Path, args: &[String]) -> Result<Value, String> {
    let [run, step, outcome, rest @ ..] = args else {
        return Err("usage: sig record <run> <step> <outcome> [key=value ...]".into());
    };
    if !home.join("evidence").join(format!("{run}.jsonl")).exists() {
        return Err(format!("unknown run: {run}"));
    }
    let mut entry = json!({"step": step, "outcome": outcome, "recorded_by": "operator"});
    for kv in rest {
        let (k, v) = kv
            .split_once('=')
            .ok_or_else(|| format!("not key=value: {kv}"))?;
        entry[k] = json!(v);
    }
    Ok(host::Evidence::open(home, run).record(entry))
}

fn evidence(home: &Path, args: &[String]) -> Result<Value, String> {
    let run = args.first().ok_or("usage: sig evidence <run>")?;
    Ok(json!(host::Evidence::open(home, run).read()))
}
