# SIG (private agent)

SIG is a private, identity-aware agent runtime. It owns identity, scoped sources and
authorization, and consumes two existing platforms instead of reimplementing them:

- **Majordomus** governs the work: every run is a task with a write scope, a verification
  command and a finish contract (`majordomus start`, `finish --verify-command`).
- **AlgoGlyph** computes: SIG asks its MCP server's `algoglyph_topological-sort` to order an
  intent's steps and verifies the answer independently before running them.

Same shape as both: a portable Rust core shipped natively and as wasm32, a host CLI, and
behaviour as data plus Rhai under `share/`. Private by default: nothing private lives in this
repository.

## Layout

| Path | What it is |
| --- | --- |
| `crates/sig-core` | Pure core (no I/O): source-scoped policy, draft composition, redaction, plan verification. One entry point, `eval(json)`, also exported as a wasm32 C ABI (`sig_alloc`, `sig_eval`, `sig_free`, `sig_contract`). |
| `crates/sig-blackboard` | The Blackboard, ported from Elixir (ADR-0010): envelopes, an in-memory store, a bus, policies, a hash-chained WAL with replay, projections; pure, native and wasm32. sig-core's `eval` routes `bb.*` to it. See its README. |
| `crates/sig-site` | The static GitHub Pages site, ported from `mix site.build` (deleted): derived facts read from files, ADR pages, the port ledger page, a live blackboard on the wasm core, Flowbite Pro templates, the link checker. `sig site build` runs it. See its README. |
| `crates/sig-cli` | The `sig` host: private config, sources, Majordomus CLI, AlgoGlyph MCP client (stdio), Rhai engine, evidence, OSINT host (coordinated HTTP with retries, rate limit and cache), the repository's Markdown checks (`sig docs`), the stdio MCP server (`sig mcp`) and the static JSON API generator (`sig api`), the LLM host (`sig llm`), the chat (`sig chat`). |
| `crates/sig-osint` | The OSINT core (no I/O, native and wasm32): providers as data, query normalisation (IČO check digit), request plans, response parsing, search strategies and merging, the unified report, registry health and statistics, retry, rate-limit and cache state machines, the provider contract check. Reached from `eval` as the `osint.*` operations. |
| `share/osint/providers/<id>.yaml` | An OSINT provider as data: metadata, and for a live one its routes, requests and response mapping. Stubs are generated (`sig osint generate`). |
| `crates/sig-llm` | LLM access, ported from Elixir (`Sig.LLM.*`, `Sig.CircuitBreaker`): a provider-neutral model, backends as data, request building, response parsing, cost, retry policies, circuit breakers and an in-core test backend; pure, native and wasm32. sig-core's `eval` routes `llm.*` to it. See its README. |
| `crates/sig-agents` | The agents, ported from Elixir (`Sig.Agents.*`, `Sig.Traits.Engine`, `Sig.Chat`): traits as the composition unit, the registry, the coordination engine (a task naming agents gets exactly those), the task lifecycle on the Blackboard, the chat; pure, native and wasm32. sig-core's `eval` routes `agents.*` to it. See its README. |
| `share/intents/<kind>.yaml` | An intent as data: requested domains, output, Majordomus task and scope, steps with dependencies. |
| `share/intents/<kind>.rhai` | The intent's steps as Rhai functions (`majordomus.start` runs `majordomus_start`). |
| `share/config.example.yaml` | The private configuration's shape, with placeholder values. |
| `share/port/map.yaml` | The port of the Elixir application to Rust as rules (module globs to a crate, `sig` subcommand, Pages page or drop, with a wave and a reason); `sig port status` derives the ledger from it (`share/port/README.md`, ADR 0004). |
| `share/blackboard/policy.yaml`, `projections.yaml`, `projections.rhai` | The Blackboard's policy (who may do what on which namespace) and its projections, declared as data and scripted in Rhai. |
| `share/llm/backends/<name>.yaml`, `share/llm/retry.yaml` | The LLM backends as data (endpoint, auth header and the NAME of the key's environment variable, request template, response paths, error rules, models and prices) and the retry policies. |
| `share/agents/traits.yaml`, `coordination.yaml`, `agents.yaml`, `chat.yaml`, `prompt_library.yaml`, `society.yaml` | The trait catalogue, the coordination engine's vocabulary, agent templates composed of traits, the chat's channels and prompts, the agent prompt library, and agent societies. |
| `share/prompts/categories.yaml` | The prompt categories `sig prompts` describes. |
| `share/dev/federation.yaml` | The SIG Dev Federation as data: file families and how each is read, secret names, providers (detect, probe, resolve), integrations, tenants, capability dependencies. |
| `share/dev/environment.yaml` | The SIG repository's development environment as data (variables, URL schemes, commands, files, directories), judged by `sig dev doctor --env`. |
| `$SIG_HOME` (default `~/.local/share/sig`) | Private: `config.yaml`, `templates/`, `ledger/` (a git repository with a Majordomus layer, one task per run), `evidence/<run>.jsonl`, `notes/`, `blackboard/<board>.wal.jsonl` (the Blackboard's WAL; optional private `policy.yaml`, `projections.yaml`), `llm/breakers.json` (the circuit breakers), `agents/engine.json` (the agent pool and coordinations; optional private `agents/agents.yaml` templates), `chat/chat.json` (the chat's channels, messages and presence), optional `llm/config.yaml` and `llm/backends/*.yaml` (overrides). |

A new intent is a YAML file plus a Rhai file. It needs no Rust change.

## How a run works

1. The owner's grant for the intent kind (`grants:` in the private config) is checked. With no
   grant, nothing runs.
2. The readable domains are what the intent requests and the owner grants, nothing more.
3. AlgoGlyph's install manifest digests are checked, then `algoglyph_topological-sort` orders
   the steps over MCP. SIG accepts the order only if it is a permutation with every dependency
   edge forward.
4. The steps run in that order as Rhai functions. Host functions hold the facts and the draft
   and enforce the policy, so a script orders work but cannot bypass a read or flow decision:
   - a source outside the readable domains is never retrieved (recorded as `denied`);
   - a draft whose facts come from a domain that may not flow to the output's domain is refused
     (a client domain flows only to itself);
   - fact values are sanitised (no `<!channel>`, `<@U…>` or broadcast mentions, no line breaks);
   - the draft is written to `ledger/outbox/<run>/` with `approved: false`.
5. Majordomus finishes the task with `shasum -a 256 -c` over the draft as its verification. A
   task that was started is always finished, with the outcome that happened (`failed`
   included).
6. Every invocation and decision is a redacted line in `evidence/<run>.jsonl`. Command
   outputs are digested, not kept.

SIG never sends. Saving the draft into Slack is an operator step, recorded with `sig record`.

## Dev Federation (`sig dev`)

One read-only view of every repository under a development root (default `~/dev`), its
toolchains, tasks, environment files, credential-provider references and MCP servers, as a
versioned capability registry; and activation of one repository's environment for one child
process, without credentials crossing between repositories.

```sh
sig dev scan [--root DIR]          # inventory -> $SIG_HOME/dev/registry.{json,md}
sig dev list                       # repositories
sig dev inspect <repo>             # files, toolchains, envrc statements, providers, findings, plan
sig dev doctor                     # commands, findings, missing dependencies (exit 10 on high)
sig dev doctor --env [--strict] [--root DIR] [--spec FILE]   # one repository's environment
sig dev diff <repo-a> <repo-b>     # declarations that differ (names, never values)
sig dev capabilities [--status S]  # discovered|available|configured|verified|unavailable|conflict|requires-approval
sig dev activate <repo> [-- cmd]   # the layered plan, or run cmd inside it
sig dev verify [<repo>]            # capability checks in AlgoGlyph's topological order
sig dev rollback                   # restore the previous registry
```

What it never does: source or execute an `.envrc` (it is read as text: `export`, `PATH_add`,
`layout`, `use`, `source_env`, `dotenv`, `watch_file`, `load_prefix` and conditionals are
classified, dynamic shell stays opaque), run a repository script, open a secret file (secret
files are found by name, Majordomus's `scope.yaml` list first), follow a symbolic link, write
under the root, approve a direnv file, or print a value: an export keeps its name and the kind
of its right-hand side (literal, reference, command, empty), a remote URL loses its userinfo.

- **Git, not guesses:** ignore rules are judged by `git check-ignore --no-index` (global,
  nested, negated rules included), tracked secret files by `git ls-files`.
- **Registry:** deterministic JSON (sorted, no clock in the body) with the SHA-256 of its
  canonical body; the Markdown report is generated from it. Each scan keeps the previous
  registry; an edited registry is refused. A scan runs as a Majordomus task in the SIG ledger
  when one exists, finished with `shasum -a 256 -c` over the registry body.
- **States:** VERIFIED comes only from `sig dev verify`, never from configuration.
- **Activation layers**, for one child process: global safe defaults (a whitelist of the
  caller's variables; every other one, credentials included, is dropped), toolchain shims,
  `direnv exec` only if the owner allowed the `.envrc`, tenant (`SIG_TENANT`, `SIG_REPO`), and
  execution grants. A grant (private overlay only) names one repository, tenant, variable and
  provider reference, optionally an expiry; it is resolved at execution into that child and
  nowhere else. A grant for another repository or tenant, an expired one, or one whose provider
  cannot resolve is refused, and nothing runs when a grant fails.
- **AlgoGlyph** orders verification over the capability dependency graph; the order is
  re-checked by `sig_core::plan::verify`, and a cycle is reported, not broken.
- **wasm32:** the `.envrc` reader is also the core's `dev.envrc` operation.

The private overlay `$SIG_HOME/dev/federation.yaml` adds tenants and grants; lists are
prepended, so its tenant rules win.

`sig dev doctor --env` (the port of `mix env.check`) judges one repository, by default this
one (`$SIG_ROOT`), against the contract in `share/dev/environment.yaml`: required and optional
variables, a URL variable's scheme (`DATABASE_URL` is `ecto://`), commands on PATH (present and
executable), files and directories. Each check is ok, warning or error; an error exits 10, and
with `--strict` so does a warning. Variables come from the caller's environment (nothing is
sourced), a value is read at most to judge its scheme and never printed, and files are checked
for existence without being opened. `crates/sig-cli/tests/dev_env.rs` proves the verdicts and
messages of the Elixir task on a fixture whose `.envrc` is never run.

## Port ledger (`sig port`)

The Elixir/Phoenix application under `lib/` moves to these crates in waves (ADR 0004). Its
progress is derived, never typed: `sig port status` scans `lib/**/*.ex` (modules, owned lines,
the names their code mentions), judges reachability from the roots `share/port/map.yaml`
declares, reads port markers (`//! port: <module glob>`) in `crates/<crate>/src`, and sums per
area, wave and in total.

```sh
sig port status            # table in wave order, with the totals
sig port status --json     # the ledger (sig.port.ledger/v1) for the Pages site
sig port status --check    # exit 10 on an unmapped module or a port claim without Rust evidence
```

`crates/sig-cli/tests/port.rs` proves it on a fixture application and runs the check on this
repository, so `cargo test` fails when a new Elixir module matches no area.

## Markdown checks (`sig docs`)

The repository's Markdown gates, ported from `mix docs.validate` and `mix docs.sync` (port wave
4); they judge Markdown, so they outlive the Elixir code.

