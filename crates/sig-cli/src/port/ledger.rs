//! The port ledger: the scanned Elixir modules, each assigned to the first area of the map
//! whose glob matches it, with its reachability and its Rust evidence, summed per area, per
//! wave and in total. Deterministic: sorted, no clock, so the same tree gives the same bytes.

use super::{elixir, glob, map};
use regex::Regex;
use serde::Serialize;
use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::path::{Path, PathBuf};

pub const SCHEMA: &str = "sig.port.ledger/v1";

/// A port marker: `//! port: Sig.OSINT.ProviderRegistry` (or `/// port: ...`) in a Rust
/// source under `<rust>/<crate>/src/`. The value is one or more module globs, separated by
/// commas or spaces.
const MARKER: &str = r"^\s*//[/!]\s*port:\s*(.+?)\s*$";
/// A Rust item outside comments: what makes a file evidence rather than a claim.
const ITEM: &str = r"^\s*(?:pub(?:\([^)]*\))?\s+)?(?:async\s+)?(?:fn|struct|enum|trait|impl|mod|type|const|static)\b";

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize)]
#[serde(rename_all = "kebab-case")]
pub enum Status {
    Todo,
    InProgress,
    Ported,
    Dropped,
    /// An area whose globs match no scanned module.
    Empty,
}

impl Status {
    pub fn as_str(self) -> &'static str {
        match self {
            Status::Todo => "todo",
            Status::InProgress => "in-progress",
            Status::Ported => "ported",
            Status::Dropped => "dropped",
            Status::Empty => "empty",
        }
    }
}

#[derive(Debug, Serialize)]
pub struct ModuleRow {
    pub module: String,
    pub file: String,
    pub line: usize,
    pub lines: usize,
    /// `null` when no area matches (a `--check` failure).
    pub area: Option<String>,
    pub status: Option<Status>,
    pub reachable: bool,
    /// The Rust file whose marker claims this module.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub evidence: Option<String>,
}

#[derive(Debug, Default, Serialize, Clone, Copy)]
pub struct Tally {
    pub modules: usize,
    pub lines: usize,
}

impl Tally {
    fn add(&mut self, lines: usize) {
        self.modules += 1;
        self.lines += lines;
    }
}

#[derive(Debug, Default, Serialize)]
pub struct Counts {
    pub modules: usize,
    pub files: usize,
    pub lines: usize,
    pub todo: Tally,
    pub in_progress: Tally,
    pub ported: Tally,
    pub dropped: Tally,
    pub unmapped: Tally,
    /// Mapped to a port target, yet reached from no root: proposals for `drop`.
    pub unreachable: Tally,
    /// `ported` + `dropped` lines over all lines, in percent (one decimal).
    pub done_percent: f64,
    pub ported_percent: f64,
    pub dropped_percent: f64,
}

impl Counts {
    fn add(&mut self, m: &ModuleRow, target_drops: bool) {
        self.modules += 1;
        self.lines += m.lines;
        match m.status {
            Some(Status::Todo) => self.todo.add(m.lines),
            Some(Status::InProgress) => self.in_progress.add(m.lines),
            Some(Status::Ported) => self.ported.add(m.lines),
            Some(Status::Dropped) => self.dropped.add(m.lines),
            // A module is never `empty` (only an area is); both count as unmapped.
            Some(Status::Empty) | None => self.unmapped.add(m.lines),
        }
        if !m.reachable && !target_drops {
            self.unreachable.add(m.lines);
        }
    }

    fn finish(&mut self, files: usize) {
        self.files = files;
        let pct = |n: usize| match self.lines {
            0 => 0.0,
            t => (n as f64 * 1000.0 / t as f64).round() / 10.0,
        };
        self.done_percent = pct(self.ported.lines + self.dropped.lines);
        self.ported_percent = pct(self.ported.lines);
        self.dropped_percent = pct(self.dropped.lines);
    }
}

