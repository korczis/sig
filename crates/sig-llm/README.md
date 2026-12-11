# sig-llm

SIG's LLM access, ported from the Elixir `Sig.LLM.*` modules, `Sig.CircuitBreaker` and
`Sig.CallerBoundTask`. Pure: no network, no clock, no randomness, no key. A host supplies
those through the `client::Host` trait (`sig llm` in sig-cli; a fake in the tests), so the
same requests give the same answers natively, in wasm32 (sig-core's `llm.*` operations) and in
the parity tests.

## What it holds

| Module | Ported from | What it does |
| --- | --- | --- |
| `model` | `Sig.LLM.Protocol` | the provider-neutral context, overrides, resolved config (validated with the Elixir reason codes), response and metadata, health, model info |
| `spec` | `Impl.AnthropicBackend`, `OpenAIBackend`, `OllamaBackend`, `LMStudioBackend` | a backend as data (`share/llm/backends/<name>.yaml`): endpoint, auth, defaults, limits, prices, request template, response paths, error rules, model listing, health mapping; key validation |
| `request` | the backends' request building | messages from a prompt or a conversation (system apart or inline, roles, images, stop sequences, tools), the body filled from the template, the headers with the key as a secret reference |
| `response` | the backends' response parsing | text, usage, finish reason, cost and provider metadata; provider errors named by the backend's rules |
| `cost` | the backends' `estimate_cost` and pricing | usage cost (per-million or per-thousand prices, long-prompt rates, local compute rules), the estimate before a request |
| `testing` | `Impl.TestBackend` | the in-core backend: configured answers, the default answer, `max_tokens` truncation on a character boundary, simulated latency and errors, health and models |
| `breaker` | `Sig.CircuitBreaker`, `Sig.CircuitBreakerSupervisor` | the closed/open/half-open state machine (threshold 5, recovery 60 s, call timeout 30 s by default), the registry of breakers started on demand (`llm_circuit_breaker_<backend>`), serialisable so a host persists it |
| `retry` | `Sig.LLM.Backend.RetryLogic` (unreachable in Elixir; kept as data) | the policies in `share/llm/retry.yaml`: retryable codes, exponential backoff with jitter, `max_retries_exceeded` |
| `error` | `classify_llm_error` (chat controller) | an error's code, status and detail; its class (`timeout`, `unavailable`, `quota_exceeded`, `invalid_request`, `server_error`), whether it falls back, its HTTP status |
| `client` | `Sig.LLM.Client` | backend selection, overrides, key validation, the breaker around each attempt, the call timeout (backend timeout + 5 s), retries, the interaction record for the Blackboard (namespace `llm`, redacted on request), health, models, cost |
| `http` | `Sig.LLM.HTTP` | the request a host sends (headers with secret references), transport errors named (`connection_refused`, `timeout`, `network_error`) |
| `task` | `Sig.CallerBoundTask` | a call bounded by a deadline, a panic turned into `exception` (native only) |
| `ops` | (JSON surface) | `llm.contract`, `llm.backends`, `llm.request`, `llm.parse`, `llm.complete` (test backend), `llm.classify`, `llm.breaker`, `llm.retry`, `llm.cost` |

## Keys

A key never enters this crate's values. A request's auth header is
`HeaderValue::Secret { env, scheme }`: the NAME of the environment variable
(`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`) and its scheme (`Bearer `). The host reads the variable
when it sends the request and sets it on that request only. `Spec::validate_key` sees the key
transiently to refuse a missing or malformed one before anything is sent.

## Deliberate divergences from the Elixir backends

- Anthropic is called with `anthropic-version: 2026-10-21` (was `2023-06-01`), on which
  `temperature`, `top_p` and `top_k` are refused, so they are never sent. Default model
  `claude-opus-5-5`, default `max_tokens` 16000 (was 1000), limit 128000; priced models are
  `claude-opus-5-5`, `claude-sonnet-5-5` and `claude-haiku-5-5` (long-prompt rate above 100K).
- A backend is a YAML file: the four HTTP backends share one implementation.
- Retry, dead code in Elixir, is wired into the client and chosen by the caller.

## Tests

`tests/parity.rs` ports the Elixir suites (Anthropic, OpenAI and its error handling, Ollama,
LM Studio, test backend, client integration, HTTP, circuit breaker, caller-bound task) over a
recording host: recorded replies, captured requests, a fixed clock and fake keys of the right
shape. No test touches a network. The wasm32 build answers the same `llm.*` cases in Node
(`scripts/wasm-check.mjs`).
