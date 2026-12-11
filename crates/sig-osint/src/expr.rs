//! The mapping language of a provider's response: small, total (an expression never fails,
//! a missing value is `null`) and pure.
//!
//! * a string is a **path** into the current record (`sidlo.textovaAdresa`), with `|` for
//!   the first non-null alternative (`ico|icoId`; `=text` as an alternative is a literal);
//!   roots: `$` (the record), `$query`, `$max_results`, `$provider`, `$body`, `$status`,
//!   `$capture.<group>`, `$env.<NAME>`, `@<field>` (a
//!   field of the same entity, in any order);
//! * a string with `{...}` is a **template** whose placeholders are paths (null renders "");
//! * a string starting with `=` is a **literal** (`=ARES`); numbers, booleans and null are
//!   literals too;
//! * a one-operator map is an **operation** (`{join: [...], sep: " "}`), listed in [`Op`].

use crate::markup;
use indexmap::IndexMap;
use regex::Regex;
use serde::{Deserialize, Deserializer, Serialize, Serializer};
use serde_json::{json, Map, Value};
use std::cell::RefCell;
use std::collections::BTreeMap;

/// An expression and the source it was read from (kept for serialisation).
#[derive(Debug, Clone)]
pub struct Expr {
    src: Value,
    kind: Kind,
}

#[derive(Debug, Clone)]
enum Kind {
    Path(Vec<Vec<String>>),
    Literal(Value),
    Template(Vec<Piece>),
    Op(Box<Op>),
}

#[derive(Debug, Clone)]
enum Piece {
    Text(String),
    Path(Vec<Vec<String>>),
}

/// The operations. Each takes its operands as expressions unless noted.
#[derive(Debug, Clone)]
enum Op {
    Const(Value),
    Concat(Vec<Expr>),
    /// Strings of the non-null, non-empty operands joined by `sep`; null when none are left,
    /// unless `keep_empty`.
    Join {
        parts: Vec<Expr>,
        sep: String,
        keep_empty: bool,
    },
    Coalesce(Vec<Expr>),
    If(Expr, Expr, Expr),
    Eq(Expr, Expr),
    Present(Expr),
    Not(Expr),
    And(Vec<Expr>),
    Or(Vec<Expr>),
    StartsWith(Expr, Expr),
    Contains(Expr, Expr),
    Matches(Expr, Regex),
    /// The first group of the regex (or the whole match), else null.
    Capture(Expr, Regex),
    Lower(Expr),
    Upper(Expr),
    Trim(Expr),
    /// Runs of whitespace to one space, trimmed.
    Squish(Expr),
    /// Every whitespace character removed.
    Strip(Expr),
    /// Lower case, every run of characters that are not letters or digits to one space,
    /// trimmed (the SEC EDGAR name match).
    Normalize(Expr),
    String(Expr),
    /// An ISO date (`YYYY-MM-DD`) or null.
    Date(Expr),
    /// An ISO date at midnight UTC (`YYYY-MM-DDT00:00:00Z`) or null.
    Datetime(Expr),
    Pad {
        value: Expr,
        width: usize,
        fill: char,
    },
    Replace(Expr, String, String),
    Object(IndexMap<String, Expr>),
    /// Every element of a list, mapped with `$` bound to it.
    Each(Expr, Expr),
    /// The first element satisfying `where` (with `$` bound to it), mapped by `then`.
    Find {
        list: Expr,
        cond: Expr,
        then: Option<Expr>,
    },
    At(Expr, usize),
    /// The length of a list or a string.
    Len(Expr),
    /// Lists concatenated: of a list of operands, or of the lists one operand gives.
    Flatten(Vec<Expr>, bool),
    /// The elements satisfying `where` (with `$` bound to each).
    Filter(Expr, Expr),
    /// `do` evaluated with `$` bound to the value of `with`.
    With(Expr, Expr),
    /// Parallel lists as one list of objects (`index` added), as long as the shortest.
    Zip(IndexMap<String, Expr>),
    /// The text of `$` itself.
    OwnText,
    Min(Vec<Expr>),
    /// The values of an object, ordered by their key read as a number.
    Values(Expr),
    /// The markup nodes under `$` matching a selector.
    Select(markup::Selector),
    /// The text of the matching nodes, concatenated.
    Text(markup::Selector),
    /// The squished text of each matching node.
    Texts(markup::Selector),
    /// An attribute of each matching node.
    Attrs(markup::Selector, String),
}

