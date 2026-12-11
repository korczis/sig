//! Parity with the Elixir suites, test by test where the behaviour survives the port:
//! `test/sig/llm/impl/anthropic_backend_test.exs`, `openai_backend_test.exs`,
//! `openai_error_handling_test.exs`, `ollama_backend_test.exs`, `lm_studio_backend_test.exs`,
//! `test_backend_test.exs`, `test/sig/llm/client_integration_test.exs`,
//! `test/sig/llm/http_test.exs`, `test/sig/circuit_breaker_test.exs` and
//! `test/sig/caller_bound_task_test.exs`. The provider stand-in (`Sig.LLMStub`) is a
//! [`Recorder`] host: recorded answers, every request kept, no network.
//!
//! The keys below are fixed fakes of the right shape, as the Elixir test configuration used.

use serde_json::{json, Value};
use sig_llm::breaker::{failed_result, Admission, Breaker, BreakerConfig, Breakers, State};
use sig_llm::client::{Client, ClientConfig, Host};
use sig_llm::http::HttpRequest;
use sig_llm::model::{Config, Context, Health, Overrides};
use sig_llm::retry::{Decision, Policies};
use sig_llm::spec::{builtin, builtin_spec};
use sig_llm::testing::{self, Options};
use sig_llm::{cost, request, response, Error};
use std::collections::{BTreeMap, VecDeque};

const ANTHROPIC_KEY: &str = "sk-ant-api03-test-0123456789";
const OPENAI_KEY: &str = "sk-test-0123456789abcdefghij";

#[derive(Default)]
struct Recorder {
    replies: VecDeque<Result<(u16, Value), Error>>,
    sent: Vec<HttpRequest>,
    now: u64,
    /// Milliseconds each send takes.
    latency: u64,
    keys: BTreeMap<String, String>,
    slept: u64,
}

impl Recorder {
    fn new() -> Self {
        let mut keys = BTreeMap::new();
        keys.insert("ANTHROPIC_API_KEY".into(), ANTHROPIC_KEY.into());
        keys.insert("OPENAI_API_KEY".into(), OPENAI_KEY.into());
        Recorder {
            keys,
            now: 1_000,
            ..Default::default()
        }
    }
    fn respond(&mut self, status: u16, body: Value) {
        self.replies.push_back(Ok((status, body)));
    }
    fn fail(&mut self, reason: &str) {
        self.replies
            .push_back(Err(sig_llm::http::transport_error(reason)));
    }
    fn next_request(&mut self) -> HttpRequest {
        assert!(!self.sent.is_empty(), "the backend sent no request");
        self.sent.remove(0)
    }
}

impl Host for Recorder {
    fn now_ms(&mut self) -> u64 {
        self.now
    }
    fn send(&mut self, request: &HttpRequest) -> Result<(u16, Value), Error> {
        self.sent.push(request.clone());
        self.now += self.latency;
        self.replies
            .pop_front()
            .unwrap_or_else(|| Err(Error::new("no_recorded_reply")))
    }
    fn key(&self, env: &str) -> Option<String> {
        self.keys.get(env).cloned()
    }
    fn sleep(&mut self, ms: u64) {
        self.slept += ms;
        self.now += ms;
    }
}

fn message(over: Value) -> Value {
    let mut m = json!({
        "id": "msg_01", "type": "message", "role": "assistant", "model": "claude-sonnet-5-5",
        "content": [{"type": "text", "text": "Paris is the capital of France."}],
        "stop_reason": "end_turn",
        "usage": {"input_tokens": 1000, "output_tokens": 500}
    });
    for (k, v) in over.as_object().unwrap() {
        m[k] = v.clone();
    }
    m
}

fn anthropic(model: &str) -> (sig_llm::spec::Spec, Config) {
    let spec = builtin_spec("anthropic").unwrap();
    let ctx = Context {
        model: Some(model.into()),
        ..Default::default()
    };
    let cfg = Config::resolve(&spec, &Overrides::default(), &ctx).unwrap();
    (spec, cfg)
}

fn ctx(v: Value) -> Context {
    serde_json::from_value(v).unwrap()
}

/// The client over every built-in backend, `test` by default, `openai` configured with
/// `max_tokens: 64` as the Elixir integration test configured it.
fn client_config() -> ClientConfig {
    let mut c = ClientConfig::default();
    c.backends.insert(
        "openai".into(),
        Overrides {
            max_tokens: Some(64),
            ..Default::default()
        },
    );
    c.backends.insert(
        "test".into(),
        Overrides {
            model: Some("test-model-v1".into()),
            ..Default::default()
        },
    );
    c
}

// --- anthropic_backend_test.exs -----------------------------------------------------------

#[test]
fn anthropic_requires_a_key_of_the_anthropic_form() {
    let spec = builtin_spec("anthropic").unwrap();
    assert_eq!(spec.validate_key(None).unwrap_err().code, "missing_api_key");
    let e = spec
        .validate_key(Some("sk-openai-0123456789abcdef"))
        .unwrap_err();
    assert_eq!(e.code, "invalid_api_key_format");
    assert!(e.detail.as_str().unwrap().contains("sk-ant-"));
    assert_eq!(
        spec.validate_key(Some("sk-ant-short")).unwrap_err().code,
        "invalid_api_key_format"
    );
    assert!(spec.validate_key(Some(ANTHROPIC_KEY)).is_ok());
}

#[test]
fn anthropic_refuses_an_empty_model_a_bad_timeout_and_max_tokens_beyond_128k() {
    let spec = builtin_spec("anthropic").unwrap();
    let o = Overrides::default();
    let e = |c: Value| Config::resolve(&spec, &o, &ctx(c)).unwrap_err();
    assert_eq!(e(json!({"model": ""})).code, "invalid_model");
    assert_eq!(e(json!({"timeout_ms": 0})).code, "invalid_timeout");
    assert_eq!(
        e(json!({"max_tokens": 200_000})),
        Error::with("invalid_max_tokens", 200_000)
    );
    assert_eq!(e(json!({"max_tokens": 0})).code, "invalid_max_tokens");
}

#[test]
fn anthropic_fills_in_the_defaults_and_accepts_every_current_model_and_others() {
    let (_, cfg) = anthropic("claude-sonnet-5-5");
    assert_eq!(cfg.base_url, "https://api.anthropic.com");
    assert_eq!(cfg.timeout_ms, 60_000);
    // Divergence on purpose: 16000 (the current non-streaming default), not 1000.
    assert_eq!(cfg.max_tokens, Some(16_000));
    for m in ["claude-opus-5-5", "claude-haiku-5-5", "claude-haiku-4-5"] {
        assert_eq!(anthropic(m).1.model, m);
    }
    let spec = builtin_spec("anthropic").unwrap();
    let def = Config::resolve(&spec, &Overrides::default(), &Context::default()).unwrap();
    assert_eq!(def.model, "claude-opus-5-5");
}

#[test]
fn anthropic_posts_to_the_messages_api_and_reads_text_usage_stop_reason_and_cost() {
    let (spec, cfg) = anthropic("claude-sonnet-5-5");
    let c = ctx(json!({"max_tokens": 1000}));
    let req = request::build(&spec, &cfg, &json!("What is the capital of France?"), &c).unwrap();
    assert_eq!(req.method, "POST");
    assert_eq!(req.path(), "/v1/messages");
    // The key is a reference to the environment, never a value in the request.
    assert_eq!(req.secret_env(), Some("ANTHROPIC_API_KEY"));
    assert!(!serde_json::to_string(&req)
        .unwrap()
        .contains("sk-ant-api03"));
    assert_eq!(req.header("anthropic-version"), Some("2026-10-21"));
    assert_eq!(
        req.body.unwrap(),
        json!({"model": "claude-sonnet-5-5", "max_tokens": 1000,
               "messages": [{"role": "user", "content": "What is the capital of France?"}]})
    );
    let r = response::parse(&spec, &cfg.model, 200, &message(json!({}))).unwrap();
    assert_eq!(r.content, "Paris is the capital of France.");
    assert_eq!(
        (r.backend.as_str(), r.model.as_str()),
        ("anthropic", "claude-sonnet-5-5")
    );
    let m = &r.metadata;
    assert_eq!(
        (m.input_tokens, m.output_tokens, m.tokens_used),
        (1000, 500, 1500)
    );
    assert_eq!(m.finish_reason, "stop");
    // 1000 input tokens at $2 and 500 output tokens at $10 per million
    assert_eq!(m.estimated_cost_usd, Some(0.007));
    assert_eq!(m.provider_metadata["anthropic_response_id"], "msg_01");
    assert_eq!(m.provider_metadata["anthropic_stop_reason"], "end_turn");
    assert_eq!(
        m.provider_metadata["anthropic_usage"],
        json!({"input_tokens": 1000, "output_tokens": 500})
    );
}

