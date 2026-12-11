//! `sig prompts`: the versioned prompts under `prompts/<category>/`, listed with their
//! metadata and shown whole. Ported from `mix prompts.list`.
//!
//! ```text
//! sig prompts list [<category>] [--search TEXT] [--tags a,b] [--format json|table|yaml]
//!                  [--verbose] [--dir DIR]
//! sig prompts show <category>/<name> [--dir DIR]
//! ```
//!
//! A prompt is an EEx template (`*.eex`) or a Markdown prompt (`*.md`); its name is the file
//! name without `.eex`. Metadata comes from a `---` front matter (`key: value` lines, `tags`
//! split on commas) or, without one, from `@key value` lines. The directory is `--dir`, else
//! `prompts/` in the working directory. Output is JSON unless `--format` asks for the table
//! or YAML.
//!
//! Divergence: the Elixir task listed only the EEx templates, so the Markdown prompts in
//! `prompts/` were invisible to it.
//!
//! port: Mix.Tasks.Prompts.List

use serde::Serialize;
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

const USAGE: &str = "usage: sig prompts list [<category>] [--search TEXT] [--tags a,b] \
[--format json|table|yaml] [--verbose] [--dir DIR] | sig prompts show <category>/<name> [--dir DIR]";

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct Prompt {
    pub name: String,
    pub category: String,
    pub path: PathBuf,
    pub description: String,
    pub tags: Vec<String>,
    pub version: String,
    pub author: String,
    /// `YYYY-MM-DD`, UTC.
    pub last_modified: String,
    pub size: u64,
}

#[derive(Default)]
struct Args {
    positional: Vec<String>,
    search: Option<String>,
    tags: Option<String>,
    format: Option<String>,
    verbose: bool,
    dir: Option<PathBuf>,
}

fn parse(args: &[String]) -> Result<Args, String> {
    let mut a = Args::default();
    let mut it = args.iter();
    while let Some(arg) = it.next() {
        let mut val = |n: &str| it.next().cloned().ok_or(format!("{n} needs a value"));
        match arg.as_str() {
            "--search" => a.search = Some(val("--search")?),
            "--tags" => a.tags = Some(val("--tags")?),
            "--format" => a.format = Some(val("--format")?),
            "--dir" => a.dir = Some(val("--dir")?.into()),
            "--verbose" => a.verbose = true,
            s if s.starts_with("--") => return Err(format!("unknown option {s}\n{USAGE}")),
            _ => a.positional.push(arg.clone()),
        }
    }
    Ok(a)
}

pub(crate) fn categories(share: &Path) -> BTreeMap<String, String> {
    let path = share.join("prompts/categories.yaml");
    std::fs::read_to_string(path)
        .ok()
        .and_then(|t| serde_yaml::from_str::<Value>(&t).ok())
        .and_then(|v| serde_json::from_value(v["categories"].clone()).ok())
        .unwrap_or_default()
}

/// The metadata of a prompt's text: front matter, else `@key value` lines.
pub fn metadata(content: &str) -> BTreeMap<String, Value> {
    let mut m = BTreeMap::new();
    let front = content
        .strip_prefix("---\n")
        .and_then(|rest| rest.find("\n---").map(|end| &rest[..end]));
    let put = |m: &mut BTreeMap<String, Value>, k: &str, v: &str| {
        let v = if k == "tags" {
            json!(v.split(',').map(|t| t.trim()).collect::<Vec<_>>())
        } else {
            json!(v)
        };
        m.insert(k.to_string(), v);
    };
    match front {
        Some(yaml) => {
            for line in yaml.lines() {
                if let Some((k, v)) = line.split_once(':') {
                    let v = v.trim().trim_matches(|c| c == '"' || c == '\'');
                    put(&mut m, k.trim(), v);
                }
            }
        }
        None => {
            let re = regex::Regex::new(r"@(\w+)\s+(.+)").unwrap();
            for c in re.captures_iter(content) {
                put(&mut m, &c[1], c[2].trim());
            }
        }
    }
    m
}

