//! The knowledge base, the pure part: one document of a Majordomus `.ai/repo` layer read into
//! one record. No I/O: the host decides which files may be read and hands over their text.
//!
//! A document is Markdown with optional YAML front matter (context documents
//! `schema: context/v1`, ADRs `schema: adr/v1`, rules `kind: rule`, curated knowledge notes),
//! or a YAML file of the layer's plan (`project/milestones/*.yaml`, `project/issues/*.yaml`).
//! Malformed front matter is an error that names the path, never a panic.

use serde::{Deserialize, Serialize};
use serde_yaml::{Mapping, Value as Yaml};

/// One knowledge record: what a document is, what it says in a line, and where it lives.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub struct Record {
    /// The front matter's `id` (a rule's is `id@version`), else the path.
    pub id: String,
    /// `adr`, `rule`, `context`, `knowledge` (a curated note), `milestone`, `issue`,
    /// another front-matter `kind` as written, `document` (Markdown without front matter) or
    /// `data` (YAML that names no kind).
    pub kind: String,
    pub title: String,
    /// `description`, `statement`, `objective` or `outcome`, else the first paragraph.
    pub summary: String,
    /// The Markdown body without its front matter, or the YAML text.
    pub text: String,
    pub path: String,
}

/// The fields a summary is taken from, in order of preference.
const SUMMARY_FIELDS: [&str; 4] = ["description", "statement", "objective", "outcome"];

/// Read one document into a record. `path` is the document's path in its repository; it names
/// the document in every error and decides what a YAML file of the plan is.
pub fn parse(path: &str, text: &str) -> Result<Record, String> {
    let text = text.replace("\r\n", "\n");
    let yaml_file = path.ends_with(".yaml") || path.ends_with(".yml");
    let (front, body) = if yaml_file {
        (Some(mapping(path, &text, "malformed_yaml")?), text.trim())
    } else {
        match split_front_matter(path, &text)? {
            Some((fm, body)) => (Some(mapping(path, fm, "malformed_front_matter")?), body),
            None => (None, text.trim()),
        }
    };
    let field = |k: &str| front.as_ref().and_then(|m| scalar(m, k));
    let kind = kind_of(path, field("kind"), front.is_some(), yaml_file);
    let id = match (field("id"), field("version")) {
        (Some(id), Some(v)) if kind == "rule" => format!("{id}@{v}"),
        (Some(id), _) => id,
        (None, _) => path.to_string(),
    };
    let title = field("title")
        .or_else(|| heading(body))
        .unwrap_or_else(|| stem(path));
    let summary = SUMMARY_FIELDS
        .iter()
        .find_map(|k| field(k))
        // a YAML file's text is data, not prose: no summary field, no summary
        .unwrap_or_else(|| {
            if yaml_file {
                String::new()
            } else {
                first_paragraph(body)
            }
        });
    Ok(Record {
        id,
        kind,
        title: squash(&title),
        summary: squash(&summary),
        text: body.to_string(),
        path: path.to_string(),
    })
}

/// The front matter and the body, when the document opens with a `---` line.
fn split_front_matter<'a>(path: &str, text: &'a str) -> Result<Option<(&'a str, &'a str)>, String> {
    let Some(rest) = text.strip_prefix("---\n") else {
        return Ok(None);
    };
    let mut at = 0;
    for line in rest.split_inclusive('\n') {
        if line.trim_end() == "---" {
            return Ok(Some((&rest[..at], rest[at + line.len()..].trim())));
        }
        at += line.len();
    }
    Err(format!(
        "malformed_front_matter: {path}: no closing `---` line"
    ))
}

fn mapping(path: &str, yaml: &str, error: &str) -> Result<Mapping, String> {
    match serde_yaml::from_str::<Yaml>(yaml) {
        Ok(Yaml::Mapping(m)) => Ok(m),
        Ok(_) => Err(format!("{error}: {path}: not a mapping")),
        Err(e) => lenient(yaml).ok_or_else(|| format!("{error}: {path}: {e}")),
    }
}