#[test]
fn anthropic_never_sends_sampling_parameters() {
    let (spec, cfg) = anthropic("claude-sonnet-5-5");
    let c = ctx(json!({"temperature": 0.2, "top_p": 0.9, "top_k": 40, "max_tokens": 50}));
    let body = request::build(&spec, &cfg, &json!("Hi"), &c)
        .unwrap()
        .body
        .unwrap();
    assert_eq!(body["max_tokens"], 50);
    for k in ["temperature", "top_p", "top_k"] {
        assert!(body.get(k).is_none(), "{k}");
    }
}

#[test]
fn anthropic_sends_the_system_prompt_apart_the_conversation_tools_and_stop_sequences() {
    let (spec, cfg) = anthropic("claude-sonnet-5-5");
    let messages = json!([
        {"role": "system", "content": "You are terse."},
        {"role": "system", "content": "Answer in English."},
        {"role": "user", "content": "Hello"},
        {"role": "assistant", "content": "Hi."},
        "What is 2 + 2?",
        {"type": "text", "text": "Look at this:"}
    ]);
    let tools =
        json!([{"name": "calculator", "description": "adds", "input_schema": {"type": "object"}}]);
    let c = ctx(json!({"tools": tools, "stop": ["\n\nHuman:"]}));
    let body = request::build(&spec, &cfg, &messages, &c)
        .unwrap()
        .body
        .unwrap();
    assert_eq!(body["system"], "You are terse.\n\nAnswer in English.");
    assert_eq!(
        body["messages"],
        json!([
            {"role": "user", "content": "Hello"},
            {"role": "assistant", "content": "Hi."},
            {"role": "user", "content": "What is 2 + 2?"},
            {"role": "user", "content": "Look at this:"}
        ])
    );
    assert_eq!(body["tools"], tools);
    assert_eq!(body["stop_sequences"], json!(["\n\nHuman:"]));
}

#[test]
fn anthropic_takes_stop_sequences_under_either_name_and_leaves_out_what_is_not_a_list() {
    let (spec, cfg) = anthropic("claude-sonnet-5-5");
    let b = |c: Value| {
        request::build(&spec, &cfg, &json!("Hi"), &ctx(c))
            .unwrap()
            .body
            .unwrap()
    };
    assert_eq!(
        b(json!({"stop_sequences": ["END"]}))["stop_sequences"],
        json!(["END"])
    );
    let body = b(json!({"stop": "END", "tools": "none"}));
    assert!(body.get("stop_sequences").is_none());
    assert!(body.get("tools").is_none());
}

#[test]
fn anthropic_sends_images_as_base64_data_or_as_a_url() {
    let (spec, cfg) = anthropic("claude-sonnet-5-5");
    let messages = json!([
        {"type": "image", "image_url": "data:image/png;base64,iVBORw0KGgo="},
        {"type": "image", "image_url": "https://example.org/cat.jpg"},
        {"type": "image", "image_url": {"url": "https://example.org/dog.webp"}},
        {"type": "image", "image_url": "data:text/plain,hello"}
    ]);
    let body = request::build(&spec, &cfg, &messages, &Context::default())
        .unwrap()
        .body
        .unwrap();
    let sources: Vec<Value> = body["messages"]
        .as_array()
        .unwrap()
        .iter()
        .map(|m| m["content"][0]["source"].clone())
        .collect();
    assert_eq!(
        sources,
        vec![
            json!({"type": "base64", "media_type": "image/png", "data": "iVBORw0KGgo="}),
            json!({"type": "url", "url": "https://example.org/cat.jpg"}),
            json!({"type": "url", "url": "https://example.org/dog.webp"}),
            json!({"type": "url", "url": "data:text/plain,hello"}),
        ]
    );
}

#[test]
fn anthropic_refuses_a_message_it_cannot_send_and_a_prompt_of_another_type() {
    let (spec, cfg) = anthropic("claude-sonnet-5-5");
    let e = |p: Value| request::build(&spec, &cfg, &p, &Context::default()).unwrap_err();
    assert_eq!(
        e(json!([{"role": "tool", "content": "x"}])),
        Error::with("invalid_message", json!({"role": "tool", "content": "x"}))
    );
    assert_eq!(
        e(json!([{"role": "user"}])),
        Error::with("invalid_message", json!({"role": "user"}))
    );
    assert_eq!(e(json!(["Hi", 7])), Error::with("invalid_message", 7));
    assert_eq!(
        e(json!({"text": "x"})),
        Error::with("invalid_prompt", json!({"text": "x"}))
    );
}

#[test]
fn anthropic_joins_the_text_blocks_and_keeps_the_tool_calls_in_the_provider_metadata() {
    let (spec, cfg) = anthropic("claude-sonnet-5-5");
    let blocks = json!([
        {"type": "text", "text": "Let me compute that."},
        {"type": "tool_use", "id": "toolu_1", "name": "calculator", "input": {}},
        {"type": "text", "text": "Calling the calculator."}
    ]);
    let body = message(json!({"content": blocks, "stop_reason": "tool_use"}));
    let r = response::parse(&spec, &cfg.model, 200, &body).unwrap();
    assert_eq!(r.content, "Let me compute that.\nCalling the calculator.");
    assert_eq!(r.metadata.finish_reason, "tool_calls");
    assert_eq!(
        r.metadata.provider_metadata["anthropic_content_blocks"],
        blocks
    );
}

#[test]
fn anthropic_maps_every_stop_reason() {
    let (spec, cfg) = anthropic("claude-sonnet-5-5");
    for (raw, expected) in [
        (json!("end_turn"), "stop"),
        (json!("stop_sequence"), "stop"),
        (json!("max_tokens"), "length"),
        (json!("refusal"), "content_filter"),
        (json!("tool_use"), "tool_calls"),
        (json!("pause_turn"), "unknown"),
        (Value::Null, "unknown"),
    ] {
        let r = response::parse(
            &spec,
            &cfg.model,
            200,
            &message(json!({"stop_reason": raw})),
        )
        .unwrap();
        assert_eq!(r.metadata.finish_reason, expected, "{raw}");
    }
}

#[test]
fn anthropic_prices_usage_at_each_current_models_rate() {
    for (model, (input, output), cost) in [
        ("claude-opus-5-5", (1000, 1000), Some(0.024)),
        ("claude-haiku-5-5", (100_000, 1000), Some(0.0105)),
        // above 100K prompt tokens Claude Haiku 5.5 costs $0.50 / $2.50
        ("claude-haiku-5-5", (200_000, 1000), Some(0.1025)),
        ("claude-haiku-4-5", (1000, 1000), None),
    ] {
        let (spec, cfg) = anthropic(model);
        let body = message(json!({"model": model,
            "usage": {"input_tokens": input, "output_tokens": output}}));
        let r = response::parse(&spec, &cfg.model, 200, &body).unwrap();
        assert_eq!(r.metadata.estimated_cost_usd, cost, "{model}");
    }
}