fn date(t: SystemTime) -> String {
    let days = t
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs() / 86_400) as i64;
    // civil from days (Howard Hinnant's algorithm)
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!("{y:04}-{m:02}-{d:02}")
}

fn read_prompt(path: &Path, category: &str) -> Option<Prompt> {
    let file = path.file_name()?.to_str()?;
    let name = if let Some(n) = file.strip_suffix(".eex") {
        n
    } else if file.ends_with(".md") {
        file
    } else {
        return None;
    };
    let content = std::fs::read_to_string(path).ok()?;
    let meta = metadata(&content);
    let text = |k: &str, d: &str| meta.get(k).and_then(Value::as_str).unwrap_or(d).to_string();
    let stat = std::fs::metadata(path).ok();
    Some(Prompt {
        name: name.into(),
        category: category.into(),
        path: path.into(),
        description: text("description", "No description available"),
        tags: meta
            .get("tags")
            .and_then(|t| serde_json::from_value(t.clone()).ok())
            .unwrap_or_default(),
        version: text("version", "1.0.0"),
        author: text("author", "Unknown"),
        last_modified: date(
            stat.as_ref()
                .and_then(|s| s.modified().ok())
                .unwrap_or_else(SystemTime::now),
        ),
        size: stat.map_or(0, |s| s.len()),
    })
}

/// The prompts of every category (or one), sorted by category, then name.
pub fn discover(dir: &Path, category: Option<&str>) -> Vec<Prompt> {
    let mut out = vec![];
    let Ok(rd) = std::fs::read_dir(dir) else {
        return out;
    };
    for c in rd.flatten().filter(|e| e.path().is_dir()) {
        let cat = c.file_name().to_string_lossy().into_owned();
        if category.is_some_and(|f| f != cat) {
            continue;
        }
        for f in std::fs::read_dir(c.path()).into_iter().flatten().flatten() {
            if let Some(p) = read_prompt(&f.path(), &cat) {
                out.push(p);
            }
        }
    }
    out.sort_by(|a, b| (&a.category, &a.name).cmp(&(&b.category, &b.name)));
    out
}

/// `--search`: case-insensitive, in the name, the description or a tag.
pub fn search(prompts: Vec<Prompt>, term: Option<&str>) -> Vec<Prompt> {
    let Some(t) = term.map(str::to_lowercase) else {
        return prompts;
    };
    prompts
        .into_iter()
        .filter(|p| {
            p.name.to_lowercase().contains(&t)
                || p.description.to_lowercase().contains(&t)
                || p.tags.iter().any(|g| g.to_lowercase().contains(&t))
        })
        .collect()
}

/// `--tags`: every requested tag, case-insensitive.
pub fn with_tags(prompts: Vec<Prompt>, tags: Option<&str>) -> Vec<Prompt> {
    let Some(tags) = tags else {
        return prompts;
    };
    let want: Vec<String> = tags.split(',').map(|t| t.trim().to_lowercase()).collect();
    prompts
        .into_iter()
        .filter(|p| {
            let have: Vec<String> = p.tags.iter().map(|t| t.to_lowercase()).collect();
            want.iter().all(|w| have.contains(w))
        })
        .collect()
}

fn size(n: u64) -> String {
    if n < 1024 {
        format!("{n} B")
    } else if n < 1024 * 1024 {
        format!("{:.1} KB", n as f64 / 1024.0)
    } else {
        format!("{:.1} MB", n as f64 / 1024.0 / 1024.0)
    }
}

fn grouped(prompts: &[Prompt]) -> BTreeMap<&str, Vec<&Prompt>> {
    let mut g: BTreeMap<&str, Vec<&Prompt>> = BTreeMap::new();
    for p in prompts {
        g.entry(&p.category).or_default().push(p);
    }
    g
}

