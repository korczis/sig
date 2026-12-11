//! HTML and XML as data: a lenient reader that turns a document into a JSON tree
//! (`{"tag", "attrs", "children"}`, text as strings), and a small CSS selector subset over
//! that tree (`tag`, `.class`, `#id`, `[attr]`, descendant and `>` child combinators), so a
//! provider's mapping reads markup with the same expressions it reads JSON with.

use serde_json::{json, Map, Value};

const VOID: &[&str] = &[
    "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source",
    "track", "wbr",
];
const RAW: &[&str] = &["script", "style"];

fn decode(text: &str) -> String {
    if !text.contains('&') {
        return text.to_string();
    }
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(i) = rest.find('&') {
        out.push_str(&rest[..i]);
        rest = &rest[i..];
        let end = rest[..rest.len().min(12)].find(';');
        let decoded = end.and_then(|e| {
            let name = &rest[1..e];
            let c = match name {
                "amp" => Some('&'),
                "lt" => Some('<'),
                "gt" => Some('>'),
                "quot" => Some('"'),
                "apos" => Some('\''),
                "nbsp" => Some('\u{a0}'),
                n if n.starts_with("#x") || n.starts_with("#X") => u32::from_str_radix(&n[2..], 16)
                    .ok()
                    .and_then(char::from_u32),
                n if n.starts_with('#') => n[1..].parse().ok().and_then(char::from_u32),
                _ => None,
            };
            c.map(|c| (c, e + 1))
        });
        match decoded {
            Some((c, len)) => {
                out.push(c);
                rest = &rest[len..];
            }
            None => {
                out.push('&');
                rest = &rest[1..];
            }
        }
    }
    out.push_str(rest);
    out
}

fn attrs(src: &str) -> Map<String, Value> {
    let mut map = Map::new();
    let b = src.as_bytes();
    let mut i = 0;
    while i < b.len() {
        while i < b.len() && (b[i].is_ascii_whitespace() || b[i] == b'/') {
            i += 1;
        }
        let start = i;
        while i < b.len() && !b[i].is_ascii_whitespace() && b[i] != b'=' && b[i] != b'/' {
            i += 1;
        }
        if start == i {
            i += 1;
            continue;
        }
        let name = src[start..i].to_ascii_lowercase();
        while i < b.len() && b[i].is_ascii_whitespace() {
            i += 1;
        }
        let mut value = String::new();
        if i < b.len() && b[i] == b'=' {
            i += 1;
            while i < b.len() && b[i].is_ascii_whitespace() {
                i += 1;
            }
            if i < b.len() && (b[i] == b'"' || b[i] == b'\'') {
                let q = b[i];
                let s = i + 1;
                i = s;
                while i < b.len() && b[i] != q {
                    i += 1;
                }
                value = decode(&src[s..i]);
                i += 1;
            } else {
                let s = i;
                while i < b.len() && !b[i].is_ascii_whitespace() {
                    i += 1;
                }
                value = decode(&src[s..i]);
            }
        }
        map.insert(name, json!(value));
    }
    map
}

struct Open {
    tag: String,
    attrs: Map<String, Value>,
    children: Vec<Value>,
}

impl Open {
    fn close(self) -> Value {
        json!({"tag": self.tag, "attrs": self.attrs, "children": self.children})
    }
}

