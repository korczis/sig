# Agent Rules Standard (AGENTS.md)

This document defines the **agent rules and guidelines** for the Sig project - a Prismatic Phoenix multi-agent LLM system. All agents (human developers and LLM agents) must follow these standards to ensure consistency with the established architecture decisions.

## Architecture Decision Record (ADR) Compliance

This document implements and enforces the following ADRs:

- [`ADR-0001`](docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions (non-negotiable rules, no fabrication, Elixir-first approach)
- [`ADR-0002`](docs/adrs/adr-0002-project-instructions-and-workflow.md) — Project Instructions & Workflow (alpine-climbing methodology)
- [`ADR-0003`](docs/adrs/adr-0003-traits-vs-modalities.md) — Traits vs Modalities Design
- [`ADR-0004`](docs/adrs/adr-0004-replay-and-scoring-engine.md) — Replay & Scoring Engine
- [`ADR-0005`](docs/adrs/adr-0005-llm-client-architecture.md) — LLM Client Architecture

## Project Guidelines

**Development Workflow**: All work must follow the alpine-climbing workflow established in [`ADR-0002`](docs/adrs/adr-0002-project-instructions-and-workflow.md):

- Small, safe, sequential steps
- Alignment Summary → Report → Implementation → Verification → Reflection
- No code until aligned

**Core Constraints**: All implementations must adhere to [`ADR-0001`](docs/adrs/adr-0001-core-system-instructions.md):

- No fabrication of external modules (`Prismatic.*`, `Alaigned.*`, `Kuzu.*`, `Meilisearch.*`)
- Elixir-first approach with OTP/LiveView
- Rich @moduledoc for LLM agent compatibility
- Reproducible, self-contained artifacts

**Technical Standards**:

- **MANDATORY**: Always use `mix compile --strict --all --force --warnings-as-errors` for ALL compilation
- **MANDATORY**: Run `mix precommit` before EVERY commit - MUST NOT commit when precommit fails
- **MANDATORY**: `mix precommit` runs the staged-file subset of the gates in `.github/workflows/ci.yml`; CI runs every gate and the whole suite
- **MANDATORY**: ALL Mix tasks MUST use dot notation (e.g., `mix adr.validate` NOT `mix adr validate`)
- **MANDATORY**: One module per file for ALL Mix task subcommands - NO monolithic task modules
- **MANDATORY**: File naming conventions enforced by `mix naming.validate` in precommit pipeline
- **MANDATORY**: Documentation synchronization - ALL code changes MUST update corresponding README.md files
- **MANDATORY**: PLAN.md synchronization - ALL feature/status changes MUST update project coordination
- **MANDATORY**: ADR synchronization - ALL architectural decisions MUST create/update relevant ADRs
- **MANDATORY**: Cross-reference validation - ALL documentation links MUST be validated before commits
- **MANDATORY**: Critical API endpoint no-regression testing - OpenAPI/Swagger endpoints MUST never regress
- Use the already included and available `:req` (`Req`) library for HTTP requests, **avoid** `:httpoison`, `:tesla`, and `:httpc`. Req is included by default and is the preferred HTTP client for Phoenix apps

## Deployment & Testing Standards (MANDATORY)

**Feature Branch Workflow** (CI: `.github/workflows/ci.yml` on every pull request and branch push):

- **MANDATORY**: ALL work MUST be done on feature branches following naming convention: `type/description`
  - Valid types: `feature/`, `fix/`, `hotfix/`, `docs/`, `refactor/`, `test/`, `chore/`
  - Examples: `feature/new-osint-provider`, `fix/route-coverage`, `docs/adr-updates`
- **MANDATORY**: Feature branches MUST pass ALL automated tests before merge consideration
- **MANDATORY**: Each feature branch triggers comprehensive validation pipeline
- **MANDATORY**: Pull requests MUST receive automated merge-readiness verification

**Testing Requirements** (ENFORCED by CI/CD):

- **MANDATORY**: ALL routes MUST have corresponding tests. `mix routes.test_coverage
  --check-coverage` maps every route to the tests that request it, lists the rest, and
  fails below its threshold (74.7% of routes when it was introduced); the threshold may
  only rise, and a new route ships with a test that requests it
- **MANDATORY**: Smoke tests MUST pass on every commit - validates all critical endpoints
- **MANDATORY**: Every ADR MUST have corresponding test files following naming conventions:
  - `test/adr/adr_NNNN_title_test.exs` - Main ADR validation tests
  - `test/adr/integration/adr_NNNN_integration_test.exs` - Integration tests
  - `test/adr/compliance/adr_NNNN_compliance_test.exs` - Compliance verification
- **MANDATORY**: ADR-code synchronization MUST be validated: `mix adr.test_sync --validate-all`
- **MANDATORY**: OSINT providers MUST be validated: `mix osint.validate_providers`
- **MANDATORY**: Test results and coverage come from CI, not from the app: the `elixir` job
  of `.github/workflows/ci.yml` runs the suite against a Postgres service and keeps the
  Cobertura coverage as the `coverage` artifact. No image runs the suite (it needs Postgres),
  so the app serves no test or coverage page (ADR-0052, amended)

**Deployment Pipeline** (AUTOMATED):

- **MANDATORY**: No secret, token, credential or private value in any commit: the public history
  cannot be taken back. The `privacy` job of `.github/workflows/ci.yml` runs gitleaks over the full
  history with `.gitleaks.toml` (an allowlist of fake placeholders, by exact file and value); run
  `gitleaks git --redact --log-opts=--all .` before a push (rule `project.no-private-data-public`)
- **MANDATORY**: Only `main` deploys, to GitHub Pages (`https://korczis.github.io/sig/`), through `pages.yml` behind `ci.yml`; the Phoenix app has no host while Fly.io is dormant
- **MANDATORY**: Deployment MUST pass comprehensive test suite (unit, integration, smoke, performance)
- **MANDATORY**: Post-deployment smoke tests MUST verify production functionality
- **MANDATORY**: The pipeline that deploys a commit keeps its test reports and coverage
  analysis as CI artifacts
- **MANDATORY**: Failed deployments MUST prevent production updates

**Quality Gates** (AUTOMATED ENFORCEMENT):

- **MANDATORY**: Code formatting: `mix format --check-formatted`
- **MANDATORY**: Code quality: `mix credo --strict`
- **MANDATORY**: Security audit: `mix deps.audit && mix hex.audit`
- **MANDATORY**: Performance regression tests for API endpoints
- **MANDATORY**: Route coverage analysis: all routes MUST be tested
- **MANDATORY**: ADR compliance validation: all decisions MUST be tested

**Garden (Read-Only Legacy Integration) Guidelines**: Following [`ADR-0008`](docs/adrs/adr-0008-garden-read-only-legacy-integration.md):

- **Read-Only Policy**: Garden code in `garden/` directory is **NEVER executed in runtime** - exists solely for study and inspiration
- **Zero Runtime Dependencies**: **FORBIDDEN** to import or reference any code from `garden/` in production code
- **Contract-First Adoption**: All feature transfers MUST use behavior/protocol definitions and adapters in `lib/`
- **Quality Equivalence**: Adopted features MUST meet identical standards as native code (tests, docs, typespecs, telemetry)
- **Alpine Methodology**: All garden adoptions follow the same disciplined workflow as new development
- **Full Provenance**: Complete documentation of origin, licensing, and adoption decisions required
- **CI Exclusion**: Garden code MUST be excluded from compilation, testing, and build processes
- **Alphabetical Order**: All garden project listings MUST maintain alphabetical order in documentation

## 🚨 CRITICAL Commit Process Guidelines

**MANDATORY COMMIT PROCESS**: When any user (human or agent) requests a "Commit" action, ALL agents MUST follow this strict process:

### 📋 Required Documentation Review

**BEFORE making ANY commits**, agents MUST explicitly review and follow ALL relevant documentation:

- **[README.md](README.md)** - Project overview, setup, and workflow guidelines
- **[AGENTS.md](AGENTS.md)** - This file with complete agent rules and standards
- **[ADR-0002](docs/adrs/adr-0002-project-instructions-and-workflow.md)** - Alpine-climbing methodology and workflow
- **[ADR-0009](docs/adrs/adr-0009-mix-task-architecture-dot-notation.md)** - Mix task architecture and dot notation requirements
- **[MVP.md](MVP.md)** - Current project plan and coordination guidelines
- **Any relevant ADRs** for the specific changes being made

### 🔄 Atomic Commit Methodology

**MANDATORY PROCESS**:

1. **File-by-File Commits**: MUST commit each logical file or related group of files separately
2. **Conventional Commits**: MUST follow conventional commit format: `type: description`
3. **Sequential Processing**: MUST commit in logical dependency order
4. **Semantic Consistency**: Each commit MUST represent a single, complete logical change

**Conventional Commit Types (MANDATORY)**:

- `feat:` - New feature
- `fix:` - Bug fix
- `docs:` - Documentation changes
- `refactor:` - Code refactoring without functionality change
- `chore:` - Maintenance tasks, tooling changes
- `test:` - Adding or updating tests
- `perf:` - Performance improvements
- `style:` - Code style changes (formatting, etc.)

### 🛡️ Pre-Commit Validation (NON-NEGOTIABLE)

**BEFORE EVERY COMMIT**:

```bash
mix precommit  # MUST pass - no exceptions
```

**If precommit fails**:

- MUST fix ALL issues before committing
- MUST NOT bypass or ignore validation failures
- MUST ensure compliance with all quality gates

### 📝 Commit Message Standards

**MANDATORY FORMAT**:

```
type: brief description (50 chars max)

Extended description explaining:
- WHY the change is needed
- WHAT the change accomplishes
- HOW it relates to project objectives
- Any BREAKING CHANGES (if applicable)

Related: #issue-number, ADR-XXXX, etc.
```

**Breaking Changes**:

- MUST include `BREAKING CHANGE:` footer
- MUST explain migration path
- MUST update relevant documentation

### 📄 Documentation Synchronization Requirements (MANDATORY)

**BEFORE EVERY COMMIT**: All agents MUST ensure documentation synchronization:

- **README.md Updates**: Any code/structure changes MUST update corresponding directory README files
- **MVP.md Synchronization**: Feature additions or status changes MUST update current project coordination and development status
- **ADR Updates**: Architectural decisions MUST create new ADRs or update existing ones
- **Cross-Reference Validation**: All internal links and references MUST be validated and updated
- **Changelog Integration**: Conventional commits MUST trigger appropriate changelog generation

**Documentation Synchronization Commands**:

```bash
# MANDATORY synchronization validation before commit
mix docs.sync --check        # Validate README synchronization
mix docs.validate --strict   # Complete documentation validation
mix adr.validate --strict    # ADR compliance and cross-reference validation

# Automatic synchronization when needed
mix docs.sync --update       # Force synchronization of all README files
just sync-docs              # Comprehensive README synchronization via Justfile
```

### ❌ Forbidden Practices

**NEVER DO THESE**:

- Bulk commits with unrelated changes
- Generic commit messages like "updates" or "fixes"
- Committing without running `mix precommit`
- Bypassing validation failures
- Using space notation in Mix commands
- Ignoring documentation requirements
- Skipping breaking change documentation
- Making code changes without updating corresponding README files
- Leaving MVP.md outdated after feature/status changes
- Creating architectural changes without ADR documentation
- Committing with broken cross-references or invalid documentation links
- Bypassing documentation synchronization validation

## Environment and Development Setup

**Environment Management**: All development must use the comprehensive environment system:

- Use direnv for automatic environment variable management
- Create `.envrc.local` from `.envrc.example` for personal configuration
- Never commit secrets - keep all sensitive data in gitignored files
- Run `mix env.check` to validate environment setup
- Use `env_info` to display current configuration

**Essential Agent Commands**: All agents MUST use these standardized commands:

- `mix precommit` - **MANDATORY before EVERY commit** - the staged-file subset of the CI gates
- `mix compile --strict --all --force --warnings-as-errors` - **MANDATORY for ALL compilation**
- `mix validate` - runs every validation task (`adr.validate`, `naming.validate`, `node.validate`); `mix precommit` runs it with `--staged-only`
- `mix adr.validate --strict` - **MANDATORY ADR validation** (dot notation required)
- `mix docs.validate --strict` - **MANDATORY documentation validation** (dot notation required)
- `mix naming.validate` - **MANDATORY file naming validation** (dot notation required)
- `mix version.current` - **Show current version** (dot notation required)

**ZERO TOLERANCE POLICY**: MUST NOT commit anything when `mix precommit` is not passing

## 🚫 CRITICAL API No-Regression Policy

**MANDATORY**: Critical API endpoints MUST never regress and MUST always be functional. The following endpoints are considered CRITICAL for system operations:

### Critical Endpoints (ZERO REGRESSION TOLERANCE)

- `/api/openapi.json` - OpenAPI specification JSON (< 1 second response time)
- `/api/swagger` - Swagger UI interface (< 2 seconds response time)  
- `/api/health` - System health check endpoint
- `/api/health/ready` - Readiness probe for deployment platforms
- `/api/health/live` - Liveness probe for runtime monitoring
- All documented API endpoints in the OpenAPI specification

### No-Regression Testing Requirements

**MANDATORY TESTING**: The following test suite MUST always pass:

```bash
# CRITICAL: These tests MUST never fail
MIX_ENV=test mix test test/sig_web/controllers/openapi_critical_test.exs --exclude integration
```

**Test Coverage Requirements**:
- OpenAPI JSON endpoint functionality and response time
- Swagger UI loading and content validation
- All API endpoints accessibility and schema compliance
- Concurrent request handling for production reliability
- Performance benchmarks for response times

**Enforcement**:
- CI/CD pipeline MUST fail if any critical endpoint test fails
- No deployment MUST proceed with failing critical endpoint tests
- All changes affecting API controllers MUST run critical endpoint tests
- Performance regressions beyond defined thresholds MUST block releases

### API Documentation Standards

**MANDATORY**: All API changes MUST maintain:
- Complete OpenAPI 3.0 specification compliance
- Rich examples and documentation for all endpoints
- Schema validation for all request/response bodies
- Consistent error response formats
- Forward compatibility with GraphQL integration

## 🚨 CRITICAL Mix Task Requirements

**NON-NEGOTIABLE**: All Mix tasks MUST follow these patterns:

### Correct Dot Notation (MANDATORY)

```bash
# ADR Management
mix adr.validate --strict
mix adr.create "Title"
mix adr.list

# Documentation
mix docs.validate --strict
mix docs.sync --check

# File Naming
mix naming.validate
mix naming.fix
mix naming.report

# Version Management
mix version.current
mix version.bump patch

# All other tasks follow same pattern
```

### Forbidden Space Notation (WILL CAUSE BUILD FAILURES)

```bash
# NEVER USE THESE - BUILD WILL FAIL
mix adr validate        # ❌ FORBIDDEN - Use mix adr.validate
mix docs validate       # ❌ FORBIDDEN - Use mix docs.validate
mix naming validate     # ❌ FORBIDDEN - Use mix naming.validate
mix version current     # ❌ FORBIDDEN - Use mix version.current
```

## 🚀 Automated Git Workflow (ADR-0038)

**MANDATORY**: All git operations MUST use the automated workflow system established in [`ADR-0038`](docs/adrs/adr-0038-automated-git-workflow-with-tagging.md):

### Automated Commit Process

```bash
# MANDATORY git workflow (replaces manual git commits)
mix git.commit                  # Atomic conventional commits with validation
mix git.commit --interactive    # Interactive review mode
mix git.commit --dry-run       # Preview commits without creating
```

**Features**:
- Automatic file grouping by logical change type
- Conventional commit message generation
- Pre-commit validation for each atomic commit (`mix precommit`)
- Interactive mode for manual review and editing
- Prevents commits that fail validation

### Automated Push with Semantic Tagging

```bash
# MANDATORY push workflow (replaces manual git push)
mix git.push.tag                # Push with auto-calculated semantic version
mix git.push.tag --env=dev      # Development release  
mix git.push.tag --env=rc       # Release candidate
mix git.push.tag --env=prod     # Production release
mix git.push.tag --version=1.0.0 # Override version
mix git.push.tag --dry-run      # Preview without pushing
```

**Features**:
- Semantic version calculation from conventional commits
- Automatic tag creation with release notes (only final pushed commit)
- Pre-push validation (tests, precommit, documentation)
- Branch protection and conflict detection
- Environment-specific tagging

### Git Hooks Integration

```bash
# MANDATORY hooks installation
mix git.install.hooks           # Install all recommended hooks
mix git.install.hooks --pre-commit # Install only pre-commit hook
mix git.install.hooks --uninstall  # Remove installed hooks
```

**Features**:
- Pre-commit: Runs `mix precommit` validation
- Pre-push: Comprehensive test suite and validation
- Commit-msg: Validates conventional commit format
- Integration with Mix tooling ecosystem

### UI Integration

**Development Tools Interface**:
- **Route**: `/dev/tools` or `/development-tools`
- **Navigation**: Available in Tools menu → Git Workflow
- **Features**: 
  - Real-time git workflow execution
  - Interactive commit interface
  - Task monitoring and history
  - Git status visualization

### Tagging Convention

```
v{major}.{minor}.{patch}-{environment}
Examples:
- v0.2.4-dev      (development release)
- v0.2.4-rc.1     (release candidate)  
- v0.2.4          (stable release)
- v0.2.4-hotfix.1 (hotfix release)
```

**IMPORTANT**: Only the final pushed commit receives a tag to prevent tag explosion.

### Phoenix v1.8 guidelines

- **Always** begin your LiveView templates with `<Layouts.app flash={@flash} ...>` which wraps all inner content
- The `MyAppWeb.Layouts` module is aliased in the `my_app_web.ex` file, so you can use it without needing to alias it again
- Anytime you run into errors with no `current_scope` assign:
  - You failed to follow the Authenticated Routes guidelines, or you failed to pass `current_scope` to `<Layouts.app>`
  - **Always** fix the `current_scope` error by moving your routes to the proper `live_session` and ensure you pass `current_scope` as needed
- Phoenix v1.8 moved the `<.flash_group>` component to the `Layouts` module. You are **forbidden** from calling `<.flash_group>` outside of the `layouts.ex` module
- Out of the box, `core_components.ex` imports an `<.icon name="hero-x-mark" class="w-5 h-5"/>` component for for hero icons. **Always** use the `<.icon>` component for icons, **never** use `Heroicons` modules or similar
- **Always** use the imported `<.input>` component for form inputs from `core_components.ex` when available. `<.input>` is imported and using it will will save steps and prevent errors
- If you override the default input classes (`<.input class="myclass px-2 py-1 rounded-lg">)`) class with your own values, no default classes are inherited, so your custom classes must fully style the input

## Elixir guidelines

- Elixir lists **do not support index based access via the access syntax**

  **Never do this (invalid)**:

      i = 0
      mylist = ["blue", "green"]
      mylist[i]

  Instead, **always** use `Enum.at`, pattern matching, or `List` for index based list access, ie:

      i = 0
      mylist = ["blue", "green"]
      Enum.at(mylist, i)

- Elixir variables are immutable, but can be rebound, so for block expressions like `if`, `case`, `cond`, etc
  you _must_ bind the result of the expression to a variable if you want to use it and you CANNOT rebind the result inside the expression, ie:

      # INVALID: we are rebinding inside the `if` and the result never gets assigned
      if connected?(socket) do
        socket = assign(socket, :val, val)
      end

      # VALID: we rebind the result of the `if` to a new variable
      socket =
        if connected?(socket) do
          assign(socket, :val, val)
        end

- **Never** nest multiple modules in the same file as it can cause cyclic dependencies and compilation errors
- **Never** use map access syntax (`changeset[:field]`) on structs as they do not implement the Access behaviour by default. For regular structs, you **must** access the fields directly, such as `my_struct.field` or use higher level APIs that are available on the struct if they exist, `Ecto.Changeset.get_field/2` for changesets
- Elixir's standard library has everything necessary for date and time manipulation. Familiarize yourself with the common `Time`, `Date`, `DateTime`, and `Calendar` interfaces by accessing their documentation as necessary. **Never** install additional dependencies unless asked or for date/time parsing (which you can use the `date_time_parser` package)
- Don't use `String.to_atom/1` on user input (memory leak risk)
- Predicate function names should not start with `is_` and should end in a question mark. Names like `is_thing` should be reserved for guards
- Elixir's builtin OTP primitives like `DynamicSupervisor` and `Registry`, require names in the child spec, such as `{DynamicSupervisor, name: MyApp.MyDynamicSup}`, then you can use `DynamicSupervisor.start_child(MyApp.MyDynamicSup, child_spec)`
- Use `Task.async_stream(collection, callback, options)` for concurrent enumeration with back-pressure. The majority of times you will want to pass `timeout: :infinity` as option

## 🔗 Related Documentation

### Core Project Documents

- [README.md](README.md) - Project overview and quick start guide
- [MVP.md](MVP.md) - Project coordination and current status
- [docs/adrs/](https://github.com/korczis/sig/tree/main/docs/adrs) - All architectural decisions and system instructions

### Architecture Decisions

- [`ADR-0001`](docs/adrs/adr-0001-core-system-instructions.md) - Core System Instructions (foundational)
- [`ADR-0002`](docs/adrs/adr-0002-project-instructions-and-workflow.md) - Project Instructions & Workflow (alpine methodology)
- [`ADR-0003`](docs/adrs/adr-0003-traits-vs-modalities.md) - Traits vs Modalities Design
- [`ADR-0004`](docs/adrs/adr-0004-replay-and-scoring-engine.md) - Replay & Scoring Engine
- [`ADR-0005`](docs/adrs/adr-0005-llm-client-architecture.md) - LLM Client Architecture
- [`ADR-0009`](docs/adrs/adr-0009-mix-task-architecture-dot-notation.md) - **CRITICAL** Mix Task Architecture with dot notation (MANDATORY)
- [`ADR-0038`](docs/adrs/adr-0038-automated-git-workflow-with-tagging.md) - **NEW** Automated Git Workflow with Semantic Tagging (MANDATORY)

### Quick Reference Commands

```bash
# MANDATORY Commands (MUST use before every commit)
mix precommit                   # **MANDATORY** - Pre-commit validation (subset of CI)
mix compile --strict --all --force --warnings-as-errors  # **MANDATORY** compilation

# Environment setup
./scripts/setup-env.sh          # Automated setup
mix env.check                   # Validate environment
env_info                        # Show configuration

# Development workflow
mix check.quick                 # Fast development checks (uses strict compilation)
mix check.all                   # Comprehensive validation (mirrors precommit)

# File naming validation (MANDATORY dot notation)
mix naming.validate             # **MANDATORY** - File naming validation
mix naming.validate --fix       # Attempt automatic fixes
mix naming.report               # Generate compliance report
mix naming.validate --staged-only # Validate staged files only (pre-commit)

# Documentation validation and management (MANDATORY dot notation)
mix docs.validate               # Complete documentation validation
mix docs.validate --quick       # Fast documentation validation
mix docs.validate --strict      # Comprehensive documentation validation
mix docs.validate links         # Same check: relative links (external URLs are not fetched)
mix docs.validate --ci          # CI-optimized validation
mix docs.validate --staged-only # Validate only staged files (pre-commit)

# **CRITICAL** Documentation Synchronization (MANDATORY before commits)
mix docs.sync --check           # **MANDATORY** - README synchronization validation
mix docs.sync --update          # Force README synchronization with codebase
just sync-docs                  # Comprehensive README synchronization via Justfile

# ADR management and validation (MANDATORY dot notation)
mix adr.validate                # ADR compliance validation
mix adr.validate --strict       # Strict ADR validation
mix adr.completeness            # ADR completeness analysis
mix adr.cross_ref               # Cross-reference validation
mix adr.create "Title"          # Create new ADR from template
mix adr.list                    # List all ADRs

# Version and release management (MANDATORY dot notation)
mix version.current             # Show current version
mix version.bump patch          # Bump version
mix version.check               # Version consistency check
mix changelog.generate          # Generate changelog
mix release.prepare patch       # Prepare release

# **NEW** Automated Git Workflow (MANDATORY - replaces manual git operations)
mix git.commit                  # **MANDATORY** - Atomic conventional commits with validation
mix git.commit --interactive    # Interactive commit review mode
mix git.commit --dry-run        # Preview commits without creating
mix git.push.tag                # **MANDATORY** - Push with semantic tagging and validation
mix git.push.tag --env=dev      # Development release (v0.2.4-dev)
mix git.push.tag --env=rc       # Release candidate (v0.2.4-rc.1)
mix git.push.tag --env=prod     # Production release (v0.2.4)
mix git.install.hooks           # **MANDATORY** - Install git hooks with Mix integration

# CRITICAL: ALL commands above use MANDATORY dot notation
# FORBIDDEN: Space notation (e.g., "mix adr validate") will cause build failures
# **MANDATORY**: Documentation synchronization MUST be validated before EVERY commit
```

---

_This document ensures all agents (human and LLM) follow consistent development standards aligned with the Sig project's architectural decisions, comprehensive tooling, agent-powered development workflows, alpine-climbing methodology, and **mandatory 100% documentation compliance**._

**Project Status**: Production-ready with comprehensive tooling, agent-powered development, **MANDATORY automated documentation synchronization**
**Repository**: https://github.com/korczis/sig (`git@github.com:korczis/sig.git`)
**Current Version**: 0.2.1
**Documentation Compliance**: 100% validation enforced through CI/CD and pre-commit hooks
**Documentation Synchronization**: **MANDATORY** - All code changes MUST automatically update README.md, MVP.md, ADRs, and cross-references
**Agent Requirements**: All programmatic/agentic changes MUST include comprehensive documentation updates
**Last Updated**: December 19, 2024
<!-- majordomus:begin 4fe564d9100b 294efe4fb028e737 -->
# AGENTS.md

This file is a bootstrap, not the rulebook. Read `README.md` for what this
repository is. The provider-neutral AI context and governance layer lives under
[`.ai/`](.ai/), and everything normative is there.

Before substantive planning, implementation, review or repository mutation:

1. read [`.ai/README.md`](.ai/README.md) and follow its discovery protocol,
2. load the effective rules under `.ai/repo/rules/` and resolve their dependencies,
3. load only the skills, workflows and knowledge the task is about,
4. never load `.ai/local/` implicitly; it is this checkout's own state and not context.

This repository is supervised by Majordomus. Run `majordomus context` before working,
take the task lifecycle from `.ai/repo/workflows/task-lifecycle.md`, and expect `check`
and `finish` to refuse work outside the task's scope. The default profile is
`implementation`; the checkpoint interval it sets is `15m`.

Before working under a path, run `majordomus context resolve <path>` (or read the
`README.md` chain from `.ai/` down to that directory): each document adds to its
ancestors and the nearest one does not replace them. A provider's own nested-file
loading is an optimisation; the Majordomus resolution is what applies.

A capability you add or change has use cases: run `majordomus usecase impact` and the
scenarios it names, and close a coverage gap (`majordomus usecase coverage`) with a use
case that executes, per `.ai/repo/workflows/use-cases.md`; `finish` refuses a required
gap.

Linked git worktrees of this repository live at `<repository>-wt/<branch>` — the primary
checkout's sibling named with `-wt`, then the branch name with its hierarchy kept — derived
from git and never chosen or registered; the primary checkout hosts the trunk. Before
implementing, run `majordomus worktree` to see which branch and worktree you are in and
whether that is where the branch belongs; start new work with `majordomus worktree create
<branch>` and continue in the path it prints; bring a misplaced worktree home with
`majordomus worktree migrate` rather than continuing where you are. `majordomus worktree
guard` refuses a feature branch committed elsewhere wherever the pre-commit hook asks it;
the policy's `enforcement` says whether it does, and `majordomus doctor` proves the wiring.

A `.majordomus/` directory, if one exists, is an optional installation of the tool and not
repository context. Do not duplicate shared rules into this file: it is generated, and a
rule that exists here and nowhere else is a bug.
<!-- majordomus:end -->
