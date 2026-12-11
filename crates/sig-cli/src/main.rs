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
//! sig port status [--json] [--check] the derived Elixir-to-Rust port ledger (`port/mod.rs`)
//! sig docs <check|links|contents>   Markdown links and README contents (`docs/mod.rs`)
//! sig site build [--out DIR] [--base PATH] [--docs DIR]
//!                                   the static GitHub Pages site (`site.rs`, crate sig-site)
//! sig bb <put|get|update|delete|list|search|project|tail|replay|verify|repair|stats>
//!                                   the Blackboard over a WAL in $SIG_HOME (see `bb.rs`)
//! sig osint <providers|normalize|search|bulk|report|entity|relationships|documents|health|
//!            stats|generate|validate>
//!                                   OSINT providers as data (see `osint/mod.rs`)
//! sig mcp [--as SUBJECT] [--board NAME]
//!                                   the MCP server over stdio (see `mcp/mod.rs`)
//! sig api build [--out DIR] [--base PATH] [--revision SHA]
//!                                   the static JSON API with OpenAPI 3.1 (see `api/mod.rs`)
//! sig llm <backends|complete|test|health|models|cost|benchmark|breakers|build|smoke>
//!                                   LLM access, keys from the environment (see `llm.rs`)
//! sig prompts <list|show>           the prompts under prompts/ (see `prompts.rs`)
//! sig chat <channels|history|send|ask|dm|agents|backends|repl>
//!                                   the chat, its IRC commands and the LLM in it (`chat.rs`)
//! sig agents <traits|templates|register|list|coordinate|status|claim|complete|fail|society|osint>
//!                                   agents and their coordinations on the Blackboard (`agents.rs`)
//! ```

mod agents;
mod api;
mod bb;
mod chat;
mod config;
mod dev;
mod docs;
mod host;
mod llm;
mod mcp;
mod osint;
mod port;
mod prompts;
mod run;
mod site;
mod society;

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
  sig port status [--root DIR] [--map FILE] [--json] [--out FILE] [--check]
  sig docs <check|links|contents> [--strict] [--staged-only] [--root DIR]
  sig site build [--root DIR] [--out DIR] [--base PATH] [--docs DIR]
  sig bb <put|get|update|delete|list|search|project|tail|replay|verify|repair|stats>
  sig osint <providers|normalize|search|bulk|report|entity|relationships|documents|health|
             stats|generate|validate>
  sig mcp [--as SUBJECT] [--board NAME]
  sig api build [--out DIR] [--base PATH] [--revision SHA] [--root DIR]
  sig llm <backends|complete|test|health|models|cost|benchmark|breakers|build|smoke>
  sig prompts <list|show> [--dir DIR]
  sig agents <traits|templates|register|list|coordinate|status|claim|complete|fail|society|osint>
  sig chat <channels|history|send|ask|dm|agents|backends|repl> [--as NICK] [--backend B]";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.first().map(String::as_str) == Some("port") {
        return port::main(&args[1..]);
    }
    if args.first().map(String::as_str) == Some("docs") {
        return docs::main(&args[1..]);
    }
    if args.first().map(String::as_str) == Some("site") {
        return site::main(&args[1..]);
    }
    if args.first().map(String::as_str) == Some("api") {
        return api::main(&share(), &args[1..]);
    }
    if args.first().map(String::as_str) == Some("mcp") {
        return mcp::main(config::home(), share(), &args[1..]);
    }
    let home = config::home();
    let result = match args.first().map(String::as_str) {
        Some("setup") => setup(&home),
        Some("check") => check(&home),
        Some("run") => run_cmd(&home, &args[1..]),
        Some("record") => record(&home, &args[1..]),
        Some("evidence") => evidence(&home, &args[1..]),
        Some("dev") => dev::main(&home, &share(), &args[1..]),
        Some("bb") => match bb::main(&home, &share(), &args[1..]) {
            Ok(None) => return ExitCode::SUCCESS,
            Ok(Some(v)) => Ok(v),
            Err(e) => Err(e),
        },
        Some("osint") => osint::main(&share(), &args[1..]),
        Some("llm") => match llm::main(&home, &share(), &args[1..]) {
            Ok(None) => return ExitCode::SUCCESS,
            Ok(Some(v)) => Ok(v),
            Err(e) => Err(e),
        },
        Some("agents") => agents::main(&home, &share(), &args[1..]),
        Some("chat") => match chat::main(&home, &share(), &args[1..]) {
            Ok(None) => return ExitCode::SUCCESS,
            Ok(Some(v)) => Ok(v),
            Err(e) => Err(e),
        },
        Some("prompts") => match prompts::main(&share(), &args[1..]) {
            Ok(None) => return ExitCode::SUCCESS,
            Ok(Some(v)) => Ok(v),
            Err(e) => Err(e),
        },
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

fn check(home: &Path) -> Result<Value, String> {
    let cfg = config::load(home)?;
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
        "algoglyph_install": install, "intents": intents,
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