pub fn table(prompts: &[Prompt], cats: &BTreeMap<String, String>, verbose: bool) -> String {
    if prompts.is_empty() {
        return "No prompts found matching criteria\n".into();
    }
    let mut s = format!("Available Prompts\n{}\n\n", "=".repeat(80));
    for (cat, ps) in grouped(prompts) {
        let about = cats.get(cat).map(String::as_str).unwrap_or("");
        s += &format!("{} ({about})\n{}\n", cat.to_uppercase(), "-".repeat(60));
        for p in ps {
            s += &format!("  {}\n", p.name);
            if verbose {
                s += &format!(
                    "     Description: {}\n     Tags: {}\n     Version: {}\n     Modified: {}\n     Size: {}\n",
                    p.description,
                    p.tags.join(", "),
                    p.version,
                    p.last_modified,
                    size(p.size)
                );
            } else {
                s += &format!("     {}\n", p.description);
            }
            s += "\n";
        }
    }
    s + format!("Summary: {} prompts available\n", prompts.len()).as_str()
}

pub fn yaml(prompts: &[Prompt], generated_at: &str) -> String {
    let mut s = "prompts:\n".to_string();
    for (cat, ps) in grouped(prompts) {
        s += &format!("  {cat}:\n");
        for p in ps {
            s += &format!(
                "    - name: {}\n      description: \"{}\"\n      tags: [{}]\n      version: {}\n      path: {}\n",
                p.name,
                p.description,
                p.tags.join(", "),
                p.version,
                p.path.display()
            );
        }
    }
    s + format!(
        "total_count: {}\ngenerated_at: {generated_at}\n",
        prompts.len()
    )
    .as_str()
}

fn now_iso() -> String {
    let t = SystemTime::now();
    let secs = t.duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs());
    let r = secs % 86_400;
    format!(
        "{}T{:02}:{:02}:{:02}Z",
        date(t),
        r / 3600,
        r % 3600 / 60,
        r % 60
    )
}

/// One prompt by `<category>/<name>`, with its content; only a prompt [`discover`] finds.
pub fn show(dir: &Path, id: &str) -> Result<Value, String> {
    let (cat, name) = id.split_once('/').ok_or(USAGE)?;
    let p = discover(dir, Some(cat))
        .into_iter()
        .find(|p| p.name == name)
        .ok_or_else(|| format!("no prompt {id} under {}", dir.display()))?;
    let content = std::fs::read_to_string(&p.path).map_err(|e| e.to_string())?;
    Ok(json!({"prompt": p, "content": content}))
}

pub fn main(share: &Path, args: &[String]) -> Result<Option<Value>, String> {
    let a = parse(args)?;
    let dir = a.dir.clone().unwrap_or_else(|| PathBuf::from("prompts"));
    match a.positional.first().map(String::as_str) {
        Some("list") => {
            if !dir.is_dir() {
                eprintln!("sig: Prompts directory not found: {}", dir.display());
            }
            let found = discover(&dir, a.positional.get(1).map(String::as_str));
            let found = with_tags(search(found, a.search.as_deref()), a.tags.as_deref());
            let cats = categories(share);
            match a.format.as_deref().unwrap_or("json") {
                "json" => Ok(Some(json!({"prompts": found, "total_count": found.len(),
                    "categories": cats, "generated_at": now_iso()}))),
                "table" => {
                    print!("{}", table(&found, &cats, a.verbose));
                    Ok(None)
                }
                "yaml" => {
                    print!("{}", yaml(&found, &now_iso()));
                    Ok(None)
                }
                f => Err(format!(
                    "Unknown format: {f}. Available formats: table, json, yaml"
                )),
            }
        }
        Some("show") => {
            let id = a.positional.get(1).ok_or(USAGE)?;
            Ok(Some(show(&dir, id)?))
        }
        _ => Err(USAGE.into()),
    }
}
