# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Sig is an Elixir/Phoenix LiveView application: an OSINT platform for Czech public registries,
a multi-agent system coordinated over a blackboard, and a set of LiveView "labs". Origin is
GitHub (`git@github.com:korczis/sig.git`, public); production is the static GitHub Pages site
https://korczis.github.io/sig/ (docs, OpenAPI, the wasm demo). The Phoenix app has no host
while Fly.io is dormant (`fly.toml` stays in the tree; `.ai/repo/adrs/0003-*` records the
move). Read `README.md` and `AGENTS.md` before a change; `AGENTS.md`
is the full agent rulebook and `docs/adrs/` holds the decisions it enforces.

## Toolchain and setup

- Erlang 28.0.2 and Elixir 1.18.4-otp-28 from `.tool-versions` (asdf).
- PostgreSQL is required even for tests: the `test` alias runs `ecto.create` and
  `ecto.migrate` first, and `test/test_helper.exs` puts `Sig.Repo` in sandbox `:manual` mode.
- Environment comes from direnv: `.envrc`, plus a gitignored `.envrc.local` started from
  `.envrc.example`. `mix env.check`, its Rust port `sig dev doctor --env` (`just sig-env`)
  and `scripts/setup-env.sh` validate it.
- `mix setup` (deps, database, seeds, assets), then `mix phx.server` on port 4000.
- `just` lists the Justfile recipes; `docker-compose.yml` runs the stack in containers.

## Commands

```bash
mix precommit                      # the commit gate (see below for what it does and does not run)
mix test                           # whole suite (needs Postgres)
mix test test/sig/osint/coordinator_test.exs:42   # one file, or one test by line
mix test --failed                  # re-run what failed last time
mix check.quick                    # strict compile, format, naming, credo (warnings+errors), test --max-failures=1
mix quality.ci                     # a subset of the CI gates, with JUnit reports (CI: .github/workflows/ci.yml)
mix coveralls.html                 # coverage (threshold in mix.exs is 15%, not the 90% README claims)
mix format
mix docs.validate --strict && mix adr.validate --strict && mix docs.sync --check
mix osint.validate_providers --strict
mix routes.test_coverage --check-coverage
```

`mix precommit` (an alias in `mix.exs`) runs: `compile --strict --all --force
--warnings-as-errors`, `deps.unlock --unused` (it rewrites `mix.lock`), `deps.audit`,
`format --check-formatted`, `naming.validate --staged-only`, `validate.dot.notation --strict`,
`validate --staged-only`, `docs.validate --staged-only`, `adr.validate --staged-only`. It does
**not** run tests, credo or sobelow (they are commented out), so run `mix test` yourself. Most
checks are `--staged-only`: stage the files before running it, or it judges nothing.

The repository's git hooks live in `.githooks/` but are not wired (`core.hooksPath` is unset);
`.githooks/install.sh` wires them.

## Rules that break the build if ignored

- **Mix tasks use dot notation only** (`mix adr.validate`, never `mix adr validate`), one module
  per file under `lib/mix/tasks/`; `validate.dot.notation` enforces it (ADR-0009).
- **No fabricated modules**: never invent `Prismatic.*`, `Alaigned.*`, `Kuzu.*` or
  `Meilisearch.*` APIs (ADR-0001). Check that a module exists before calling it.
- **`garden/` is read-only**: legacy clones (git submodules) kept for study. Nothing in `lib/`
  or `test/` may reference them, and they are excluded from compilation (ADR-0008).
- **HTTP goes through `Req`**; not HTTPoison, Tesla or `:httpc`.
- **File names** follow `mix naming.validate`; `mix naming.fix` repairs them.
- **Docs move with code**: a change updates the README of the directory it touches and, for
  feature or status changes, `MVP.md`; architectural changes add or amend an ADR
  (`mix adr.create`). ADR numbers already collide (two 0025s, two 0026s): check
  `mix adr.list` before choosing one.
