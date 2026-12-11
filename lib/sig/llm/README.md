# Sig.LLM - Large Language Model Integration

One interface to several LLM providers: `Sig.LLM.Client` for application code, over
`Sig.LLM.Backend` and the backends in `impl/`, with retries, circuit breakers, real token
usage and cost, health checks and model listing.

## Layout

```
lib/sig/llm/
├── protocol.ex              # Sig.LLM.Protocol: the behaviour every backend implements
├── client.ex                # Sig.LLM.Client: configured backends, circuit breaker, blackboard log
├── backend.ex               # Sig.LLM.Backend: config factory, validation, retries + breaker
├── http.ex                  # Sig.LLM.HTTP: the one Req path of the HTTP backends
├── backend/
│   └── retry_logic.ex       # exponential backoff with jitter, retryable-error classes
└── impl/
    ├── openai_backend.ex    # OpenAI Chat Completions (/v1/chat/completions, /v1/models)
    ├── anthropic_backend.ex # Anthropic Messages API (/v1/messages, /v1/models)
    ├── ollama_backend.ex    # local Ollama (/api/generate, /api/chat, /api/tags, /api/show, /api/pull)
    ├── lm_studio_backend.ex # local LM Studio, OpenAI-compatible (/v1/chat/completions)
    └── test_backend.ex      # deterministic backend for tests and development
```

Circuit breakers are `Sig.CircuitBreaker`, started by the application; `Sig.LLM.Backend`
and `Sig.LLM.Client` share one breaker per backend type, named
`:llm_circuit_breaker_<type>`. A request counts as a failure when it raises, times out
or returns `{:error, _}` (`Sig.CircuitBreaker.failed_result?/1`), so a provider that
answers with errors opens the breaker too.

