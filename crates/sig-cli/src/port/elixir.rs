//! A static reader of Elixir sources, enough for the port ledger: which modules a file
//! defines, how many of its lines each one owns, and which module names each one mentions.
//!
//! It reads text, it does not compile. It assumes `mix format` layout (a block closes with
//! `end` at the indentation of the line that opened it), skips heredoc bodies and comment
//! lines, and resolves a mentioned name through the file's aliases, the auto-aliases of its
//! nested modules, `__MODULE__` and Phoenix router `scope ..., Alias do` blocks. A name that
//! names no scanned module is ignored, so mentions of Elixir, OTP and dependency modules cost
//! nothing. The result over-approximates reachability (a name in a plain string counts),
//! which is the safe side for proposing a module as dead.

use regex::Regex;
use std::collections::BTreeMap;
use std::sync::OnceLock;

/// One module as defined in a file.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Module {
    /// Fully qualified name (`Sig.OSINT.ProviderRegistry`); a file that defines no module
    /// yields one pseudo-module named after its path, which no module glob matches.
    pub name: String,
    /// Path relative to the scanned root, `/` separated.
    pub file: String,
    /// 1-based line of its `defmodule`/`defprotocol`.
    pub line: usize,
    /// Lines it owns: its span minus the spans of modules nested in it. A file's preamble
    /// and trailing lines belong to its first module, so a file's modules sum to its lines.
    pub lines: usize,
    /// Each mentioned name as a list of candidate full names, tried in order.
    pub refs: Vec<Vec<String>>,
}

fn re(cell: &'static OnceLock<Regex>, src: &str) -> &'static Regex {
    cell.get_or_init(|| Regex::new(src).expect("static regex"))
}

const NAME: &str = r"(?:__MODULE__|[A-Z]\w*)(?:\.[A-Z]\w*)*";

fn def_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    re(
        &R,
        &format!(r"^(\s*)(?:defmodule|defprotocol)\s+({NAME})\s*(,\s*do:|\bdo\b)?"),
    )
}

fn scope_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    re(
        &R,
        r#"^(\s*)scope\s+"[^"]*"\s*,\s*([A-Z]\w*(?:\.[A-Z]\w*)*)\b[^\n]*\bdo\s*$"#,
    )
}

fn token_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    re(&R, &format!(r"(?:^|[^\w.:@])({NAME})"))
}

fn alias_as_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    re(&R, &format!(r"\balias\s+({NAME})\s*,\s*as:\s*([A-Z]\w*)"))
}

fn alias_multi_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    re(&R, &format!(r"\balias\s+({NAME})\.\{{([^}}]*)\}}"))
}

fn alias_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    re(&R, &format!(r"\balias\s+({NAME})"))
}

/// Mark each line: `true` when it is code (not inside a heredoc body, not a comment line).
/// The line that opens a heredoc counts as code up to its `"""`; the closing line does not.
fn code_lines(lines: &[&str]) -> Vec<Option<String>> {
    let mut out = Vec::with_capacity(lines.len());
    let mut in_doc: Option<&str> = None;
    for line in lines {
        if let Some(q) = in_doc {
            if line.matches(q).count() % 2 == 1 {
                in_doc = None;
            }
            out.push(None);
            continue;
        }
        let trimmed = line.trim_start();
        if trimmed.starts_with('#') {
            out.push(None);
            continue;
        }
        let mut code = (*line).to_string();
        for q in ["\"\"\"", "'''"] {
            if line.matches(q).count() % 2 == 1 {
                in_doc = Some(q);
                code = line[..line.find(q).unwrap()].to_string();
                break;
            }
        }
        out.push(Some(code));
    }
    out
}

/// The line index of the `end` closing a block opened at `start` with indentation `indent`.
fn block_end(lines: &[&str], code: &[Option<String>], start: usize, indent: &str) -> usize {
    let close = format!("{indent}end");
    (start + 1..lines.len())
        .find(|&i| code[i].is_some() && lines[i].trim_end() == close)
        .unwrap_or(lines.len().saturating_sub(1))
}

struct Span {
    name: String,
    start: usize,
    end: usize,
}