/// The fields of the entity being built, as `@name` reads them.
pub trait Fields {
    fn field(&self, name: &str) -> Option<Value>;
}

impl Fields for Map<String, Value> {
    fn field(&self, name: &str) -> Option<Value> {
        self.get(name).cloned()
    }
}

/// Fields computed on demand, each once: a field may read any other (`@name`), in any
/// order; a cycle reads null.
struct Lazy<'a> {
    defs: &'a IndexMap<String, Expr>,
    item: &'a Value,
    scope: &'a Scope,
    done: RefCell<Map<String, Value>>,
    busy: RefCell<Vec<String>>,
}

impl Fields for Lazy<'_> {
    fn field(&self, name: &str) -> Option<Value> {
        if let Some(v) = self.done.borrow().get(name) {
            return Some(v.clone());
        }
        let def = self.defs.get(name)?;
        if self.busy.borrow().iter().any(|b| b == name) {
            return None;
        }
        self.busy.borrow_mut().push(name.to_string());
        let v = def.eval(self.item, self, self.scope);
        self.busy.borrow_mut().pop();
        self.done.borrow_mut().insert(name.to_string(), v.clone());
        Some(v)
    }
}

/// What an expression sees besides the record.
#[derive(Debug, Clone, Default)]
pub struct Scope {
    pub query: String,
    pub max_results: u64,
    pub provider: String,
    pub captures: BTreeMap<String, String>,
    pub env: BTreeMap<String, String>,
    pub body: Value,
    /// The HTTP status an error rule is answering.
    pub status: u16,
}

impl Serialize for Expr {
    fn serialize<S: Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        self.src.serialize(s)
    }
}

impl<'de> Deserialize<'de> for Expr {
    fn deserialize<D: Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        let v = Value::deserialize(d)?;
        Expr::parse(&v).map_err(serde::de::Error::custom)
    }
}

fn path(text: &str) -> Vec<Vec<String>> {
    text.split('|')
        .map(|alt| alt.trim().split('.').map(str::to_string).collect())
        .collect()
}

fn template(text: &str) -> Result<Vec<Piece>, String> {
    let mut pieces = vec![];
    let mut rest = text;
    while let Some(open) = rest.find('{') {
        if open > 0 {
            pieces.push(Piece::Text(rest[..open].to_string()));
        }
        let close = rest[open..]
            .find('}')
            .ok_or_else(|| format!("unclosed placeholder in {text:?}"))?;
        pieces.push(Piece::Path(path(&rest[open + 1..open + close])));
        rest = &rest[open + close + 1..];
    }
    if !rest.is_empty() {
        pieces.push(Piece::Text(rest.to_string()));
    }
    Ok(pieces)
}

fn regex(v: &Value) -> Result<Regex, String> {
    let s = v.as_str().ok_or("a regex must be a string")?;
    Regex::new(s).map_err(|e| format!("regex {s:?}: {e}"))
}

impl Expr {
    pub fn parse(v: &Value) -> Result<Expr, String> {
        let kind = match v {
            Value::String(s) if s.starts_with('=') => Kind::Literal(json!(s[1..])),
            Value::String(s) if s.contains('{') => Kind::Template(template(s)?),
            Value::String(s) => Kind::Path(path(s)),
            Value::Object(m) => Kind::Op(Box::new(Op::parse(m)?)),
            other => Kind::Literal(other.clone()),
        };
        Ok(Expr {
            src: v.clone(),
            kind,
        })
    }