#[test]
fn anthropic_counts_zero_tokens_when_the_usage_is_missing() {
    let (spec, cfg) = anthropic("claude-sonnet-5-5");
    let mut body = message(json!({}));
    body.as_object_mut().unwrap().remove("usage");
    let r = response::parse(&spec, &cfg.model, 200, &body).unwrap();
    assert_eq!(r.metadata.tokens_used, 0);
    assert_eq!(r.metadata.estimated_cost_usd, Some(0.0));
}

#[test]
fn anthropic_refuses_a_body_that_is_not_a_message() {
    let (spec, cfg) = anthropic("claude-sonnet-5-5");
    let body = json!({"type": "message"});
    assert_eq!(
        response::parse(&spec, &cfg.model, 200, &body).unwrap_err(),
        Error::with("unexpected_response_format", body)
    );
}

#[test]
fn anthropic_errors_are_named_by_the_apis_error_type() {
    let (spec, cfg) = anthropic("claude-sonnet-5-5");
    for (status, ty, expected) in [
        (400, "invalid_request_error", "invalid_request"),
        (401, "authentication_error", "invalid_api_key"),
        (402, "billing_error", "insufficient_quota"),
        (403, "permission_error", "permission_denied"),
        (404, "not_found_error", "model_not_found"),
        (413, "request_too_large", "request_too_large"),
        (429, "rate_limit_error", "rate_limit_exceeded"),
        (500, "api_error", "service_unavailable"),
        (504, "timeout_error", "service_unavailable"),
        (529, "overloaded_error", "service_unavailable"),
        (409, "conflict_error", "unknown_api_error"),
    ] {
        let body = json!({"type": "error", "error": {"type": ty, "message": format!("{ty} happened")},
            "request_id": "req_011"});
        let e = response::parse(&spec, &cfg.model, status, &body).unwrap_err();
        assert_eq!(
            (e.code.as_str(), e.status),
            (expected, Some(status)),
            "{ty}"
        );
        assert_eq!(e.detail, json!(format!("{ty} happened")));
    }
}

#[test]
fn anthropic_passes_on_a_body_it_cannot_read_and_names_a_failed_connection() {
    let (spec, cfg) = anthropic("claude-sonnet-5-5");
    let e = response::parse(&spec, &cfg.model, 502, &json!("Bad Gateway")).unwrap_err();
    assert_eq!(e, Error::with("api_error", "Bad Gateway").status(502));
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    host.fail("dns error: no such host");
    let e = client
        .generate(
            &mut host,
            &mut Breakers::default(),
            &json!("Hi"),
            &ctx(json!({"backend": "anthropic"})),
            &Options::default(),
            None,
        )
        .unwrap_err();
    assert_eq!(e.code, "network_error");
}

#[test]
fn anthropic_sends_nothing_for_an_invalid_config() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    host.keys.remove("ANTHROPIC_API_KEY");
    let e = client
        .generate(
            &mut host,
            &mut Breakers::default(),
            &json!("Hi"),
            &ctx(json!({"backend": "anthropic"})),
            &Options::default(),
            None,
        )
        .unwrap_err();
    assert_eq!(e.code, "missing_api_key");
    assert!(host.sent.is_empty());
}

#[test]
fn anthropic_list_models_reads_the_models_api() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    let entry = |id: &str, over: Value| {
        let mut m = json!({"type": "model", "id": id, "display_name": id,
            "created_at": "2026-09-30T00:00:00Z", "max_input_tokens": 1_000_000,
            "max_tokens": 128_000, "capabilities": {"image_input": {"supported": true}}});
        for (k, v) in over.as_object().unwrap() {
            m[k] = v.clone();
        }
        m
    };
    host.respond(
        200,
        json!({"data": [
            entry("claude-opus-5-5", json!({"display_name": "Claude Opus 5.5"})),
            entry("claude-haiku-4-5", json!({"display_name": "Claude Haiku 4.5",
                "max_input_tokens": 200_000, "max_tokens": 64_000, "created_at": "not a date",
                "capabilities": {"image_input": {"supported": false}}})),
            {"id": "claude-sonnet-5-5"}
        ], "has_more": false}),
    );
    let models = client.list_models(&mut host, Some("anthropic")).unwrap();
    let req = host.next_request();
    assert_eq!(req.method, "GET");
    assert_eq!(req.path(), "/v1/models?limit=1000");
    assert_eq!(req.secret_env(), Some("ANTHROPIC_API_KEY"));
    let (opus, haiku, sonnet) = (&models[0], &models[1], &models[2]);
    assert_eq!(opus["name"], "claude-opus-5-5");
    assert_eq!(opus["display_name"], "Claude Opus 5.5");
    assert_eq!(opus["provider"], "anthropic");
    assert_eq!(
        (opus["context_window"].clone(), opus["max_tokens"].clone()),
        (json!(1_000_000), json!(128_000))
    );
    assert_eq!(opus["supports_vision"], true);
    assert_eq!(
        opus["capabilities"],
        json!(["vision", "tool_use", "text_generation", "conversation"])
    );
    assert_eq!(opus["cost_per_input_token"], json!(4.0 / 1_000_000.0));
    assert_eq!(opus["cost_per_output_token"], json!(20.0 / 1_000_000.0));
    assert_eq!(opus["last_updated"], "2026-09-30T00:00:00Z");
    assert_eq!(
        (haiku["context_window"].clone(), haiku["max_tokens"].clone()),
        (json!(200_000), json!(64_000))
    );
    assert_eq!(haiku["supports_vision"], false);
    assert_eq!(
        haiku["capabilities"],
        json!(["tool_use", "text_generation", "conversation"])
    );
    assert_eq!(haiku["cost_per_input_token"], Value::Null);
    assert_eq!(haiku["last_updated"], Value::Null);
    // a model entry without limits gets the current models' limits
    assert_eq!(sonnet["context_window"], 1_000_000);
    assert_eq!(sonnet["max_tokens"], 128_000);
    assert_eq!(sonnet["cost_per_input_token"], json!(2.0 / 1_000_000.0));
    assert_eq!(sonnet["last_updated"], Value::Null);
}

#[test]
fn anthropic_list_models_refuses_a_list_without_data_and_passes_on_errors() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    host.respond(200, json!({"models": []}));
    assert_eq!(
        client
            .list_models(&mut host, Some("anthropic"))
            .unwrap_err(),
        Error::with("unexpected_response_format", json!({"models": []}))
    );
    host.respond(401, json!({"error": {"type": "authentication_error"}}));
    assert_eq!(
        client
            .list_models(&mut host, Some("anthropic"))
            .unwrap_err()
            .code,
        "invalid_api_key"
    );
    host.fail("tcp connect error: Connection refused (os error 61)");
    assert_eq!(
        client
            .list_models(&mut host, Some("anthropic"))
            .unwrap_err()
            .code,
        "connection_refused"
    );
}

#[test]
fn anthropic_get_model_info_reads_the_configured_model() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    host.respond(
        200,
        json!({"id": "claude-sonnet-5-5", "display_name": "Claude Sonnet 5.5"}),
    );
    let c = ctx(json!({"backend": "anthropic", "model": "claude-sonnet-5-5"}));
    let info = client.get_model_info(&mut host, &c).unwrap();
    assert_eq!(host.next_request().path(), "/v1/models/claude-sonnet-5-5");
    assert_eq!(info["name"], "claude-sonnet-5-5");
    assert_eq!(info["display_name"], "Claude Sonnet 5.5");
    assert_eq!(info["cost_per_output_token"], json!(10.0 / 1_000_000.0));
    host.respond(
        404,
        json!({"type": "error", "error": {"type": "not_found_error", "message": "model: x"}}),
    );
    assert_eq!(
        client.get_model_info(&mut host, &c).unwrap_err().code,
        "model_not_found"
    );
    host.respond(200, json!({"data": []}));
    assert_eq!(
        client.get_model_info(&mut host, &c).unwrap_err().code,
        "unexpected_response_format"
    );
}

