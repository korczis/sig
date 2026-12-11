//! The small path language the backend specs use to read a provider's JSON:
//! `usage.input_tokens`, `choices.0.message.content`, `content[type=text].text`.
//!
//! Segments are separated by `.`; a number indexes an array; `name[key=value]` takes the
//! array under `name` (or the current array when `name` is empty) and keeps the elements
//! whose `key` is the string `value`, so later segments apply to each of them.

use serde_json::Value;

/// Every value the path reaches, in order.
pub fn get<'a>(root: &'a Value, path: &str) -> Vec<&'a Value> {
    let mut current = vec![root];
    for seg in path.split('.').filter(|s| !s.is_empty()) {
        let (name, filter) = match seg.find('[') {
            Some(i) if seg.ends_with(']') => {
                let inner = &seg[i + 1..seg.len() - 1];
                let (k, v) = inner.split_once('=').unwrap_or((inner, ""));
                (&seg[..i], Some((k, v)))
            }
            _ => (seg, None),
        };
        let mut next = Vec::new();
        for v in current {
            let base = if name.is_empty() {
                Some(v)
            } else if let Ok(i) = name.parse::<usize>() {
                v.as_array().and_then(|a| a.get(i))
            } else {
                v.get(name)
            };
            let Some(base) = base else { continue };
            match filter {
                None => next.push(base),
                Some((k, want)) => {
                    if let Some(items) = base.as_array() {
                        next.extend(
                            items
                                .iter()
                                .filter(|e| e.get(k).and_then(Value::as_str) == Some(want)),
                        );
                    }
                }
            }
        }
        current = next;
    }
    current
}

/// The first value the path reaches.
pub fn first<'a>(root: &'a Value, path: &str) -> Option<&'a Value> {
    get(root, path).into_iter().next()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn reads_fields_indexes_and_filters() {
        let v = json!({"usage": {"n": 3}, "choices": [{"m": "a"}, {"m": "b"}],
            "content": [{"type": "text", "text": "x"}, {"type": "tool_use"}, {"type": "text", "text": "y"}]});
        assert_eq!(first(&v, "usage.n"), Some(&json!(3)));
        assert_eq!(first(&v, "choices.1.m"), Some(&json!("b")));
        let texts: Vec<_> = get(&v, "content[type=text].text");
        assert_eq!(texts, vec![&json!("x"), &json!("y")]);
        assert!(get(&v, "nope.deeper").is_empty());
        assert!(first(&v, "choices.9").is_none());
    }
}
