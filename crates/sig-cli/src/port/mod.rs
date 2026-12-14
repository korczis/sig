//! `sig port`: the record of SIG's port from Elixir to Rust (ADR 0004), frozen when the
//! Elixir application was retired (ADR 0005), and judged again against the tree.
//!
//! ```text
//! sig port status [--root DIR] [--record FILE] [--json] [--out FILE] [--check]
//! ```
//!
//! The record (`share/port/ledger.json`, [`record`]) is the last ledger derived from `lib/`;
//! its numbers no longer change. Every run re-derives its evidence from the tree: the port
//! markers in `crates/<crate>/src/**/*.rs` (`//! port: Sig.OSINT.ProviderRegistry`,
//! [`markers`]), each ported module's evidence, and the check. `--check` exits 10 when a ported
//! module lost its marker, a marker claims a dropped module or sits in the wrong crate or in a
//! file without code, Elixir comes back, or the record does not add up.
//!
//! `--json` prints the record (schema `sig.port.ledger/v1`, see `share/port/README.md`),
//! `--out FILE` writes it.

pub mod glob;
pub mod markers;
pub mod record;

use serde_json::Value;
use std::path::{Path, PathBuf};
use std::process::ExitCode;

pub const USAGE: &str = "usage:
  sig port status [--root DIR] [--record FILE] [--json] [--out FILE] [--check]";

struct Opts {
    root: PathBuf,
    record: Option<PathBuf>,
    json: bool,
    out: Option<PathBuf>,
    check: bool,
}

/// The repository: `$SIG_ROOT`, else this checkout.
pub fn default_root() -> PathBuf {
    match std::env::var("SIG_ROOT") {
        Ok(s) if !s.is_empty() => s.into(),
        _ => concat!(env!("CARGO_MANIFEST_DIR"), "/../..").into(),
    }
}

fn parse(args: &[String]) -> Result<Opts, String> {
    let mut o = Opts {
        root: default_root(),
        record: None,
        json: false,
        out: None,
        check: false,
    };
    let mut it = args.iter();
    while let Some(a) = it.next() {
        let mut value = || {
            it.next()
                .cloned()
                .ok_or_else(|| format!("{a} needs a value\n{USAGE}"))
        };
        match a.as_str() {
            "--root" => o.root = value()?.into(),
            "--record" => o.record = Some(value()?.into()),
            "--out" => o.out = Some(value()?.into()),
            "--json" => o.json = true,
            "--check" => o.check = true,
            _ => return Err(format!("unknown argument {a}\n{USAGE}")),
        }
    }
    Ok(o)
}

/// The record of the repository at `root`, judged against its tree.
pub fn ledger(root: &Path) -> Result<Value, String> {
    record::status(root, &root.join(record::RECORD))
}

fn num(v: &Value, k: &str) -> u64 {
    v[k].as_u64().unwrap_or(0)
}

fn lines(v: &Value, k: &str) -> u64 {
    v[k]["lines"].as_u64().unwrap_or(0)
}

/// The human table: one row per area in wave order, then the totals.
pub fn render(l: &Value) -> String {
    let mut s = String::new();
    if let Some(c) = l["retired"]["elixir_commit"].as_str() {
        s.push_str(&format!(
            "retired: the record {} of the Elixir tree at {c}\n",
            l["sources"]["record"].as_str().unwrap_or(record::RECORD)
        ));
    }
    s.push_str(&format!(
        "{:<4} {:<26} {:>7} {:>7}  {:<12} {:<6} {}\n",
        "wave", "area", "modules", "lines", "status", "done", "target"
    ));
    let mut areas: Vec<&Value> = l["areas"].as_array().into_iter().flatten().collect();
    areas.sort_by_key(|a| num(a, "wave"));
    for a in areas {
        s.push_str(&format!(
            "{:<4} {:<26} {:>7} {:>7}  {:<12} {:>5.1}% {}\n",
            num(a, "wave"),
            a["id"].as_str().unwrap_or(""),
            num(&a["counts"], "modules"),
            num(&a["counts"], "lines"),
            a["status"].as_str().unwrap_or(""),
            a["counts"]["done_percent"].as_f64().unwrap_or(0.0),
            a["target_label"].as_str().unwrap_or("")
        ));
    }
    let t = &l["totals"];
    let pct = |k: &str| t[k].as_f64().unwrap_or(0.0);
    s.push_str(&format!(
        "\ntotal: {} modules in {} files, {} lines\n\
         ported {} lines ({:.1}%), dropped {} lines ({:.1}%), in progress {}, todo {}, \
         unmapped {}\n\
         done (ported or dropped): {:.1}%\n\
         unreachable yet mapped to a port target: {} modules, {} lines\n",
        num(t, "modules"),
        num(t, "files"),
        num(t, "lines"),
        lines(t, "ported"),
        pct("ported_percent"),
        lines(t, "dropped"),
        pct("dropped_percent"),
        lines(t, "in_progress"),
        lines(t, "todo"),
        lines(t, "unmapped"),
        pct("done_percent"),
        num(&t["unreachable"], "modules"),
        lines(t, "unreachable"),
    ));
    for (kind, key) in [("warning", "warnings"), ("failure", "failures")] {
        for w in l["check"][key].as_array().into_iter().flatten() {
            s.push_str(&format!("{kind}: {}\n", w.as_str().unwrap_or("")));
        }
    }
    s
}

fn write(out: &Path, json: &str) -> Result<(), String> {
    if let Some(dir) = out.parent().filter(|d| !d.as_os_str().is_empty()) {
        std::fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    }
    std::fs::write(out, json).map_err(|e| format!("{}: {e}", out.display()))
}

pub fn main(args: &[String]) -> ExitCode {
    let run = || -> Result<bool, String> {
        if args.first().map(String::as_str) != Some("status") {
            return Err(USAGE.into());
        }
        let o = parse(&args[1..])?;
        let file = o
            .record
            .clone()
            .unwrap_or_else(|| o.root.join(record::RECORD));
        let l = record::status(&o.root, &file)?;
        let json = serde_json::to_string_pretty(&l).map_err(|e| e.to_string())? + "\n";
        if let Some(out) = &o.out {
            write(out, &json)?;
        }
        if o.json {
            print!("{json}");
        } else if o.out.is_none() {
            print!("{}", render(&l));
        }
        if o.check && l["check"]["ok"] != Value::Bool(true) {
            for f in l["check"]["failures"].as_array().into_iter().flatten() {
                eprintln!("sig port: {}", f.as_str().unwrap_or(""));
            }
            return Ok(false);
        }
        Ok(true)
    };
    match run() {
        Ok(true) => ExitCode::SUCCESS,
        Ok(false) => ExitCode::from(10),
        Err(e) => {
            eprintln!("sig: {e}");
            ExitCode::from(2)
        }
    }
}
