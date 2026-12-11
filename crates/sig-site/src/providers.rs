//! The OSINT provider catalogue, read from files instead of a running
//! `Sig.OSINT.ProviderRegistry`.
//!
//! Two sources, in this order:
//!
//! 1. `lib/sig/osint/providers/**/*.ex`: every module under `Sig.OSINT.Providers` that
//!    declares `@behaviour Sig.OSINT.Provider` or `Sig.OSINT.Behaviour` (the registry's
//!    discovery rule). Its fields come from the map literal of `provider_info/0`; a module with
//!    only `metadata/0` gets the defaults `Sig.OSINT.ProviderAdapter` gives a behaviour module.
//! 2. `share/osint/providers/*.yaml`: the providers ported to data (`sig-osint`). A file
//!    replaces the Elixir entry with the same id, or adds one; the Elixir module name is kept
//!    when there is one.
//!
//! A provider is live unless it says `live: false`. The catalogue is sorted by id.

use crate::fsutil;
use serde::Serialize;
use serde_json::Value;
use std::collections::BTreeMap;
use std::path::Path;

/// `generated_from` of `api/providers.json`.
pub const GENERATED_FROM: &str =
    "lib/sig/osint/providers/**/*.ex and share/osint/providers/*.yaml (sig-site)";

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Provider {
    pub id: String,
    pub name: String,
    pub module: Option<String>,
    pub country: Option<String>,
    pub region: Option<String>,
    pub category: Option<String>,
    pub features: Vec<String>,
    pub live: bool,
    pub source: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize)]
pub struct Counts {
    pub total: usize,
    pub live: usize,
    pub stub: usize,
}

/// Totals of the catalogue: all, live and stub providers.
pub fn counts(providers: &[Provider]) -> Counts {
    let live = providers.iter().filter(|p| p.live).count();
    Counts {
        total: providers.len(),
        live,
        stub: providers.len() - live,
    }
}

/// The catalogue of the repository at `root`.
pub fn catalogue(root: &Path) -> Result<Vec<Provider>, String> {
    let mut by_id: BTreeMap<String, Provider> = BTreeMap::new();
    let dir = root.join("lib/sig/osint/providers");
    for file in fsutil::files(&dir, &|n| n.ends_with(".ex")) {
        let text = fsutil::read(&file)?;
        if let Some(p) = from_elixir(&text, &fsutil::rel(&file, root)) {
            by_id.insert(p.id.clone(), p);
        }
    }
    let data = root.join("share/osint/providers");
    for file in fsutil::files(&data, &|n| n.ends_with(".yaml")) {
        let text = fsutil::read(&file)?;
        let p = from_yaml(&text, &fsutil::rel(&file, root))?;
        let module = by_id.get(&p.id).and_then(|e| e.module.clone());
        by_id.insert(p.id.clone(), Provider { module, ..p });
    }
    Ok(by_id.into_values().collect())
}

/// A provider from one Elixir source, or `None` when the file declares none.
pub fn from_elixir(text: &str, source: &str) -> Option<Provider> {
    let module = regex::Regex::new(r"(?m)^defmodule\s+(Sig\.OSINT\.Providers\.[\w.]+)\s+do")
        .unwrap()
        .captures(text)?[1]
        .to_string();
    let behaviour =
        regex::Regex::new(r"(?m)^\s*@behaviour\s+Sig\.OSINT\.(Provider|Behaviour)\s*$").unwrap();
    if !behaviour.is_match(text) {
        return None;
    }
    let attrs = attributes(text);
    let fields = match function_map(text, "provider_info") {
        Some(map) => parse_map(map, &attrs),
        None => {
            // Sig.OSINT.ProviderAdapter.get_provider_info({:behaviour, module})
            let meta = parse_map(function_map(text, "metadata")?, &attrs);
            let mut f = BTreeMap::new();
            let id = module.trim_start_matches("Sig.OSINT.Providers.");
            f.insert("id".into(), Term::Text(snake(id)));
            if let Some(name) = meta.get("name") {
                f.insert("name".into(), name.clone());
            }
            f.insert("country".into(), Term::Text("CZ".into()));
            f.insert("region".into(), Term::Text("Central Europe".into()));
            f.insert("category".into(), Term::Text("general".into()));
            f.insert(
                "features".into(),
                Term::List(vec![Term::Text("entity_search".into())]),
            );
            if let Some(live) = meta.get("live") {
                f.insert("live".into(), live.clone());
            }
            f
        }
    };
    let text_of = |k: &str| match fields.get(k) {
        Some(Term::Text(s)) => Some(s.clone()),
        _ => None,
    };
    Some(Provider {
        id: text_of("id")?,
        name: text_of("name").unwrap_or_else(|| module.clone()),
        module: Some(module),
        country: text_of("country"),
        region: text_of("region"),
        category: text_of("category"),
        features: match fields.get("features") {
            Some(Term::List(items)) => items
                .iter()
                .filter_map(|t| match t {
                    Term::Text(s) => Some(s.clone()),
                    _ => None,
                })
                .collect(),
            _ => vec![],
        },
        live: fields.get("live") != Some(&Term::Bool(false)),
        source: Some(source.into()),
    })
}

