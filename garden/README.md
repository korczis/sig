# 🌱 Garden - Read-Only Legacy Integration

The `garden/` directory serves as a **curated read-only space** for legacy projects included as Git submodules. This system enables systematic study, documentation, and selective adoption of valuable legacy functionality while maintaining strict quality standards and architectural integrity.

## Overview

The garden metaphor reflects our organic, disciplined approach to legacy integration—we cultivate valuable "seedlings" (sazenice) from proven solutions while maintaining the rigorous practices that ensure system health and integrity.

### Key Principles

- **📖 Read-Only Policy**: Garden code is never executed in runtime - it exists solely for study and inspiration
- **🔒 Zero Runtime Dependencies**: No direct imports or compilation of garden code in production systems
- **📋 Contract-Driven Adoption**: All transfers via behavior/protocol definitions and adapters in `lib/`
- **⚡ Quality Equivalence**: Adopted features must meet identical standards as native code
- **🗂️ Full Provenance**: Comprehensive tracking of origin, licensing, and adoption decisions
- **🏔️ Alpine Methodology**: All adoptions follow disciplined alpine-climbing workflow

## Directory Structure

```
garden/
├── README.md                    # This file - garden overview and guidelines
├── <project-1>/                 # Git submodule for legacy project 1
├── <project-2>/                 # Git submodule for legacy project 2
└── ...
```

### Related Documentation

```
docs/garden/
├── templates/
│   ├── capability-sheet.md     # Template for documenting project capabilities
│   └── transfer-checklist.md   # Validation checklist for feature adoption
├── provenance.md               # Central log of all adopted features
└── <project>/
    ├── capability-*.md         # Project-specific capability documentation
    └── adoption-log.md         # Record of features adopted from this project
```

## Garden Workflow

### Phase 1: Study & Documentation

1. **Add Legacy Project**: Include project as Git submodule with locked commit
2. **Create Capability Sheet**: Document APIs, data models, side-effects, licensing
3. **Assess Value**: Evaluate complexity vs. benefit for potential adoption

### Phase 2: Contract Design

1. **Define Behavior/Protocol**: Clean interface boundaries following OTP patterns
2. **Design Adapter Architecture**: Isolation layer between legacy and native code
3. **Plan Test Strategy**: Comprehensive testing approach for adopted functionality

### Phase 3: Implementation

1. **README Updates First**: Document planned changes before coding (per ADR-0006)
2. **Adapter Development**: Implement with comprehensive tests and documentation
3. **Quality Validation**: Pass all standard quality gates without compromise

### Phase 4: Integration & Validation

1. **CI Pipeline Validation**: Ensure garden exclusion rules maintained
2. **ADR Documentation**: Update relevant ADRs with adoption decisions
3. **Provenance Recording**: Complete attribution and licensing documentation

## Usage Guidelines

### Adding a Garden Project

```bash
# Navigate to garden directory
cd garden/

# Add legacy project as submodule with locked commit
git submodule add <repository-url> <project-name>
cd <project-name>
git checkout <specific-commit-hash>
cd ..

# Update .gitmodules to lock the commit
# Edit .gitmodules to add specific commit reference

# Create initial documentation
mkdir -p ../docs/garden/<project-name>
cp ../docs/garden/templates/capability-sheet.md ../docs/garden/<project-name>/capability-overview.md

# Update garden documentation
# Edit this README.md to include the new project
```

### Documenting Project Capabilities

Use the capability sheet template to systematically document:

- **API Surface**: Public interfaces, data structures, error handling
- **Core Functionality**: Primary features and their implementation patterns
- **Dependencies**: External libraries, system requirements, constraints
- **Quality Metrics**: Test coverage, documentation completeness, code quality
- **Licensing**: License compatibility, attribution requirements
- **Adoption Assessment**: Complexity, value, integration effort estimates

### Feature Adoption Process

1. **Select Feature**: Choose minimal, high-value capability from capability sheet
2. **Design Contract**: Create behavior/protocol definition in appropriate `lib/` directory
3. **Implement Adapter**: Build clean interface with comprehensive tests
4. **Validate Quality**: Ensure passes `mix precommit` and all quality gates
5. **Document Adoption**: Update provenance log and relevant ADRs

## Garden Commands

### Documentation and Analysis

```bash
# Create capability sheet for garden project
just garden-document <project> <capability>

# Assess adoption readiness and complexity
just garden-assess <capability>

# Validate garden isolation (no runtime dependencies)
just garden-validate <project>
```