```sh
sig docs check [--strict] [--staged-only] [--root DIR]     # both, the CI and pre-commit gate
sig docs links [--strict] [--staged-only] [--format text|json|junit] [--output FILE] [--verbose]
sig docs contents [--check | --fix | --dry-run] [--staged-only] [README.md ...]
```

- **links:** every relative link (inline, image, reference definition; not in fenced or inline
  code) names a file or directory inside the root, each segment in exactly the case of the
  directory listing (macOS would otherwise accept what Linux, CI and Pages break). A target
  git ignores is a warning, an error with `--strict`. Files read: every Markdown file git
  knows, or with `--staged-only` the staged ones; `garden/` and symbolic links are skipped.
- **contents:** a README section between `<!-- contents:begin -->` and
  `<!-- contents:end -->` lists exactly its directory's entries (not dot entries, the README
  or what git ignores); `--fix` rewrites it and keeps each item's text and order.

The root is the current directory unless `--root` names another. Exit codes: 0 clean, 10 a
check failed, 2 usage or I/O error. `crates/sig-cli/tests/docs.rs` carries the cases of the
Elixir suites it replaces and runs `sig docs check --strict` on this repository.

## Blackboard (`sig bb`)

SIG's multi-agent Blackboard (ADR-0010), ported from the Elixir application into
`crates/sig-blackboard` and reachable three ways: the Rust API, the core's `bb.*` operations
(natively and in wasm32, a live board in a browser tab), and the host:

```sh
sig bb put '<doc-json>' | -          # create or replace (policy, WAL, store, bus)
sig bb get <id>
sig bb update <id> '<patch-json>' [--rev N]   # CAS on the revision
sig bb delete <id>
sig bb list [--filters '<json>'] [--since N] [--limit N]
sig bb search <query> [--filters '<json>']
sig bb project <id>                  # declared and Rhai projections, search and graph shapes
sig bb tail [-n N] [--follow]        # WAL records, one JSON line each
sig bb replay | verify | repair | stats
# common: --board NAME (default `default`), --as SUBJECT (default `owner`)
```

Every invocation replays `$SIG_HOME/blackboard/<board>.wal.jsonl` (a SHA-256 hash chain,
one canonical JSON record per line), runs one operation and appends what it committed,
fsynced under a lock file. A tampered or torn WAL refuses writes until `sig bb repair` keeps
its good prefix and sets the rest aside. A refusal (policy, CAS conflict, not found) exits 10.

## OSINT (`sig osint`)

The OSINT layer that the Elixir application held (`lib/sig/osint/`), as data plus a pure core.
The core (`crates/sig-osint`) decides: which providers a search asks, the strategy's phases,
each request, each response's entities, the merged answer, the unified report, the health and
statistics of the registry. The host makes the HTTP exchanges in parallel with per-provider
and global timeouts, retries with backoff, a per-domain token bucket and a GET cache, as the
Elixir `Coordinator`, `HTTPClient`, `ProviderRegistry` and `UnifiedSearch` did.