/// A provider from a `share/osint/providers/<id>.yaml` file.
pub fn from_yaml(text: &str, source: &str) -> Result<Provider, String> {
    let v: Value = serde_yaml::from_str(text).map_err(|e| format!("{source}: {e}"))?;
    let s = |k: &str| v.get(k).and_then(Value::as_str).map(str::to_string);
    let id = s("id").ok_or_else(|| format!("{source}: no id"))?;
    Ok(Provider {
        name: s("name").unwrap_or_else(|| id.clone()),
        module: None,
        country: s("country"),
        region: s("region"),
        category: s("category"),
        features: v
            .get("features")
            .and_then(Value::as_array)
            .map(|a| {
                a.iter()
                    .filter_map(|f| f.as_str().map(str::to_string))
                    .collect()
            })
            .unwrap_or_default(),
        live: v.get("live").and_then(Value::as_bool) != Some(false),
        source: Some(source.into()),
        id,
    })
}

/// `Macro.underscore/1` of a module's last segments (`UkCompaniesHouse` -> `uk_companies_house`).
fn snake(name: &str) -> String {
    let mut out = String::new();
    let chars: Vec<char> = name.chars().collect();
    for (i, c) in chars.iter().enumerate() {
        if *c == '.' {
            out.push('/');
            continue;
        }
        if c.is_uppercase() && i > 0 && chars[i - 1] != '.' {
            let prev_lower = chars[i - 1].is_lowercase() || chars[i - 1].is_ascii_digit();
            let next_lower = chars.get(i + 1).is_some_and(|n| n.is_lowercase());
            if prev_lower || (chars[i - 1].is_uppercase() && next_lower) {
                out.push('_');
            }
        }
        out.extend(c.to_lowercase());
    }
    out
}

/// A value of an Elixir literal, as far as the catalogue needs one.
#[derive(Debug, Clone, PartialEq)]
enum Term {
    Text(String),
    Bool(bool),
    Nil,
    List(Vec<Term>),
    Other,
}

/// `@name value` module attributes holding a literal.
fn attributes(text: &str) -> BTreeMap<String, Term> {
    let re = regex::Regex::new(r"(?m)^\s*@([a-z_]\w*)\s+(.+?)\s*$").unwrap();
    re.captures_iter(text)
        .filter(|c| !matches!(&c[1], "moduledoc" | "doc" | "behaviour" | "impl" | "spec"))
        .map(|c| (c[1].to_string(), term(&c[2], &BTreeMap::new())))
        .collect()
}

/// The source of the map literal a zero-arity function returns (`def name do %{...} end`).
fn function_map<'a>(text: &'a str, name: &str) -> Option<&'a str> {
    let re = regex::Regex::new(&format!(r"(?m)^\s*def\s+{name}(\(\))?\s+do\s*\n\s*%\{{")).unwrap();
    let m = re.find(text)?;
    let start = m.end();
    let end = closing(&text[start..], '{', '}')?;
    Some(&text[start..start + end])
}

/// The index of the bracket closing an already opened one, skipping strings.
fn closing(s: &str, open: char, close: char) -> Option<usize> {
    let mut depth = 1;
    let mut in_str = false;
    let mut escaped = false;
    for (i, c) in s.char_indices() {
        if in_str {
            match (escaped, c) {
                (true, _) => escaped = false,
                (false, '\\') => escaped = true,
                (false, '"') => in_str = false,
                _ => {}
            }
            continue;
        }
        match c {
            '"' => in_str = true,
            c if c == open || "{[(".contains(c) => depth += 1,
            c if c == close || "}])".contains(c) => {
                depth -= 1;
                if depth == 0 {
                    return Some(i);
                }
            }
            _ => {}
        }
    }
    None
}

