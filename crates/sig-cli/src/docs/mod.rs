//! `sig docs`: the repository's Markdown checks, whatever language the code is in.
//!
//! ```text
//! sig docs check [--strict] [--staged-only] [--root DIR]
//!     both checks below, in check mode (the CI and pre-commit gate)
//! sig docs links [--strict] [--staged-only] [--format text|json|junit] [--output FILE]
//!                [--verbose] [--root DIR]
//!     every relative Markdown link resolves, case-sensitively, inside the repository
//! sig docs contents [--check | --fix | --dry-run] [--staged-only] [--root DIR] [README.md ...]
//!     every README contents section lists its directory
//! ```
//!
//! The root is the current directory unless `--root` names another; paths are reported
//! relative to it, and git is asked from it (`git ls-files`, `git check-ignore`). Exit codes:
//! 0 clean, 10 a check failed, 2 usage or I/O error.

pub mod contents;
pub mod links;

use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode, Stdio};

pub const USAGE: &str = "usage:
  sig docs check [--strict] [--staged-only] [--root DIR]
  sig docs links [--strict] [--staged-only] [--format text|json|junit] [--output FILE] \
[--verbose] [--root DIR]
  sig docs contents [--check | --fix | --dry-run] [--staged-only] [--root DIR] [README.md ...]";

/// What a check prints, in order (`true` marks a stderr line), and whether it passed.
#[derive(Debug, Default)]
pub struct Report {
    pub lines: Vec<(bool, String)>,
    pub ok: bool,
}

impl Report {
    fn new() -> Report {
        Report {
            ok: true,
            ..Report::default()
        }
    }

    fn info(&mut self, line: impl Into<String>) {
        self.lines.push((false, line.into()));
    }

    fn error(&mut self, line: impl Into<String>) {
        self.lines.push((true, line.into()));
    }

    fn absorb(&mut self, other: Report) {
        self.lines.extend(other.lines);
        self.ok &= other.ok;
    }
}

/// git's stdout when it exits 0, run from `dir`; `None` when it fails (not a repository).
pub(crate) fn git(dir: &Path, args: &[&str]) -> Option<Vec<u8>> {
    let o = Command::new("git")
        .args(args)
        .current_dir(dir)
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .ok()?;
    o.status.success().then_some(o.stdout)
}

/// The paths among `paths` (relative to `dir`) that git ignores; none outside a repository.
/// In chunks well under the argument length limit.
pub(crate) fn ignored(dir: &Path, paths: &[String]) -> std::collections::HashSet<String> {
    let mut out = std::collections::HashSet::new();
    for chunk in paths.chunks(500) {
        let mut args = vec!["check-ignore", "--"];
        args.extend(chunk.iter().map(String::as_str));
        if let Some(stdout) = git(dir, &args) {
            out.extend(
                String::from_utf8_lossy(&stdout)
                    .lines()
                    .filter(|l| !l.is_empty())
                    .map(str::to_string),
            );
        }
    }
    out
}

/// Split NUL-separated git output into paths.
pub(crate) fn nul_paths(stdout: &[u8]) -> Vec<String> {
    stdout
        .split(|b| *b == 0)
        .filter(|p| !p.is_empty())
        .map(|p| String::from_utf8_lossy(p).into_owned())
        .collect()
}

struct Opts {
    root: PathBuf,
    strict: bool,
    staged_only: bool,
    verbose: bool,
    format: links::Format,
    output: Option<PathBuf>,
    mode: contents::Mode,
    paths: Vec<String>,
}

fn parse(cmd: &str, args: &[String]) -> Result<Opts, String> {
    let mut o = Opts {
        root: PathBuf::from("."),
        strict: false,
        staged_only: false,
        verbose: false,
        format: links::Format::Text,
        output: None,
        mode: contents::Mode::Check,
        paths: vec![],
    };
    let mut it = args.iter();
    while let Some(a) = it.next() {
        let mut value = || {
            it.next()
                .cloned()
                .ok_or_else(|| format!("{a} needs a value\n{USAGE}"))
        };
        let links_only = cmd == "links";
        let contents_only = cmd == "contents";
        match a.as_str() {
            "--root" => o.root = value()?.into(),
            "--staged-only" => o.staged_only = true,
            "--strict" | "-s" if !contents_only => o.strict = true,
            "--verbose" | "-v" if links_only => o.verbose = true,
            "--format" | "-f" if links_only => {
                o.format = match value()?.as_str() {
                    "text" => links::Format::Text,
                    "json" => links::Format::Json,
                    "junit" => links::Format::Junit,
                    other => {
                        return Err(format!(
                            "--format must be one of text, json, junit (not {other})"
                        ))
                    }
                }
            }
            "--output" | "-o" if links_only => o.output = Some(value()?.into()),
            "--check" if contents_only => o.mode = contents::Mode::Check,
            "--fix" if contents_only => o.mode = contents::Mode::Fix,
            "--dry-run" if contents_only => o.mode = contents::Mode::DryRun,
            p if contents_only && !p.starts_with('-') => o.paths.push(p.to_string()),
            _ => return Err(format!("unknown argument {a}\n{USAGE}")),
        }
    }
    Ok(o)
}

/// Run one `sig docs` command; the report is what it prints.
pub fn run(args: &[String]) -> Result<Report, String> {
    let cmd = args.first().map(String::as_str).unwrap_or_default();
    if !matches!(cmd, "check" | "links" | "contents") {
        return Err(USAGE.into());
    }
    if args[1..].iter().any(|a| a == "--help" || a == "-h") {
        let mut r = Report::new();
        r.info(USAGE);
        return Ok(r);
    }
    let o = parse(cmd, &args[1..])?;
    match cmd {
        "links" => links::run(
            &o.root,
            &links::Opts {
                strict: o.strict,
                staged_only: o.staged_only,
                verbose: o.verbose,
                format: o.format,
                output: o.output,
            },
        ),
        "contents" => contents::run(&o.root, o.mode, o.staged_only, &o.paths),
        _ => {
            let mut r = links::run(
                &o.root,
                &links::Opts {
                    strict: o.strict,
                    staged_only: o.staged_only,
                    verbose: false,
                    format: links::Format::Text,
                    output: None,
                },
            )?;
            r.absorb(contents::run(
                &o.root,
                contents::Mode::Check,
                o.staged_only,
                &[],
            )?);
            Ok(r)
        }
    }
}

pub fn main(args: &[String]) -> ExitCode {
    match run(args) {
        Ok(r) => {
            for (err, l) in &r.lines {
                if *err {
                    eprintln!("{l}");
                } else {
                    println!("{l}");
                }
            }
            if r.ok {
                ExitCode::SUCCESS
            } else {
                ExitCode::from(10)
            }
        }
        Err(e) => {
            eprintln!("sig docs: {e}");
            ExitCode::from(2)
        }
    }
}