#[test]
fn anthropic_health_asks_the_models_api_and_names_key_rate_limit_overload_and_unreachable() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    host.respond(200, json!({"data": [{"id": "claude-sonnet-5-5"}]}));
    assert_eq!(
        client.health_check(&mut host, Some("anthropic")).unwrap(),
        Health::Ok
    );
    let req = host.next_request();
    assert_eq!(
        (req.method.as_str(), req.path()),
        ("GET", "/v1/models?limit=1000")
    );
    host.respond(401, json!({"error": {"type": "authentication_error"}}));
    assert_eq!(
        client.health_check(&mut host, Some("anthropic")).unwrap(),
        Health::Error {
            reason: "authentication_failed".into()
        }
    );
    host.respond(429, json!({"error": {"type": "rate_limit_error"}}));
    assert_eq!(
        client.health_check(&mut host, Some("anthropic")).unwrap(),
        Health::Degraded {
            issues: vec!["rate_limited".into()]
        }
    );
    host.respond(529, json!({"error": {"type": "overloaded_error"}}));
    assert_eq!(
        client.health_check(&mut host, Some("anthropic")).unwrap(),
        Health::Degraded {
            issues: vec!["service_unavailable".into()]
        }
    );
    host.fail("dns error");
    assert_eq!(
        client.health_check(&mut host, Some("anthropic")).unwrap(),
        Health::Error {
            reason: "network_error".into()
        }
    );
}

#[test]
fn anthropic_estimate_prices_the_estimated_tokens_at_the_models_rate() {
    let prompt = json!("abcd".repeat(1000));
    let c = ctx(json!({"max_tokens": 500}));
    let est = |m: &str| {
        let (spec, cfg) = anthropic(m);
        cost::estimate(&spec, &cfg.model, &prompt, &c)
    };
    let sonnet = est("claude-sonnet-5-5");
    assert_eq!(
        (
            sonnet.estimated_input_tokens,
            sonnet.estimated_output_tokens
        ),
        (1000, 500)
    );
    assert_eq!(sonnet.estimated_cost_usd, 0.007);
    assert_eq!(sonnet.confidence, "high");
    let (opus, haiku) = (est("claude-opus-5-5"), est("claude-haiku-5-5"));
    assert!(opus.estimated_cost_usd > sonnet.estimated_cost_usd);
    assert!(sonnet.estimated_cost_usd > haiku.estimated_cost_usd);
}

#[test]
fn anthropic_estimate_adds_the_tool_overhead_and_estimates_conversations() {
    let (spec, cfg) = anthropic("claude-sonnet-5-5");
    let messages = json!([{"role": "user", "content": "abcd".repeat(1000)}, {"text": "and"}, "x"]);
    let c = ctx(json!({"max_tokens": 500, "tools": [{"name": "calculator"}]}));
    let e = cost::estimate(&spec, &cfg.model, &messages, &c);
    assert_eq!(e.estimated_input_tokens, 1002);
    let want = ((1002.0 * 2.0 + 500.0 * 10.0) / 1_000_000.0 * 1.1 * 1e6_f64).round() / 1e6;
    assert_eq!(e.estimated_cost_usd, want);
}

#[test]
fn anthropic_estimate_has_low_confidence_and_no_cost_without_a_price() {
    let (spec, cfg) = anthropic("claude-haiku-4-5");
    let e = cost::estimate(&spec, &cfg.model, &json!(12_345), &Context::default());
    assert_eq!((e.estimated_cost_usd, e.confidence), (0.0, "low"));
}

// --- openai_backend_test.exs, openai_error_handling_test.exs --------------------------------

fn openai() -> (sig_llm::spec::Spec, Config) {
    let spec = builtin_spec("openai").unwrap();
    let cfg = Config::resolve(&spec, &Overrides::default(), &Context::default()).unwrap();
    (spec, cfg)
}

#[test]
fn openai_sends_bearer_auth_temperature_and_a_system_message_inline() {
    let (spec, cfg) = openai();
    let p = json!([{"role": "system", "content": "Be brief."}, {"role": "user", "content": "Hi"}]);
    let req = request::build(&spec, &cfg, &p, &ctx(json!({"stop": "END", "top_p": 0.5}))).unwrap();
    assert_eq!(req.url, "https://api.openai.com/v1/chat/completions");
    let auth = req
        .headers
        .iter()
        .find(|h| h.name == "authorization")
        .unwrap();
    assert_eq!(
        auth.value,
        sig_llm::http::HeaderValue::Secret {
            env: "OPENAI_API_KEY".into(),
            scheme: "Bearer ".into()
        }
    );
    let body = req.body.unwrap();
    assert_eq!(
        body["messages"][0],
        json!({"role": "system", "content": "Be brief."})
    );
    assert_eq!(
        (body["max_tokens"].clone(), body["temperature"].clone()),
        (json!(1000), json!(0.7))
    );
    assert_eq!(body["stop"], "END");
    assert_eq!(body["top_p"], 0.5);
    assert_eq!(
        request::build(
            &spec,
            &cfg,
            &json!([{"role": "tool", "content": "x"}]),
            &Context::default()
        )
        .unwrap_err(),
        Error::with("invalid_role", "tool")
    );
    let e = Config::resolve(
        &spec,
        &Overrides::default(),
        &ctx(json!({"temperature": 2.5})),
    )
    .unwrap_err();
    assert_eq!(e.code, "invalid_temperature");
    assert_eq!(
        spec.validate_key(Some("sk-short")).unwrap_err().code,
        "invalid_api_key_format"
    );
}

