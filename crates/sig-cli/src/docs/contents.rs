//! `sig docs contents`: a README's contents section lists the README's directory.
//!
//! port: Mix.Tasks.Docs.Sync
//!
//! A README opts in with a marked section:
//!
//! ```text
//! <!-- contents:begin -->
//! - [scripts/](scripts/) - build and smoke-test scripts
//! - [_index.md](_index.md) - the section index of the documentation site
//! <!-- contents:end -->
//! ```
//!
//! Each item starts with a link whose target names one entry of the directory; a trailing `/`
//! marks a directory. An entry may link to its URL instead (`- [scripts/](https://…/scripts)`):
//! then the link text names the entry and the URL's path must end with that name. Indented
//! lines continue the item above them, blank lines are allowed. A directory's entries are its
//! files and directories except the README itself, dot entries and what git ignores. READMEs
//! without the markers are not checked.
//!
//! Issues: `missing` (an entry the section does not list), `extra` (an item naming nothing),
//! `duplicate`, `malformed` (a line that is no item, continuation or blank) and `markers`
//! (a begin marker without its end, markers out of order, or more than one section).
//!
//! `--fix` keeps the items that still name an entry (text and order), drops extra and
//! duplicate items, appends the missing entries sorted, and still fails on what it leaves for
//! a person (malformed lines, broken markers). `--dry-run` prints what `--fix` would write.

use super::Report;
use regex::Regex;
use std::collections::{BTreeMap, HashSet};
use std::path::Path;
use std::sync::LazyLock;

const BEGIN: &str = "<!-- contents:begin -->";
const END: &str = "<!-- contents:end -->";