### Quality Assurance

```bash
# Standard quality gates apply to all garden adoptions
just precommit              # Mandatory validation before any commit
just docs --strict          # Documentation compliance validation
just sync-docs              # README synchronization
```

### Provenance and Compliance

```bash
# Verify complete attribution documentation
just garden-provenance-check

# Validate license compatibility
just garden-license-audit

# Update ADRs for garden adoptions
just adr-update "Garden adoption: <feature-name>"
```

## Quality Standards

All garden adoptions must meet the same rigorous standards as native development:

### Technical Requirements

- **✅ Comprehensive Testing**: Unit tests, doctests, property-based tests
- **✅ Full Documentation**: Rich `@moduledoc`, typespecs, usage examples
- **✅ Error Handling**: Proper error types, fault tolerance, graceful degradation
- **✅ Telemetry Integration**: Metrics, logging, observability
- **✅ OTP Compliance**: Supervision, lifecycle management, state handling

### Process Requirements

- **✅ Contract-First Design**: Clean behavior/protocol boundaries
- **✅ Adapter Pattern**: No direct garden code in runtime
- **✅ Provenance Documentation**: Complete origin and licensing attribution
- **✅ ADR Integration**: Architectural decisions documented and cross-referenced
- **✅ CI Validation**: Garden exclusion rules maintained

## Current Garden Projects

### 🌱 Code-Weaver