- **OpenAPI and Swagger endpoints must not regress** (`/api/openapi.json`, `/api/swagger`).
- Commits are small, conventional (`type: description`) and in dependency order.

## Architecture

The supervision tree in `lib/sig/application.ex` is the map of what actually runs: Repo,
PubSub, circuit-breaker registry and supervisor, Nebulex cache, `Blackboard.Server` with ETS
storage, `Sig.OSINT.ProviderRegistry`, `Sig.Chat`, the agent registry and
`Sig.Agents.CoordinationEngine`, TelemetryUI, Oban, then `SigWeb.Endpoint`. A module that is not
reached from here or from the router is not running. Several directories under `lib/sig/`
(marketplace, revenue, enterprise, ...) read like business plans in their moduledocs; check
what they actually do before building on them.

- **Blackboard** (`lib/blackboard/`, top-level `Blackboard.*` namespace, not `Sig.*`;
  ADR-0010): the multi-agent communication backbone, with envelopes, a bus, policies, WAL,
  pluggable storage and protocols (`Encodable`, `Searchable`, `Projectable`, ...).
  `Sig.Blackboard` is the app-side facade. Mnesia storage and the GC process are commented out
  in the tree; ETS is the live store.
- **OSINT** (`lib/sig/osint/`; ADR-0025): providers implement `Sig.OSINT.Behaviour` under
  `providers/` and are discovered by `ProviderRegistry` from the application's modules.
  `Coordinator` fans a search out in parallel; `:all` means the live providers only, and a
  stub (`live: false`) answers only when named. `ProviderAdapter` and `UnifiedSearch` are the
  unified interface the OSINT LiveView uses. The stubs come from one generator
  (`mix osint.generate_providers`, gated by `--check` and `mix osint.validate_providers
  --strict`), so fix the generator rather than one stub. `lib/sig/osint/README.md` lists the
  providers.
- **Agents and LLM** (`lib/sig/agents/`, `lib/sig/llm/`, `lib/sig/traits/`; ADR-0003,
  ADR-0005, ADR-0023): agents register in `Sig.Agents.Registry` and are coordinated by
  `CoordinationEngine`, with traits (not modalities) as the composition unit. LLM access goes
  through `Sig.LLM.Client` over backends in `lib/sig/llm/impl/` (Anthropic, OpenAI, Ollama,
  LM Studio, and a test backend for tests), with retry logic and the circuit breakers started
  in the application.
- **Web** (`lib/sig_web/`): the router has a `/` browser scope (LiveViews: labs, osint,
  blackboard, ideas, garden, chat, dashboards), `/docs` (an in-app documentation browser), and
  `/api` (OpenApiSpex: `api_spec.ex` and `schemas/`; sub-scopes `/osint`, `/blackboard`,
  `/search`). Health checks are at `/health`, `/health/live` and `/health/ready`. Route tests
  are meta-programmed and checked with `mix routes.test_coverage`.
- **Governance tooling** (`lib/mix/tasks/`): the project's own ADR, docs, naming, version,
  changelog, ideas, prompts and validation tasks. Treat them as product code: tests live in
  `test/mix/`.
- **Documentation build**: ExDoc (`mix docs`) publishes into `priv/static/docs/api` every
  root `*.md` plus `docs/adrs`, `docs/ideas`, `docs/features`, `docs/requirements` and
  `docs/garden`, grouped by file name (`organize_documentation_groups/0` in `mix.exs`). A new
  root Markdown file is therefore published.
- `prompts/` holds versioned prompts (`mix prompts.*`) and `models/` model assets (ADR-0012);
  `priv/repo/` holds migrations and seeds.

## CI and deploy