```sh
sig osint providers [--live] [--country CC] [--feature F] [--region R] [--category C]
sig osint normalize <query>
sig osint search <query> [--provider ID]... [--max N] [--timeout MS] [--type T]
  [--strategy all|any|primary_first|prioritized] [--provider-timeout ID=MS]... [--no-dedup]
  [--events]
sig osint bulk <query>... [--batch-size N] [--max-concurrency N] [search flags]
sig osint report <input|json> [--relationships] [--financial] [--documents]
  [--quick | --investigate] [--max N] [--timeout MS] [--events]
sig osint entity|relationships|documents <id> --provider ID [--max N]
sig osint health [--provider ID]... [--events]
sig osint stats
sig osint generate [--check] [--from DIR] | generate --new '<json>'
sig osint validate [--strict] [--provider ID]
```

Without `--provider`, a search asks every live provider; a stub answers only when named.
`--events` adds the registry's activities (what the application broadcast on PubSub).
`validate` fails (exit 10) on a contract error, and with `--strict` on a stale generated stub.
In wasm32 the same core is `eval`'s `osint.providers`, `osint.normalize`, `osint.plan`,
`osint.parse`, `osint.merge`, `osint.select`, `osint.input` and `osint.validate`
(contract 2). See `crates/sig-osint/README.md` and `share/osint/README.md`.

## MCP server (`sig mcp`)

SIG's tools over the Model Context Protocol: JSON-RPC 2.0 on stdio, one message per line,
protocol `2025-06-18` (also `2025-03-26`, `2024-11-05`), the pattern of Majordomus's and
AlgoGlyph's servers. It replaces the write and stream API of the Phoenix application (port
area `api-live`, wave 3): Pages cannot take writes or hold a stream.

```sh
sig mcp [--as SUBJECT] [--board NAME]      # serve on stdin/stdout
claude mcp add sig -- sig mcp              # register it with Claude Code (sig on PATH)
```

Or in a project's `.mcp.json`:

```json
{ "mcpServers": { "sig": { "command": "sig", "args": ["mcp"] } } }
```