#[test]
fn openai_reads_a_completion_with_total_tokens_and_per_thousand_prices() {
    let spec = builtin_spec("openai").unwrap();
    let body = json!({"id": "chatcmpl-1", "model": "gpt-3.5-turbo", "created": 1,
        "choices": [{"message": {"content": "ok"}, "finish_reason": "stop"}],
        "usage": {"prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 15}});
    let r = response::parse(&spec, "gpt-3.5-turbo", 200, &body).unwrap();
    assert_eq!((r.content.as_str(), r.metadata.tokens_used), ("ok", 15));
    // 10 tokens at $0.0015 and 5 at $0.002 per 1K
    assert_eq!(r.metadata.estimated_cost_usd, Some(0.000025));
    assert_eq!(
        r.metadata.provider_metadata["openai_response_id"],
        "chatcmpl-1"
    );
    let null_content =
        json!({"choices": [{"message": {"content": null}, "finish_reason": "tool_calls"}]});
    let r = response::parse(&spec, "gpt-4", 200, &null_content).unwrap();
    assert_eq!(
        (r.content.as_str(), r.metadata.finish_reason.as_str()),
        ("", "tool_calls")
    );
    assert_eq!(
        response::parse(&spec, "gpt-4", 200, &json!({"choices": []}))
            .unwrap_err()
            .code,
        "unexpected_response_format"
    );
}

#[test]
fn openai_categorises_errors_by_status_type_and_code() {
    let spec = builtin_spec("openai").unwrap();
    for (status, err, expected) in [
        (
            404,
            json!({"code": "model_not_found", "message": "m"}),
            "model_not_found",
        ),
        (401, json!({"message": "bad key"}), "invalid_api_key"),
        (403, json!({"message": "no"}), "insufficient_quota"),
        (429, json!({"type": "insufficient_quota"}), "quota_exceeded"),
        (429, json!({"code": "insufficient_quota"}), "quota_exceeded"),
        (
            429,
            json!({"type": "requests", "message": "slow down"}),
            "rate_limit_exceeded",
        ),
        (400, json!({"message": "bad"}), "invalid_request"),
        (502, json!({}), "service_unavailable"),
        (418, json!({}), "unknown_api_error"),
    ] {
        let e = response::parse(&spec, "gpt-4", status, &json!({"error": err})).unwrap_err();
        assert_eq!(e.code, expected, "{status}");
    }
    assert_eq!(
        response::parse(&spec, "gpt-4", 500, &json!("oops")).unwrap_err(),
        Error::with("api_error", "oops").status(500)
    );
}

// --- ollama_backend_test.exs, lm_studio_backend_test.exs ------------------------------------

#[test]
fn ollama_generates_from_a_prompt_and_chats_from_a_conversation_with_options() {
    let spec = builtin_spec("ollama").unwrap();
    let cfg = Config::resolve(
        &spec,
        &Overrides::default(),
        &ctx(json!({"model": "llama2:7b"})),
    )
    .unwrap();
    let c = ctx(json!({"max_tokens": 50, "top_k": 40}));
    let req = request::build(&spec, &cfg, &json!("Hello"), &c).unwrap();
    assert_eq!(req.url, "http://localhost:11434/api/generate");
    assert!(req.secret_env().is_none());
    let body = req.body.unwrap();
    assert_eq!(body["prompt"], "Hello");
    assert_eq!(body["stream"], false);
    assert_eq!(
        body["options"],
        json!({"temperature": 0.7, "top_k": 40, "num_predict": 50})
    );
    let chat =
        request::build(&spec, &cfg, &json!([{"role": "user", "content": "Hi"}]), &c).unwrap();
    assert_eq!(chat.path(), "/api/chat");
    assert_eq!(
        chat.body.unwrap()["messages"],
        json!([{"role": "user", "content": "Hi"}])
    );
}

#[test]
fn ollama_reads_a_generation_and_prices_local_compute() {
    let spec = builtin_spec("ollama").unwrap();
    let body = json!({"model": "llama2:7b", "response": "Hi!", "done_reason": "stop",
        "prompt_eval_count": 10, "eval_count": 20});
    let r = response::parse(&spec, "llama2:7b", 200, &body).unwrap();
    assert_eq!((r.content.as_str(), r.metadata.tokens_used), ("Hi!", 30));
    assert_eq!(r.metadata.finish_reason, "stop");
    assert_eq!(r.metadata.estimated_cost_usd, Some(30.0 * 0.00002));
    let chat = json!({"message": {"content": "Yo"}, "done_reason": "length"});
    assert_eq!(
        response::parse(&spec, "m", 200, &chat)
            .unwrap()
            .metadata
            .finish_reason,
        "length"
    );
    assert_eq!(
        response::parse(&spec, "m", 200, &json!({"done": true}))
            .unwrap_err()
            .code,
        "unexpected_response_format"
    );
    let e = |status, msg: &str| {
        response::parse(&spec, "m", status, &json!({"error": msg}))
            .unwrap_err()
            .code
    };
    assert_eq!(e(404, "model 'x' not found"), "model_not_found");
    assert_eq!(e(404, "no such route"), "not_found");
    assert_eq!(e(400, "bad"), "invalid_request");
    assert_eq!(e(503, "busy"), "service_unavailable");
    let est = cost::estimate(
        &spec,
        "llama2:70b",
        &json!("abcd".repeat(10)),
        &Context::default(),
    );
    assert_eq!(est.confidence, "medium");
    assert_eq!(
        est.estimated_cost_usd,
        ((10 + 12) as f64 * 0.0001 * 1e6).round() / 1e6
    );
}

#[test]
fn lm_studio_speaks_openai_chat_without_a_key_and_names_its_health() {
    let spec = builtin_spec("lm_studio").unwrap();
    let cfg = Config::resolve(&spec, &Overrides::default(), &Context::default()).unwrap();
    let req = request::build(&spec, &cfg, &json!("Hi"), &Context::default()).unwrap();
    assert_eq!(req.url, "http://localhost:1234/v1/chat/completions");
    assert!(req.secret_env().is_none());
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    host.fail("Connection refused");
    assert_eq!(
        client.health_check(&mut host, Some("lm_studio")).unwrap(),
        Health::Error {
            reason: "lm_studio_not_accessible".into()
        }
    );
    host.respond(200, json!({"data": [{"id": "qwen2.5-7b"}]}));
    let models = client.list_models(&mut host, Some("lm_studio")).unwrap();
    assert_eq!(models[0]["name"], "qwen2.5-7b");
    let e = Config::resolve(
        &spec,
        &Overrides {
            base_url: Some("ftp://x".into()),
            ..Default::default()
        },
        &Context::default(),
    )
    .unwrap_err();
    assert_eq!(e.code, "invalid_base_url");
}

// --- test_backend_test.exs -------------------------------------------------------------------

fn test_cfg() -> (sig_llm::spec::Spec, Config) {
    let spec = builtin_spec("test").unwrap();
    let cfg = Config::resolve(
        &spec,
        &Overrides::default(),
        &ctx(json!({"model": "test-model-v1"})),
    )
    .unwrap();
    (spec, cfg)
}

fn answer(prompt: Value, c: Value, opts: Options) -> Result<sig_llm::model::Response, Error> {
    let (spec, cfg) = test_cfg();
    testing::generate(&spec, &cfg, &prompt, &ctx(c), &opts, 0.5)
}

fn responses(pairs: &[(&str, Value)]) -> Option<BTreeMap<String, Value>> {
    Some(
        pairs
            .iter()
            .map(|(k, v)| (k.to_string(), v.clone()))
            .collect(),
    )
}

#[test]
fn test_backend_answers_an_unknown_prompt_with_the_default_response() {
    let opts = Options {
        default_response: Some("Test response".into()),
        ..Default::default()
    };
    let r = answer(json!("unknown prompt"), json!({}), opts).unwrap();
    assert_eq!(r.content, "Test response");
    assert_eq!(
        (r.backend.as_str(), r.model.as_str()),
        ("test", "test-model-v1")
    );
    assert_eq!(r.metadata.finish_reason, "stop");
    assert_eq!(r.metadata.estimated_cost_usd, Some(0.0));
    assert_eq!(r.metadata.provider_metadata["test_backend"], true);
}

#[test]
fn test_backend_answers_a_configured_prompt_and_a_conversation_by_its_last_message() {
    let opts = Options {
        responses: responses(&[
            ("hello", json!("Hello there!")),
            ("who are you", json!("I am a test LLM backend.")),
        ]),
        ..Default::default()
    };
    let c = |p: Value| answer(p, json!({}), opts.clone()).unwrap().content;
    assert_eq!(c(json!("hello")), "Hello there!");
    assert_eq!(
        c(
            json!([{"role": "system", "content": "Be brief."}, {"role": "user", "content": "who are you"}])
        ),
        "I am a test LLM backend."
    );
    assert_eq!(
        c(json!([{"role": "user", "content": "hello"}])),
        "Hello there!"
    );
    assert_eq!(c(json!(["first", "hello"])), "Hello there!");
}

#[test]
fn test_backend_answers_from_its_own_responses_when_the_config_has_none() {
    assert_eq!(
        answer(json!("hello"), json!({}), Options::default())
            .unwrap()
            .content,
        "Hi there!"
    );
    assert_eq!(
        answer(json!([]), json!({}), Options::default())
            .unwrap()
            .content,
        "Quick test response!"
    );
}

#[test]
fn test_backend_returns_the_error_configured_for_a_prompt() {
    let opts = Options {
        responses: responses(&[("error", json!({"error": "test_error"}))]),
        ..Default::default()
    };
    assert_eq!(
        answer(json!("error"), json!({}), opts).unwrap_err().code,
        "test_error"
    );
}

#[test]
fn test_backend_turns_a_non_string_answer_into_text_and_fails_on_one_it_cannot() {
    let opts = Options {
        responses: responses(&[("count", json!(42)), ("map", json!({"not": "text"}))]),
        ..Default::default()
    };
    assert_eq!(
        answer(json!("count"), json!({}), opts.clone())
            .unwrap()
            .content,
        "42"
    );
    assert_eq!(
        answer(json!("map"), json!({}), opts).unwrap_err().code,
        "invalid_response"
    );
}

#[test]
fn test_backend_counts_tokens_at_one_per_four_bytes() {
    let opts = Options {
        default_response: Some("x".repeat(40)),
        ..Default::default()
    };
    let m = answer(json!("y".repeat(20)), json!({}), opts)
        .unwrap()
        .metadata;
    assert_eq!(
        (m.input_tokens, m.output_tokens, m.tokens_used),
        (5, 10, 15)
    );
}

#[test]
fn test_backend_cuts_an_answer_longer_than_max_tokens_and_finishes_with_length() {
    let long = "This is a long test response that should be truncated";
    let opts = Options {
        default_response: Some(long.into()),
        ..Default::default()
    };
    let r = answer(
        json!("unmatched prompt"),
        json!({"max_tokens": 5}),
        opts.clone(),
    )
    .unwrap();
    assert_eq!(r.content, "This is a long test ");
    assert_eq!(
        (r.metadata.output_tokens, r.metadata.finish_reason.as_str()),
        (5, "length")
    );
    // the config's limit applies when the context has none
    let (spec, _) = test_cfg();
    let cfg = Config::resolve(
        &spec,
        &Overrides {
            max_tokens: Some(2),
            ..Default::default()
        },
        &Context::default(),
    )
    .unwrap();
    let r = testing::generate(
        &spec,
        &cfg,
        &json!("unmatched prompt"),
        &Context::default(),
        &opts,
        0.5,
    )
    .unwrap();
    assert_eq!(r.content, "This is ");
    let r = answer(json!("unmatched prompt"), json!({"max_tokens": 100}), opts).unwrap();
    assert_eq!(
        (r.content.as_str(), r.metadata.finish_reason.as_str()),
        (long, "stop")
    );
}

#[test]
fn test_backend_never_cuts_a_character_in_half() {
    let opts = Options {
        default_response: Some("aáááá".into()),
        ..Default::default()
    };
    assert_eq!(
        answer(json!("x"), json!({"max_tokens": 1}), opts)
            .unwrap()
            .content,
        "aá"
    );
}

#[test]
fn test_backend_simulates_latency_through_the_host() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    let opts = Options {
        simulate_latency: true,
        latency_range: Some([20, 25]),
        ..Default::default()
    };
    let done = client
        .generate(
            &mut host,
            &mut Breakers::default(),
            &json!("hello"),
            &Context::default(),
            &opts,
            None,
        )
        .unwrap();
    assert!((20..=25).contains(&host.slept));
    assert!(done.response.metadata.processing_time_ms >= 20);
}

#[test]
fn test_backend_simulates_random_errors_at_the_configured_rate() {
    let (spec, cfg) = test_cfg();
    let opts = Options {
        error_rate: 1.0,
        ..Default::default()
    };
    for i in 0..20 {
        let roll = i as f64 / 20.0;
        let e = testing::generate(
            &spec,
            &cfg,
            &json!("hello"),
            &Context::default(),
            &opts,
            roll,
        )
        .unwrap_err();
        assert!(
            ["timeout", "econnrefused", "rate_limit_exceeded"].contains(&e.code.as_str())
                || (e.code == "api_error" && e.status == Some(500)),
            "{e}"
        );
    }
    let ok = Options {
        default_response: Some("Error simulation response".into()),
        ..Default::default()
    };
    assert_eq!(
        answer(json!("unmatched"), json!({}), ok).unwrap().content,
        "Error simulation response"
    );
}

#[test]
fn test_backend_refuses_an_invalid_config() {
    let spec = builtin_spec("test").unwrap();
    assert_eq!(
        Config::resolve(&spec, &Overrides::default(), &ctx(json!({"model": ""})))
            .unwrap_err()
            .code,
        "invalid_model"
    );
    let bad_rate = Options {
        error_rate: 1.5,
        ..Default::default()
    };
    assert_eq!(
        answer(json!("hi"), json!({}), bad_rate).unwrap_err().code,
        "invalid_error_rate"
    );
    let bad_latency = Options {
        simulate_latency: true,
        latency_range: Some([10, 5]),
        ..Default::default()
    };
    assert_eq!(
        answer(json!("hi"), json!({}), bad_latency)
            .unwrap_err()
            .code,
        "invalid_latency_config"
    );
    assert_eq!(
        Config::resolve(&spec, &Overrides::default(), &ctx(json!({"max_tokens": 0})))
            .unwrap_err()
            .code,
        "invalid_max_tokens"
    );
}

#[test]
fn test_backend_health_models_and_cost() {
    let spec = builtin_spec("test").unwrap();
    assert_eq!(testing::health(&spec, &Options::default()), Health::Ok);
    let degraded = Options {
        health: Some("degraded:slow".into()),
        ..Default::default()
    };
    assert_eq!(
        testing::health(&spec, &degraded),
        Health::Degraded {
            issues: vec!["slow".into()]
        }
    );
    let down = Options {
        health: Some("error:authentication_failed".into()),
        ..Default::default()
    };
    assert_eq!(
        testing::health(&spec, &down),
        Health::Error {
            reason: "authentication_failed".into()
        }
    );
    let models = testing::models(&spec);
    let names: Vec<_> = models.iter().map(|m| m["name"].as_str().unwrap()).collect();
    assert_eq!(names, ["test-model-v1", "test-model-v2"]);
    assert_eq!(models[1]["supports_functions"], true);
    let e = cost::estimate(
        &spec,
        "test-model",
        &json!("abcd".repeat(10)),
        &ctx(json!({"max_tokens": 100})),
    );
    assert_eq!(
        (e.estimated_input_tokens, e.estimated_output_tokens),
        (10, 12)
    );
    assert_eq!((e.estimated_cost_usd, e.confidence), (0.0, "high"));
}

// --- client_integration_test.exs -------------------------------------------------------------

#[test]
fn client_answers_who_are_you_from_the_test_backend_and_falls_back_to_the_default() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    let mut breakers = Breakers::default();
    let done = client
        .generate(
            &mut host,
            &mut breakers,
            &json!("Who are you?"),
            &ctx(json!({"backend": "test"})),
            &Options::default(),
            None,
        )
        .unwrap();
    assert!(done.response.content.starts_with("I am a test LLM backend"));
    assert_eq!(done.response.model, "test-model-v1");
    assert_eq!(
        done.response.metadata.client_metadata.as_ref().unwrap()["client_version"],
        "1.0.0"
    );
    let fallback = client
        .generate(
            &mut host,
            &mut breakers,
            &json!("hello"),
            &Context::default(),
            &Options::default(),
            None,
        )
        .unwrap();
    assert_eq!(fallback.response.backend, "test");
    assert!(done.interaction.is_none());
}

#[test]
fn client_refuses_a_backend_it_has_no_implementation_for() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let e = client
        .select(&ctx(json!({"backend": "nonexistent"})))
        .unwrap_err();
    assert_eq!(e, Error::with("unknown_backend", "nonexistent"));
}