    /// Evaluate against `item` (`$`), the fields computed so far (`@name`) and the scope.
    pub fn eval(&self, item: &Value, fields: &dyn Fields, scope: &Scope) -> Value {
        match &self.kind {
            Kind::Literal(v) => v.clone(),
            Kind::Path(alts) => resolve(alts, item, fields, scope),
            Kind::Template(pieces) => {
                json!(render(pieces, item, fields, scope, &|s: &str| s.to_string()))
            }
            Kind::Op(op) => op.eval(item, fields, scope),
        }
    }

    /// Evaluate as a condition: `null`, `false` and `""` are false.
    pub fn test(&self, item: &Value, fields: &dyn Fields, scope: &Scope) -> bool {
        truthy(&self.eval(item, fields, scope))
    }
}

/// Render a template string (not an expression) with each placeholder passed through
/// `encode`: the request builder percent-encodes URL placeholders this way.
pub fn render_template(
    text: &str,
    scope: &Scope,
    encode: &dyn Fn(&str) -> String,
) -> Result<String, String> {
    Ok(render(
        &template(text)?,
        &Value::Null,
        &Map::new(),
        scope,
        encode,
    ))
}

/// The value of a template that is exactly one placeholder (`"{max_results}"`), typed.
pub fn template_value(text: &str, scope: &Scope) -> Result<Option<Value>, String> {
    match template(text)?.as_slice() {
        [Piece::Path(alts)] => Ok(Some(resolve(alts, &Value::Null, &Map::new(), scope))),
        _ => Ok(None),
    }
}

fn render(
    pieces: &[Piece],
    item: &Value,
    fields: &dyn Fields,
    scope: &Scope,
    encode: &dyn Fn(&str) -> String,
) -> String {
    pieces
        .iter()
        .map(|p| match p {
            Piece::Text(t) => t.clone(),
            Piece::Path(alts) => match resolve(alts, item, fields, scope) {
                Value::Null => String::new(),
                v => encode(&text_of(&v)),
            },
        })
        .collect()
}

pub(crate) fn truthy(v: &Value) -> bool {
    !matches!(v, Value::Null | Value::Bool(false)) && v != &json!("")
}

/// A scalar as text: strings as they are, integers without a fraction.
pub(crate) fn text_of(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        Value::Null => String::new(),
        other => other.to_string(),
    }
}

fn get<'a>(mut v: &'a Value, segments: &[String]) -> Option<&'a Value> {
    for seg in segments {
        v = match v {
            Value::Object(m) => m.get(seg)?,
            Value::Array(a) => a.get(seg.parse::<usize>().ok()?)?,
            _ => return None,
        };
    }
    Some(v)
}

fn resolve(alts: &[Vec<String>], item: &Value, fields: &dyn Fields, scope: &Scope) -> Value {
    for segs in alts {
        let (head, rest) = segs.split_first().expect("a path has a segment");
        if let Some(lit) = head.strip_prefix('=') {
            return json!([lit.to_string()]
                .into_iter()
                .chain(rest.iter().cloned())
                .collect::<Vec<_>>()
                .join("."));
        }
        let found = match head.as_str() {
            "$" => get(item, rest).cloned(),
            "$query" => Some(json!(scope.query)),
            "$max_results" => Some(json!(scope.max_results)),
            "$provider" => Some(json!(scope.provider)),
            "$status" => Some(json!(scope.status)),
            "$body" => get(&scope.body, rest).cloned(),
            "$capture" => rest
                .first()
                .and_then(|k| scope.captures.get(k))
                .map(|s| json!(s)),
            "$env" => rest
                .first()
                .and_then(|k| scope.env.get(k))
                .map(|s| json!(s)),
            h if h.starts_with('@') => fields.field(&h[1..]).and_then(|v| get(&v, rest).cloned()),
            _ => get(item, segs).cloned(),
        };
        match found {
            None | Some(Value::Null) => continue,
            Some(v) => return v,
        }
    }
    Value::Null
}