| Tool | Input (required in bold) | Answer |
| --- | --- | --- |
| `osint_providers` | `live`, `country`, `feature`, `region`, `category` | `{count, providers}`: summaries, env variable names only |
| `osint_normalize` | **`query`** | the query's class (`ico` with the check digit judged, `dic`, `name`, ...) |
| `osint_search` | **`query`**, `providers`, `max`, `timeout_ms`, `strategy` (all, any, primary_first, prioritized), `type`, `dedup` | the coordinated search: `results`, `metadata`, per-provider `providers` |
| `osint_entity` | **`id`**, **`provider`**, `max` | one entity; `not_found` is a refusal |
| `osint_relationships`, `osint_documents` | **`id`**, **`provider`**, `max` | `{provider, id, count, relationships \| documents}` |
| `osint_report` | **`input`** (a query or `{ico, name, ...}`), `mode` (quick, investigate), `relationships`, `financial`, `documents`, `max`, `timeout_ms` | the unified intelligence report |
| `osint_health` | `providers` | `{summary, providers}`: stubs at once, live providers by a probe |
| `osint_stats` | none | the registry's statistics, no request |
| `osint_validate` | `provider`, `strict` | the provider contract report, `outcome` completed or failed |
| `bb_put` | **`doc`** (needs `value`), `board` | `{doc, wal_seq}`: the stored document (port of `POST /api/blackboard/emit`) |
| `bb_get` | **`id`**, `board` | `{doc}`; `not_found` is a refusal |
| `bb_list` | `ns`, `topic`, `kind`, `filters`, `since`, `limit` (max 500), `board` | `{items, pagination}` (port of `messages` and `entries`; poll from `next_seq` instead of the SSE `subscribe`) |
| `bb_search` | **`query`**, `filters`, `limit`, `board` | `{items}`, most matches first |
| `bb_verify` | `board` | the WAL's integrity, `outcome` ok or failed |
| `bb_stats` | `board` | documents, bytes and average size, engine, per `ns:topic` count and last sequence, WAL (port of `health` and `stats`) |
| `port_status` | `area`, `full` | the port ledger: totals, waves, areas, check (an area's modules, or everything) |
| `dev_envrc` | **`text`** | the `.envrc` read as data: names and value kinds, never values |
| `plan_verify` | **`steps`**, **`order`** | `{ok, edges}` or `{ok: false, error}` |
| `llm_backends` | none | `{backends, default_backend}`: each backend and whether its key is set, never the value |
| `llm_complete` | **`prompt`** (text or a conversation), `backend`, `model`, `max_tokens`, `temperature`, `system` | `{outcome, request_id, attempts, response}`; a failure is a refusal with its classification |
| `llm_health` | `backend` | `{health}`: ok, degraded or error per backend |
| `llm_cost` | **`prompt`**, `backend`, `model`, `max_tokens` | `{estimate}`, no request |
| `chat_message` | **`channel`**, **`backend`** (claude, chatgpt, ollama, lm-studio, test), **`message`**, `opts` (`max_tokens`, `temperature`, `timeout`, `model`) | `{content, channel, backend, metadata, timestamp}` (port of `POST /api/chat/:channel/message`); a failure is a refusal with the code, HTTP status, breaker state and static fallback |
| `chat_history` | **`channel`**, `limit` | `{channel, messages}`: what `chat_message` and `sig chat` posted |
| `agents_list`, `agents_traits` | `category` (traits) | the pool, coordinations and metrics; the trait catalogue |
| `agents_coordinate` | **`task`**, `strategy`, `max_agents`, `board` | `{coordination, strategy, agents, tasks, work, board}`: the work posted on the WAL as the server's subject |
| `agents_status` | **`coordination`**, `board` | its tasks and `status` |
| `prompts_list` | `category`, `search`, `tags` | `{prompts, total_count, categories}` from the repository's `prompts/` |
| `prompts_show` | **`id`** (`<category>/<name>`) | `{prompt, content}` |

The Blackboard tools go through `sig bb`'s own path (the WAL in `$SIG_HOME/blackboard/`, its
lock, the policy) and act as the subject the server was started with (`--as`, default `owner`),
never one a caller names; a filter the store does not know is refused rather than ignored. Every
tool's arguments are checked against its input schema before it runs (a failure is JSON-RPC
`-32602`, as an unknown tool is); its answer is `structuredContent` (with the same JSON as text)
conforming to its output schema, redacted as `sig dev` redacts; a refusal is a result with
`isError: true` and `{"error": ...}`. The Blackboard tools are also the port of
`Blackboard.ApiService` and its contract `Blackboard.Api.Behaviour` (area `blackboard-api`):
emit is `bb_put`, query and latest entries `bb_list`, a subscription `bb_list` polled from
`next_seq`, health `bb_verify` with `bb_stats`, statistics `bb_stats`; `invalid_params` is
`-32602` and the failure codes are refusals. Their output schemas take the place of
`SigWeb.Schemas.Blackboard` (the stored document, the page with its pagination, the statistics),
and a unit test checks every answer against them. Resources: `sig://osint/providers`,
`sig://port/ledger`, `sig://api/openapi.json` (the static API's document).
`crates/sig-cli/tests/mcp.rs` drives the binary over stdio: the handshake, every tool's happy
and error path, malformed JSON-RPC, batches and resources; the OSINT tools go through `sig
osint`'s host (the coordinator, retries, rate limit and cache) and in the tests ask a recorded
ARES on loopback (`SIG_SHARE` pointing at a copy of its provider file), never the network.

The LLM and chat tools use `sig llm`'s host with one host per server process, so
`SIG_LLM_REPLAY`'s recorded replies are consumed in order. Before a request may leave the
machine it is judged: the in-core `test` backend sends nothing, a backend with a key is asked
only when its key is in the server's environment (never an argument), a keyless one (Ollama, LM
Studio) only on the loopback; a refusal posts and sends nothing. `crates/sig-cli/tests/
mcp_tools.rs` drives these tools over stdio on the test backend and recorded replies, and
checks every answer against the output schema `tools/list` announced.