#[test]
fn client_lets_the_context_override_model_max_tokens_and_temperature() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    host.respond(
        200,
        json!({"choices": [{"message": {"content": "ok"}, "finish_reason": "stop"}],
        "usage": {"prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 15}}),
    );
    let c = ctx(
        json!({"backend": "openai", "model": "gpt-3.5-turbo", "max_tokens": 300, "temperature": 0.1}),
    );
    let done = client
        .generate(
            &mut host,
            &mut Breakers::default(),
            &json!("Hi"),
            &c,
            &Options::default(),
            None,
        )
        .unwrap();
    assert_eq!(done.response.model, "gpt-3.5-turbo");
    assert_eq!(done.response.metadata.estimated_cost_usd, Some(0.000025));
    let body = host.next_request().body.unwrap();
    assert_eq!(
        (
            body["model"].clone(),
            body["max_tokens"].clone(),
            body["temperature"].clone()
        ),
        (json!("gpt-3.5-turbo"), json!(300), json!(0.1))
    );
}

#[test]
fn client_leaves_what_the_context_omits_to_the_configuration_and_defaults() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    host.respond(200, json!({"choices": [{"message": {"content": "ok"}}]}));
    client
        .generate(
            &mut host,
            &mut Breakers::default(),
            &json!("Hi"),
            &ctx(json!({"backend": "openai"})),
            &Options::default(),
            None,
        )
        .unwrap();
    let body = host.next_request().body.unwrap();
    // the configured max_tokens, the backend's default temperature
    assert_eq!(
        (body["max_tokens"].clone(), body["temperature"].clone()),
        (json!(64), json!(0.7))
    );
}

#[test]
fn client_passes_on_what_the_backend_refuses_or_fails_with() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    let mut breakers = Breakers::default();
    let mut gen = |host: &mut Recorder, c: Value| {
        client
            .generate(
                host,
                &mut breakers,
                &json!("Hi"),
                &ctx(c),
                &Options::default(),
                None,
            )
            .unwrap_err()
    };
    assert_eq!(
        gen(&mut host, json!({"backend": "openai", "model": ""})).code,
        "invalid_model"
    );
    assert!(host.sent.is_empty());
    host.respond(
        429,
        json!({"error": {"type": "requests", "message": "slow down"}}),
    );
    assert_eq!(
        gen(&mut host, json!({"backend": "openai"})).code,
        "rate_limit_exceeded"
    );
    host.fail("operation timed out");
    assert_eq!(gen(&mut host, json!({"backend": "openai"})).code, "timeout");
}