fn is_iso_date(s: &str) -> bool {
    let b = s.as_bytes();
    if b.len() != 10 || b[4] != b'-' || b[7] != b'-' {
        return false;
    }
    let num = |r: std::ops::Range<usize>| s[r].parse::<u32>().ok();
    let (Some(y), Some(m), Some(d)) = (num(0..4), num(5..7), num(8..10)) else {
        return false;
    };
    if !s[0..4]
        .bytes()
        .chain(s[5..7].bytes())
        .chain(s[8..10].bytes())
        .all(|c| c.is_ascii_digit())
    {
        return false;
    }
    let leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;
    let days = match m {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        2 if leap => 29,
        2 => 28,
        _ => return false,
    };
    (1..=days).contains(&d)
}

fn args(v: &Value, op: &str, n: usize) -> Result<Vec<Expr>, String> {
    let list = v
        .as_array()
        .ok_or_else(|| format!("{op}: needs a list of {n}"))?;
    if n > 0 && list.len() != n {
        return Err(format!("{op}: needs {n} operands"));
    }
    list.iter().map(Expr::parse).collect()
}

fn selector(v: &Value) -> Result<markup::Selector, String> {
    markup::Selector::parse(v.as_str().ok_or("a selector must be a string")?)
}

impl Op {
    fn parse(m: &Map<String, Value>) -> Result<Op, String> {
        const OPS: &[&str] = &[
            "const",
            "concat",
            "join",
            "coalesce",
            "if",
            "eq",
            "present",
            "not",
            "and",
            "or",
            "starts_with",
            "contains",
            "matches",
            "capture",
            "lower",
            "upper",
            "trim",
            "squish",
            "strip",
            "normalize",
            "string",
            "date",
            "datetime",
            "pad",
            "replace",
            "object",
            "each",
            "find",
            "at",
            "len",
            "flatten",
            "filter",
            "with",
            "zip",
            "min",
            "values",
            "select",
            "text",
            "texts",
            "attrs",
        ];
        let names: Vec<&str> = m
            .keys()
            .map(String::as_str)
            .filter(|k| OPS.contains(k))
            .collect();
        let [name] = names.as_slice() else {
            return Err(format!(
                "an operation needs exactly one operator, got {:?}",
                m.keys().collect::<Vec<_>>()
            ));
        };
        let v = &m[*name];
        let one = || Expr::parse(v);
        let two = |op: &str| -> Result<(Expr, Expr), String> {
            let mut a = args(v, op, 2)?;
            let b = a.pop().unwrap();
            Ok((a.pop().unwrap(), b))
        };
        let opt = |k: &str| m.get(k).map(Expr::parse).transpose();
        Ok(match *name {
            "const" => Op::Const(v.clone()),
            "concat" => Op::Concat(args(v, "concat", 0)?),
            "join" => Op::Join {
                parts: args(v, "join", 0)?,
                sep: m.get("sep").and_then(Value::as_str).unwrap_or(" ").into(),
                keep_empty: m
                    .get("keep_empty")
                    .and_then(Value::as_bool)
                    .unwrap_or(false),
            },
            "coalesce" => Op::Coalesce(args(v, "coalesce", 0)?),
            "if" => Op::If(
                one()?,
                opt("then")?.unwrap_or(Expr::parse(&Value::Bool(true))?),
                opt("else")?.unwrap_or(Expr::parse(&Value::Null)?),
            ),
            "eq" => {
                let (a, b) = two("eq")?;
                Op::Eq(a, b)
            }
            "present" => Op::Present(one()?),
            "not" => Op::Not(one()?),
            "and" => Op::And(args(v, "and", 0)?),
            "or" => Op::Or(args(v, "or", 0)?),
            "starts_with" => {
                let (a, b) = two("starts_with")?;
                Op::StartsWith(a, b)
            }
            "contains" => {
                let (a, b) = two("contains")?;
                Op::Contains(a, b)
            }
            "matches" | "capture" => {
                let list = v
                    .as_array()
                    .filter(|l| l.len() == 2)
                    .ok_or_else(|| format!("{name}: needs [expression, regex]"))?;
                let (e, r) = (Expr::parse(&list[0])?, regex(&list[1])?);
                if *name == "matches" {
                    Op::Matches(e, r)
                } else {
                    Op::Capture(e, r)
                }
            }
            "lower" => Op::Lower(one()?),
            "upper" => Op::Upper(one()?),
            "trim" => Op::Trim(one()?),
            "squish" => Op::Squish(one()?),
            "strip" => Op::Strip(one()?),
            "normalize" => Op::Normalize(one()?),
            "string" => Op::String(one()?),
            "date" => Op::Date(one()?),
            "datetime" => Op::Datetime(one()?),
            "pad" => Op::Pad {
                value: one()?,
                width: m
                    .get("width")
                    .and_then(Value::as_u64)
                    .ok_or("pad: needs width")? as usize,
                fill: m
                    .get("fill")
                    .and_then(Value::as_str)
                    .and_then(|s| s.chars().next())
                    .unwrap_or(' '),
            },
            "replace" => {
                let list = v
                    .as_array()
                    .filter(|l| l.len() == 3)
                    .ok_or("replace: needs [expression, from, to]")?;
                let s = |i: usize| list[i].as_str().map(str::to_string).ok_or("replace: text");
                Op::Replace(Expr::parse(&list[0])?, s(1)?, s(2)?)
            }
            "object" => Op::Object(fields(v)?),
            "each" => Op::Each(one()?, opt("map")?.ok_or("each: needs map")?),
            "find" => Op::Find {
                list: one()?,
                cond: opt("where")?.ok_or("find: needs where")?,
                then: opt("then")?,
            },
            "at" => {
                let list = v
                    .as_array()
                    .filter(|l| l.len() == 2)
                    .ok_or("at: needs [list, n]")?;
                let n = list[1].as_u64().ok_or("at: index")? as usize;
                Op::At(Expr::parse(&list[0])?, n)
            }
            "min" => Op::Min(args(v, "min", 0)?),
            "len" => Op::Len(one()?),
            "flatten" => match v {
                Value::Array(_) => Op::Flatten(args(v, "flatten", 0)?, true),
                _ => Op::Flatten(vec![one()?], false),
            },
            "filter" => Op::Filter(one()?, opt("where")?.ok_or("filter: needs where")?),
            "with" => Op::With(one()?, opt("do")?.ok_or("with: needs do")?),
            "zip" => Op::Zip(fields(v)?),
            "text" if v == "." => Op::OwnText,
            "values" => Op::Values(one()?),
            "select" => Op::Select(selector(v)?),
            "text" => Op::Text(selector(v)?),
            "texts" => Op::Texts(selector(v)?),
            "attrs" => {
                let list = v
                    .as_array()
                    .filter(|l| l.len() == 2)
                    .ok_or("attrs: needs [selector, name]")?;
                let attr = list[1].as_str().ok_or("attrs: name")?.to_string();
                Op::Attrs(selector(&list[0])?, attr)
            }
            _ => unreachable!(),
        })
    }