/// Read one file. `file` is the path recorded on its modules.
pub fn scan(file: &str, text: &str) -> Vec<Module> {
    let lines: Vec<&str> = text.lines().collect();
    let code = code_lines(&lines);

    // Module spans, outermost first; a nested module's name is prefixed by its parent's.
    let mut spans: Vec<Span> = vec![];
    for (i, c) in code.iter().enumerate() {
        let Some(c) = c else { continue };
        let Some(m) = def_re().captures(c) else {
            continue;
        };
        let indent = m.get(1).unwrap().as_str();
        let raw = m.get(2).unwrap().as_str();
        let end = match m.get(3).map(|d| d.as_str()) {
            Some(d) if d.starts_with(',') => i,
            Some(_) => block_end(&lines, &code, i, indent),
            None => continue,
        };
        let parent = spans
            .iter()
            .rev()
            .find(|s| s.start < i && i <= s.end)
            .map(|s| s.name.clone());
        let name = match (raw.strip_prefix("__MODULE__"), parent) {
            (Some(rest), Some(p)) => format!("{p}{rest}"),
            (None, Some(p)) => format!("{p}.{raw}"),
            (_, None) => raw.trim_start_matches("__MODULE__.").to_string(),
        };
        spans.push(Span {
            name,
            start: i,
            end,
        });
    }
    if spans.is_empty() {
        spans.push(Span {
            name: file.to_string(),
            start: 0,
            end: lines.len().saturating_sub(1),
        });
    }

    // The innermost span owning each line; lines outside every span go to the first module.
    let owner: Vec<usize> = (0..lines.len())
        .map(|i| {
            spans
                .iter()
                .enumerate()
                .rev()
                .find(|(_, s)| s.start <= i && i <= s.end)
                .map_or(0, |(k, _)| k)
        })
        .collect();

    // Router scopes: a `scope "/x", Alias do` block prefixes the names inside it.
    let mut scopes: Vec<(usize, usize, String)> = vec![];
    for (i, c) in code.iter().enumerate() {
        let Some(c) = c else { continue };
        if let Some(m) = scope_re().captures(c) {
            let end = block_end(&lines, &code, i, m.get(1).unwrap().as_str());
            let outer = scopes
                .iter()
                .rev()
                .find(|(s, e, _)| *s < i && i <= *e)
                .map(|(_, _, p)| p.clone());
            let alias = m.get(2).unwrap().as_str();
            let prefix = match outer {
                Some(p) => format!("{p}.{alias}"),
                None => alias.to_string(),
            };
            scopes.push((i, end, prefix));
        }
    }

    // File-scoped aliases: explicit ones, then the auto-alias of every nested module.
    let mut aliases: BTreeMap<String, String> = BTreeMap::new();
    let expand = |raw: &str, at: usize| -> String {
        match raw.strip_prefix("__MODULE__") {
            Some(rest) => format!("{}{rest}", spans[owner[at]].name),
            None => raw.to_string(),
        }
    };
    let joined: Vec<(usize, &str)> = code
        .iter()
        .enumerate()
        .filter_map(|(i, c)| c.as_deref().map(|c| (i, c)))
        .collect();
    let flat: String = joined
        .iter()
        .map(|(_, c)| *c)
        .collect::<Vec<_>>()
        .join("\n");
    let line_of = |offset: usize| -> usize {
        let k = flat[..offset].matches('\n').count();
        joined[k].0
    };
    for m in alias_multi_re().captures_iter(&flat) {
        let base = expand(&m[1], line_of(m.get(0).unwrap().start()));
        for part in m[2].split(',') {
            let part = part.trim();
            if part.is_empty() {
                continue;
            }
            let last = part.rsplit('.').next().unwrap_or(part).to_string();
            aliases.insert(last, format!("{base}.{part}"));
        }
    }
    for m in alias_as_re().captures_iter(&flat) {
        let full = expand(&m[1], line_of(m.get(0).unwrap().start()));
        aliases.insert(m[2].to_string(), full);
    }
    for m in alias_re().captures_iter(&flat) {
        let tail = &flat[m.get(0).unwrap().end()..];
        if tail.starts_with(".{") || tail.trim_start().starts_with(',') {
            continue;
        }
        let full = expand(&m[1], line_of(m.get(0).unwrap().start()));
        let last = full.rsplit('.').next().unwrap_or(&full).to_string();
        aliases.entry(last).or_insert(full);
    }
    for s in spans.iter().filter(|s| s.name.contains('.')) {
        let last = s.name.rsplit('.').next().unwrap().to_string();
        aliases.entry(last).or_insert_with(|| s.name.clone());
    }

    let mut modules: Vec<Module> = spans
        .iter()
        .map(|s| Module {
            name: s.name.clone(),
            file: file.to_string(),
            line: s.start + 1,
            lines: 0,
            refs: vec![],
        })
        .collect();
    for (i, o) in owner.iter().enumerate() {
        modules[*o].lines += 1;
        let Some(c) = &code[i] else { continue };
        let scope: Vec<&str> = scopes
            .iter()
            .filter(|(s, e, _)| *s <= i && i <= *e)
            .map(|(_, _, p)| p.as_str())
            .collect();
        for t in token_re().captures_iter(c) {
            let raw = &t[1];
            let mut cands = vec![];
            if let Some(rest) = raw.strip_prefix("__MODULE__") {
                cands.push(format!("{}{rest}", spans[*o].name));
            } else {
                let (first, rest) = match raw.split_once('.') {
                    Some((f, r)) => (f, Some(r)),
                    None => (raw, None),
                };
                if let Some(a) = aliases.get(first) {
                    cands.push(match rest {
                        Some(r) => format!("{a}.{r}"),
                        None => a.clone(),
                    });
                }
                for p in scope.iter().rev() {
                    cands.push(format!("{p}.{raw}"));
                }
                cands.push(raw.to_string());
            }
            modules[*o].refs.push(cands);
        }
    }
    modules
}

