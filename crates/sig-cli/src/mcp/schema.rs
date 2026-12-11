//! The subset of JSON Schema the tools' input schemas and the static API's OpenAPI document
//! use, checked before a tool runs and against every generated API file: `type` (`object`,
//! `array`, `string`, `integer`, `number`, `boolean`, `null`, or a list of them), `required`, `properties`,
//! `additionalProperties: false`, `items`, `enum`, `minimum`, `maximum`, `minLength`,
//! `minItems`. A schema keyword outside the subset is a defect of the tool table, caught by
//! the unit test that walks every schema; an argument that fails is the caller's error.

use serde_json::Value;

#[cfg(test)]
const KEYWORDS: &[&str] = &[
    "type",
    "required",
    "properties",
    "additionalProperties",
    "items",
    "enum",
    "minimum",
    "maximum",
    "minLength",
    "minItems",
    "description",
    "default",
];

/// The first violation of `schema` by `v`, with the JSON path that holds it.
pub fn check(schema: &Value, v: &Value, path: &str) -> Result<(), String> {
    let types: Vec<&str> = match schema.get("type") {
        Some(Value::String(t)) => vec![t.as_str()],
        Some(Value::Array(ts)) => ts.iter().filter_map(Value::as_str).collect(),
        _ => vec![],
    };
    if !types.is_empty() && !types.iter().any(|t| is_type(t, v)) {
        return Err(format!("{path}: expected {}", types.join(" or ")));
    }
    if let Some(allowed) = schema.get("enum").and_then(Value::as_array) {
        if !allowed.contains(v) {
            return Err(format!(
                "{path}: must be one of {}",
                Value::Array(allowed.clone())
            ));
        }
    }
    if let Some(n) = v.as_f64() {
        if let Some(min) = schema.get("minimum").and_then(Value::as_f64) {
            if n < min {
                return Err(format!("{path}: must be at least {min}"));
            }
        }
        if let Some(max) = schema.get("maximum").and_then(Value::as_f64) {
            if n > max {
                return Err(format!("{path}: must be at most {max}"));
            }
        }
    }
    if let (Some(s), Some(min)) = (v.as_str(), schema.get("minLength").and_then(Value::as_u64)) {
        if (s.chars().count() as u64) < min {
            return Err(format!("{path}: must have at least {min} characters"));
        }
    }
    if let Some(a) = v.as_array() {
        if let Some(min) = schema.get("minItems").and_then(Value::as_u64) {
            if (a.len() as u64) < min {
                return Err(format!("{path}: must have at least {min} items"));
            }
        }
        if let Some(item) = schema.get("items") {
            for (i, x) in a.iter().enumerate() {
                check(item, x, &format!("{path}[{i}]"))?;
            }
        }
    }
    if let Some(o) = v.as_object() {
        let props = schema.get("properties").and_then(Value::as_object);
        for k in schema
            .get("required")
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
        {
            if !o.contains_key(k) {
                return Err(format!("{path}: missing required property '{k}'"));
            }
        }
        for (k, x) in o {
            match props.and_then(|p| p.get(k)) {
                Some(s) => check(s, x, &format!("{path}.{k}"))?,
                None if schema.get("additionalProperties") == Some(&Value::Bool(false)) => {
                    return Err(format!("{path}: unknown property '{k}'"));
                }
                None => {}
            }
        }
    }
    Ok(())
}

fn is_type(t: &str, v: &Value) -> bool {
    match t {
        "object" => v.is_object(),
        "array" => v.is_array(),
        "string" => v.is_string(),
        "integer" => v.is_i64() || v.is_u64(),
        "number" => v.is_number(),
        "boolean" => v.is_boolean(),
        "null" => v.is_null(),
        _ => false,
    }
}

/// Keywords a schema uses that [`check`] does not understand (it would ignore them).
#[cfg(test)]
pub fn unsupported(schema: &Value, path: &str, out: &mut Vec<String>) {
    let Some(o) = schema.as_object() else {
        return;
    };
    for (k, x) in o {
        if !KEYWORDS.contains(&k.as_str()) {
            out.push(format!("{path}.{k}"));
        }
        match k.as_str() {
            "properties" => {
                for (name, s) in x.as_object().into_iter().flatten() {
                    unsupported(s, &format!("{path}.{name}"), out);
                }
            }
            "items" => unsupported(x, &format!("{path}[]"), out),
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn checks_the_subset() {
        let s = json!({"type": "object", "additionalProperties": false, "required": ["q"],
            "properties": {"q": {"type": "string", "minLength": 1},
                           "n": {"type": "integer", "minimum": 1, "maximum": 5},
                           "s": {"type": "string", "enum": ["all", "any"]},
                           "l": {"type": "array", "minItems": 1, "items": {"type": "string"}},
                           "b": {"type": "boolean"}, "x": {"type": "number"}}});
        assert!(check(
            &s,
            &json!({"q": "a", "n": 3, "s": "any", "l": ["a"], "b": true,
            "x": 0.5}),
            "$"
        )
        .is_ok());
        let err = |v: Value| check(&s, &v, "$").unwrap_err();
        assert_eq!(err(json!([])), "$: expected object");
        assert_eq!(err(json!({})), "$: missing required property 'q'");
        assert_eq!(
            err(json!({"q": ""})),
            "$.q: must have at least 1 characters"
        );
        assert_eq!(err(json!({"q": "a", "n": 0})), "$.n: must be at least 1");
        assert_eq!(err(json!({"q": "a", "n": 9})), "$.n: must be at most 5");
        assert_eq!(err(json!({"q": "a", "n": 1.5})), "$.n: expected integer");
        assert!(err(json!({"q": "a", "s": "no"})).starts_with("$.s: must be one of"));
        assert_eq!(
            err(json!({"q": "a", "l": []})),
            "$.l: must have at least 1 items"
        );
        assert_eq!(err(json!({"q": "a", "l": [1]})), "$.l[0]: expected string");
        assert_eq!(err(json!({"q": "a", "z": 1})), "$: unknown property 'z'");
        assert_eq!(err(json!({"q": "a", "b": 1})), "$.b: expected boolean");
        assert_eq!(err(json!({"q": "a", "x": "1"})), "$.x: expected number");
        assert_eq!(
            check(&json!({"type": "nope"}), &json!(1), "$").unwrap_err(),
            "$: expected nope"
        );
        let open = json!({"type": "object", "properties": {}});
        assert!(check(&open, &json!({"any": 1}), "$").is_ok());
        let nullable = json!({"type": ["string", "null"]});
        assert!(check(&nullable, &Value::Null, "$").is_ok());
        assert_eq!(
            check(&nullable, &json!(1), "$").unwrap_err(),
            "$: expected string or null"
        );
    }

    #[test]
    fn reports_unknown_keywords() {
        let mut out = vec![];
        unsupported(
            &json!({"type": "object", "pattern": "x",
                "properties": {"a": {"type": "array", "items": {"format": "uri"}}}}),
            "$",
            &mut out,
        );
        assert_eq!(out, vec!["$.pattern", "$.a[].format"]);
    }
}