/// Read a document. `html` lower-cases tag names, knows void and raw-text elements, and
/// closes an open `li`, `tr`, `td`, `th`, `p` or `option` that its next sibling implies.
/// Unbalanced end tags are ignored; nothing fails.
pub fn parse(src: &str, html: bool) -> Value {
    let mut stack = vec![Open {
        tag: "#document".into(),
        attrs: Map::new(),
        children: vec![],
    }];
    let mut rest = src;
    let close_to = |stack: &mut Vec<Open>, depth: usize| {
        while stack.len() > depth {
            let node = stack.pop().unwrap().close();
            stack.last_mut().unwrap().children.push(node);
        }
    };
    while !rest.is_empty() {
        let Some(lt) = rest.find('<') else {
            push_text(&mut stack, rest);
            break;
        };
        push_text(&mut stack, &rest[..lt]);
        rest = &rest[lt..];
        if let Some(r) = rest.strip_prefix("<!--") {
            rest = r.find("-->").map_or("", |e| &r[e + 3..]);
        } else if let Some(r) = rest.strip_prefix("<![CDATA[") {
            let e = r.find("]]>").unwrap_or(r.len());
            stack.last_mut().unwrap().children.push(json!(&r[..e]));
            rest = r.get(e + 3..).unwrap_or("");
        } else if rest.starts_with("<!") || rest.starts_with("<?") {
            rest = rest.find('>').map_or("", |e| &rest[e + 1..]);
        } else if let Some(r) = rest.strip_prefix("</") {
            let e = r.find('>').unwrap_or(r.len());
            let mut name = r[..e].trim().to_string();
            if html {
                name = name.to_ascii_lowercase();
            }
            if let Some(depth) = stack.iter().rposition(|o| o.tag == name) {
                if depth > 0 {
                    close_to(&mut stack, depth);
                }
            }
            rest = r.get(e + 1..).unwrap_or("");
        } else {
            let body = &rest[1..];
            let Some(e) = tag_end(body) else {
                push_text(&mut stack, rest);
                break;
            };
            let inner = &body[..e];
            rest = &body[e + 1..];
            let self_closing = inner.ends_with('/');
            let inner = inner.trim_end_matches('/');
            let split = inner
                .find(|c: char| c.is_ascii_whitespace())
                .unwrap_or(inner.len());
            let mut tag = inner[..split].to_string();
            if tag.is_empty() || !tag.chars().next().unwrap().is_alphabetic() {
                push_text(&mut stack, "<");
                rest = body;
                continue;
            }
            if html {
                tag = tag.to_ascii_lowercase();
                if let Some(implied) = implied_close(&tag) {
                    if let Some(depth) = stack
                        .iter()
                        .rposition(|o| implied.contains(&o.tag.as_str()))
                    {
                        let blocked = stack[depth + 1..].iter().any(|o| {
                            matches!(
                                o.tag.as_str(),
                                "ul" | "ol" | "table" | "tbody" | "thead" | "select"
                            )
                        });
                        if !blocked {
                            close_to(&mut stack, depth);
                        }
                    }
                }
            }
            let node = Open {
                tag: tag.clone(),
                attrs: attrs(&inner[split..]),
                children: vec![],
            };
            if self_closing || (html && VOID.contains(&tag.as_str())) {
                stack.last_mut().unwrap().children.push(node.close());
            } else if html && RAW.contains(&tag.as_str()) {
                let end = format!("</{tag}");
                let e = rest.to_ascii_lowercase().find(&end).unwrap_or(rest.len());
                rest = &rest[e..];
                rest = rest.find('>').map_or("", |x| &rest[x + 1..]);
                stack.last_mut().unwrap().children.push(node.close());
            } else {
                stack.push(node);
            }
        }
    }
    close_to(&mut stack, 1);
    stack.pop().unwrap().close()
}

/// The end of a start tag, skipping `>` inside quoted attribute values.
fn tag_end(s: &str) -> Option<usize> {
    let mut quote = None;
    for (i, c) in s.char_indices() {
        match (quote, c) {
            (None, '"' | '\'') => quote = Some(c),
            (Some(q), c) if c == q => quote = None,
            (None, '>') => return Some(i),
            _ => {}
        }
    }
    None
}

fn implied_close(tag: &str) -> Option<&'static [&'static str]> {
    Some(match tag {
        "li" => &["li"],
        "tr" => &["tr", "td", "th"],
        "td" | "th" => &["td", "th"],
        "option" => &["option"],
        "p" => &["p"],
        _ => return None,
    })
}

fn push_text(stack: &mut [Open], text: &str) {
    if !text.is_empty() {
        stack.last_mut().unwrap().children.push(json!(decode(text)));
    }
}

/// The text of a node (its descendants' text, concatenated), or a string as it is.
pub fn text(node: &Value) -> String {
    match node {
        Value::String(s) => s.clone(),
        Value::Object(m) => m
            .get("children")
            .and_then(Value::as_array)
            .map(|c| c.iter().map(text).collect())
            .unwrap_or_default(),
        _ => String::new(),
    }
}

#[derive(Debug, Clone, Default)]
struct Compound {
    tag: Option<String>,
    id: Option<String>,
    classes: Vec<String>,
    attrs: Vec<String>,
}

impl Compound {
    fn parse(s: &str) -> Result<Compound, String> {
        let mut c = Compound::default();
        let mut rest = s;
        let word_end = |r: &str| r.find(['.', '#', '[']).unwrap_or(r.len());
        let e = word_end(rest);
        if e > 0 {
            c.tag = Some(rest[..e].to_string()).filter(|t| t != "*");
        }
        rest = &rest[e..];
        while let Some(ch) = rest.chars().next() {
            rest = &rest[1..];
            match ch {
                '.' | '#' => {
                    let e = word_end(rest);
                    let w = rest[..e].to_string();
                    if ch == '.' {
                        c.classes.push(w)
                    } else {
                        c.id = Some(w)
                    }
                    rest = &rest[e..];
                }
                '[' => {
                    let e = rest
                        .find(']')
                        .ok_or_else(|| format!("unclosed [ in {s:?}"))?;
                    c.attrs.push(rest[..e].trim().to_ascii_lowercase());
                    rest = &rest[e + 1..];
                }
                _ => return Err(format!("selector {s:?}")),
            }
        }
        Ok(c)
    }