/// Names a template mentions (`.heex`, `.eex`), each with `SigWeb.`-style candidates under
/// the given namespace prefix as well as the bare name.
pub fn template_refs(text: &str, namespace: &str) -> Vec<Vec<String>> {
    token_re()
        .captures_iter(text)
        .map(|t| vec![format!("{namespace}.{}", &t[1]), t[1].to_string()])
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const SRC: &str = r#"defmodule Sig.Outer do
  @moduledoc """
  Mentions Sig.NotAReference in prose.
  defmodule Sig.Fake do
  """
  alias Sig.Other.Thing
  alias Sig.Multi.{One, Two}
  alias Sig.Renamed, as: R
  # Sig.Commented is not a reference

  def run, do: Thing.go() && One.x() && R.y() && Inner.z() && __MODULE__.Inner.z()

  defmodule Inner do
    def z, do: Sig.Plain.call()
  end

  def after_inner, do: :ok
end

defprotocol Sig.Proto do
  def f(x)
end

defmodule Sig.OneLiner, do: def(x, do: 1)

defmodule Sig.Self do
  alias __MODULE__.Helper
  alias Sig.Trailing.{A, }

  defmodule __MODULE__.Helper do
    def h, do: Helper.h() && A.a()
  end
end

defmodule Sig.NoDo
"#;

    fn names(ms: &[Module]) -> Vec<(&str, usize, usize)> {
        ms.iter()
            .map(|m| (m.name.as_str(), m.line, m.lines))
            .collect()
    }

    #[test]
    fn modules_spans_and_lines_sum_to_the_file() {
        let ms = scan("lib/x.ex", SRC);
        assert_eq!(
            names(&ms),
            vec![
                ("Sig.Outer", 1, 20),
                ("Sig.Outer.Inner", 13, 3),
                ("Sig.Proto", 20, 3),
                ("Sig.OneLiner", 24, 1),
                ("Sig.Self", 26, 5),
                ("Sig.Self.Helper", 30, 3),
            ]
        );
        let helper = &ms[5].refs;
        assert!(
            helper.iter().any(|c| c[0] == "Sig.Self.Helper"),
            "{helper:?}"
        );
        assert!(
            helper.iter().any(|c| c[0] == "Sig.Trailing.A"),
            "{helper:?}"
        );
        assert_eq!(
            ms.iter().map(|m| m.lines).sum::<usize>(),
            SRC.lines().count()
        );
    }

    #[test]
    fn references_resolve_through_aliases_and_skip_docs_and_comments() {
        let ms = scan("lib/x.ex", SRC);
        let outer: Vec<String> = ms[0].refs.iter().map(|c| c[0].clone()).collect();
        for want in [
            "Sig.Other.Thing",
            "Sig.Multi.One",
            "Sig.Renamed",
            "Sig.Outer.Inner",
        ] {
            assert!(outer.contains(&want.to_string()), "{want} in {outer:?}");
        }
        let all: Vec<&String> = ms.iter().flat_map(|m| m.refs.iter().flatten()).collect();
        assert!(!all.iter().any(|r| r.contains("NotAReference")));
        assert!(!all.iter().any(|r| r.contains("Commented")));
        assert!(!all.iter().any(|r| r.contains("Fake")));
        assert!(ms[1].refs.iter().any(|c| c.contains(&"Sig.Plain".into())));
    }

    #[test]
    fn router_scopes_prefix_names() {
        let src = r#"defmodule SigWeb.Router do
  scope "/", SigWeb do
    live "/x", XLive.Index, :index
    scope "/api", API do
      get "/p", OSINTController, :list
    end
  end
end
"#;
        let ms = scan("lib/r.ex", src);
        let flat: Vec<&String> = ms[0].refs.iter().flatten().collect();
        assert!(flat.contains(&&"SigWeb.XLive.Index".to_string()));
        assert!(flat.contains(&&"SigWeb.API.OSINTController".to_string()));
    }

    #[test]
    fn a_file_without_modules_is_one_pseudo_module() {
        let ms = scan("lib/empty.ex", "# nothing\n:ok\n");
        assert_eq!(names(&ms), vec![("lib/empty.ex", 1, 2)]);
        assert!(template_refs("<SigWeb.Layouts.app>", "SigWeb")[0]
            .contains(&"SigWeb.SigWeb.Layouts".to_string()));
    }
}
