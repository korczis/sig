# 🛠️ Mix Tasks & Development Utilities

This directory contains custom Mix tasks that enhance the Prismatic development workflow, providing automation, validation, and maintenance utilities aligned with the project's architecture decisions.

## Architecture Decision Record (ADR) Foundation

This subsystem implements development tooling requirements from:

- [`ADR-0001`](../../docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions (traceability, reproducible artifacts, automated validation)
- [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) — Project Instructions & Workflow (alpine-climbing methodology, metrics tracking)

**Development Workflow Integration**: All tasks support the alpine-climbing workflow by providing validation, metrics, and traceability tools that ensure architectural consistency throughout the development lifecycle.

---

## 📋 Overview

The Mix tasks in this directory provide:

- **ADR Management**: Validation and cross-referencing of Architecture Decision Records
- **Development Workflow**: Tools supporting the alpine-climbing methodology
- **Quality Assurance**: Automated checks for architectural consistency
- **Documentation Maintenance**: Cross-reference validation and synchronization
- **Project Automation**: Custom tasks for common development operations

---

## 🏗️ Directory Structure

```
lib/mix/
├── README.md              # This documentation file
└── tasks/
    ├── adr/
    │   └── validate.ex     # ADR validation and cross-referencing
    ├── archive/
    │   └── changes.ex      # Generate archived change reports (ADR-0009)
    ├── docs/
    │   ├── validate.ex     # Documentation validation and compliance
    │   └── sync.ex         # Documentation synchronization
    ├── env/
    │   └── check.ex        # Environment configuration validation
    ├── naming/
    │   └── validate.ex     # File and module naming validation
    ├── check/
    │   ├── quick.ex        # Fast quality checks
    │   └── all.ex          # Comprehensive quality validation
    ├── precommit.ex           # Comprehensive pre-commit validation
    └── hooks.ex               # Git hooks installation and management (planned)
```

### Task Organization Principles

**Naming Conventions** (following Elixir/Mix standards):

- Task modules: `Mix.Tasks.{Namespace}` (e.g., `Mix.Tasks.Adr`)
- File names: `{namespace}.ex` (e.g., `adr.ex`)
- Command format: `mix {namespace}.{action}` (e.g., `mix adr.validate`)

**Module Structure** (following [`ADR-0001`](../../docs/adrs/adr-0001-core-system-instructions.md) requirements):

- Rich `@moduledoc` with purpose, usage examples, and ADR references
- Clear `@shortdoc` for Mix help integration
- Comprehensive function documentation with examples
- Error handling with informative messages

## 📚 Implemented Mix Tasks

### ADR Management Tasks (`mix adr.*`)
- `mix adr.validate` ✅ - Validate all ADR cross-references and compliance

### Documentation Tasks (`mix docs.*`)
- `mix docs.validate` ✅ - Checks that every relative link in the Markdown resolves (fails on a broken one; `--strict` also fails on links into git-ignored paths)
- `mix docs.sync` ✅ - Check that each README's contents section (between
  `<!-- contents:begin -->` and `<!-- contents:end -->`) lists its directory; `--fix`
  rewrites the sections
- Both are ported to Rust (port wave 4): `sig docs links`, `sig docs contents` and
  `sig docs check` (both at once), with the same output; see
  [crates/README.md](../../crates/README.md). The mix tasks stay until Elixir retires.

### Development Workflow Tasks
- `mix archive.changes` ✅ - Generate archived change reports (ADR-0009 compliant)
- `mix env.check` ✅ - Environment configuration validation (ported to Rust:
  `sig dev doctor --env`, contract in `share/dev/environment.yaml`)
- `mix precommit` ✅ - Comprehensive pre-commit validation pipeline

### Quality Assurance Tasks
- `mix naming.validate` ✅ - File and module naming convention validation
- `mix node.validate` ✅ - Every Dockerfile, CI job and `assets/package.json` uses the Node.js of `.node-version` (`--runtime` also checks the local `node`)
- `mix validate` ✅ - Runs every validation task above (`adr`, `naming`, `node`); `mix precommit` runs it with `--staged-only`
- `mix check.quick` ✅ - Fast quality checks for development
- `mix check.all` ✅ - Comprehensive quality validation mirroring CI

### OSINT Provider Tasks (`mix osint.*`)
- `mix osint.generate_providers` ✅ - Regenerate (`--check` in CI), preview or create the
  provider stubs from `Sig.OSINT.ProviderGenerator`; never touches a hand-written provider