    fn matches(&self, node: &Value) -> bool {
        let Some(tag) = node.get("tag").and_then(Value::as_str) else {
            return false;
        };
        let attr = |k: &str| {
            node.get("attrs")
                .and_then(|a| a.get(k))
                .and_then(Value::as_str)
        };
        self.tag
            .as_deref()
            .is_none_or(|t| t.eq_ignore_ascii_case(tag))
            && self.id.as_deref().is_none_or(|i| attr("id") == Some(i))
            && self.attrs.iter().all(|a| attr(a).is_some())
            && self
                .classes
                .iter()
                .all(|c| attr("class").is_some_and(|cl| cl.split_whitespace().any(|x| x == c)))
    }
}

/// A selector: compounds joined by descendant (space) or child (`>`) combinators.
#[derive(Debug, Clone)]
pub struct Selector {
    /// `(compound, child_of_previous)`, left to right.
    parts: Vec<(Compound, bool)>,
}

impl Selector {
    pub fn parse(s: &str) -> Result<Selector, String> {
        let spaced = s.replace('>', " > ");
        let mut parts = vec![];
        let mut child = false;
        for tok in spaced.split_whitespace() {
            if tok == ">" {
                child = true;
                continue;
            }
            parts.push((Compound::parse(tok)?, child));
            child = false;
        }
        if parts.is_empty() || parts[0].1 {
            return Err(format!("selector {s:?}"));
        }
        Ok(Selector { parts })
    }

    /// The descendants of `root` (not `root` itself) that match, in document order.
    pub fn select<'a>(&self, root: &'a Value) -> Vec<&'a Value> {
        let mut out = vec![];
        let mut path: Vec<&Value> = vec![];
        walk(root, &mut path, &mut |node, ancestors| {
            if self.matches_at(node, ancestors) {
                out.push(node);
            }
        });
        out
    }

    fn matches_at(&self, node: &Value, ancestors: &[&Value]) -> bool {
        let (last, rest) = self.parts.split_last().unwrap();
        last.0.matches(node) && Self::fits(rest, last.1, ancestors)
    }

    // `parts` must match within `ancestors` (nearest last); `child`: the last part must be
    // the immediate parent.
    fn fits(parts: &[(Compound, bool)], child: bool, ancestors: &[&Value]) -> bool {
        let Some((last, rest)) = parts.split_last() else {
            return true;
        };
        let mut i = ancestors.len();
        while i > 0 {
            i -= 1;
            if last.0.matches(ancestors[i]) && Self::fits(rest, last.1, &ancestors[..i]) {
                return true;
            }
            if child {
                return false;
            }
        }
        false
    }
}

fn walk<'a>(
    node: &'a Value,
    path: &mut Vec<&'a Value>,
    f: &mut dyn FnMut(&'a Value, &[&'a Value]),
) {
    let Some(children) = node.get("children").and_then(Value::as_array) else {
        return;
    };
    path.push(node);
    for c in children.iter().filter(|c| c.is_object()) {
        // The document root is a container, not an ancestor a selector can name.
        let ancestors = if path.len() > 1 { &path[1..] } else { &[][..] };
        f(c, ancestors);
        walk(c, path, f);
    }
    path.pop();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_lenient_html() {
        let doc = parse(
            "<!DOCTYPE html><ul class='r'><li class=result>A &amp; B<br><li class=\"result x\">\
             <a href=\"?subjektId=7&amp;x=1\">C</a></ul><script>if (a<b) {}</script>",
            true,
        );
        let sel = Selector::parse("ul.r > li.result").unwrap();
        let found = sel.select(&doc);
        assert_eq!(found.len(), 2);
        assert_eq!(text(found[0]), "A & B");
        let a = Selector::parse("li a[href]").unwrap().select(&doc);
        assert_eq!(a[0]["attrs"]["href"], "?subjektId=7&x=1");
        assert!(
            Selector::parse("script").unwrap().select(&doc)[0]["children"]
                .as_array()
                .unwrap()
                .is_empty()
        );
    }

    #[test]
    fn reads_xml_with_child_combinators() {
        let doc = parse(
            "<?xml version=\"1.0\"?><C><Service><Title>T</Title></Service>\
             <Layer><Name>a</Name><Style><Name>s</Name></Style><Layer><Name>b</Name></Layer></Layer>\
             <![CDATA[x<y]]></C>",
            false,
        );
        let names: Vec<String> = Selector::parse("Layer > Name")
            .unwrap()
            .select(&doc)
            .into_iter()
            .map(text)
            .collect();
        assert_eq!(names, ["a", "b"]);
        assert_eq!(decode("&#x41;&#66;&bogus;"), "AB&bogus;");
        assert!(Selector::parse("> a").is_err());
    }
}