#[derive(Debug, Serialize)]
pub struct AreaRow {
    pub id: String,
    pub title: String,
    pub wave: u32,
    pub target: map::Target,
    pub target_label: String,
    pub reason: String,
    pub status: Status,
    /// The module globs, as the map declares them.
    pub globs: Vec<String>,
    /// Whether the target exists in the workspace: its crate (`<rust>/<crate>/Cargo.toml`)
    /// and, when it names one, its module file.
    pub started: bool,
    pub counts: Counts,
}

#[derive(Debug, Serialize)]
pub struct WaveRow {
    pub wave: u32,
    pub title: String,
    pub goal: String,
    pub areas: Vec<String>,
    pub counts: Counts,
}

#[derive(Debug, Serialize)]
pub struct Marker {
    pub file: String,
    pub line: usize,
    #[serde(rename = "crate")]
    pub krate: String,
    pub glob: String,
    /// Modules the glob matches among the scanned ones.
    pub matches: usize,
    pub has_code: bool,
}

#[derive(Debug, Serialize)]
pub struct Check {
    pub ok: bool,
    pub failures: Vec<String>,
    pub warnings: Vec<String>,
}

#[derive(Debug, Serialize)]
pub struct RootsRow {
    #[serde(flatten)]
    pub declared: map::Roots,
    /// Modules the roots reach, directly or through mentions.
    pub reached: Tally,
}

#[derive(Debug, Serialize)]
pub struct Ledger {
    pub schema: &'static str,
    pub sources: BTreeMap<&'static str, String>,
    pub roots: RootsRow,
    pub totals: Counts,
    pub waves: Vec<WaveRow>,
    pub areas: Vec<AreaRow>,
    pub markers: Vec<Marker>,
    pub modules: Vec<ModuleRow>,
    pub check: Check,
}

/// Every regular file under `dir` (sorted, symbolic links not followed), relative to `root`.
fn walk(root: &Path, dir: &Path, out: &mut Vec<PathBuf>) {
    let Ok(rd) = std::fs::read_dir(dir) else {
        return;
    };
    let mut entries: Vec<_> = rd.flatten().collect();
    entries.sort_by_key(|e| e.file_name());
    for e in entries {
        let Ok(ft) = e.file_type() else { continue };
        let p = e.path();
        if ft.is_dir() {
            walk(root, &p, out);
        } else if ft.is_file() {
            out.push(p.strip_prefix(root).unwrap_or(&p).to_path_buf());
        }
    }
}

fn rel(p: &Path) -> String {
    p.components()
        .map(|c| c.as_os_str().to_string_lossy())
        .collect::<Vec<_>>()
        .join("/")
}

fn read(root: &Path, p: &Path) -> String {
    std::fs::read_to_string(root.join(p)).unwrap_or_default()
}

/// The `.ex` file a template belongs to: its sibling with the same stem
/// (`x_live.html.heex` -> `x_live.ex`), else its directory's namesake (`page_html/` ->
/// `page_html.ex`, `layouts/` -> `layouts.ex`).
fn template_owner(t: &str, files: &BTreeSet<String>) -> Option<String> {
    let (dir, name) = t.rsplit_once('/')?;
    let stem = name.split('.').next()?;
    let sibling = format!("{dir}/{stem}.ex");
    if files.contains(&sibling) {
        return Some(sibling);
    }
    let parent = format!("{dir}.ex");
    files.contains(&parent).then_some(parent)
}