/// Splits at top-level commas, outside strings and brackets.
fn split_top(s: &str) -> Vec<&str> {
    let mut parts = vec![];
    let (mut depth, mut in_str, mut escaped, mut start) = (0i32, false, false, 0);
    for (i, c) in s.char_indices() {
        if in_str {
            match (escaped, c) {
                (true, _) => escaped = false,
                (false, '\\') => escaped = true,
                (false, '"') => in_str = false,
                _ => {}
            }
            continue;
        }
        match c {
            '"' => in_str = true,
            '{' | '[' | '(' => depth += 1,
            '}' | ']' | ')' => depth -= 1,
            ',' if depth == 0 => {
                parts.push(&s[start..i]);
                start = i + 1;
            }
            _ => {}
        }
    }
    parts.push(&s[start..]);
    parts.into_iter().filter(|p| !p.trim().is_empty()).collect()
}

/// `key: value` pairs of a map literal's body.
fn parse_map(body: &str, attrs: &BTreeMap<String, Term>) -> BTreeMap<String, Term> {
    let pair = regex::Regex::new(r"(?s)^\s*([a-z_]\w*[?!]?):\s+(.*?)\s*$").unwrap();
    split_top(body)
        .into_iter()
        .filter_map(|p| pair.captures(p))
        .map(|c| (c[1].to_string(), term(&c[2], attrs)))
        .collect()
}

fn term(src: &str, attrs: &BTreeMap<String, Term>) -> Term {
    let s = src.trim();
    match s {
        "true" => return Term::Bool(true),
        "false" => return Term::Bool(false),
        "nil" => return Term::Nil,
        _ => {}
    }
    if let Some(atom) = s.strip_prefix(':') {
        if let Some(quoted) = atom.strip_prefix('"').and_then(|a| a.strip_suffix('"')) {
            return Term::Text(unescape(quoted));
        }
        if atom
            .chars()
            .all(|c| c.is_alphanumeric() || "_?!@".contains(c))
        {
            return Term::Text(atom.into());
        }
    }
    if s.len() >= 2 && s.starts_with('"') && s.ends_with('"') && !s.contains("#{") {
        let inner = &s[1..s.len() - 1];
        if closing_quote(inner).is_none() {
            return Term::Text(unescape(inner));
        }
    }
    if let Some(inner) = s.strip_prefix('[').and_then(|r| r.strip_suffix(']')) {
        return Term::List(split_top(inner).iter().map(|i| term(i, attrs)).collect());
    }
    if let Some(name) = s.strip_prefix('@') {
        if let Some(t) = attrs.get(name) {
            return t.clone();
        }
    }
    Term::Other
}

/// The position of an unescaped quote inside a string's body (a sign of two strings).
fn closing_quote(inner: &str) -> Option<usize> {
    let mut escaped = false;
    for (i, c) in inner.char_indices() {
        match (escaped, c) {
            (true, _) => escaped = false,
            (false, '\\') => escaped = true,
            (false, '"') => return Some(i),
            _ => {}
        }
    }
    None
}