`Sig.LLM.Client.configured_model/1` names the model a backend is configured with (the
default backend's without an argument); code that needs a default model reads it there
instead of naming a model id.

## Backends

| Type | Module | Notes |
|---|---|---|
| `:openai` | `Sig.LLM.Impl.OpenAIBackend` | API key `sk-...`; cost from usage at the model's price |
| `:anthropic` | `Sig.LLM.Impl.AnthropicBackend` | API key `sk-ant-...`; `anthropic-version: 2023-06-01`; no sampling parameters sent |
| `:ollama` | `Sig.LLM.Impl.OllamaBackend` | `OLLAMA_BASE_URL` (default `http://localhost:11434`), model `llama3.1:8b`; pulls a missing model unless `auto_pull_models: false` |
| `:lm_studio` | `Sig.LLM.Impl.LMStudioBackend` | `LM_STUDIO_BASE_URL` (default `http://localhost:1234`), model `qwen/qwen3-8b`, 120 s timeout |
| `:test` | `Sig.LLM.Impl.TestBackend` | configured answers, no network |

The Anthropic backend prices `claude-opus-5-5` ($4 / $20 per million input / output
tokens), `claude-sonnet-5-5` ($2 / $10) and `claude-haiku-5-5` ($0.10 / $0.50, $0.50 /
$2.50 above 100K prompt tokens). Other model ids are accepted with a warning and get no
cost (`estimated_cost_usd: nil`). The configured default (`config/config.exs`) is
`claude-sonnet-5-5`. These models reject non-default `temperature`, `top_p` and `top_k`,
so the backend never sends them.

Local backends (Ollama, LM Studio) read each answer whole (`stream: false`);
`Client.generate_stream/2` returns that answer as one chunk.

## Usage

```elixir
# Through the client, with the backends from `config :sig, Sig.LLM.Client`
{:ok, response} = Sig.LLM.Client.generate("Summarise this filing", %{backend: :anthropic})
response.content
response.metadata.tokens_used
response.metadata.estimated_cost_usd

# Context overrides the configured model and limits for one request
Sig.LLM.Client.generate("Hi", %{backend: :openai, model: "gpt-4o-mini", max_tokens: 200})

Sig.LLM.Client.health_check(:ollama)        # :ok | {:degraded, issues} | {:error, reason}
Sig.LLM.Client.list_models(:lm_studio)      # {:ok, [%{name: ..., max_tokens: ...}]}
Sig.LLM.Client.estimate_cost("Hi", %{backend: :anthropic})
Sig.LLM.Client.circuit_breaker_state(:openai)

# Directly through a backend config
{:ok, config} = Sig.LLM.Backend.create_config(:test, %{model: "test-model"})
{:ok, response} = Sig.LLM.Backend.generate_response(config, "Hello", %{})
```

`Sig.LLM.Client` logs each interaction to the blackboard with `Blackboard.post_message`
(kind `llm_interaction`) when `blackboard_integration.enabled` is set.

## Errors

Backends map provider errors to the same terms: `:authentication_failed`,
`:rate_limit_exceeded`, `:invalid_request`, `:model_not_found`, `:service_unavailable`,
`:connection_refused`, `{:network_error, reason}`, `{:invalid_response, message}` and
`{:api_error, status, body}`. `Sig.LLM.Backend` retries the retryable ones
(`RetryLogic.llm_retry_config/0`, with `max_retries` and `retry_delay` from the config)
inside the backend's circuit breaker; an open breaker answers
`{:error, :circuit_breaker_open}`.

## Telemetry

- `[:sig, :llm, :client, event]` - `:request_start`, `:request_stop`, `:error`,
  `:blackboard_logged`
- `[:sig, :llm, :backend, event]` - `:request_start`, `:request_stop`, `:request_error`,
  `:config_created`, `:config_validated`, `:health_check`
- `[:sig, :llm, :retry, event]` - `:attempt`, `:success`, `:failure`, `:delay`, `:exhausted`
- `[:sig, :llm, <provider>, event]` - `:request_start`, `:request_stop`, `:api_error`,
  `:error` (Ollama also `:model_pull_start`, `:model_pull_complete`)
- `[:sig, :llm, :impl, :test_backend, event]` - `:request_start`, `:request_success`,
  `:request_error`

## Testing

No test calls a real provider, and no test depends on the shell: `config/test.exs` gives
every backend fixed fake keys of the right format and the local servers' default URLs,
never a value from the environment (`test/sig/llm/test_config_test.exs` checks it). It
routes `Sig.LLM.HTTP` through the `Sig.ReqStub` plug, and `Sig.LLMStub` (`test/support/llm_stub.ex`) answers each request
and sends it back to the test for inspection:

```elixir
Sig.LLMStub.stub(fn %{method: "POST", path: "/v1/messages", body: body} ->
  {200, %{"content" => [%{"type" => "text", "text" => "Hi"}], "stop_reason" => "end_turn",
          "usage" => %{"input_tokens" => 3, "output_tokens" => 1}}}
end)

{:ok, response} = Sig.LLM.Backend.generate_response(config, "Hello", %{})
%{body: %{"model" => "claude-sonnet-5-5"}} = Sig.LLMStub.next_request()

Sig.LLMStub.respond(429, %{"error" => %{"type" => "rate_limit_error"}})
Sig.LLMStub.transport_error(:econnrefused)
```

A test without a stub meets an unreachable service (`:econnrefused`).

The test backend answers from `responses` (prompt to answer, or to `{:error, reason}`),
else `default_response`. It can simulate latency (`simulate_latency`, `latency_range`),
random failures (`error_rate`) and a health status (`health_status`), and it cuts an
answer to `max_tokens` (finish reason `:length`).

Tests: `test/sig/llm/` (backends, client, stress) and
`test/sig_web/live/llm_management_live_test.exs` (the `/llm` page).

## See Also

- `Sig.CircuitBreaker` - the circuit breakers
- `SigWeb.LLMManagementLive` - `/llm`: health, circuit breakers, models and a test prompt
  per backend
- [ADR-0008](../../../docs/adrs/adr-0008-garden-read-only-legacy-integration.md) - garden
  integration policy (the backend layer was adapted from the garden's Prismatic LLM code)