pub fn build(root: &Path, m: &map::Map) -> Ledger {
    let mut paths = vec![];
    walk(root, &root.join(&m.sources.elixir), &mut paths);
    let ex_files: Vec<String> = paths
        .iter()
        .map(|p| rel(p))
        .filter(|p| p.ends_with(".ex"))
        .collect();
    let file_set: BTreeSet<String> = ex_files.iter().cloned().collect();
    let mut texts: BTreeMap<String, String> = BTreeMap::new();
    let mut mods: Vec<elixir::Module> = vec![];
    for f in &ex_files {
        let text = read(root, Path::new(f));
        mods.extend(elixir::scan(f, &text));
        texts.insert(f.clone(), text);
    }

    // Templates add their mentions to the first module of the file that embeds them.
    for p in &paths {
        let t = rel(p);
        let is_template = m
            .sources
            .templates
            .iter()
            .any(|ext| t.ends_with(&format!(".{ext}")));
        if !is_template {
            continue;
        }
        let owner = template_owner(&t, &file_set);
        if let Some(first) = owner.and_then(|o| mods.iter_mut().find(|x| x.file == o)) {
            let ns = first.name.split('.').next().unwrap_or("").to_string();
            let refs = elixir::template_refs(&read(root, p), &ns);
            first.refs.extend(refs);
        }
    }

    let by_name: BTreeMap<&str, Vec<usize>> = mods.iter().enumerate().fold(
        BTreeMap::new(),
        |mut acc: BTreeMap<&str, Vec<usize>>, (i, x)| {
            acc.entry(x.name.as_str()).or_default().push(i);
            acc
        },
    );
    let resolve = |cands: &[String]| -> Vec<usize> {
        cands
            .iter()
            .find_map(|c| by_name.get(c.as_str()))
            .cloned()
            .unwrap_or_default()
    };

    // Roots, then a breadth-first walk over the mentions.
    let mut reached = vec![false; mods.len()];
    let mut queue = VecDeque::new();
    let push = |i: usize, reached: &mut Vec<bool>, q: &mut VecDeque<usize>| {
        if !reached[i] {
            reached[i] = true;
            q.push_back(i);
        }
    };
    for (i, x) in mods.iter().enumerate() {
        if m.roots.modules.iter().any(|g| glob::module(g, &x.name)) {
            push(i, &mut reached, &mut queue);
        }
    }
    for d in &m.roots.dynamic {
        let re = Regex::new(&d.contains).expect("validated in map::parse");
        for (i, x) in mods.iter().enumerate() {
            if glob::module(&d.modules, &x.name) && re.is_match(&texts[&x.file]) {
                push(i, &mut reached, &mut queue);
            }
        }
    }
    for g in &m.roots.files {
        // Walk only the glob's literal prefix (`config/*.exs` walks `config/`).
        let base: Vec<&str> = g.split('/').take_while(|s| !s.contains('*')).collect();
        let mut found = vec![];
        let start = root.join(base.join("/"));
        if start.is_file() {
            found.push(PathBuf::from(base.join("/")));
        } else {
            walk(root, &start, &mut found);
        }
        for p in found.iter().map(|p| rel(p)) {
            if glob::path(g, &p) {
                for cands in elixir::template_refs(&read(root, Path::new(&p)), "") {
                    for i in resolve(&cands[1..]) {
                        push(i, &mut reached, &mut queue);
                    }
                }
            }
        }
    }
    while let Some(i) = queue.pop_front() {
        for cands in &mods[i].refs {
            for j in resolve(cands) {
                push(j, &mut reached, &mut queue);
            }
        }
    }

    // Rust markers.
    let marker_re = Regex::new(MARKER).unwrap();
    let item_re = Regex::new(ITEM).unwrap();
    let rust_dir = root.join(&m.sources.rust);
    let mut rs = vec![];
    walk(&rust_dir, &rust_dir, &mut rs);
    let rust_prefix = m.sources.rust.trim_end_matches('/');
    let mut markers: Vec<Marker> = vec![];
    for inside in rs.iter().map(|p| rel(p)) {
        let p = format!("{rust_prefix}/{inside}");
        let mut parts = inside.splitn(3, '/');
        let (Some(krate), Some("src"), Some(_)) = (parts.next(), parts.next(), parts.next()) else {
            continue;
        };
        if !p.ends_with(".rs") {
            continue;
        }
        let text = read(root, Path::new(&p));
        let has_code = text
            .lines()
            .any(|l| !l.trim_start().starts_with("//") && item_re.is_match(l));
        for (n, l) in text.lines().enumerate() {
            if let Some(c) = marker_re.captures(l) {
                for g in c[1].split(|ch: char| ch == ',' || ch.is_whitespace()) {
                    if g.is_empty() {
                        continue;
                    }
                    markers.push(Marker {
                        file: p.clone(),
                        line: n + 1,
                        krate: krate.to_string(),
                        glob: g.to_string(),
                        matches: mods.iter().filter(|x| glob::module(g, &x.name)).count(),
                        has_code,
                    });
                }
            }
        }
    }

    // Started: the target crate exists and, when the target names a module, so does its
    // file (`src/<module>.rs` or `src/<module>/mod.rs`).
    let started = |t: &map::Target| -> bool {
        let Some(c) = t.evidence_crate() else {
            return false;
        };
        let dir = root.join(&m.sources.rust).join(c);
        dir.join("Cargo.toml").is_file()
            && t.module_path().is_none_or(|p| {
                dir.join(format!("src/{p}.rs")).is_file()
                    || dir.join(format!("src/{p}/mod.rs")).is_file()
            })
    };

    let mut failures = vec![];
    let mut warnings = vec![];
    let mut rows: Vec<ModuleRow> = vec![];
    for (i, x) in mods.iter().enumerate() {
        let area = m.areas.iter().find(|a| a.takes(&x.name, reached[i]));
        let claims: Vec<&Marker> = markers
            .iter()
            .filter(|k| glob::module(&k.glob, &x.name))
            .collect();
        let evidence = area.and_then(|a| {
            claims.iter().find(|k| {
                k.has_code
                    && a.target.kind != map::Kind::Drop
                    && a.target.evidence_crate() == Some(k.krate.as_str())
            })
        });
        let status = area.map(|a| {
            if a.target.kind == map::Kind::Drop {
                Status::Dropped
            } else if evidence.is_some() {
                Status::Ported
            } else if started(&a.target) {
                Status::InProgress
            } else {
                Status::Todo
            }
        });
        let Some(a) = area else {
            failures.push(format!(
                "unmapped: {} ({}:{}) matches no area in the port map",
                x.name, x.file, x.line
            ));
            rows.push(ModuleRow {
                module: x.name.clone(),
                file: x.file.clone(),
                line: x.line,
                lines: x.lines,
                area: None,
                status: None,
                reachable: reached[i],
                evidence: None,
            });
            continue;
        };
        for e in &claims {
            if a.target.kind == map::Kind::Drop {
                failures.push(format!(
                    "{}:{}: marks {} as ported, but area {} drops it",
                    e.file, e.line, x.name, a.id
                ));
            } else if a.target.evidence_crate() != Some(e.krate.as_str()) {
                failures.push(format!(
                    "{}:{}: ports {} into crate {}, but area {} targets {}",
                    e.file,
                    e.line,
                    x.name,
                    e.krate,
                    a.id,
                    a.target.label()
                ));
            }
        }
        rows.push(ModuleRow {
            module: x.name.clone(),
            file: x.file.clone(),
            line: x.line,
            lines: x.lines,
            area: Some(a.id.clone()),
            status,
            reachable: reached[i],
            evidence: evidence.map(|e| e.file.clone()),
        });
    }
    for k in &markers {
        if !k.has_code {
            failures.push(format!(
                "{}:{}: claims `port: {}` but the file holds no Rust item",
                k.file, k.line, k.glob
            ));
        }
        if k.matches == 0 {
            warnings.push(format!(
                "{}:{}: `port: {}` matches no Elixir module (deleted, or a typo)",
                k.file, k.line, k.glob
            ));
        }
    }

    let drops = |id: &Option<String>| {
        id.as_ref().is_some_and(|id| {
            m.areas
                .iter()
                .any(|a| &a.id == id && a.target.kind == map::Kind::Drop)
        })
    };
    let mut totals = Counts::default();
    for r in &rows {
        totals.add(r, drops(&r.area));
    }
    totals.finish(file_set.len());

    let mut areas = vec![];
    for a in &m.areas {
        let mut c = Counts::default();
        let mut files = BTreeSet::new();
        for r in rows.iter().filter(|r| r.area.as_deref() == Some(&a.id)) {
            c.add(r, a.target.kind == map::Kind::Drop);
            files.insert(r.file.as_str());
        }
        c.finish(files.len());
        let exists = started(&a.target);
        let status = if c.modules == 0 {
            warnings.push(format!("area {}: its globs match no module", a.id));
            Status::Empty
        } else if a.target.kind == map::Kind::Drop {
            Status::Dropped
        } else if c.ported.modules == c.modules {
            Status::Ported
        } else if c.ported.modules > 0 || exists {
            Status::InProgress
        } else {
            Status::Todo
        };
        areas.push(AreaRow {
            id: a.id.clone(),
            title: a.title.clone(),
            wave: a.wave,
            target: a.target.clone(),
            target_label: a.target.label(),
            reason: a.reason.clone(),
            status,
            globs: a.modules.clone(),
            started: exists,
            counts: c,
        });
    }

    let mut waves = vec![];
    let mut sorted: Vec<&map::Wave> = m.waves.iter().collect();
    sorted.sort_by_key(|w| w.wave);
    for w in sorted {
        let ids: Vec<String> = m
            .areas
            .iter()
            .filter(|a| a.wave == w.wave)
            .map(|a| a.id.clone())
            .collect();
        let mut c = Counts::default();
        let mut files = BTreeSet::new();
        for r in rows
            .iter()
            .filter(|r| r.area.as_ref().is_some_and(|a| ids.contains(a)))
        {
            c.add(r, drops(&r.area));
            files.insert(r.file.as_str());
        }
        c.finish(files.len());
        waves.push(WaveRow {
            wave: w.wave,
            title: w.title.clone(),
            goal: w.goal.clone(),
            areas: ids,
            counts: c,
        });
    }

    let sources = BTreeMap::from([
        ("map", "share/port/map.yaml".to_string()),
        ("elixir", m.sources.elixir.clone()),
        ("rust", m.sources.rust.clone()),
    ]);
    let mut reached_tally = Tally::default();
    for r in rows.iter().filter(|r| r.reachable) {
        reached_tally.add(r.lines);
    }
    Ledger {
        schema: SCHEMA,
        sources,
        roots: RootsRow {
            declared: m.roots.clone(),
            reached: reached_tally,
        },
        totals,
        waves,
        areas,
        markers,
        modules: rows,
        check: Check {
            ok: failures.is_empty(),
            failures,
            warnings,
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn templates_find_their_module_file() {
        let files: BTreeSet<String> = [
            "lib/w/x_live.ex",
            "lib/w/page_html.ex",
            "lib/w/components/layouts.ex",
        ]
        .iter()
        .map(|s| s.to_string())
        .collect();
        assert_eq!(
            template_owner("lib/w/x_live.html.heex", &files).as_deref(),
            Some("lib/w/x_live.ex")
        );
        assert_eq!(
            template_owner("lib/w/page_html/home.html.heex", &files).as_deref(),
            Some("lib/w/page_html.ex")
        );
        assert_eq!(
            template_owner("lib/w/components/layouts/root.html.heex", &files).as_deref(),
            Some("lib/w/components/layouts.ex")
        );
        assert_eq!(template_owner("lib/w/orphan.html.heex", &files), None);
        assert_eq!(template_owner("noslash", &files), None);
    }

    #[test]
    fn percentages_round_to_one_decimal_and_survive_an_empty_tree() {
        let mut c = Counts::default();
        c.finish(0);
        assert_eq!(c.done_percent, 0.0);
        let mut c = Counts {
            lines: 3,
            ..Default::default()
        };
        c.ported.lines = 1;
        c.finish(1);
        assert_eq!(c.ported_percent, 33.3);
        assert_eq!(Status::Empty.as_str(), "empty");
    }
}