    fn eval(&self, item: &Value, fields: &dyn Fields, scope: &Scope) -> Value {
        let ev = |e: &Expr| e.eval(item, fields, scope);
        let text = |e: &Expr| match ev(e) {
            Value::Null => None,
            v => Some(text_of(&v)),
        };
        let map_text = |e: &Expr, f: &dyn Fn(String) -> String| match text(e) {
            Some(s) => json!(f(s)),
            None => Value::Null,
        };
        match self {
            Op::Const(v) => v.clone(),
            Op::Concat(parts) => json!(parts.iter().filter_map(text).collect::<String>()),
            Op::Join {
                parts,
                sep,
                keep_empty,
            } => {
                let kept: Vec<String> = parts
                    .iter()
                    .filter_map(text)
                    .filter(|s| !s.is_empty())
                    .collect();
                if kept.is_empty() && !keep_empty {
                    Value::Null
                } else {
                    json!(kept.join(sep))
                }
            }
            Op::Coalesce(list) => list
                .iter()
                .map(ev)
                .find(|v| !v.is_null())
                .unwrap_or(Value::Null),
            Op::If(c, t, e) => {
                if c.test(item, fields, scope) {
                    ev(t)
                } else {
                    ev(e)
                }
            }
            Op::Eq(a, b) => json!(ev(a) == ev(b)),
            Op::Present(e) => json!(!ev(e).is_null()),
            Op::Not(e) => json!(!e.test(item, fields, scope)),
            Op::And(list) => json!(list.iter().all(|e| e.test(item, fields, scope))),
            Op::Or(list) => json!(list.iter().any(|e| e.test(item, fields, scope))),
            Op::StartsWith(a, b) => {
                json!(matches!((text(a), text(b)), (Some(x), Some(y)) if x.starts_with(&y)))
            }
            Op::Contains(a, b) => {
                json!(matches!((text(a), text(b)), (Some(x), Some(y)) if x.contains(&y)))
            }
            Op::Matches(e, r) => json!(text(e).is_some_and(|s| r.is_match(&s))),
            Op::Capture(e, r) => text(e)
                .and_then(|s| {
                    r.captures(&s)
                        .map(|c| c.get(1).or(c.get(0)).unwrap().as_str().to_string())
                })
                .map_or(Value::Null, |s| json!(s)),
            Op::Lower(e) => map_text(e, &|s| s.to_lowercase()),
            Op::Upper(e) => map_text(e, &|s| s.to_uppercase()),
            Op::Trim(e) => map_text(e, &|s| s.trim().to_string()),
            Op::Squish(e) => map_text(e, &|s| s.split_whitespace().collect::<Vec<_>>().join(" ")),
            Op::Strip(e) => map_text(e, &|s| s.chars().filter(|c| !c.is_whitespace()).collect()),
            Op::Normalize(e) => map_text(e, &normalize),
            Op::String(e) => match ev(e) {
                Value::Null => Value::Null,
                v => json!(text_of(&v)),
            },
            Op::Date(e) => match text(e) {
                Some(s) if is_iso_date(&s) => json!(s),
                _ => Value::Null,
            },
            Op::Datetime(e) => match text(e) {
                Some(s) if is_iso_date(&s) => json!(format!("{s}T00:00:00Z")),
                _ => Value::Null,
            },
            Op::Pad { value, width, fill } => map_text(value, &|s| {
                let n = s.chars().count();
                let pad: String = std::iter::repeat_n(*fill, width.saturating_sub(n)).collect();
                pad + &s
            }),
            Op::Replace(e, from, to) => map_text(e, &|s| s.replace(from.as_str(), to)),
            Op::Object(map) => Value::Object(entity(map, item, scope)),
            Op::Each(list, f) => match ev(list) {
                Value::Array(a) => {
                    json!(a
                        .iter()
                        .map(|x| f.eval(x, fields, scope))
                        .collect::<Vec<_>>())
                }
                _ => json!([]),
            },
            Op::Find { list, cond, then } => match ev(list) {
                Value::Array(a) => a
                    .iter()
                    .find(|x| cond.test(x, fields, scope))
                    .map(|x| {
                        then.as_ref()
                            .map_or(x.clone(), |t| t.eval(x, fields, scope))
                    })
                    .unwrap_or(Value::Null),
                _ => Value::Null,
            },
            Op::At(list, n) => ev(list).get(*n).cloned().unwrap_or(Value::Null),
            Op::Len(e) => match ev(e) {
                Value::Array(a) => json!(a.len()),
                Value::String(s) => json!(s.chars().count()),
                _ => Value::Null,
            },
            Op::Flatten(list, many) => {
                let mut out = vec![];
                let mut push = |v: Value| match v {
                    Value::Array(a) => out.extend(a.into_iter().filter(|x| !x.is_null())),
                    Value::Null => {}
                    other => out.push(other),
                };
                if *many {
                    list.iter().map(ev).for_each(&mut push);
                } else if let Value::Array(a) = ev(&list[0]) {
                    a.into_iter().for_each(&mut push);
                }
                Value::Array(out)
            }
            Op::Filter(list, cond) => match ev(list) {
                Value::Array(a) => Value::Array(
                    a.into_iter()
                        .filter(|x| cond.test(x, fields, scope))
                        .collect(),
                ),
                _ => json!([]),
            },
            Op::With(e, body) => body.eval(&ev(e), fields, scope),
            Op::Zip(cols) => {
                let lists: Vec<(&String, Vec<Value>)> = cols
                    .iter()
                    .map(|(k, e)| (k, ev(e).as_array().cloned().unwrap_or_default()))
                    .collect();
                let n = lists.iter().map(|(_, l)| l.len()).min().unwrap_or(0);
                json!((0..n)
                    .map(|i| {
                        let mut row: Map<String, Value> = lists
                            .iter()
                            .map(|(k, l)| ((*k).clone(), l[i].clone()))
                            .collect();
                        row.insert("index".into(), json!(i));
                        Value::Object(row)
                    })
                    .collect::<Vec<_>>())
            }
            Op::OwnText => json!(markup::text(item)),
            Op::Min(list) => list
                .iter()
                .filter_map(|e| ev(e).as_f64().map(|f| (f, ev(e))))
                .min_by(|a, b| a.0.total_cmp(&b.0))
                .map_or(Value::Null, |(_, v)| v),
            Op::Values(e) => match ev(e) {
                Value::Object(m) => {
                    let mut pairs: Vec<_> = m.into_iter().collect();
                    pairs.sort_by(
                        |(a, _), (b, _)| match (a.parse::<u64>(), b.parse::<u64>()) {
                            (Ok(x), Ok(y)) => x.cmp(&y),
                            _ => a.cmp(b),
                        },
                    );
                    json!(pairs.into_iter().map(|(_, v)| v).collect::<Vec<_>>())
                }
                Value::Array(a) => json!(a),
                _ => json!([]),
            },
            Op::Select(sel) => json!(sel.select(item).into_iter().cloned().collect::<Vec<_>>()),
            Op::Text(sel) => {
                json!(sel
                    .select(item)
                    .into_iter()
                    .map(markup::text)
                    .collect::<String>())
            }
            Op::Texts(sel) => json!(sel
                .select(item)
                .into_iter()
                .map(|n| markup::text(n)
                    .split_whitespace()
                    .collect::<Vec<_>>()
                    .join(" "))
                .collect::<Vec<_>>()),
            Op::Attrs(sel, name) => json!(sel
                .select(item)
                .into_iter()
                .filter_map(|n| n.get("attrs").and_then(|a| a.get(name)).cloned())
                .collect::<Vec<_>>()),
        }
    }
}