fn unescape(s: &str) -> String {
    let mut out = String::new();
    let mut chars = s.chars();
    while let Some(c) = chars.next() {
        if c == '\\' {
            match chars.next() {
                Some('n') => out.push('\n'),
                Some('t') => out.push('\t'),
                Some(other) => out.push(other),
                None => {}
            }
        } else {
            out.push(c);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    const STUB: &str = r#"
defmodule Sig.OSINT.Providers.AiRegistry do
  @behaviour Sig.OSINT.Provider

  @impl true
  def provider_info do
    %{
      id: :ai_registry,
      name: "Artificial Intelligence Registry",
      country: "CZ",
      rate_limits: %{max: 1, min: [2, 3]},
      features: [:entity_search, :ai_companies],
      live: false
    }
  end
end
"#;

    #[test]
    fn a_generated_stub_reads_as_the_registry_does() {
        let p = from_elixir(STUB, "lib/sig/osint/providers/ai_registry.ex").unwrap();
        assert_eq!(p.id, "ai_registry");
        assert_eq!(p.name, "Artificial Intelligence Registry");
        assert_eq!(p.module.as_deref(), Some("Sig.OSINT.Providers.AiRegistry"));
        assert_eq!(p.country.as_deref(), Some("CZ"));
        assert_eq!(p.region, None);
        assert_eq!(p.features, ["entity_search", "ai_companies"]);
        assert!(!p.live);
    }

    #[test]
    fn module_attributes_and_missing_live_mean_live() {
        let src = r#"
defmodule Sig.OSINT.Providers.Ares do
  @behaviour Sig.OSINT.Behaviour
  @provider_id :ares
  @base_url "https://ares.gov.cz"

  def provider_info do
    %{
      id: @provider_id,
      name: "ARES \"CZ\"",
      category: :business_registry,
      url: @base_url
    }
  end
end
"#;
        let p = from_elixir(src, "x.ex").unwrap();
        assert_eq!(p.id, "ares");
        assert_eq!(p.name, "ARES \"CZ\"");
        assert_eq!(p.category.as_deref(), Some("business_registry"));
        assert!(p.live);
    }

    #[test]
    fn a_behaviour_module_with_metadata_only_gets_the_adapter_defaults() {
        let src = r#"
defmodule Sig.OSINT.Providers.UkCompaniesHouse do
  @behaviour Sig.OSINT.Behaviour

  def metadata do
    %{name: "UK", live: false, region: "ignored"}
  end
end
"#;
        let p = from_elixir(src, "x.ex").unwrap();
        assert_eq!(p.id, "uk_companies_house");
        assert_eq!(p.region.as_deref(), Some("Central Europe"));
        assert_eq!(p.category.as_deref(), Some("general"));
        assert_eq!(p.features, ["entity_search"]);
        assert!(!p.live);
    }

    #[test]
    fn a_module_without_a_provider_behaviour_is_no_provider() {
        let src = "defmodule Sig.OSINT.Providers.Support.Query do\n  def text(q), do: q\nend\n";
        assert_eq!(from_elixir(src, "x.ex"), None);
        assert_eq!(from_elixir("defmodule Other do\nend\n", "x.ex"), None);
    }

    #[test]
    fn yaml_data_replaces_the_elixir_entry_and_keeps_its_module() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        fsutil::write(&root.join("lib/sig/osint/providers/ai_registry.ex"), STUB).unwrap();
        fsutil::write(
            &root.join("share/osint/providers/ai_registry.yaml"),
            "id: ai_registry\nname: AI\ncountry: CZ\nfeatures: [a]\nlive: true\n",
        )
        .unwrap();
        fsutil::write(
            &root.join("share/osint/providers/new_one.yaml"),
            "id: new_one\nlive: false\n",
        )
        .unwrap();
        let c = catalogue(root).unwrap();
        assert_eq!(c.len(), 2);
        assert_eq!(c[0].name, "AI");
        assert!(c[0].live);
        assert_eq!(
            c[0].module.as_deref(),
            Some("Sig.OSINT.Providers.AiRegistry")
        );
        assert_eq!(
            c[0].source.as_deref(),
            Some("share/osint/providers/ai_registry.yaml")
        );
        assert_eq!(c[1].id, "new_one");
        assert_eq!(c[1].module, None);
        assert_eq!(
            counts(&c),
            Counts {
                total: 2,
                live: 1,
                stub: 1
            }
        );
        assert!(from_yaml("name: x\n", "bad.yaml")
            .unwrap_err()
            .contains("no id"));
    }

    #[test]
    fn snake_case_follows_macro_underscore() {
        assert_eq!(snake("UkCompaniesHouse"), "uk_companies_house");
        assert_eq!(snake("DPH"), "dph");
        assert_eq!(
            snake("CzechRepublic.Business.ARES"),
            "czech_republic/business/ares"
        );
        assert_eq!(snake("HTTPClient"), "http_client");
    }

    #[test]
    fn literals_parse_and_unknown_terms_are_other() {
        let a = BTreeMap::new();
        assert_eq!(term("nil", &a), Term::Nil);
        assert_eq!(term("true", &a), Term::Bool(true));
        assert_eq!(term(r#":"odd atom""#, &a), Term::Text("odd atom".into()));
        assert_eq!(term(r#""a\nb\tc""#, &a), Term::Text("a\nb\tc".into()));
        assert_eq!(term(r##""#{x}""##, &a), Term::Other);
        assert_eq!(term("AresApi.url(:x)", &a), Term::Other);
        assert_eq!(term("@missing", &a), Term::Other);
        assert_eq!(term(r#""a" <> "b""#, &a), Term::Other);
    }
}