## Static JSON API (`sig api`)

The read side of the Phoenix application's HTTP API (port area `api-read`), as files the
Pages site serves, with an OpenAPI 3.1 document that describes exactly those files. Pages has
no server, so nothing is computed per request: searches, writes and the Blackboard are
`sig mcp`'s tools, and nothing from `$SIG_HOME` is ever written.

```sh
sig api build [--out DIR] [--base PATH] [--revision SHA] [--root DIR]   # default _site, /sig/
```

| File | Was | Body |
| --- | --- | --- |
| `api/index.json` | (new) | name, revision, every file |
| `api/health.json` | `GET /api/health` | `{status, service, commit}`: the commit production serves |
| `api/osint/providers.json` | `GET /api/osint/providers` | `{providers, total_count, filtered_count, regions}` |
| `api/osint/providers/<id>.json` | `GET /api/osint/providers/:provider_id` | one provider, with `last_updated`, `terms_url`, `example_queries` |
| `api/port.json` | (new) | the port ledger (`sig port status --json`) |
| `api/openapi.json` | `GET /api/openapi.json` | the OpenAPI 3.1 document of these files |

The revision is `--revision`, else `GITHUB_SHA`, else `git rev-parse HEAD`. The generator is
deterministic (no clock) and checks every file against its OpenAPI component schema before it
writes. `sig site build` runs it in the same process: `api::files(&api::Inputs { registry,
ledger, revision, base })` and `api::check(&files)` with the commit the site is built from,
then `sig_site::build` writes the files under the site's `api/` before its link check, and the
site's API page renders `api/openapi.json` in Swagger UI with "Try it out" on every GET.
`tests/api.rs`, `tests/site.rs` and the module's unit tests prove the shapes, the schema
conformance, that every OpenAPI path has its file (in the built site too), that
`api/health.json` names the site's commit, determinism and path safety; the Playwright suite
proves it on production (`e2e/tests/api-files.spec.ts`).

What it ports (`sig port status`, areas `api-read` and `api-swagger`): `SigWeb.ApiSpec`, the
read actions of `SigWeb.API.OSINTController` (its search and entity actions are the `osint_*`
tools of `sig mcp`), `SigWeb.HealthController` and their schemas. Dropped with a reason in
`share/port/map.yaml`: the Meilisearch search controller, `SigWeb.JSONSafe`, the OpenApiSpex
field builders, the node's readiness and liveness probes (`api-server-only`), and the schemas
of the live search and entity responses (`api-osint-response-schemas`).