#[test]
fn client_gives_a_backend_its_own_timeout_plus_five_seconds_before_the_breaker_cuts_it() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    let opts = Options {
        simulate_latency: true,
        latency_range: Some([5_400, 5_400]),
        ..Default::default()
    };
    let c = ctx(json!({"timeout_ms": 100}));
    let mut breakers = Breakers::default();
    let e = client
        .generate(&mut host, &mut breakers, &json!("hello"), &c, &opts, None)
        .unwrap_err();
    assert_eq!(e.code, "timeout");
    let fast = Options {
        simulate_latency: true,
        latency_range: Some([5_000, 5_000]),
        ..Default::default()
    };
    assert!(client
        .generate(&mut host, &mut breakers, &json!("hello"), &c, &fast, None)
        .is_ok());
}

#[test]
fn client_posts_each_interaction_to_the_log_indexed_by_agent_and_redacts_on_request() {
    let specs = builtin();
    let mut config = client_config();
    config.interaction_log.enabled = true;
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    let c = ctx(json!({"agent_id": "agent_007", "backend": "test"}));
    let done = client
        .generate(
            &mut host,
            &mut Breakers::default(),
            &json!("hello"),
            &c,
            &Options::default(),
            None,
        )
        .unwrap();
    let i = done.interaction.unwrap();
    assert_eq!(
        (
            i.blackboard_id.as_str(),
            i.namespace,
            i.kind,
            i.actor.as_str()
        ),
        ("llm_interactions", "llm", "llm_interaction", "agent_007")
    );
    assert_eq!(i.entry["request"]["prompt"], "hello");
    assert_eq!(i.entry["response"]["content"], "Hi there!");
    assert_eq!(i.indexes["agent_id"], "agent_007");
    assert_eq!(i.indexes["request_id"], done.request_id);
    config.interaction_log.log_requests = false;
    config.interaction_log.log_responses = false;
    let client = Client::new(&specs, &config);
    let done = client
        .generate(
            &mut host,
            &mut Breakers::default(),
            &json!("hello"),
            &c,
            &Options::default(),
            None,
        )
        .unwrap();
    let i = done.interaction.unwrap();
    assert_eq!(
        (
            i.entry["request"]["prompt"].clone(),
            i.entry["response"]["content"].clone()
        ),
        (json!("[redacted]"), json!("[redacted]"))
    );
    assert_eq!(i.actor, "agent_007");
}

#[test]
fn client_configured_model_names_a_backends_model_and_none_for_an_unknown_one() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    assert_eq!(
        client.configured_model(None).as_deref(),
        Some("test-model-v1")
    );
    assert_eq!(
        client.configured_model(Some("anthropic")).as_deref(),
        Some("claude-opus-5-5")
    );
    assert_eq!(client.configured_model(Some("gemini")), None);
}

#[test]
fn client_streams_the_whole_response_as_its_one_chunk_and_passes_on_an_error() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    let chunks = client
        .generate_stream(
            &mut host,
            &mut Breakers::default(),
            &json!("hello"),
            &Context::default(),
            &Options::default(),
        )
        .unwrap();
    assert_eq!(chunks.len(), 1);
    assert!(client
        .generate_stream(
            &mut host,
            &mut Breakers::default(),
            &json!("x"),
            &ctx(json!({"backend": "nope"})),
            &Options::default()
        )
        .is_err());
}

#[test]
fn client_estimate_health_models_and_breaker_state() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::new();
    let e = client
        .estimate_cost(
            &json!("abcd".repeat(1000)),
            &ctx(json!({"backend": "anthropic", "model": "claude-sonnet-5-5", "max_tokens": 500})),
        )
        .unwrap();
    assert_eq!(e.estimated_cost_usd, 0.007);
    assert_eq!(
        client
            .estimate_cost(&json!("x"), &ctx(json!({"backend": "nope"})))
            .unwrap_err()
            .code,
        "unknown_backend"
    );
    assert_eq!(client.health_check(&mut host, None).unwrap(), Health::Ok);
    assert_eq!(client.list_models(&mut host, None).unwrap().len(), 2);
    assert_eq!(
        client
            .list_models(&mut host, Some("nope"))
            .unwrap_err()
            .code,
        "unknown_backend"
    );
    assert_eq!(
        client.circuit_breaker_state(&mut Breakers::default(), None, 0),
        State::Closed
    );
}

#[test]
fn client_retries_by_policy_and_wraps_the_last_error() {
    let specs = builtin();
    let config = client_config();
    let client = Client::new(&specs, &config);
    let policies = Policies::builtin();
    let policy = policies.get(Some("llm")).unwrap();
    let mut host = Recorder::new();
    host.respond(503, json!({"error": {"message": "busy"}}));
    host.respond(200, json!({"choices": [{"message": {"content": "ok"}}]}));
    let done = client
        .generate(
            &mut host,
            &mut Breakers::default(),
            &json!("Hi"),
            &ctx(json!({"backend": "openai"})),
            &Options::default(),
            Some(policy),
        )
        .unwrap();
    assert_eq!((done.attempts, done.response.content.as_str()), (2, "ok"));
    assert!(host.slept > 0);
    let mut host = Recorder::new();
    for _ in 0..6 {
        host.respond(500, json!({"error": {"message": "down"}}));
    }
    let mut breakers = Breakers::default();
    let e = client
        .generate(
            &mut host,
            &mut breakers,
            &json!("Hi"),
            &ctx(json!({"backend": "openai"})),
            &Options::default(),
            Some(policy),
        )
        .unwrap_err();
    // one attempt and four retries, then the last error wrapped; five failures opened the
    // backend's breaker, so the next call is refused without a request
    assert_eq!(e.code, "max_retries_exceeded");
    assert_eq!(host.sent.len(), 5);
    assert_eq!(e.detail["code"], "service_unavailable");
    assert_eq!(
        client.circuit_breaker_state(&mut breakers, Some("openai"), host.now),
        State::Open
    );
    let e = client
        .generate(
            &mut host,
            &mut breakers,
            &json!("Hi"),
            &ctx(json!({"backend": "openai"})),
            &Options::default(),
            None,
        )
        .unwrap_err();
    assert_eq!(
        (e.code.as_str(), host.sent.len()),
        ("circuit_breaker_open", 5)
    );
}

// --- circuit_breaker_test.exs ----------------------------------------------------------------