/// Majordomus reads front matter line by line: a top-level `key: value` takes the rest of the
/// line as text, so a title with `: ` or a leading backtick, which YAML refuses, is still a
/// field. The same reading, used only when the YAML parser refuses. Indented and `- ` lines
/// belong to the key above and carry no scalar, as does a flow list or map closed on its line.
/// Still malformed: a top-level line that is not `key: value`, a value that opens a YAML flow
/// or block it does not close on that line (`[`, `{`, `|`, `>`, `&`, `*`, `!`), and a quote
/// that is never closed.
fn lenient(yaml: &str) -> Option<Mapping> {
    let mut m = Mapping::new();
    for line in yaml.lines() {
        if line.trim().is_empty() || line.starts_with(['#', ' ', '\t', '-']) {
            continue;
        }
        let (key, value) = line.split_once(':')?;
        if !key
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || "_-.".contains(c))
        {
            return None;
        }
        let value = value.trim();
        let value = match value.chars().next() {
            None => continue,
            // a flow list or map closed on its line (`tags: [a, b]`) carries no scalar
            Some('[') if value.ends_with(']') => continue,
            Some('{') if value.ends_with('}') => continue,
            Some('[' | '{' | '|' | '>' | '&' | '*' | '!') => return None,
            Some(q @ ('"' | '\'')) if value.len() > 1 && value.ends_with(q) => {
                &value[1..value.len() - 1]
            }
            Some('"' | '\'') => return None,
            Some(_) => value,
        };
        m.insert(Yaml::String(key.into()), Yaml::String(value.into()));
    }
    Some(m)
}

/// A scalar field as text: strings as written, numbers and booleans in their YAML spelling.
fn scalar(m: &Mapping, key: &str) -> Option<String> {
    match m.get(key)? {
        Yaml::String(s) => Some(s.clone()),
        Yaml::Number(n) => Some(n.to_string()),
        Yaml::Bool(b) => Some(b.to_string()),
        _ => None,
    }
    .filter(|s| !s.trim().is_empty())
}

fn kind_of(path: &str, kind: Option<String>, front: bool, yaml_file: bool) -> String {
    let under =
        |dir: &str| path.contains(&format!("/{dir}/")) || path.starts_with(&format!("{dir}/"));
    match kind {
        Some(k) if k == "context" && under("knowledge/curated") => "knowledge".into(),
        Some(k) => k,
        None if yaml_file && under("project/milestones") => "milestone".into(),
        None if yaml_file && under("project/issues") => "issue".into(),
        None if yaml_file => "data".into(),
        None if front => "context".into(),
        None => "document".into(),
    }
}

fn heading(body: &str) -> Option<String> {
    body.lines()
        .find_map(|l| l.strip_prefix("# "))
        .map(str::to_string)
}

fn stem(path: &str) -> String {
    let base = path.rsplit('/').next().unwrap_or(path);
    base.rsplit_once('.').map_or(base, |(s, _)| s).to_string()
}

/// The first run of non-blank lines that are not headings.
fn first_paragraph(body: &str) -> String {
    let mut para: Vec<&str> = vec![];
    for line in body.lines() {
        let blank = line.trim().is_empty();
        if blank || line.starts_with('#') {
            if !para.is_empty() {
                break;
            }
            continue;
        }
        para.push(line.trim());
    }
    para.join(" ")
}

