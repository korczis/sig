# 🌐 SigWeb Phoenix Layer

The **SigWeb Phoenix layer** contains the web interface components for the Prismatic application. This directory houses controllers, LiveViews, components, and web-related modules that provide the user interface for the cognitive architecture framework.

## Architecture Decision Record (ADR) Foundation

This web layer implements Phoenix patterns following:
- [`ADR-0001`](../../docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions (Elixir-first, Phoenix/LiveView, rich @moduledoc)
- [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) — Project Instructions & Workflow (alpine-climbing methodology)

**Migration Status**: This directory contains legacy SigWeb modules that should be migrated to the PrismaticWeb namespace following the rename recipe in [`README.md`](../../README.md).

---

## 📋 Overview

The SigWeb layer provides:

- **Phoenix Controllers**: HTTP request handling and API endpoints
- **LiveView Components**: Real-time user interfaces for agent interaction
- **Layout Components**: Shared UI layouts and navigation
- **Web Utilities**: Endpoint configuration, routing, and web-specific services
- **Asset Integration**: Frontend asset management and compilation

---

## 🏗️ Current Structure

### Core Components

- **`SigWeb.Endpoint`** - Phoenix endpoint configuration and middleware
- **`SigWeb.Router`** - Application routing and pipeline definitions
- **`SigWeb.Gettext`** - Internationalization support
- **`SigWeb.Telemetry`** - Web layer observability and metrics; its poller's database health
  measurement (`SELECT 1` on `Sig.Repo`) is off in tests (`config :sig, :telemetry_database_health`)
- **`SigWeb.Components.Layouts`** - Shared layout components

### LiveView Interfaces

- **Documentation Dashboard (`DocsLive`)** - Real-time documentation ecosystem health monitoring
  - Overview with health metrics and status indicators
  - Link validation and broken link management  
  - File organization and migration recommendations
  - Live monitoring and automated healing capabilities
- **Blackboard Dashboard** - Real-time visualization of agent communication
- **Traits/Modalities UI** - Cognitive state visualization with heatmaps and charts
- **Replay Timeline** - Interactive timeline for agent behavior analysis
- **Agent Management** - Interface for agent coordination and control

### Routes restored for existing LiveViews

- Developer workflow: `/dev` and `/developer-tools` (`DevLive`), `/dev/tasks/:task` and
  `/dev/tasks/:task/stream` (`DevTaskLive`), `/dev/tools` and `/development-tools`
  (`DevToolsLive`), `/dev/ide` and `/dev/dashboard`. They run the mix tasks, git commands and
  code they are given, so they are mounted only where `config :sig, dev_routes: true` (dev
  and test), never in production; the navigation hides their links elsewhere.
- Governance browsers: `/adrs`, `/adrs/:id`, `/requirements`, `/requirements/:id`, and the
  in-app documentation browser `/documentation` (`/docs` serves the static build, ADR-0052).
- Direct messages: `/dm`, `/dm/:recipient`, `/dm/:recipient/:backend` (`DirectMessageLive`).
- Descriptive aliases: `/system-dashboard`, `/multi-agent-chat`, `/messages`,
  `/messages/:recipient`, `/ai-assistant/:recipient/:backend`, `/knowledge-base`, `/projects`,
  `/ai-management`, `/llm-backends`.
- Chat channels: the canonical URL is `/chat/rooms/:channel`; the former `/chat/:channel`
  (ADR-0027) and `/ai-chat/:channel` answer 301 to it (`SigWeb.RedirectController`).
- Labs (`/labs`): the category view forwards scenario selection and "Start Lab" to
  `LabsLive.Index`, which creates the scenario's agents with `Sig.OSINT.AgentIntegration`,
  posts the lab context under `lab:<id>` with `Sig.Blackboard.post/2`, registers the agents
  with `Sig.Agents.CoordinationEngine` and hands crisis scenarios to it, naming those agents.

### `POST /api/osint/search`

The contract is `OSINTSearchRequest`/`OSINTSearchResponse` in `/api/openapi.json`. `query` is a
search string or an object (`term`, `name`, `id`, `type`, `country`, `entity_type`);
`providers` lists provider IDs (empty or absent = all providers); `max_results`,
`search_type` (`all`, `entity`, `document`, `relationship`) and `timeout` are read from
`options` or the top level. The response carries `results` (merged across providers, each
with its `provider`), `providers_searched`, `total_results`, `search_time_ms` and
`search_metadata`. Invalid input is a 400 `invalid_request` with a `message`.

`GET /api/osint/entity/:id` (and its `/relationships`, `/documents`) looks a Czech IČO up in
ARES; any other identifier is a 404. `relationships` takes `limit`, `documents` takes `type`,
and both return `total_count`.

`GET /api/osint/providers` lists what `Sig.OSINT.ProviderRegistry` holds, filtered by
`region`, `category`, `country`, `data_type` and `primary`; `total_count` is the registry's
size and `regions` counts every provider once under its region.
`GET /api/osint/providers/:provider_id` looks the provider up by its id.

### OSINT provider dashboard (`/osint`)

Provider metadata is each provider's own `provider_info/0`, so any field may be missing or
an atom: the page shows a missing region, category or authentication as "Unknown", and a
provider without a name under its id. A provider whose info says `live: false` (a truthful
stub with no live data source) carries a "Not live" badge in the list and a notice in its
details, so the page never presents a stub as coverage.

---

## 🔄 Migration Process

**Rename Recipe** (from [`README.md`](../../README.md)):

```bash
# 1) Move directories
git mv lib/sig_web lib/prismatic_web 2>/dev/null || true

# 2) Replace module names
rg -l 'SigWeb' lib test | xargs sed -i '' -E 's/SigWeb/PrismaticWeb/g'

# 3) Update configuration references
rg -l 'SigWeb' config | xargs sed -i '' -E 's/SigWeb/PrismaticWeb/g'

# 4) Format and compile
mix deps.get && mix compile && mix format
```

---

## 🎯 Implementation Status

**Current Status**: Phoenix structure with documentation dashboard, cognitive architecture UI components planned

**Recent Additions**:
- [x] DocsLive - Documentation ecosystem dashboard with health monitoring
- [x] Comprehensive regression tests for LiveView components 
- [x] Tab-based navigation system for documentation management
- [x] Real-time metrics display and validation reporting

**Migration Required**: 
- [ ] Rename SigWeb → PrismaticWeb namespace
- [ ] Update all module references and imports
- [ ] Implement blackboard visualization components
- [ ] Add traits/modalities dashboard interfaces
- [ ] Create replay timeline UI components

---

## 🔗 Related Documentation

### Migration Target
- **PrismaticWeb** - Target namespace for migrated web components

### Core Systems
- [Blackboard System](../blackboard/README.md) - Communication backbone for UI data
- [Mix Tasks](../mix/README.md) - Development utilities

### Architecture Decisions
- [`ADR-0003`](../../docs/adrs/adr-0003-traits-vs-modalities.md) - Cognitive modeling (affects UI design)
- [`ADR-0004`](../../docs/adrs/adr-0004-replay-and-scoring-engine.md) - Replay system (timeline UI)
- [`ADR-0005`](../../docs/adrs/adr-0005-llm-client-architecture.md) - LLM integration (agent interfaces)

### Project Documentation
- [MVP Status](../../MVP.md) - Implemented features and priorities
- [Agent Rules](../../AGENTS.md) - Phoenix v1.8 guidelines and LiveView patterns

---

*The SigWeb layer provides the Phoenix/LiveView interface for the Prismatic cognitive architecture, following established ADR specifications and Phoenix v1.8 best practices.*