## LLM access (`sig llm`)

The Elixir LLM client and its backends, ported into `crates/sig-llm`. A backend is a YAML
file, not code: a new OpenAI-compatible provider is a file under `share/llm/backends/` (or
`$SIG_HOME/llm/backends/`), with no Rust change.

```sh
sig llm backends                         # the backends, and whether each one's key is set
sig llm complete [--backend B] [--model M] [--max-tokens N] [--system S] <prompt|->
                 [--retry POLICY|--no-retry] [--log] [--text]
sig llm test | health | models [--backend B]
sig llm cost <prompt>                    # the estimate before a request
sig llm benchmark [-n N]                 # latency percentiles, throughput, error rate, cost
sig llm breakers [--reset NAME]          # the persisted circuit breakers
sig llm build <model> [--dry-run]        # ollama create from models/<model>/Modelfile
sig llm smoke <model>|--all [--quick]    # smoke prompts against local models
```

The default backend is `test`, answered in-core with no network. Anthropic's default model is
`claude-opus-5-5` (with `claude-sonnet-5-5` and `claude-haiku-5-5` priced), sent with
`anthropic-version: 2026-10-21` and no sampling parameters. A key is read from the variable
its backend names (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`; locally from the Keychain through
direnv) when the request is sent, and appears in no output, file, evidence or log. A failure
exits 10 with the error classified as the chat endpoint classified it (`unavailable` and
`timeout` fall back, `quota_exceeded` and `invalid_request` do not). `SIG_LLM_REPLAY` answers
from recorded replies; `crates/sig-cli/tests/llm.rs` runs the binary on it.

## Chat (`sig chat`)

The chat of `crates/sig-agents` (`Sig.Chat`) on the owner's machine, the port of the Phoenix
chat pages (`/chat`, `/dm`, `/llm`): channels with their IRC commands, an LLM answering in its
channels (`#claude` anthropic, `#chatgpt` openai, `#ollama`, `#lm-studio`), direct messages
with users and assistants, and the backends' health. The chat is kept in
`$SIG_HOME/chat/chat.json`, under a lock; `sig mcp`'s `chat_message` posts to the same chat.

```sh
sig chat channels | agents                       # the channels; who is online
sig chat history [<channel>] [--limit N]         # the latest messages (#general, 50)
sig chat send <channel> <text> [--as NICK]       # a message, or /help /join /nick /me /agents /clear /channels
sig chat ask <channel> <text> --backend anthropic|openai|ollama|lm_studio|test
sig chat dm [<recipient> [<text>]] [--as NICK]   # conversations; a recipient claude-assistant is an LLM
sig chat backends [--backend B] [--test]         # health, response time, breaker, a test call
sig chat repl [--channel C] [--as NICK]          # a line-mode session; its nickname is online while it runs
```

The nickname is `--as` (default `owner`). A request is judged as `sig mcp` judges it: a key
from the environment or nothing is sent; a failure is posted as the assistant's apology and
reported with its classification. Dropped with the Phoenix runtime: the styling, the flash,
the server push (a `repl` prints what arrived when it reads its next line) and the
management view's auto-refresh. `crates/sig-cli/tests/chat.rs` runs the binary on the test
backend and recorded replies.

## Agents (`sig agents`)

The coordination engine and the task lifecycle of `crates/sig-agents`, with the pool and the
coordinations in `$SIG_HOME/agents/engine.json` and the tasks on the Blackboard's WAL.

```sh
sig agents register <id> [--template analyst|researcher|coordinator|designer|engineer]
                   [--capability C]... [--trait K=V]...
sig agents list | traits [--category C] | templates
sig agents coordinate '<task-json>' [--strategy hierarchical|specialist|consensus|swarm|pipeline]
                   [--max-agents N]      # a task naming "agents" is assigned exactly those
sig agents status <coordination>         # its tasks and the status they give it
sig agents claim|complete|fail <task-id> --as <agent> [--result JSON] [--reason TEXT]
sig agents society create <query> [--type osint_investigation|threat_analysis|compliance_monitoring]
                   [--priority P] [--provider ID]...
sig agents society investigate <society> [--plan JSON] [--max N]   # searches its providers
sig agents society say <society> <message> [--channel PURPOSE]... [--type T] [--priority P]
sig agents society record <channel> <sender> <content> [--reply-to MSG]
sig agents society search <query> [--society ID]... [--source irc_messages|osint_data]...
sig agents society history|restore <society> | memory <agent> <json>
sig agents osint agent <role> | investigate <spec-json> | status <investigation>
sig agents osint search <query> --agent ID... [--provider ID]...
# common: --board NAME (default `default`)
```

A society (its agents, channels, investigations, messages and board posts) and the OSINT
agents are Blackboard documents in the WAL; an investigation searches through the ported
OSINT coordinator (`sig osint`), and a society's conversation is searched by meaning in
memory.

An agent acts on the board as `agent:<id>`, so the Blackboard policy decides what it may
write; only a task's assigned agent moves it, and a pipeline's next stage waits for the
previous one. A refusal exits 10.

## Prompts (`sig prompts`)

The versioned prompts under `prompts/<category>/` (EEx templates and Markdown prompts), with
their metadata from front matter or `@key value` lines; the categories are named in
`share/prompts/categories.yaml`.

```sh
sig prompts list [<category>] [--search TEXT] [--tags a,b] [--format json|table|yaml] [--verbose] [--dir DIR]
sig prompts show <category>/<name> [--dir DIR]
```

## Setup

```sh
cargo build --release
export SIG_HOME="$HOME/.local/share/sig"     # the default
./target/release/sig setup                    # config.yaml, template, ledger (git + majordomus init)
$EDITOR "$SIG_HOME/config.yaml" "$SIG_HOME/templates/slack.proposal.md"
./target/release/sig check                    # majordomus, AlgoGlyph install digests, intent graphs
```

Requirements: `majordomus` on PATH and the AlgoGlyph MCP install
(`~/.local/share/algoglyph/current/algoglyph-mcp.mjs` and `manifest.json`, run with Node 18+).

## Use

```sh
sig run slack.proposal --text "Draft a professional initial message proposing a small experiment"
sig evidence <run>
sig record <run> slack.draft_saved ok channel_link=<link>
```

`sig run` prints the summary: run id, outcome, the Majordomus task id, the step order
AlgoGlyph produced, and the draft and evidence paths. It exits 0 when completed and 10 when
failed.

## Verify

```sh
just sig-verify # fmt, clippy -D warnings, unit + end-to-end tests, wasm32 build proved in Node
```

`crates/sig-cli/tests/dev.rs` proves the federation on synthetic fixtures: nested
repositories, worktrees, symlink loops, inaccessible directories, conflicting runtime
versions and variables, malformed and dynamic `.envrc`, gitignore negation, nested and global
rules, tracked secret files, a missing provider, cross-project and cross-tenant grants,
verification never inferred, redaction, determinism, idempotent scans that write nothing under
the root, rollback, and a malicious `.envrc` that is never executed.

The end-to-end tests run the real `majordomus` and the real AlgoGlyph MCP server (no stubs):
a completed run, a client-to-personal flow refused by policy, and a draft written outside the
task scope refused by Majordomus. A machine without those capabilities skips them and prints
why; so do the `tests/dev.rs` cases whose `sig dev verify` takes its order from AlgoGlyph.

CI (`.github/workflows/ci.yml`) runs the same on a hosted GitHub runner, with the toolchain
`.tool-versions` pins (`rust 1.90.0`): job `rust` runs `cargo fmt --all -- --check`,
`cargo clippy --workspace --all-targets --locked -- -D warnings` and
`cargo test --workspace --locked` (the runner has neither `majordomus` nor AlgoGlyph, so those
tests skip), then the wave-4 ports `sig docs check --strict` and `sig port status --check`
(the `mix docs.validate` and `mix docs.sync` steps of job `elixir` stay until Elixir retires);
job `wasm` runs `scripts/wasm.sh` under the node `.node-version` pins.
