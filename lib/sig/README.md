# 🔧 Sig Core Application

The **Sig core application** contains the foundational modules for the cognitive modeling system, including recently transferred LLM integration and agent protocols from the Prismatic garden. This directory represents the current application structure with core cognitive architecture patterns.

## Architecture Decision Record (ADR) Foundation

This core subsystem follows:

- [`ADR-0001`](../../docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions (Elixir-first, rich @moduledoc)
- [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) — Project Instructions & Workflow (alpine-climbing methodology)
- [`ADR-0008`](../../docs/adrs/adr-0008-garden-read-only-legacy-integration.md) — Garden Read-Only Legacy Integration (contract-first adoption)

**Garden Transfer Status**: Core LLM integration and agent protocols have been successfully transferred from Prismatic garden project with comprehensive documentation and testing.

---

## 📋 Overview

This directory contains:

- **Agent System** ([`agents/`](agents/README.md)): Core agent protocols and behaviors for cognitive modeling
- **LLM Integration** ([`llm/`](llm/README.md)): Comprehensive LLM backend system with fault tolerance
- **Static site** ([`site.ex`](site.ex), [`site/`](site/)): `Sig.Site`, the GitHub Pages
  build behind `mix site.build`: derived facts (`Facts`), ADR rendering (`Adrs`), assets and
  `sig_core.wasm` (`Assets`), the EEx pages in `site/templates/` (`Pages`) and the internal link
  check (`LinkCheck`)
- **Database Integration**: Ecto repositories and database access patterns
- **Core Services**: Application-level services and business logic
- **Garden Transfers**: Production-ready components transferred from Prismatic garden

---

## 🌱 Garden Transfer Integration

**Recently Completed Transfers**:

### LLM Integration System (2024-12-19)

- **Source**: `garden/prismatic/lib/prismatic/llm/backend.ex`
- **Target**: [`lib/sig/llm/`](llm/README.md)
- **Components**: Protocol, factory, circuit breaker, retry logic, test backend
- **Status**: ✅ Production-ready with comprehensive fault tolerance

### Agent Protocol System (2024-12-19)

- **Source**: `garden/prismatic/lib/prismatic/agent/protocol.ex`
- **Target**: [`lib/sig/agents/`](agents/README.md)
- **Components**: Core agent behavior protocol with state management
- **Status**: ✅ Production-ready protocol, supervision layer planned

**Transfer Compliance**:

- ✅ ADR-0008 Garden Read-Only Legacy Integration
- ✅ Contract-first adoption with behavior protocols
- ✅ Quality equivalence with comprehensive documentation
- ✅ Zero runtime dependencies on garden code
- ✅ Complete provenance documentation

---

## 🎯 Current Status

**Garden Transfer**: Successfully integrated core LLM and agent systems from Prismatic garden project.

**Active Development**:

- ✅ Agent protocols with comprehensive behavior contracts
- ✅ LLM integration with fault tolerance and circuit breakers
- ✅ Test backend for development and testing workflows
- 🚧 Production LLM backends (OpenAI, Anthropic, Ollama) - planned
- 🚧 Agent supervision and coordination patterns - planned

**Quality Assurance**:

- All transfers pass `mix precommit` validation
- Comprehensive documentation with examples
- Type safety with complete `@spec` annotations
- Production-ready error handling and telemetry

---

## 🔗 Related Documentation

### Core Transferred Systems

- [**Agent System**](agents/README.md) - Agent protocols and cognitive modeling behaviors
- [**LLM Integration**](llm/README.md) - Complete LLM backend system with fault tolerance

### Supporting Systems

- [Blackboard System](../blackboard/README.md) - Multi-agent communication backbone with hierarchical addressing and protocol contracts
- [Web Layer](../sig_web/README.md) - Phoenix web components
- [Mix Tasks](../mix/README.md) - Development utilities and tooling

### Garden Documentation

- [Prismatic Garden Analysis](../../docs/garden/prismatic/) - Source project comprehensive analysis
- [Prismatic-Legacy Analysis](../../docs/garden/prismatic-legacy/) - Advanced patterns analysis
- [Garden Portfolio Summary](../../docs/garden/garden-analysis-summary.md) - Strategic overview

### Architecture Decisions

- [ADR-0008](../../docs/adrs/adr-0008-garden-read-only-legacy-integration.md) - Garden integration policy
- [ADR-0001](../../docs/adrs/adr-0001-core-system-instructions.md) - Core system instructions
- [ADR-0002](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) - Alpine-climbing methodology

### Project Documentation

- Project Plan - Multi-agent coordination and development status
- [System Instructions](../../docs/root/SYSTEM_INSTRUCTIONS.md) - Development guidelines
- [Agent Rules](../../AGENTS.md) - Development standards and protocols

---

**Transfer Achievement**: Core cognitive architecture successfully integrated from Prismatic garden with production-ready quality and comprehensive testing support.
