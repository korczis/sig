# Sig - Advanced OSINT & AI Agent Platform

[![Site](https://img.shields.io/badge/Site-korczis.github.io%2Fsig-blue)](https://korczis.github.io/sig/)
[![CI](https://img.shields.io/github/actions/workflow/status/korczis/sig/ci.yml?branch=main&label=CI)](https://github.com/korczis/sig/actions/workflows/ci.yml)

Sig is a comprehensive Elixir-based platform that combines advanced **Open Source Intelligence (OSINT)** capabilities, **AI agent societies**, **real-time collaboration systems**, and **interactive demonstration laboratories**. The platform specializes in Czech public and commercial registries while providing a cutting-edge foundation for intelligence gathering, multi-agent coordination, and collaborative decision-making.

## 🚀 Live Deployment

**Production**: [https://korczis.github.io/sig/](https://korczis.github.io/sig/), a static
GitHub Pages site with the documentation, the OpenAPI specification and the wasm32 demo,
deployed from `main` by `pages.yml` behind the CI workflow (`.github/workflows/ci.yml`).

The Phoenix application has no public host while Fly.io is dormant (`fly.toml` stays in the
tree). Run it locally with `mix phx.server` and open these pages on
`http://localhost:4000`:

- **🏠 `/`** - Homepage
- **🧪 `/labs`** - Interactive AI demonstration platform
- **🔍 `/osint`** - Intelligence gathering system
- **📋 `/blackboard`** - Real-time collaboration hub
- **💡 `/ideas`** - Idea management and development
- **🌱 `/garden`** - Knowledge exploration system
- **📚 `/docs`** - All docs, ADRs, and guides
- **🔧 `/api/openapi.json`** and **🌐 `/api/swagger`** - the OpenAPI specification and Swagger UI

## 🎯 Core Platform Capabilities

### 🕵️ Advanced OSINT System
- **Registry providers**: live providers for ARES (REST API v3), Justice.cz, RES, RŽP, DPH, ČÚZK,
  SEC EDGAR and UK Companies House; every other provider module is a stub that says `live: false`
- **Unified Provider Architecture**: Standardized behavior-based approach for diverse data sources
- **Parallel Processing Engine**: Concurrent search across multiple registries with intelligent coordination
- **Smart Data Aggregation**: Entity resolution and conflict management across sources
- **Real-time Analytics**: Interactive visualization and exploration of intelligence data

### 🤖 AI Agent Societies & Coordination
- **Multi-Agent Orchestration**: Sophisticated coordination of specialized AI agents
- **Crisis Response Systems**: Automated negotiation and intervention scenarios
- **Intelligence Analysis Teams**: Coordinated OSINT gathering with agent specialization
- **Cognitive Experiments**: Theory of mind and consciousness research platforms
- **Business Simulation**: Enterprise strategy and decision-making agent societies

### 🧪 Interactive Demonstration Labs
- **Crisis Negotiation Scenarios**: Multi-agent crisis intervention simulations
- **OSINT Operations**: Comprehensive intelligence gathering demonstrations
- **Consciousness Research**: AI consciousness and cognitive development experiments
- **Business Strategy Simulations**: Real-time enterprise decision-making scenarios
- **Social Dynamics Studies**: Communication pattern analysis and modeling

### 📋 Real-Time Collaboration Platform
- **Blackboard Architecture**: Distributed coordination and communication hub
- **Hot Code Swapping**: Dynamic system updates without downtime
- **Module Versioning**: Safe deployment and rollback capabilities
- **Event Streaming**: Real-time system monitoring and analytics
- **Interactive Dashboards**: Live system status and control interfaces

### 🔧 Production-Ready Infrastructure
- **Containerized Deployment**: Multi-stage Docker builds optimized for production
- **Static Asset Retention**: Complete documentation and testing artifacts in production
- **Automated Route Testing**: Meta-programmed comprehensive route coverage
- **Health Monitoring**: Advanced deployment validation and monitoring
- **CI/CD Integration**: Automated testing, building, and deployment pipelines

## OSINT Provider Architecture

The Sig OSINT system implements a standardized provider architecture ([ADR-0025](docs/adrs/adr-0025-osint-provider-architecture.md)) for Czech and international public registries. Key components include:

### Provider Categories

The system integrates with providers across multiple categories:

- **Core Business Registries**: Justice.cz, ARES, RES, etc.
- **Property and Land Registries**: Katastr nemovitostí, ČÚZK, RUIAN, etc.
- **Government and Public Administration**: Czech Statistical Office, eJustice Portal, etc.
- **Health and Social Services**: ÚZIS, ČSSZ, eRecept, etc.
- **Legal and Judicial**: Insolvenční rejstřík, Exekuční rejstřík, etc.
- **Municipal and Regional**: Praha, Brno, Ostrava, etc.
- **Specialized Government Agencies**: Czech Patent Office, ČTÚ, ERÚ, etc.
- **Financial and Insurance**: Insurance Company Registries, ČNB Dohled, etc.
- **And more**: `lib/sig/osint/providers/` holds every provider module; most are stubs without a
  live data source ([PROVIDERS.md](https://github.com/korczis/sig/blob/main/lib/sig/osint/PROVIDERS.md) lists the live ones)

### Provider Generator System

`Sig.OSINT.ProviderGenerator` is the single source of the provider stubs: providers without a live
data source, whose `provider_info/0` says `live: false` and which never invent records. A stub is
regenerated from its own `@moduledoc` and `provider_info/0`; a hand-written provider is never
touched.

```bash
mix osint.generate_providers           # regenerate every stub
mix osint.generate_providers --check   # fail when a stub differs from its regeneration (CI)
mix osint.validate_providers --strict  # check every provider against the provider contract
```

[PROVIDERS.md](https://github.com/korczis/sig/blob/main/lib/sig/osint/PROVIDERS.md) describes every flag.

### OSINT Coordinator

The system orchestrates parallel searches across multiple providers with:

- Different search strategies
- Intelligent timeout handling
- Result aggregation and deduplication
- Entity resolution and conflict management

For detailed documentation, see the [OSINT System README](https://github.com/korczis/sig/blob/main/lib/sig/osint/README.md).

## Quick Start

```elixir
# Search across providers
{:ok, results} = Sig.OSINT.Coordinator.search("Example Company")

# Get detailed entity information (Justice.cz commercial register, by IČO)
{:ok, entity} = Sig.OSINT.Providers.JusticeCz.get_entity("00177041")

# Get documents for entity (a reference into the commercial register)
{:ok, documents} = Sig.OSINT.Providers.CzechRepublic.Business.ARES.get_documents("00177041")

# Get relationships for entity (statutory members and owners from ARES)
{:ok, relationships} =
  Sig.OSINT.Providers.CzechRepublic.Business.ARES.get_relationships("00177041")
```

## Implementation Status

Providers with a live data source (hand-written):
- ARES: `ares` and `ares_business` (ARES REST API v3), and on ARES sources `dph` (VAT payers),
  `res` and `rzp` (trade licences)
- Justice.cz (`justice_cz`, the commercial register's search page)
- ČÚZK (`cuzk`, WMS service layers)
- SEC EDGAR (`sec_edgar`)
- UK Companies House (`uk_companies_house`, needs `UK_COMPANIES_HOUSE_API_KEY`)

Every other provider module is a generated stub (`live: false`): searches return no results and
entity lookups `{:error, :not_found}`. `mix osint.validate_providers` prints how many providers
and stubs the tree holds. See [PROVIDERS.md](https://github.com/korczis/sig/blob/main/lib/sig/osint/PROVIDERS.md) and the
[OSINT System README](https://github.com/korczis/sig/blob/main/lib/sig/osint/README.md).

## Architecture Decisions

This project is guided by several architecture decision records (ADRs):

- [ADR-0001](docs/adrs/adr-0001-core-system-instructions.md): Core System Instructions
- [ADR-0002](docs/adrs/adr-0002-project-instructions-and-workflow.md): Project Instructions & Workflow
- [ADR-0003](docs/adrs/adr-0003-traits-vs-modalities.md): Traits vs Modalities Design
- [ADR-0004](docs/adrs/adr-0004-replay-and-scoring-engine.md): Replay & Scoring Engine
- [ADR-0005](docs/adrs/adr-0005-llm-client-architecture.md): LLM Client Architecture
- [ADR-0025](docs/adrs/adr-0025-osint-provider-architecture.md): OSINT Provider Architecture

## 🏗️ Technical Architecture

### Core Technologies
- **Elixir 1.18** with **Erlang/OTP 28** - Fault-tolerant, concurrent, distributed systems
- **Phoenix Framework** with **LiveView** - Real-time web applications with server-side rendering
- **PostgreSQL** - Primary data storage with advanced indexing and analytics
- **MeiliSearch** - Lightning-fast full-text search and semantic queries
- **KuzuDB** - Graph database for complex relationship mapping
- **Docker** - Containerized deployment with multi-stage builds

### System Architecture Patterns
- **Behavior-Driven Design**: Standardized interfaces for all provider modules
- **OTP Supervision Trees**: Fault-tolerant process hierarchies with automatic recovery
- **GenServer State Management**: Distributed state with hot code swapping capabilities
- **PubSub Event Streaming**: Real-time coordination across distributed components
- **LiveView Real-time UI**: Server-driven reactive interfaces without JavaScript complexity

### Meta-Programming & Code Generation
- **Provider Generation System**: One generator for the OSINT provider stubs, checked in CI
- **Route Testing Framework**: Meta-programmed comprehensive test coverage
- **Behavior Implementation**: Compile-time verification of interface compliance
- **ADR Integration**: Automated architecture decision record management

## 🚀 Development Setup

### Prerequisites

**System Requirements:**
- **Elixir 1.18+** with **Erlang/OTP 28+**
- **Node.js** at the version `.node-version` pins (26.15.0, the current LTS) with **Yarn 1**
  (installs Flowbite from `assets/yarn.lock`; the Tailwind and esbuild binaries come from
  `mix assets.setup`). `mix node.validate` checks that the Dockerfiles and CI use the same
  version, and `--runtime` checks the local `node`
- **PostgreSQL 14+** (with extensions enabled)
- **MeiliSearch 1.4+** (for semantic search)
- **KuzuDB 0.1+** (for graph relationships)
- **Docker & Docker Compose** (for containerized development)
- **Git** with conventional commit support

### Quick Start

```bash
# Clone the repository
git clone git@github.com:korczis/sig.git
cd sig

# Install dependencies
mix deps.get
yarn --cwd assets install --frozen-lockfile

# Setup environment variables
cp .envrc.example .envrc.local
# Edit .envrc.local with your configuration

# Initialize database and run migrations
mix ecto.setup

# Check the OSINT providers against the provider contract (optional)
mix osint.validate_providers --strict

# Start the development server
mix phx.server
```

Visit [http://localhost:4000](http://localhost:4000) to see the application running.

### Docker Development

```bash
# Build and run with Docker Compose
docker-compose up -d

# Or build for production
docker build --target production -t sig:latest .
```

### Testing & Quality Assurance

```bash
# Run comprehensive test suite
mix test

# Run specific test categories
mix test test/sig/osint/providers    # OSINT provider tests
mix test test/sig_web/live/          # LiveView integration tests
mix test test/sig/agents/            # AI agent system tests

# Tests that call the live OSINT services (tagged :network_required) are excluded by
# default, and OSINT HTTP goes through Req.Test stubs; this runs them against the network
OSINT_NETWORK_TESTS=true mix test --only network_required

# Generate test coverage reports
mix test --cover

# Map every route to the tests that request it; fails below the coverage threshold
mix routes.test_coverage --check-coverage

# Run precommit validation (includes all checks)
mix precommit

# Validate documentation synchronization
mix docs.validate --strict
mix adr.validate --strict
```

### Development Tools & Utilities

```bash
# OSINT Provider Management
mix osint.generate_providers                # Regenerate the provider stubs
mix osint.generate_providers --check        # Fail when a stub differs from its regeneration
mix osint.validate_providers --strict       # Check every provider against the provider contract

# Documentation & Architecture
mix docs.sync --check                       # Ensure documentation synchronization
mix adr.generate "New Architecture Decision"  # Create new ADR

# Route Testing & Coverage
mix routes.test_coverage                    # Routes no test requests, and the share covered
mix routes.test_coverage --check-coverage   # Fail below the threshold (it may only rise)

# Deployment Validation
mix deploy.validate --all                   # Comprehensive deployment checks
mix deploy.validate --endpoint=http://localhost:4000
```

## 🌐 Production Deployment

### GitHub Pages

Production is [https://korczis.github.io/sig/](https://korczis.github.io/sig/), the static
site `sig site build` (`crates/sig-site`) writes after `mix docs`: the landing page with numbers
derived from the code, the provider catalogue, the ADRs, the ExDoc API reference, the OpenAPI
document with Swagger UI, the `sig_core.wasm` demo, a live blackboard on the wasm core and the
port ledger (Elixir to Rust, by wave, area and module). A push to `main` runs `pages.yml`: **ci → build →
deploy → verify**. It calls the CI workflow (`.github/workflows/ci.yml`: every Mix gate and
the Elixir suite, the Rust workspace, the wasm32 module, the production asset build, and a
gitleaks scan of the whole history), builds
the site, deploys it to GitHub Pages, and verifies the served site in a real browser
(`verify.yml`). Each stage runs only when the one before it passed. `docs/CI_CD_PIPELINE.md`
lists the jobs.

Build and serve it locally (needs Node with Yarn, and Rust with the `wasm32-unknown-unknown`
target for `scripts/wasm.sh`; `scripts/tailwind.sh` downloads the tailwind CLI pinned by
`.tailwind-version` on first use and checks its sha256):

```bash
yarn --cwd assets install && mix docs && cargo run -p sig-cli -- site build --base / && python3 -m http.server -d _site 8099
```

`sig site build` fails on any broken internal link, the ExDoc pages included. A Markdown
document that links to a file ExDoc does not publish uses its GitHub URL
(`https://github.com/korczis/sig/blob/main/...`). `cargo test -p sig-site` builds the site into
a tmp dir and checks every internal link. The site's `api/` is the static JSON API that
`sig api build` (`crates/sig-cli/src/api`) generates in the same build, with its OpenAPI 3.1
document (`api/openapi.json`, rendered on the API page) and `api/health.json`, which names
the commit the site serves.

### Fly.io (dormant)

The Phoenix release has no host while the Fly.io organisation is suspended. `fly.toml`,
`meilisearch-fly.toml` and the Dockerfiles stay in the tree, with their tests, for when it
runs again (`flyctl deploy` from `main`); no workflow deploys to Fly.

### Environment Configuration

Production configuration is managed through environment variables:

```bash
# Required environment variables
DATABASE_URL=postgresql://...
SECRET_KEY_BASE=...
PHX_HOST=<the public host name>
PHX_SERVER=true

# Optional integrations
MEILISEARCH_URL=...
KUZU_DB_PATH=...
```

## 📊 Monitoring & Analytics

### Health Endpoints

- **Basic Health**: `/health`
- **Live Health**: `/health/live`
- **Ready Check**: `/health/ready`

### System Metrics

The platform provides comprehensive monitoring through:
- **Real-time Performance Metrics**: CPU, memory, request latencies
- **Route Coverage Analytics**: Automated testing coverage tracking
- **OSINT Provider Health**: Registry availability and response times
- **Agent Society Coordination**: Multi-agent system performance metrics

## 🤝 Contributing

### Development Standards

This project enforces strict development standards through automated tooling:

1. **Route Testing Requirements**: All routes must have comprehensive test coverage (90%+ enforced)
2. **Documentation Synchronization**: All code changes must include corresponding documentation updates
3. **Architecture Decision Records**: Major decisions must be documented in ADRs
4. **Conventional Commits**: All commits must follow conventional commit format
5. **Code Quality**: Credo, Dialyzer, and custom linting rules enforced

### Contribution Process

```bash
# 1. Fork and clone the repository
git clone git@github.com:<your-username>/sig.git
cd sig

# 2. Create a feature branch
git checkout -b feature/your-feature-name

# 3. Make your changes and ensure all checks pass
mix precommit                              # Run all quality checks
mix routes.test_coverage --check-coverage  # Ensure route testing compliance
mix docs.validate --strict                 # Check that relative Markdown links resolve

# 4. Commit with conventional format
git commit -m "feat: add new OSINT provider for xyz registry

Implement comprehensive provider for XYZ Czech registry with:
- Complete entity search functionality
- Document retrieval capabilities
- Relationship mapping support
- Full test coverage and documentation

Resolves #123"

# 5. Push and create pull request
git push origin feature/your-feature-name
```

### Code Quality Gates

All contributions must pass:

- ✅ **Compilation**: Zero warnings with `--warnings-as-errors` (Elixir and Rust)
- ✅ **Tests**: The whole Elixir suite with `--warnings-as-errors`, `cargo test`, and the wasm32
  module proved in Node
- ✅ **Route coverage**: `mix routes.test_coverage --check-coverage` (the threshold only rises)
- ✅ **Credo**: `mix credo --strict --only=warning,error` with zero issues; `cargo clippy -D warnings`
- ✅ **Documentation**: `mix docs.validate --strict`, `mix docs.sync --check`
- ✅ **ADR Compliance**: `mix adr.validate --strict`
- ✅ **Privacy**: gitleaks over the whole git history finds no secret (`.gitleaks.toml` allows
  only fake placeholders, by exact file and value); run `gitleaks git --redact --log-opts=--all .`

The CI workflow (`.github/workflows/ci.yml`) runs every one of them on each pull request.

### Getting Help

- **📖 [Documentation](https://korczis.github.io/sig/)** - The GitHub Pages site
- **🏗️ [Architecture Decision Records](https://github.com/korczis/sig/tree/main/docs/adrs)** - System design and decisions
- **💬 [Issues](https://github.com/korczis/sig/issues)** - Bug reports and feature requests

## 📜 License & Acknowledgments

This project is licensed under the **GHL - General Honest License v2.0** - see the [LICENSE.md](LICENSE.md) file for details.

### Acknowledgments

- **Czech Government Data Sources**: Grateful for open access to public registries
- **Elixir Community**: For the incredible ecosystem and OTP foundation
- **Phoenix Framework**: For revolutionizing real-time web development
- **GitHub**: Hosting, Actions and Pages

---

**Built with ❤️ using Elixir, Phoenix LiveView, and advanced meta-programming techniques.**

**Site**: [korczis.github.io/sig](https://korczis.github.io/sig/) | **Source**: [github.com/korczis/sig](https://github.com/korczis/sig) | **CI**: [GitHub Actions](https://github.com/korczis/sig/actions/workflows/ci.yml)prismatic.fly.dev/api/swagger)

## AI agents

This repository is supervised by Majordomus. An agent starts at [AGENTS.md](AGENTS.md).