CI is GitHub Actions, `.github/workflows/ci.yml` (on pull requests, branch pushes, on demand,
and called by `pages.yml`): job `elixir` runs every Mix gate listed above plus
the suite (`mix coveralls.cobertura --warnings-as-errors`, Cobertura report kept as the
`coverage` artifact) against a Postgres 18 service; `rust` runs cargo fmt, clippy
`-D warnings` and tests; `wasm` runs `scripts/wasm.sh`; `assets` builds the production assets
(`MIX_ENV=prod`); `privacy` runs gitleaks (pinned version and checksum) over the full git
history with `.gitleaks.toml`, whose allowlist names only fake placeholders by exact file and
value (rule `project.no-private-data-public`: no secret in any commit of the public history;
run `gitleaks git --redact --log-opts=--all .` before a push). Toolchains come only from `.tool-versions` and `.node-version`
(`mix node.validate` refuses a workflow that sets its own node). Deploy is GitHub Pages from
`main` (`pages.yml`, behind `ci.yml`); no workflow deploys to Fly.io. `docs/CI_CD_PIPELINE.md`
has the details and the GitLab gates that were dropped.

Production is https://korczis.github.io/sig/, built by `sig site build` (`crates/sig-site`) after
`mix docs` and deployed by `pages.yml` on every push to `main`: ci → build → deploy → verify
(`verify.yml`, Playwright against the served site). Locally:
`yarn --cwd assets install && mix docs && cargo run -p sig-cli -- site build --base / && python3 -m http.server -d _site 8099`;
it needs Node, and Rust with the `wasm32-unknown-unknown` target (`scripts/wasm.sh`); the
tailwind CLI is fetched and checksummed by `scripts/tailwind.sh` (pinned by `.tailwind-version`).
`sig site build` fails on any broken internal link, ExDoc pages included, so a Markdown extra
links to a file ExDoc does not publish by its `https://github.com/korczis/sig/blob/main/...`
URL (and a README contents item may do so too, `mix docs.sync` reads its link text).
`cargo test -p sig-site` builds the whole site into a tmp dir with stand-ins for the toolchain
and checks every internal link. The site's `api/` is the static JSON API that `sig api build`
(`crates/sig-cli/src/api`) generates in the same build: `api/health.json` names the served
commit, every file is checked against the OpenAPI 3.1 document it publishes as
`api/openapi.json`, and the API page renders that document in Swagger UI.

<!-- majordomus:begin 4fe564d9100b f2d9a1017395dba3 -->
# CLAUDE.md

Claude Code bootstrap. The repository's provider-neutral AI context lives under
[`.ai/`](.ai/); nothing specific to Claude is needed here.

Read `README.md`, then [`.ai/README.md`](.ai/README.md), and follow its
discovery protocol: the effective rules under `.ai/repo/rules/` with their
dependencies, the workflows and knowledge the task needs, and never `.ai/local/`.

Before working under a path, run `majordomus context resolve <path>` (or read the
`README.md` chain from `.ai/` down to that directory): each document adds to its
ancestors and the nearest one does not replace them. A provider's own nested-file
loading is an optimisation; the Majordomus resolution is what applies.

This repository is supervised by Majordomus. Run `majordomus context` before working;
the task lifecycle is `.ai/repo/workflows/task-lifecycle.md`; the default profile is
`implementation`. `AGENTS.md` carries the same bootstrap for every
other worker, and a rule that exists in one of these files and not in `.ai/` is a bug.

Linked git worktrees of this repository live at `<repository>-wt/<branch>` — the primary
checkout's sibling named with `-wt`, then the branch name with its hierarchy kept — derived
from git and never chosen or registered; the primary checkout hosts the trunk. Before
implementing, run `majordomus worktree` to see which branch and worktree you are in and
whether that is where the branch belongs; start new work with `majordomus worktree create
<branch>` and continue in the path it prints; bring a misplaced worktree home with
`majordomus worktree migrate` rather than continuing where you are. `majordomus worktree
guard` refuses a feature branch committed elsewhere wherever the pre-commit hook asks it;
the policy's `enforcement` says whether it does, and `majordomus doctor` proves the wiring.
<!-- majordomus:end -->