- **Repository**: [korczis/code-weaver](https://gitlab.com/korczis/code-weaver)
- **Status**: 🌱 **Seedling** - Recently added, under initial study
- **Primary Language**: Elixir
- **Focus**: Language Server Protocol (LSP) implementation for Elixir with code intelligence
- **Key Value**: Advanced code analysis, LSP patterns, and developer tooling approaches
- **Commit**: 3a5b65e (locked)
- **Branches**: master (1 branch)

### 🌱 Comtesse

- **Repository**: [korczis/comtesse](https://gitlab.com/korczis/comtesse)
- **Status**: 🌱 **Seedling** - Recently added, under initial study
- **Primary Language**: Rust
- **Focus**: Evidence-based commit analysis with deterministic, non-hallucinating metrics
- **Key Value**: Methodological principles for reliable, auditable code analysis
- **Commit**: 647c481 (locked)
- **Branches**: main (1 branch)

### 🌱 Crisstal

- **Repository**: [korczis/crisstal](https://gitlab.com/korczis/crisstal)
- **Status**: 🌱 **Seedling** - Recently added, under initial study
- **Primary Language**: Elixir/Phoenix
- **Focus**: Phoenix application with specialized functionality (requires analysis)
- **Key Value**: Phoenix patterns and implementation strategies
- **Commit**: f60bf0a (locked)
- **Branches**: master, main, refactoring (3 branches)

### 🌱 Duckless

- **Repository**: [korczis/duckless](https://gitlab.com/korczis/duckless)
- **Status**: 🌱 **Seedling** - Recently added, under initial study
- **Primary Language**: Elixir
- **Focus**: REST API for Forex providers with multiple data sources
- **Key Value**: API integration patterns, multi-source data aggregation, financial data handling
- **Commit**: 83900a4 (locked)
- **Branches**: develop, develop-backup, ecto, live-assets, live-view, master, phoenix, platform, refactor, release, tailwind, tailwind2, ui (12 branches)

### 🌱 Happ

- **Repository**: [korczis/happ](https://gitlab.com/korczis/happ)
- **Status**: 🌱 **Seedling** - Recently added, under initial study
- **Primary Language**: Multiple (Polyglot)
- **Focus**: Multi-language learning application with FFI and interoperability
- **Key Value**: Language interop patterns, FFI techniques, polyglot architecture
- **Commit**: 57badfe (locked)
- **Branches**: master, auth-integration-prototype, auth-integration-prototype-refactor, demo/map, example-display-alert, wasm, wib-sign-in, wip (8 branches)

### 🌱 Hiram

- **Repository**: [korczis/hiram](https://gitlab.com/korczis/hiram)
- **Status**: 🌱 **Seedling** - Recently added, under initial study
- **Primary Language**: Elixir
- **Focus**: Platform for automated algorithmic cryptocurrency trading
- **Key Value**: Financial trading algorithms, real-time data processing, distributed systems
- **Commit**: 7bba62b (locked)
- **Branches**: master, behaviours, couchbase, duckless, github/fork/zsvoboda/master, papertrail-logging, protocol-and-strategy, release, strategy, tooling, unification (11 branches)

### 🌱 Hydra

- **Repository**: [korczis/hydra](https://gitlab.com/korczis/hydra)
- **Status**: 🌱 **Seedling** - Recently added, under initial study
- **Primary Language**: Elixir
- **Focus**: Elixir application with Docker and PostgreSQL integration
- **Key Value**: Infrastructure patterns, database integration, deployment strategies
- **Commit**: 319ee51 (locked)
- **Branches**: master (1 branch)

### 🌱 Past

- **Repository**: [korczis/past](https://gitlab.com/korczis/past)
- **Status**: 🌱 **Seedling** - Recently added, minimal project
- **Primary Language**: Unknown (requires analysis)
- **Focus**: Unknown (requires detailed analysis)
- **Key Value**: To be determined through analysis
- **Commit**: 635fa91 (locked)
- **Branches**: main (1 branch)

### 🌱 Platform

- **Repository**: [korczis/platform](https://gitlab.com/korczis/platform)
- **Status**: 🌱 **Seedling** - Recently added, requires analysis
- **Primary Language**: Unknown (requires analysis)
- **Focus**: Platform project with HashiCorp Nomad integration
- **Key Value**: Platform architecture, deployment automation, infrastructure patterns
- **Commit**: bc3ba7d (locked)
- **Branches**: main, korczis/phx-gen-auth, korczis/rework, smart-umbrella (4 branches)

### 🌱 Prismatic

- **Repository**: [korczis/prismatic](https://gitlab.com/korczis/prismatic)
- **Status**: 🌱 **Seedling** - Recently added, **critical reference architecture**
- **Primary Language**: Elixir/Phoenix
- **Focus**: Original cognitive architecture framework with BEAM VM introspection
- **Key Value**: Foundational reference for Sig's architectural decisions and patterns
- **Commit**: fc5288c (locked)
- **Branches**: master, legacy/llm (2 branches)

### 🌱 Prismatic-Legacy

- **Repository**: [korczis/prismatic-legacy](https://gitlab.com/korczis/prismatic-legacy)
- **Status**: 🌱 **Seedling** - Recently added, **high strategic value**
- **Primary Language**: Unknown (comprehensive analysis needed)
- **Focus**: Legacy cognitive modeling framework with advanced AI features
- **Key Value**: Advanced cognitive profiling, manipulation detection, LLM integration patterns
- **Commit**: a11c79f (locked)
- **Branches**: master, korczis/chat-ui-new, korczis/chat-ui-new-flowbite, korczis/implementation, korczis/next, korczis/refactor, korczis/ui-new, legacy (8 branches)

### 🌱 Prismatic-Scrapper

- **Repository**: [korczis/prismatic-scrapper](https://gitlab.com/korczis/prismatic-scrapper)
- **Status**: 🌱 **Seedling** - Recently added, under initial study
- **Primary Language**: Unknown (requires analysis)
- **Focus**: Data scraping functionality for Prismatic ecosystem
- **Key Value**: Web scraping patterns, data extraction techniques
- **Commit**: 24fee74 (locked)
- **Branches**: main (1 branch)

### Project Status Legend

- 🌱 **Seedling**: Recently added, under initial study
- 📋 **Documented**: Capability sheets completed, adoption assessment complete
- 🔄 **Active Adoption**: Features currently being transferred
- ✅ **Harvested**: Valuable features successfully adopted
- 📚 **Reference**: Retained for study and inspiration only

## Non-Negotiable Rules

- ❗ **ZERO runtime dependencies** on garden code
- ❗ **Contract-first adoption** - no direct code copying
- ❗ **Quality equivalence** - same standards as native development
- ❗ **Full provenance tracking** - complete attribution and licensing
- ❗ **Alpine methodology** - small, safe, documented steps
- ❗ **CI exclusion enforcement** - garden code never compiled or tested

## References

- [ADR-0008: Garden Read-Only Legacy Integration](../docs/adrs/adr-0008-garden-read-only-legacy-integration.md) - Complete technical specification
- [Project Instructions](../PROJECT_INSTRUCTIONS.md) - Garden workflow integration
- [System Instructions](../SYSTEM_INSTRUCTIONS.md) - Garden constraints and rules
- [Agents Guidelines](../AGENTS.md) - Garden usage for agents

---

**The garden enables us to grow valuable functionality from proven solutions while maintaining the disciplined cultivation practices that ensure the health and integrity of our cognitive architecture.**