- `mix osint.validate_providers --strict` ✅ - Check every provider against the provider
  contract (metadata keys, `provider_info/0`, unique ids, no fabricated results, stub contract)

### Site Tasks (`mix site.*`)
- `mix site.build` ✅ - Build the static GitHub Pages site (production, `.ai/repo/adrs/0003`)
  into `_site/` with `Sig.Site`: landing with derived numbers, provider catalogue and
  `providers.json`, `openapi.json` with Swagger UI, rendered ADRs, the ExDoc output (run
  `mix docs` first), the `sig_core.wasm` demo, `revision.txt`. `--base /` for a local server
  (`python3 -m http.server -d _site 8099`), `--out DIR`, `--docs DIR`. Needs `yarn install` in
  `assets/`, Rust with the `wasm32-unknown-unknown` target and Node. Fails on any broken
  internal link outside the ExDoc output; `.github/workflows/pages.yml` runs it on main.

### Planned Tasks
- `mix hooks.*` 📋 - Git hooks installation and management
- `mix blackboard.*` 📋 - Blackboard system utilities
- `mix agents.*` 📋 - Agent management and coordination tools

---

## 🔍 ADR Management Tasks (`mix adr.*`)

The ADR management suite provides comprehensive tools for maintaining Architecture Decision Record consistency across the project.

### Available Commands

#### `mix adr.validate`

**Purpose**: Validate all ADR references across project documentation
**Usage**: Ensures architectural consistency by checking that all ADR references point to existing, valid ADRs

```bash
# Validate all ADR cross-references
mix adr.validate

# Example output (success):
🔍 Validating ADR references across documentation...
✅ All ADR references are valid!

# Example output (issues found):
🔍 Validating ADR references across documentation...
❌ Found 2 ADR reference issues:
  - README.md: Invalid ADR reference ADR-0006
  - lib/blackboard/README.md: Invalid ADR reference ADR-0007
```

**Integration Points**:

- **CI/CD**: The `elixir` job of [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml) runs `mix adr.validate --strict` to prevent architectural drift
- **Git Hooks**: Suitable for pre-commit validation (planned for future development environment standards)
- **Development Workflow**: Supports [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) traceability requirements

#### `mix adr.list`

**Purpose**: Display all ADRs with their current status
**Usage**: Provides quick overview of architectural decisions and their implementation status

```bash
# List all ADRs with status
mix adr.list

# Example output:
📋 Architecture Decision Records:
  ✅ ADR-0000: Template (Accepted)
  ✅ ADR-0001: Core System Instructions (Accepted)
  ✅ ADR-0002: Project Instructions & Workflow (Accepted)
  ✅ ADR-0003: Traits vs Modalities Design (Accepted)
  ✅ ADR-0004: Replay & Scoring Engine (Accepted)
  ✅ ADR-0005: LLM Client Architecture (Accepted)
  📋 Development Environment Standards (Planned)
  📋 Blackboard Architecture (Planned)
```

**Status Icons**:

- ✅ **Accepted**: Decision approved and implementation may proceed
- 🔄 **Proposed**: Under review or planned
- ⚠️ **Deprecated**: No longer recommended but not yet replaced
- 🔄 **Superseded**: Replaced by newer ADR

---

## 🔧 Development Workflow Integration

### Alpine-Climbing Methodology Support

The Mix tasks support the [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) alpine-climbing workflow:

**Alignment Phase**:

- `mix adr.list` - Review current architectural decisions

**Implementation Phase**:

- `mix adr.validate` - Ensure architectural consistency during development

**Verification Phase**:

- `mix adr.validate` - Validate that implementations align with ADRs

### Integration with Other Tools

**Git Hooks** (planned):

```bash
# Pre-commit hook integration
mix adr.validate || exit 1
```

**CI/CD Pipeline**:

```yaml
# .github/workflows/ci.yml, job `elixir`
- name: ADRs
  run: mix adr.validate --strict
```

**Development Aliases** (add to [`mix.exs`](../../mix.exs)):

```elixir
defp aliases do
  [
    "check.all": [
      "format --check-formatted",
      "compile --warnings-as-errors",
      "adr.validate",
      "test",
      "dialyzer"
    ]
  ]
end
```

---

## 📊 Task Implementation Details

### Error Handling Strategy

**Graceful Degradation**:

- Tasks continue execution when non-critical files are missing
- Clear error messages with actionable guidance
- Exit codes appropriate for CI/CD integration
- A failing task ends with `Mix.raise/1` (a usage or lookup error) or `exit({:shutdown, 1})`
  (a check that failed), never `System.halt/1`. Both give a non-zero exit status, and neither
  stops the VM of a test run or an IEx session that called the task. `mix llm.health`,
  `mix llm.test`, `mix llm.models` and `mix tunnel.start` follow this; tasks that still
  call `System.halt/1` cannot be tested in-process.
- `mix tunnel.start` finds `npx` through `config :sig, Mix.Tasks.Tunnel.Start, npx: path`
  (default `"npx"`), which is how its test runs it without opening a public tunnel.

**Validation Approach**:

- Regex-based ADR reference detection: `/ADR-\d+/i`
- Case-insensitive matching with uppercase normalization
- File existence validation for referenced ADRs

### Performance Considerations

**File Processing**:

- Efficient file system traversal using `Path.wildcard/2`
- Lazy evaluation for large documentation sets
- Memory-efficient processing of file contents

**Caching Strategy** (future enhancement):

- ADR metadata caching for repeated operations
- Incremental validation based on file modification times

---

## 🎯 Future Enhancements

### Planned Tasks (Development Environment Standards)

#### `mix hooks.install`

**Purpose**: Install git hooks for development workflow automation
**Status**: Planned in development environment standards

#### `mix adr.create`

**Purpose**: Generate a new ADR from the template with the next free number
**Usage**: `mix adr.create "Title" [--status accepted] [--tags a,b] [--impact high]
[--dry-run]`; without a title it prints its help. An invalid option or a failed write raises
`Mix.Error` (a non-zero exit) instead of halting the VM, so tests run it in-process.

#### `mix adr.supersede`

**Purpose**: Create superseding ADR and update cross-references
**Status**: Advanced workflow automation

### Integration Opportunities

**Documentation Generation**:

- Automatic ADR index generation
- Cross-reference matrix generation
- Architectural dependency graphs

**Workflow Automation**:

- Alpine-climbing phase validation
- Metrics collection and reporting
- Automated alignment summary generation

---

## 🔗 Related Documentation

### Core Systems

- [Project Instructions](../../docs/root/PROJECT_INSTRUCTIONS.md) - Alpine-climbing workflow methodology
- [System Instructions](../../docs/root/SYSTEM_INSTRUCTIONS.md) - Core development constraints and rules
- [Documentation Standards](../../docs/root/DOCUMENTATION_STANDARDS.md) - Cross-referencing and formatting standards

### Architecture Decisions

- [`ADR-0001`](../../docs/adrs/adr-0001-core-system-instructions.md) - Core System Instructions (foundational rules)
- [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) - Project Instructions & Workflow (alpine methodology)
- **Development Environment Standards** - Planned ADR to formalize development tools and workflow

### Development Tools

- [Agent Rules](../../AGENTS.md) - Development guidelines and standards

---

## 🚀 Quick Start

### Basic Usage

```bash
# Validate all ADR references
mix adr.validate

# List all ADRs with status
mix adr.list
```

### Integration with Development Workflow

```bash
# Full development check (when aliases are configured)
mix check.all

# Manual comprehensive check
mix format --check-formatted && \
mix compile --warnings-as-errors && \
mix adr.validate && \
mix test
```

### Troubleshooting

**Common Issues**:

1. **Task not found**: Ensure the task file is compiled

   ```bash
   mix compile
   mix adr.validate
   ```

2. **Invalid ADR references**: Update documentation to use correct ADR IDs

   ```bash
   mix adr.list  # See available ADRs
   # Update references in flagged files
   ```

3. **File access errors**: Ensure proper permissions on documentation files
   ```bash
   chmod -R 644 docs/ *.md lib/**/*.md
   ```

---

## 📈 Success Metrics

**Validation Coverage**:

- 100% of markdown files scanned for ADR references
- Zero invalid ADR references in documentation
- Complete cross-reference mapping maintained

**Development Workflow**:

- ADR validation integrated into CI/CD pipeline
- Pre-commit hooks prevent architectural drift
- Automated detection of documentation inconsistencies

**Architectural Consistency**:

- All documentation properly cross-references relevant ADRs
- Impact analysis available for ADR changes
- Systematic approach to documentation maintenance

---

_The Mix tasks subsystem ensures architectural consistency and supports the alpine-climbing development methodology established in the Prismatic project's foundational ADRs._