static ITEM: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[-*] \[([^\]]*)\]\(([^) \t\n\x0B\x0C\r]+)\)").unwrap());

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Check,
    Fix,
    DryRun,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Token {
    Item { name: String, lines: Vec<String> },
    Blank(String),
    Malformed(String),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Section {
    before: Vec<String>,
    pub tokens: Vec<Token>,
    after: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Issue {
    Markers(&'static str),
    Missing(String),
    Extra(String),
    Duplicate(String),
    Malformed(String),
}

impl Issue {
    fn render(&self, file: &str) -> String {
        match self {
            Issue::Markers(reason) => format!("{file}: {reason}"),
            Issue::Missing(n) => {
                format!("{file}: missing {n} (in the directory, not in the contents section)")
            }
            Issue::Extra(n) => {
                format!("{file}: extra {n} (in the contents section, not in the directory)")
            }
            Issue::Duplicate(n) => format!("{file}: duplicate {n}"),
            Issue::Malformed(l) => format!(
                "{file}: malformed line {} (not an item, a continuation or blank)",
                inspect(l)
            ),
        }
    }
}

/// A string as Elixir's `inspect/1` shows it: in double quotes, `"` and `\` escaped.
fn inspect(s: &str) -> String {
    let mut out = String::from("\"");
    let mut chars = s.chars().peekable();
    while let Some(c) = chars.next() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\t' => out.push_str("\\t"),
            '\r' => out.push_str("\\r"),
            '#' if chars.peek() == Some(&'{') => out.push_str("\\#"),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

/// Split a README into the text before its contents section, the section and the text after.
/// `Ok(None)` without markers, `Err(reason)` when they are broken.
pub fn parse(content: &str) -> Result<Option<Section>, &'static str> {
    let lines: Vec<&str> = content.split('\n').collect();
    let at = |marker: &str| -> Vec<usize> {
        (0..lines.len())
            .filter(|i| lines[*i].trim() == marker)
            .collect()
    };
    let (begins, ends) = (at(BEGIN), at(END));
    match (begins.as_slice(), ends.as_slice()) {
        ([], []) => Ok(None),
        ([b], [e]) if b < e => {
            let own = |r: &[&str]| r.iter().map(|s| s.to_string()).collect::<Vec<_>>();
            Ok(Some(Section {
                before: own(&lines[..*b]),
                tokens: tokenize(&lines[b + 1..*e]),
                after: own(&lines[e + 1..]),
            }))
        }
        ([_], [_]) => Err("the end marker comes before the begin marker"),
        (b, e) if b.len() > 1 || e.len() > 1 => Err("more than one contents section"),
        ([], _) => Err("an end marker without a begin marker"),
        _ => Err("a begin marker without an end marker"),
    }
}

fn tokenize(body: &[&str]) -> Vec<Token> {
    let mut tokens: Vec<Token> = vec![];
    for line in body {
        if line.trim().is_empty() {
            tokens.push(Token::Blank(line.to_string()));
        } else if let Some(c) = ITEM.captures(line) {
            tokens.push(match entry_name(&c[1], &c[2]) {
                Some(name) => Token::Item {
                    name,
                    lines: vec![line.to_string()],
                },
                None => Token::Malformed(line.to_string()),
            });
        } else if line.starts_with([' ', '\t', '\n', '\x0B', '\x0C', '\r'])
            && matches!(tokens.last(), Some(Token::Item { .. }))
        {
            if let Some(Token::Item { lines, .. }) = tokens.last_mut() {
                lines.push(line.to_string());
            }
        } else {
            tokens.push(Token::Malformed(line.to_string()));
        }
    }
    tokens
}

/// A URL target: the text names the entry, and the URL's path must end with it.
fn entry_name(text: &str, target: &str) -> Option<String> {
    let url = target
        .strip_prefix("https://")
        .or_else(|| target.strip_prefix("http://"));
    match url {
        None => Some(path_name(target)),
        Some(rest) => {
            let name = path_name(text.trim());
            // the authority ends at the first `/`, `?` or `#`; only a `/` starts a path
            let path = match rest.find(['/', '?', '#']) {
                Some(i) if rest[i..].starts_with('/') => {
                    rest[i..].split(['?', '#']).next().unwrap_or("")
                }
                _ => "",
            };
            (!name.is_empty() && path.trim_end_matches('/').ends_with(&format!("/{name}")))
                .then_some(name)
        }
    }
}

fn path_name(target: &str) -> String {
    let head = target.split('#').next().unwrap_or("");
    let mut s = head;
    while let Some(r) = s.strip_prefix("./") {
        s = r;
    }
    s.trim_end_matches('/').to_string()
}

/// The entries a contents section of `dir`'s README must list: its files and directories
/// (directories with a trailing `/`), sorted, without the README, dot entries and anything
/// git ignores.
pub fn entries(dir: &Path) -> Result<Vec<String>, String> {
    let rd = std::fs::read_dir(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    let names: Vec<String> = rd
        .flatten()
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .filter(|n| !n.starts_with('.') && n != "README.md")
        .map(|n| {
            if dir.join(&n).is_dir() {
                format!("{n}/")
            } else {
                n
            }
        })
        .collect();
    let ignored = if names.is_empty() {
        HashSet::new()
    } else {
        super::ignored(dir, &names)
    };
    let mut kept: Vec<String> = names.into_iter().filter(|n| !ignored.contains(n)).collect();
    kept.sort();
    Ok(kept)
}

fn listed(section: &Section) -> Vec<&str> {
    section
        .tokens
        .iter()
        .filter_map(|t| match t {
            Token::Item { name, .. } => Some(name.as_str()),
            _ => None,
        })
        .collect()
}

pub fn issues(section: &Section, entries: &[String]) -> Vec<Issue> {
    let listed = listed(section);
    let names: Vec<&str> = entries.iter().map(|e| e.trim_end_matches('/')).collect();
    let mut out: Vec<Issue> = names
        .iter()
        .filter(|n| !listed.contains(n))
        .map(|n| Issue::Missing(n.to_string()))
        .collect();
    let mut seen = HashSet::new();
    out.extend(
        listed
            .iter()
            .filter(|n| seen.insert(**n) && !names.contains(n))
            .map(|n| Issue::Extra(n.to_string())),
    );
    let mut counts: BTreeMap<&str, usize> = BTreeMap::new();
    for n in &listed {
        *counts.entry(n).or_default() += 1;
    }
    out.extend(
        counts
            .into_iter()
            .filter(|(_, c)| *c > 1)
            .map(|(n, _)| Issue::Duplicate(n.to_string())),
    );
    out.extend(section.tokens.iter().filter_map(|t| match t {
        Token::Malformed(l) => Some(Issue::Malformed(l.clone())),
        _ => None,
    }));
    out
}

pub fn fix(section: &Section, entries: &[String]) -> Section {
    let names: Vec<&str> = entries.iter().map(|e| e.trim_end_matches('/')).collect();
    let mut seen = HashSet::new();
    let mut kept: Vec<Token> = section
        .tokens
        .iter()
        .filter(|t| match t {
            Token::Item { name, .. } => names.contains(&name.as_str()) && seen.insert(name.clone()),
            _ => true,
        })
        .cloned()
        .collect();
    while matches!(kept.last(), Some(Token::Blank(_))) {
        kept.pop();
    }
    let have: HashSet<String> = kept
        .iter()
        .filter_map(|t| match t {
            Token::Item { name, .. } => Some(name.clone()),
            _ => None,
        })
        .collect();
    for e in entries {
        let name = e.trim_end_matches('/');
        if !have.contains(name) {
            kept.push(Token::Item {
                name: name.to_string(),
                lines: vec![format!("- [{e}]({e})")],
            });
        }
    }
    Section {
        tokens: kept,
        ..section.clone()
    }
}

fn section_lines(section: &Section) -> Vec<String> {
    section
        .tokens
        .iter()
        .flat_map(|t| match t {
            Token::Item { lines, .. } => lines.clone(),
            Token::Blank(l) | Token::Malformed(l) => vec![l.clone()],
        })
        .collect()
}

fn render(section: &Section) -> String {
    let mut all = section.before.clone();
    all.push(BEGIN.into());
    all.extend(section_lines(section));
    all.push(END.into());
    all.extend(section.after.iter().cloned());
    all.join("\n")
}

/// The READMEs to read, relative to `root`: those named, else the staged ones, else every
/// `README.md` git knows (outside a repository, found by walking, without `deps/`, `_build/`,
/// `node_modules/` and dot directories). A README git lists but the tree lacks is skipped.
pub fn readmes(root: &Path, staged_only: bool, named: &[String]) -> Vec<String> {
    if !named.is_empty() {
        return named.to_vec();
    }
    let mut files = if staged_only {
        super::git(
            root,
            &[
                "diff",
                "--cached",
                "--name-only",
                "--diff-filter=ACMR",
                "-z",
            ],
        )
        .map(|o| super::nul_paths(&o))
        .unwrap_or_default()
    } else {
        match super::git(
            root,
            &[
                "ls-files",
                "--cached",
                "--others",
                "--exclude-standard",
                "-z",
            ],
        ) {
            Some(o) => super::nul_paths(&o),
            None => {
                let mut all = vec![];
                walk_readmes(root, "", &mut all);
                all
            }
        }
    };
    files.retain(|f| {
        Path::new(f).file_name().is_some_and(|n| n == "README.md") && root.join(f).is_file()
    });
    files.sort();
    files
}

fn walk_readmes(root: &Path, rel: &str, out: &mut Vec<String>) {
    let Ok(rd) = std::fs::read_dir(root.join(rel)) else {
        return;
    };
    for e in rd.flatten() {
        let name = e.file_name().to_string_lossy().into_owned();
        if name.starts_with('.') {
            continue;
        }
        let path = if rel.is_empty() {
            name.clone()
        } else {
            format!("{rel}/{name}")
        };
        match e.file_type() {
            Ok(t) if t.is_dir() => {
                if !matches!(name.as_str(), "deps" | "_build" | "node_modules") {
                    walk_readmes(root, &path, out);
                }
            }
            _ if name == "README.md" => out.push(path),
            _ => {}
        }
    }
}

/// One README: `None` without a section, otherwise its issues after the mode acted.
fn process(
    root: &Path,
    readme: &str,
    mode: Mode,
    r: &mut Report,
) -> Result<Option<Vec<Issue>>, String> {
    let path = root.join(readme);
    let content = std::fs::read_to_string(&path).map_err(|e| format!("{readme}: {e}"))?;
    let section = match parse(&content) {
        Ok(None) => return Ok(None),
        Err(reason) => return Ok(Some(vec![Issue::Markers(reason)])),
        Ok(Some(s)) => s,
    };
    let dir = path.parent().unwrap_or(root);
    let entries = entries(dir)?;
    let found = issues(&section, &entries);
    if found.is_empty() || mode == Mode::Check {
        return Ok(Some(found));
    }
    let fixed = fix(&section, &entries);
    match mode {
        Mode::Fix => {
            let new = render(&fixed);
            if new != content {
                std::fs::write(&path, new).map_err(|e| format!("{readme}: {e}"))?;
                r.info(format!("Fixed the contents section of {readme}"));
            }
            Ok(Some(issues(&fixed, &entries)))
        }
        _ => {
            r.info(format!("Would write the contents section of {readme}:"));
            for l in section_lines(&fixed) {
                r.info(format!("  {l}"));
            }
            Ok(Some(found))
        }
    }
}

/// `sig docs contents`.
pub fn run(root: &Path, mode: Mode, staged_only: bool, named: &[String]) -> Result<Report, String> {
    let mut r = Report::new();
    let mut sections = 0;
    let mut all: Vec<String> = vec![];
    for readme in readmes(root, staged_only, named) {
        if let Some(found) = process(root, &readme, mode, &mut r)? {
            sections += 1;
            all.extend(found.iter().map(|i| i.render(&readme)));
        }
    }
    for l in &all {
        r.error(format!("  {l}"));
    }
    let summary = format!("{sections} contents sections: {} issues", all.len());
    if all.is_empty() {
        r.info(summary);
    } else {
        r.ok = false;
        r.error(format!("sig docs contents: {summary}"));
    }
    Ok(r)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn url_items_are_named_by_their_text() {
        let u = "https://github.com/korczis/sig/tree/main/x";
        assert_eq!(entry_name("lib/", &format!("{u}/lib")), Some("lib".into()));
        assert_eq!(
            entry_name("mix.exs", &format!("{u}/mix.exs#L1")),
            Some("mix.exs".into())
        );
        assert_eq!(entry_name("lib/", &format!("{u}/src")), None);
        assert_eq!(entry_name("x", "https://example.com"), None);
        assert_eq!(entry_name("t", "././a/#x"), Some("a".into()));
    }

    #[test]
    fn markers_are_judged_in_order() {
        let s = |b: &str| parse(b).map(|o| o.is_some());
        assert_eq!(s("x"), Ok(false));
        assert_eq!(s(&format!("{BEGIN}\n{END}")), Ok(true));
        assert_eq!(
            s(&format!("{END}\n{BEGIN}")),
            Err("the end marker comes before the begin marker")
        );
        assert_eq!(
            s(&format!("{BEGIN}\n{BEGIN}")),
            Err("more than one contents section")
        );
        assert_eq!(s(END), Err("an end marker without a begin marker"));
        assert_eq!(s(BEGIN), Err("a begin marker without an end marker"));
    }

    #[test]
    fn inspect_quotes_as_elixir_does() {
        assert_eq!(inspect(r#"a "b" \c"#), r#""a \"b\" \\c""#);
    }
}
