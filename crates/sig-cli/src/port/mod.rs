//! `sig port`: the ledger of SIG's port from Elixir to Rust (ADR 0004), and after the
//! retirement of the Elixir application (ADR 0005) its frozen record.
//!
//! ```text
//! sig port status [--root DIR] [--map FILE] [--record FILE] [--json] [--out FILE] [--check]
//! sig port freeze --commit SHA [--root DIR] [--map FILE] [--out FILE]
//! ```
//!
//! While `share/port/map.yaml` exists the ledger is derived: it scans `lib/**/*.ex` for modules
//! (name, file, owned lines, mentions), assigns each to the first area of the map whose glob
//! matches it, judges its reachability from the map's roots, and reads
//! `crates/<crate>/src/**/*.rs` for port markers (`//! port: Sig.OSINT.ProviderRegistry`). A
//! module is `ported` when a marker in its area's target crate claims it from a file holding
//! Rust code, `dropped` when its area drops it, `in-progress` when the target crate exists,
//! and `todo` otherwise. `--check` exits 10 when a module matches no area, an area matches no
//! module, a marker claims a dropped module or sits in another crate than its area's target,
//! or a marker's file holds no Rust item.
//!
//! `freeze` writes that ledger as the record (`share/port/ledger.json`) with the commit whose
//! `lib/` it counted and the browser routes of the Phoenix router. Without a map, `status`
//! reads the record and judges it against the tree ([`record`]).
//!
//! `--json` prints the ledger (schema `sig.port.ledger/v1`, see `share/port/README.md`),
//! `--out FILE` writes it.

pub mod elixir;
pub mod freeze;
pub mod glob;
pub mod ledger;
pub mod map;
pub mod markers;
pub mod record;

use serde_json::Value;
use std::path::{Path, PathBuf};
use std::process::ExitCode;

pub const USAGE: &str = "usage:
  sig port status [--root DIR] [--map FILE] [--record FILE] [--json] [--out FILE] [--check]
  sig port freeze --commit SHA [--root DIR] [--map FILE] [--out FILE]";

/// Where the map lives, relative to the repository root.
pub const MAP: &str = "share/port/map.yaml";

struct Opts {
    root: PathBuf,
    map: Option<PathBuf>,
    record: Option<PathBuf>,
    json: bool,
    out: Option<PathBuf>,
    check: bool,
    commit: Option<String>,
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
        map: None,
        record: None,
        json: false,
        out: None,
        check: false,
        commit: None,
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
            "--map" => o.map = Some(value()?.into()),
            "--record" => o.record = Some(value()?.into()),
            "--out" => o.out = Some(value()?.into()),
            "--commit" => o.commit = Some(value()?),
            "--json" => o.json = true,
            "--check" => o.check = true,
            _ => return Err(format!("unknown argument {a}\n{USAGE}")),
        }
    }
    Ok(o)
}

/// Build the derived ledger for a repository root and a map file.
pub fn status(root: &Path, map_file: &Path) -> Result<ledger::Ledger, String> {
    let text =
        std::fs::read_to_string(map_file).map_err(|e| format!("{}: {e}", map_file.display()))?;
    let m = map::parse(&text)?;
    Ok(ledger::build(root, &m))
}

/// The ledger of the repository at `root` as JSON: derived from the map while one exists,
/// else the record judged against the tree.
pub fn ledger(root: &Path) -> Result<Value, String> {
    resolve(root, None, None)
}

fn resolve(root: &Path, map: Option<&Path>, record_file: Option<&Path>) -> Result<Value, String> {
    let map_file = map.map_or_else(|| root.join(MAP), Path::to_path_buf);
    if record_file.is_none() && (map.is_some() || map_file.is_file()) {
        let l = status(root, &map_file)?;
        return serde_json::to_value(&l).map_err(|e| e.to_string());
    }
    let file = record_file.map_or_else(|| root.join(record::RECORD), Path::to_path_buf);
    record::status(root, &file)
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
        let freezing = match args.first().map(String::as_str) {
            Some("status") => false,
            Some("freeze") => true,
            _ => return Err(USAGE.into()),
        };
        let o = parse(&args[1..])?;
        if freezing {
            let commit = o
                .commit
                .as_deref()
                .ok_or_else(|| format!("freeze needs --commit SHA\n{USAGE}"))?;
            let map_file = o.map.clone().unwrap_or_else(|| o.root.join(MAP));
            let out = o.out.clone().unwrap_or_else(|| o.root.join(record::RECORD));
            let v = freeze::freeze(&o.root, &map_file, commit)?;
            write(
                &out,
                &(serde_json::to_string_pretty(&v).map_err(|e| e.to_string())? + "\n"),
            )?;
            println!(
                "froze {} modules ({}% done) of the Elixir tree at {commit} into {}",
                num(&v["totals"], "modules"),
                v["totals"]["done_percent"],
                out.display()
            );
            return Ok(true);
        }
        let l = resolve(&o.root, o.map.as_deref(), o.record.as_deref())?;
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