fn cb() -> Breaker {
    Breaker::new(
        "svc",
        BreakerConfig {
            failure_threshold: 3,
            recovery_timeout_ms: 100,
            call_timeout_ms: 50,
        },
    )
}

#[test]
fn breaker_a_call_that_returns_is_a_success() {
    let mut b = cb();
    let r = b.call(0, || Ok::<_, Error>(42), failed_result, || 1);
    assert_eq!(r.unwrap(), 42);
    assert_eq!((b.state, b.success_count), (State::Closed, 1));
}

#[test]
fn breaker_errors_are_returned_and_are_failures_so_errors_open_it() {
    let mut b = cb();
    for t in 0..3 {
        let r = b.call(t, || Err::<(), _>(Error::new("down")), failed_result, || t);
        assert_eq!(r.unwrap_err().code, "down");
    }
    assert_eq!(b.state, State::Open);
    let r = b.call(10, || Ok::<_, Error>(1), failed_result, || 10);
    assert_eq!(r.unwrap_err().code, "circuit_breaker_open");
}

#[test]
fn breaker_a_success_between_errors_starts_the_count_again() {
    let mut b = cb();
    let fail = |b: &mut Breaker| {
        b.call(0, || Err::<(), _>(Error::new("x")), failed_result, || 0)
            .ok()
    };
    fail(&mut b);
    fail(&mut b);
    b.call(0, || Ok::<_, Error>(()), failed_result, || 0)
        .unwrap();
    fail(&mut b);
    fail(&mut b);
    assert_eq!(b.state, State::Closed);
}

#[test]
fn breaker_the_calls_classifier_decides_what_fails() {
    let mut b = cb();
    let server_only =
        |r: &Result<(), Error>| matches!(r, Err(e) if e.status.is_some_and(|s| s >= 500));
    for _ in 0..5 {
        let _ = b.call(
            0,
            || Err::<(), _>(Error::new("http").status(404)),
            server_only,
            || 0,
        );
    }
    assert_eq!(b.state, State::Closed);
    for _ in 0..3 {
        let _ = b.call(
            0,
            || Err::<(), _>(Error::new("http").status(503)),
            server_only,
            || 0,
        );
    }
    assert_eq!(b.state, State::Open);
}

#[test]
fn breaker_a_function_that_panics_fails_the_call_not_the_caller() {
    let mut b = cb();
    let prev = std::panic::take_hook();
    std::panic::set_hook(Box::new(|_| {}));
    let r = b.call(
        0,
        || sig_llm::task::bounded(1000, || -> Result<(), Error> { panic!("boom") }),
        failed_result,
        || 0,
    );
    std::panic::set_hook(prev);
    assert_eq!(r.unwrap_err().code, "exception");
    assert_eq!(b.failure_count, 1);
}

#[test]
fn breaker_timeouts_open_it_at_its_threshold() {
    let mut b = cb();
    for _ in 0..3 {
        let r = b.call(
            0,
            || {
                sig_llm::task::bounded(10, || {
                    std::thread::sleep(std::time::Duration::from_millis(200));
                    Ok::<_, Error>(())
                })
            },
            failed_result,
            || 0,
        );
        assert_eq!(r.unwrap_err().code, "timeout");
    }
    assert_eq!(b.state, State::Open);
}

#[test]
fn breaker_after_the_recovery_timeout_half_opens_and_a_success_closes_it() {
    let mut b = cb();
    for _ in 0..3 {
        b.record(sig_llm::breaker::Outcome::Failure, 1000);
    }
    assert_eq!(b.state(1050), State::Open);
    assert_eq!(b.state(1100), State::HalfOpen);
    assert_eq!(b.admit(1100), Admission::Test);
    b.record(sig_llm::breaker::Outcome::Success, 1101);
    assert_eq!((b.state, b.failure_count), (State::Closed, 0));
}

#[test]
fn breaker_a_failed_or_error_answer_while_half_open_opens_it_again() {
    let mut b = cb();
    for _ in 0..3 {
        b.record(sig_llm::breaker::Outcome::Failure, 1000);
    }
    let r = b.call(
        1200,
        || Err::<(), _>(Error::new("still down")),
        failed_result,
        || 1200,
    );
    assert_eq!(r.unwrap_err().code, "still down");
    assert_eq!(b.state, State::Open);
    assert_eq!(b.admit(1250), Admission::Reject);
}

#[test]
fn breakers_start_on_demand_and_reset() {
    let mut bs = Breakers::default();
    assert_eq!(bs.state("never_used", 0), State::Closed);
    bs.reset("not_there");
    for _ in 0..5 {
        bs.get("llm_circuit_breaker_openai")
            .record(sig_llm::breaker::Outcome::Failure, 0);
    }
    assert_eq!(bs.state("llm_circuit_breaker_openai", 1), State::Open);
    bs.reset("llm_circuit_breaker_openai");
    assert_eq!(bs.state("llm_circuit_breaker_openai", 1), State::Closed);
}

// --- classify_llm_error (chat_controller) and RetryLogic ------------------------------------

#[test]
fn classify_maps_reasons_to_codes_fallbacks_and_statuses() {
    for (code, want, fallback, status) in [
        ("timeout", "timeout", true, 504),
        ("missing_api_key", "unavailable", true, 503),
        ("circuit_breaker_open", "unavailable", true, 503),
        ("service_unavailable", "unavailable", true, 503),
        ("connection_refused", "unavailable", true, 503),
        ("invalid_api_key_format", "unavailable", true, 503),
        ("unknown_backend", "unavailable", true, 503),
        ("network_error", "unavailable", true, 503),
        ("quota_exceeded", "quota_exceeded", false, 429),
        ("insufficient_quota", "quota_exceeded", false, 429),
        ("invalid_request", "invalid_request", false, 400),
        ("rate_limit_exceeded", "server_error", true, 500),
    ] {
        let c = Error::new(code).classify();
        assert_eq!(
            (c.code, c.fallback, c.http_status),
            (want, fallback, status),
            "{code}"
        );
    }
}

#[test]
fn retry_policies_match_codes_and_5xx_and_back_off_exponentially() {
    let policies = Policies::builtin();
    let d = policies.get(Some("default")).unwrap();
    assert!(d.retryable(&Error::new("timeout")));
    assert!(d.retryable(&Error::new("api_error").status(503)));
    assert!(!d.retryable(&Error::new("api_error").status(404)));
    assert!(!d.retryable(&Error::new("invalid_request")));
    // no jitter at the centre: 1000, 2000, 4000, ... capped at 30000
    assert_eq!(
        [1, 2, 3, 10].map(|a| d.delay(a, 0.5)),
        [1000, 2000, 4000, 30_000]
    );
    assert_eq!(d.delay(1, 0.0), 875);
    assert_eq!(d.delay(1, 1.0), 1125);
    assert_eq!(
        d.decide(1, &Error::new("timeout"), 0.5),
        Decision::Retry { delay_ms: 1000 }
    );
    assert_eq!(
        d.decide(1, &Error::new("invalid_request"), 0.5),
        Decision::GiveUp(Error::new("invalid_request"))
    );
    match d.decide(4, &Error::new("timeout"), 0.5) {
        Decision::GiveUp(e) => assert_eq!(e.code, "max_retries_exceeded"),
        other => panic!("{other:?}"),
    }
    assert!(policies.get(Some("nope")).is_err());
}

// --- http_test.exs ----------------------------------------------------------------------------

#[test]
fn http_joins_the_base_url_keeps_a_non_json_body_and_names_transport_failures() {
    assert_eq!(
        sig_llm::http::join("http://localhost:11434/", "/api/tags"),
        "http://localhost:11434/api/tags"
    );
    assert_eq!(sig_llm::http::decode_body("<html>"), json!("<html>"));
    assert_eq!(
        sig_llm::http::transport_error("connection reset").code,
        "network_error"
    );
}
