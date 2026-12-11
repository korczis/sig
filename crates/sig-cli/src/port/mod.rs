//! `sig port`: the derived ledger of SIG's port from Elixir to Rust (ADR 0004).
//!
//! ```text
//! sig port status [--root DIR] [--map FILE] [--json] [--out FILE] [--check]
//! ```
//!
//! The ledger scans `lib/**/*.ex` for modules (name, file, owned lines, mentions), assigns
//! each to the first area of `share/port/map.yaml` whose glob matches it, judges its
//! reachability from the map's roots, and reads `crates/<crate>/src/**/*.rs` for port
//! markers (`//! port: Sig.OSINT.ProviderRegistry`). A module is `ported` when a marker in
//! its area's target crate claims it from a file holding Rust code, `dropped` when its area
//! drops it, `in-progress` when the target crate exists, and `todo` otherwise.
//!
//! `--json` prints the ledger (schema `sig.port.ledger/v1`, see `share/port/README.md`),
//! `--out FILE` writes it, and `--check` exits 10 when a module matches no area, a marker
//! claims a dropped module or sits in another crate than its area's target, or a marker's
//! file holds no Rust item.

pub mod elixir;
pub mod glob;
pub mod ledger;
pub mod map;

use std::path::{Path, PathBuf};
use std::process::ExitCode;

pub const USAGE: &str =
    "usage:\n  sig port status [--root DIR] [--map FILE] [--json] [--out FILE] [--check]";

struct Opts {
    root: PathBuf,
    map: Option<PathBuf>,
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
        map: None,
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
            "--map" => o.map = Some(value()?.into()),
            "--out" => o.out = Some(value()?.into()),
            "--json" => o.json = true,
            "--check" => o.check = true,
            _ => return Err(format!("unknown argument {a}\n{USAGE}")),
        }
    }
    Ok(o)
}

/// Build the ledger for a repository root and a map file.
pub fn status(root: &Path, map_file: &Path) -> Result<ledger::Ledger, String> {
    let text =
        std::fs::read_to_string(map_file).map_err(|e| format!("{}: {e}", map_file.display()))?;
    let m = map::parse(&text)?;
    Ok(ledger::build(root, &m))
}

/// The human table: one row per area in wave order, then the totals.
pub fn render(l: &ledger::Ledger) -> String {
    let mut s = String::new();
    s.push_str(&format!(
        "{:<4} {:<26} {:>7} {:>7}  {:<12} {:<6} {}\n",
        "wave", "area", "modules", "lines", "status", "done", "target"
    ));
    let mut areas: Vec<&ledger::AreaRow> = l.areas.iter().collect();
    areas.sort_by_key(|a| a.wave);
    for a in areas {
        s.push_str(&format!(
            "{:<4} {:<26} {:>7} {:>7}  {:<12} {:>5.1}% {}\n",
            a.wave,
            a.id,
            a.counts.modules,
            a.counts.lines,
            a.status.as_str(),
            a.counts.done_percent,
            a.target_label
        ));
    }
    let t = &l.totals;
    s.push_str(&format!(
        "\ntotal: {} modules in {} files, {} lines\n\
         ported {} lines ({:.1}%), dropped {} lines ({:.1}%), in progress {}, todo {}, \
         unmapped {}\n\
         done (ported or dropped): {:.1}%\n\
         unreachable yet mapped to a port target: {} modules, {} lines\n",
        t.modules,
        t.files,
        t.lines,
        t.ported.lines,
        t.ported_percent,
        t.dropped.lines,
        t.dropped_percent,
        t.in_progress.lines,
        t.todo.lines,
        t.unmapped.lines,
        t.done_percent,
        t.unreachable.modules,
        t.unreachable.lines,
    ));
    for w in &l.check.warnings {
        s.push_str(&format!("warning: {w}\n"));
    }
    for f in &l.check.failures {
        s.push_str(&format!("failure: {f}\n"));
    }
    s
}

pub fn main(args: &[String]) -> ExitCode {
    let run = || -> Result<bool, String> {
        match args.first().map(String::as_str) {
            Some("status") => {}
            _ => return Err(USAGE.into()),
        }
        let o = parse(&args[1..])?;
        let map_file = o
            .map
            .clone()
            .unwrap_or_else(|| o.root.join("share/port/map.yaml"));
        let l = status(&o.root, &map_file)?;
        let json = serde_json::to_string_pretty(&l).map_err(|e| e.to_string())? + "\n";
        if let Some(out) = &o.out {
            if let Some(dir) = out.parent().filter(|d| !d.as_os_str().is_empty()) {
                std::fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
            }
            std::fs::write(out, &json).map_err(|e| format!("{}: {e}", out.display()))?;
        }
        if o.json {
            print!("{json}");
        } else if o.out.is_none() {
            print!("{}", render(&l));
        }
        if o.check && !l.check.ok {
            for f in &l.check.failures {
                eprintln!("sig port: {f}");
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
