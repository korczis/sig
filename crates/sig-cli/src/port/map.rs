//! `share/port/map.yaml`: the port plan as data. It carries rules only (module globs to a
//! target, a wave and a reason); the module list itself is always scanned from `lib/`.

use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

pub const SCHEMA: &str = "sig.port.map/v1";

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Map {
    pub schema: String,
    #[serde(default)]
    pub sources: Sources,
    #[serde(default)]
    pub roots: Roots,
    pub waves: Vec<Wave>,
    pub areas: Vec<Area>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields, default)]
pub struct Sources {
    /// The Elixir tree whose `**/*.ex` files are the port's denominator.
    pub elixir: String,
    /// Template extensions read for module mentions only (their lines are not counted).
    pub templates: Vec<String>,
    /// The Rust workspace: `<rust>/<crate>/src/**/*.rs` carry the port markers.
    pub rust: String,
}

impl Default for Sources {
    fn default() -> Self {
        Self {
            elixir: "lib".into(),
            templates: vec!["heex".into(), "eex".into()],
            rust: "crates".into(),
        }
    }
}

#[derive(Debug, Clone, Default, Deserialize, Serialize)]
#[serde(deny_unknown_fields, default)]
pub struct Roots {
    /// Modules that run without being named by another module: the OTP application, the
    /// router and endpoint, Mix tasks.
    pub modules: Vec<String>,
    /// Files outside the scanned tree whose every module mention is a root (`config/*.exs`).
    pub files: Vec<String>,
    /// Modules reached by run-time discovery, with the source test that proves it.
    pub dynamic: Vec<Dynamic>,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Dynamic {
    pub modules: String,
    /// A regular expression the module's file must match (e.g. the behaviour it declares).
    pub contains: String,
    pub reason: String,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Wave {
    pub wave: u32,
    pub title: String,
    pub goal: String,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Area {
    pub id: String,
    pub title: String,
    /// Module globs; a module belongs to the first area (in file order) with a matching glob.
    pub modules: Vec<String>,
    pub target: Target,
    pub wave: u32,
    pub reason: String,
    /// When set, the area takes only modules whose reachability equals it; the others fall
    /// through to later areas. `reachable: false` turns "dead code is dropped" into a rule.
    #[serde(default)]
    pub reachable: Option<bool>,
}

impl Area {
    pub fn takes(&self, module: &str, reached: bool) -> bool {
        self.reachable.is_none_or(|r| r == reached)
            && self.modules.iter().any(|g| super::glob::module(g, module))
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, Serialize)]
#[serde(rename_all = "kebab-case")]
pub enum Kind {
    /// A Rust crate (and optionally a module in it).
    Crate,
    /// A `sig` subcommand, in the `sig-cli` crate.
    Cli,
    /// A LiveView page that becomes a static or wasm page of the Pages site.
    StaticSite,
    /// Not ported, for the stated reason.
    Drop,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Target {
    pub kind: Kind,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[serde(rename = "crate")]
    pub krate: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub module: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub command: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub page: Option<String>,
}

impl Target {
    /// The crate whose sources must carry the port markers of this target.
    pub fn evidence_crate(&self) -> Option<&str> {
        match self.kind {
            Kind::Drop => None,
            Kind::Cli => Some(self.krate.as_deref().unwrap_or("sig-cli")),
            _ => self.krate.as_deref(),
        }
    }

    /// The Rust module a target names, as a path under its crate's `src/`: a crate
    /// target's `module`, or a cli target's subcommand (`sig dev doctor` -> `dev`).
    pub fn module_path(&self) -> Option<String> {
        let m = match self.kind {
            Kind::Crate => self.module.clone(),
            Kind::Cli => self
                .command
                .as_deref()
                .and_then(|c| c.split_whitespace().nth(1))
                .map(Into::into),
            _ => None,
        };
        m.map(|m| m.replace("::", "/").replace('-', "_"))
    }

    /// One line for humans: `crate sig-osint::providers`, `cli sig adr list`, ...
    pub fn label(&self) -> String {
        match self.kind {
            Kind::Drop => "drop".into(),
            Kind::Cli => format!("cli `{}`", self.command.as_deref().unwrap_or("sig")),
            Kind::StaticSite => format!(
                "site {} ({})",
                self.page.as_deref().unwrap_or("/"),
                self.evidence_crate().unwrap_or("?")
            ),
            Kind::Crate => match &self.module {
                Some(m) => format!("crate {}::{m}", self.evidence_crate().unwrap_or("?")),
                None => format!("crate {}", self.evidence_crate().unwrap_or("?")),
            },
        }
    }
}

/// Parse and validate a map; every error names the area it is about.
pub fn parse(text: &str) -> Result<Map, String> {
    let map: Map = serde_yaml::from_str(text).map_err(|e| format!("port map: {e}"))?;
    if map.schema != SCHEMA {
        return Err(format!(
            "port map: schema {:?}, expected {SCHEMA:?}",
            map.schema
        ));
    }
    let waves: BTreeSet<u32> = map.waves.iter().map(|w| w.wave).collect();
    if waves.len() != map.waves.len() {
        return Err("port map: a wave number is declared twice".into());
    }
    let mut ids = BTreeSet::new();
    for a in &map.areas {
        let at = |m: &str| format!("port map: area {:?}: {m}", a.id);
        if !ids.insert(a.id.as_str()) {
            return Err(at("declared twice"));
        }
        if a.modules.is_empty() {
            return Err(at("no module globs"));
        }
        if a.reason.trim().is_empty() {
            return Err(at("no reason"));
        }
        if !waves.contains(&a.wave) {
            return Err(at(&format!("wave {} is not declared", a.wave)));
        }
        let t = &a.target;
        match t.kind {
            Kind::Drop if t.krate.is_some() || t.command.is_some() || t.page.is_some() => {
                return Err(at("a drop names no crate, command or page"))
            }
            Kind::Crate if t.krate.is_none() => return Err(at("a crate target names its crate")),
            Kind::Cli if t.command.is_none() => return Err(at("a cli target names its command")),
            Kind::StaticSite if t.page.is_none() || t.krate.is_none() => {
                return Err(at("a static-site target names its page and crate"))
            }
            _ => {}
        }
    }
    for d in &map.roots.dynamic {
        regex::Regex::new(&d.contains)
            .map_err(|e| format!("port map: dynamic root {:?}: {e}", d.modules))?;
    }
    Ok(map)
}

#[cfg(test)]
mod tests {
    use super::*;

    const OK: &str = r#"
schema: sig.port.map/v1
waves: [{wave: 1, title: t, goal: g}]
areas:
  - {id: a, title: A, modules: [X.**], wave: 1, reason: r, target: {kind: crate, crate: c}}
"#;

    #[test]
    fn a_valid_map_parses_with_default_sources() {
        let m = parse(OK).unwrap();
        assert_eq!(m.sources.elixir, "lib");
        assert_eq!(m.areas[0].target.label(), "crate c");
    }

    #[test]
    fn invalid_maps_are_refused_with_the_area_named() {
        for (from, to, want) in [
            (
                "wave: 1, reason",
                "wave: 2, reason",
                "wave 2 is not declared",
            ),
            ("reason: r", "reason: ' '", "no reason"),
            ("modules: [X.**]", "modules: []", "no module globs"),
            ("kind: crate, crate: c", "kind: crate", "names its crate"),
            ("kind: crate, crate: c", "kind: cli", "names its command"),
            (
                "kind: crate, crate: c",
                "kind: static-site, crate: c",
                "page and crate",
            ),
            (
                "kind: crate, crate: c",
                "kind: drop, crate: c",
                "a drop names no",
            ),
            ("kind: crate, crate: c", "kind: nope", "unknown variant"),
            ("sig.port.map/v1", "v0", "schema"),
        ] {
            let err = parse(&OK.replace(from, to)).unwrap_err();
            assert!(err.contains(want), "{want}: {err}");
        }
        let waves = OK.replace(
            "waves: [{wave: 1, title: t, goal: g}]",
            "waves: [{wave: 1, title: t, goal: g}, {wave: 1, title: u, goal: h}]",
        );
        assert!(parse(&waves)
            .unwrap_err()
            .contains("wave number is declared twice"));
        let twice = format!("{OK}  - {{id: a, title: A, modules: [Y], wave: 1, reason: r, target: {{kind: drop}}}}\n");
        assert!(parse(&twice).unwrap_err().contains("declared twice"));
    }

    #[test]
    fn labels_name_the_target() {
        let t = |k, c: Option<&str>, m: Option<&str>| Target {
            kind: k,
            krate: c.map(Into::into),
            module: m.map(Into::into),
            command: Some("sig adr list".into()),
            page: Some("/osint/".into()),
        };
        assert_eq!(t(Kind::Cli, None, None).label(), "cli `sig adr list`");
        assert_eq!(t(Kind::Cli, None, None).evidence_crate(), Some("sig-cli"));
        assert_eq!(
            t(Kind::Crate, Some("sig-osint"), Some("providers")).label(),
            "crate sig-osint::providers"
        );
        assert_eq!(
            t(Kind::StaticSite, Some("sig-site"), None).label(),
            "site /osint/ (sig-site)"
        );
        assert_eq!(t(Kind::Drop, None, None).label(), "drop");
        assert_eq!(t(Kind::Drop, None, None).evidence_crate(), None);
    }
}
