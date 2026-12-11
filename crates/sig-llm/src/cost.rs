//! Cost: the price of a usage at the model's rate (`usage_cost/3`, with Claude Haiku 5.5's
//! long-prompt rate), local compute for local backends, and the estimate before a request
//! (`estimate_cost/3`).

use crate::model::Context;
use crate::spec::Spec;
use serde::Serialize;
use serde_json::Value;

fn round(x: f64, digits: i32) -> f64 {
    let f = 10f64.powi(digits);
    (x * f).round() / f
}

/// The price of `input` and `output` tokens: the model's rate per `price_unit` tokens, the
/// long-prompt rate above its threshold, rounded to 8 decimals; a local backend's compute
/// estimate; `None` for a model without a price.
pub fn usage_cost(spec: &Spec, model: &str, input: u64, output: u64) -> Option<f64> {
    if let Some(p) = spec.price(model) {
        let (pi, po) = match &p.long_prompt {
            Some(l) if input > l.above => (l.input, l.output),
            _ => (p.input, p.output),
        };
        return Some(round(
            (input as f64 * pi + output as f64 * po) / spec.price_unit,
            8,
        ));
    }
    local_rule(spec, model).map(|r| (input + output) as f64 * r.per_token)
}

fn local_rule<'a>(spec: &'a Spec, model: &str) -> Option<&'a crate::spec::LocalCost> {
    spec.local_cost
        .iter()
        .find(|r| r.contains.is_empty() || r.contains.iter().any(|c| model.contains(c.as_str())))
}

/// Tokens in a prompt at one per four characters (at least one), summed over a
/// conversation's messages.
pub fn estimate_tokens(prompt: &Value) -> u64 {
    match prompt {
        Value::String(s) => (s.chars().count() as u64 / 4).max(1),
        Value::Array(items) => items
            .iter()
            .map(|m| match m {
                Value::Object(o) => o
                    .get("content")
                    .or_else(|| o.get("text"))
                    .map(estimate_tokens)
                    .unwrap_or_else(|| estimate_tokens(&Value::String(m.to_string()))),
                other => estimate_tokens(other),
            })
            .sum(),
        other => estimate_tokens(&Value::String(other.to_string())),
    }
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Estimate {
    pub estimated_input_tokens: u64,
    pub estimated_output_tokens: u64,
    pub estimated_cost_usd: f64,
    /// `high` for a priced model, `medium` for local compute, `low` without a price.
    pub confidence: &'static str,
}

/// The estimate before a request: input tokens from the prompt, output tokens
/// `min(max_tokens, round(input * 1.2))`, priced at the model's rate, plus 10 % when tools
/// are offered; rounded to 6 decimals.
pub fn estimate(spec: &Spec, model: &str, prompt: &Value, ctx: &Context) -> Estimate {
    let input = estimate_tokens(prompt);
    let max_tokens = ctx.max_tokens.or(spec.defaults.max_tokens).unwrap_or(1000);
    let output = max_tokens.min((input as f64 * 1.2).round() as u64);
    let overhead = if ctx.tools.is_some() { 1.1 } else { 1.0 };
    let (cost, confidence) = if spec.price(model).is_some() {
        let c = usage_cost(spec, model, input, output).unwrap_or(0.0);
        (round(c * overhead, 6), "high")
    } else if let Some(r) = local_rule(spec, model) {
        (round((input + output) as f64 * r.per_token, 6), "medium")
    } else if spec.kind == crate::spec::Kind::Test {
        (0.0, "high")
    } else {
        (0.0, "low")
    };
    Estimate {
        estimated_input_tokens: input,
        estimated_output_tokens: output,
        estimated_cost_usd: cost,
        confidence,
    }
}