/// Lower case, runs of characters that are neither letters nor digits to one space, trimmed.
pub fn normalize(s: String) -> String {
    let mut out = String::with_capacity(s.len());
    let mut gap = false;
    for c in s.to_lowercase().chars() {
        if c.is_alphanumeric() {
            if gap && !out.is_empty() {
                out.push(' ');
            }
            gap = false;
            out.push(c);
        } else {
            gap = true;
        }
    }
    out
}

/// An ordered field map from a JSON object of expressions.
pub fn fields(v: &Value) -> Result<IndexMap<String, Expr>, String> {
    v.as_object()
        .ok_or("fields must be a map")?
        .iter()
        .map(|(k, e)| Ok((k.clone(), Expr::parse(e).map_err(|x| format!("{k}: {x}"))?)))
        .collect()
}

/// One entity: every field, each able to read the others as `@name`.
pub fn entity(map: &IndexMap<String, Expr>, item: &Value, scope: &Scope) -> Map<String, Value> {
    let lazy = Lazy {
        defs: map,
        item,
        scope,
        done: RefCell::new(Map::new()),
        busy: RefCell::new(vec![]),
    };
    for k in map.keys() {
        lazy.field(k);
    }
    lazy.done.into_inner()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ev(src: Value, item: Value) -> Value {
        Expr::parse(&src)
            .unwrap()
            .eval(&item, &Map::new(), &Scope::default())
    }

    #[test]
    fn paths_templates_and_literals() {
        let item = json!({"a": {"b": 1}, "c": null, "d": "x", "l": [5, 6]});
        assert_eq!(ev(json!("a.b"), item.clone()), json!(1));
        assert_eq!(ev(json!("c|d"), item.clone()), json!("x"));
        assert_eq!(ev(json!("l.1"), item.clone()), json!(6));
        assert_eq!(ev(json!("u/{d}/{c}"), item.clone()), json!("u/x/"));
        assert_eq!(ev(json!("=ARES"), item.clone()), json!("ARES"));
        assert_eq!(ev(json!(0.98), item.clone()), json!(0.98));
        assert_eq!(ev(json!("missing.path"), item), Value::Null);
    }

    #[test]
    fn operations() {
        let item = json!({"n": 29301, "s": " A  b ", "date": "2020-02-30", "ok": "2020-02-29"});
        assert_eq!(ev(json!({"string": "n"}), item.clone()), json!("29301"));
        assert_eq!(ev(json!({"squish": "s"}), item.clone()), json!("A b"));
        assert_eq!(ev(json!({"date": "date"}), item.clone()), Value::Null);
        assert_eq!(
            ev(json!({"datetime": "ok"}), item.clone()),
            json!("2020-02-29T00:00:00Z")
        );
        assert_eq!(
            ev(
                json!({"join": ["x", "n", "=", "s"], "sep": ","}),
                item.clone()
            ),
            json!("29301, A  b ")
        );
        assert_eq!(ev(json!({"join": ["x"]}), item.clone()), Value::Null);
        assert_eq!(
            ev(json!({"join": ["x"], "keep_empty": true}), item.clone()),
            json!("")
        );
        assert_eq!(
            ev(json!({"pad": "n", "width": 10, "fill": "0"}), item.clone()),
            json!("0000029301")
        );
        assert_eq!(normalize("Apple, Inc.".into()), "apple inc");
        assert_eq!(
            ev(
                json!({"if": {"starts_with": ["n", "=29"]}, "then": "=yes", "else": "=no"}),
                item.clone()
            ),
            json!("yes")
        );
        assert_eq!(
            ev(json!({"values": "$"}), json!({"10": "b", "2": "a"})),
            json!(["a", "b"])
        );
        assert_eq!(ev(json!({"min": [7, "n"]}), item.clone()), json!(7));
        assert_eq!(ev(json!("nope|=fallback"), item.clone()), json!("fallback"));
        let lists = json!({"a": [[1, 2], [3]], "b": [4, null], "o": [{"x": 1}, {"x": false}]});
        assert_eq!(ev(json!({"flatten": "a"}), lists.clone()), json!([1, 2, 3]));
        assert_eq!(
            ev(json!({"flatten": ["a", "b", "nope"]}), lists.clone()),
            json!([[1, 2], [3], 4])
        );
        assert_eq!(
            ev(json!({"filter": "o", "where": "x"}), lists.clone()),
            json!([{"x": 1}])
        );
        assert_eq!(
            ev(json!({"with": "o.0", "do": "x"}), lists.clone()),
            json!(1)
        );
        assert_eq!(ev(json!({"len": "a"}), lists.clone()), json!(2));
        assert_eq!(
            ev(json!({"zip": {"p": "a", "q": "b"}}), lists),
            json!([{"p": [1, 2], "q": 4, "index": 0}, {"p": [3], "q": null, "index": 1}])
        );
        assert_eq!(
            ev(
                json!({"text": "."}),
                json!({"tag": "b", "children": ["hi"]})
            ),
            json!("hi")
        );
        assert!(Expr::parse(&json!({"nope": 1})).is_err());
        assert!(Expr::parse(&json!({"eq": ["a"]})).is_err());
    }
}