/// Runs of whitespace as one space: a title or summary is one line.
fn squash(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_context_document() {
        let r = parse(
            ".ai/repo/README.md",
            "---\nschema: context/v1\nid: ai.repo\nkind: context\ntitle: The layer\n\
             description: What the layer\n  holds.\n---\n\n# The layer\n\nBody text.\n",
        )
        .unwrap();
        assert_eq!(
            (r.id.as_str(), r.kind.as_str(), r.title.as_str()),
            ("ai.repo", "context", "The layer")
        );
        assert_eq!(r.summary, "What the layer holds.");
        assert_eq!(r.text, "# The layer\n\nBody text.");
        assert_eq!(r.path, ".ai/repo/README.md");
    }

    #[test]
    fn an_adr_summarises_its_first_paragraph() {
        let r = parse(
            ".ai/repo/adrs/0006-x.md",
            "---\r\nschema: adr/v1\r\nid: adr-0006\r\nkind: adr\r\ntitle: SIG is the receptionist\r\n\
             ---\r\n\r\n# 6. SIG\r\n\r\n## Context\r\nThis repository holds\r\ntwo products.\r\n\r\nMore.\r\n",
        )
        .unwrap();
        assert_eq!((r.id.as_str(), r.kind.as_str()), ("adr-0006", "adr"));
        assert_eq!(r.summary, "This repository holds two products.");
    }

    #[test]
    fn a_rule_is_identified_with_its_version_and_summarised_by_its_description() {
        let r = parse(
            ".ai/repo/rules/project/x.v1.md",
            "---\nid: project.x\nversion: 1\nkind: rule\ntitle: X\ndescription: Short.\n\
             statement: Long.\n---\n\n# Rationale\n",
        )
        .unwrap();
        assert_eq!((r.id.as_str(), r.kind.as_str()), ("project.x@1", "rule"));
        assert_eq!(r.summary, "Short.");
        let s = parse(
            "r.md",
            "---\nid: p.y\nversion: 2\nkind: rule\nstatement: Only a statement.\n---\n",
        )
        .unwrap();
        assert_eq!(
            (s.id.as_str(), s.summary.as_str()),
            ("p.y@2", "Only a statement.")
        );
        // a version outside a rule does not change the identity
        let c = parse("c.md", "---\nid: c\nversion: 3\nkind: context\n---\n").unwrap();
        assert_eq!(c.id, "c");
    }

    #[test]
    fn a_curated_note_is_knowledge() {
        let r = parse(
            ".ai/repo/knowledge/curated/disk.md",
            "---\nid: n\nkind: context\ntitle: Disk\ndescription: du misleads.\n---\n# Disk\n",
        )
        .unwrap();
        assert_eq!(
            (r.kind.as_str(), r.summary.as_str()),
            ("knowledge", "du misleads.")
        );
        let top = parse("knowledge/curated/x.md", "---\nkind: context\n---\nx\n").unwrap();
        assert_eq!(top.kind, "knowledge");
    }

    #[test]
    fn milestones_and_issues_are_yaml() {
        let m = parse(
            ".ai/repo/project/milestones/M001.yaml",
            "id: \"M001\"\ntitle: \"Trunk\"\nproblem: \"p\"\noutcome: \"main holds SIG\"\norder: 1\n",
        )
        .unwrap();
        assert_eq!(
            (m.id.as_str(), m.kind.as_str(), m.summary.as_str()),
            ("M001", "milestone", "main holds SIG")
        );
        assert!(m.text.starts_with("id: \"M001\""));
        let i = parse(
            ".ai/repo/project/issues/I004.yml",
            "id: I004\ntitle: Parse\nobjective: A pure module.\n",
        )
        .unwrap();
        assert_eq!(
            (i.kind.as_str(), i.summary.as_str()),
            ("issue", "A pure module.")
        );
        let d = parse("project/data.yaml", "id: 7\nenabled: true\nlist: [1]\n").unwrap();
        assert_eq!(
            (d.id.as_str(), d.kind.as_str(), d.title.as_str()),
            ("7", "data", "data")
        );
        assert_eq!(d.summary, "");
        let k = parse("x.yaml", "kind: profile\ntitle: T\ndescription: D\n").unwrap();
        assert_eq!((k.kind.as_str(), k.id.as_str()), ("profile", "x.yaml"));
        // a blank field is absent, a list is not a title, a boolean is spelled as YAML does
        let b = parse(
            "b.yaml",
            "id: b\nstatement: true\ntitle: [x]\ndescription: \" \"\n",
        )
        .unwrap();
        assert_eq!((b.title.as_str(), b.summary.as_str()), ("b", "true"));
    }

    #[test]
    fn no_front_matter_is_a_document() {
        let r = parse(
            ".ai/repo/prompts/continue.md",
            "# Continue\nwhere\nyou left off.\n\n## Then\n",
        )
        .unwrap();
        assert_eq!(
            (r.id.as_str(), r.kind.as_str(), r.title.as_str()),
            (".ai/repo/prompts/continue.md", "document", "Continue")
        );
        assert_eq!(r.summary, "where you left off.");
        let bare = parse("notes/plain.md", "Just text.").unwrap();
        assert_eq!(
            (bare.title.as_str(), bare.summary.as_str()),
            ("plain", "Just text.")
        );
        let untitled = parse("x.md", "---\nid: x\n---\n").unwrap();
        assert_eq!(
            (untitled.kind.as_str(), untitled.title.as_str()),
            ("context", "x")
        );
        assert_eq!(stem("noext"), "noext");
    }

    /// The first `p.len()` bytes of `e`, so a mismatch prints the whole error.
    fn head<'a>(e: &'a str, p: &str) -> &'a str {
        e.get(..p.len()).unwrap_or(e)
    }

    #[test]
    fn front_matter_yaml_refuses_is_read_line_by_line_as_majordomus_does() {
        let r = parse(
            ".ai/repo/adrs/0002-x.md",
            "---\nschema: adr/v1\nid: adr-0002\nkind: adr\n# a comment\n\n\
             title: SIG Dev Federation: a registry\ntags:\n  - sig\n- top\n\
             statement: `yarn scan` runs gitleaks\ndescription: \"Before \"cleaning up\" files.\"\n\
             version: '1'\ndepends_on: [project.x@1]\nmeta: {a: 1}\n---\n# Body\n",
        )
        .unwrap();
        assert_eq!(
            (r.id.as_str(), r.kind.as_str(), r.title.as_str()),
            ("adr-0002", "adr", "SIG Dev Federation: a registry")
        );
        assert_eq!(r.summary, "Before \"cleaning up\" files.");
        let s = parse(
            "s.md",
            "---\nkind: rule\nid: r\nversion: '2'\nstatement: `x`: y\n---\n",
        )
        .unwrap();
        assert_eq!((s.id.as_str(), s.summary.as_str()), ("r@2", "`x`: y"));
        // what the line reading does not make sense of stays malformed
        for fm in [
            "title: a: b\njust words\n",
            "title: a: b\nbad key: x\n",
            "title: a: b\nlist: [x\n",
            "title: a: b\nmap: {x\n",
            "title: a: b\nblock: |\n  text\n",
            "title: a: b\nquote: \"never closed\n",
            "title: a: b\nquote: \"\n",
        ] {
            let e = parse("m.md", &format!("---\n{fm}---\n")).unwrap_err();
            assert_eq!(
                head(&e, "malformed_front_matter: m.md:"),
                "malformed_front_matter: m.md:"
            );
        }
    }

    #[test]
    fn malformed_front_matter_is_an_error_naming_the_path() {
        let unclosed = parse("a/open.md", "---\nid: x\n# never closed\n").unwrap_err();
        assert_eq!(
            head(&unclosed, "malformed_front_matter: a/open.md:"),
            "malformed_front_matter: a/open.md:"
        );
        let bad = parse("a/bad.md", "---\nid: [unclosed\n---\nbody\n").unwrap_err();
        assert_eq!(
            head(&bad, "malformed_front_matter: a/bad.md:"),
            "malformed_front_matter: a/bad.md:"
        );
        let scalar = parse("a/scalar.md", "---\njust a string\n---\n").unwrap_err();
        assert_eq!(scalar, "malformed_front_matter: a/scalar.md: not a mapping");
        let yaml = parse("p/issues/I1.yaml", "id: [x\n").unwrap_err();
        assert_eq!(
            head(&yaml, "malformed_yaml: p/issues/I1.yaml:"),
            "malformed_yaml: p/issues/I1.yaml:"
        );
        let list = parse("p/issues/I2.yaml", "- a\n- b\n").unwrap_err();
        assert_eq!(list, "malformed_yaml: p/issues/I2.yaml: not a mapping");
    }
}
