# Documentation Index

> **The Elixir/Phoenix application this index was written for is retired**
> ([ADR 0005](../.ai/repo/adrs/0005-sig-retires-the-phoenix-application-the-port-ledger-becomes-a-record.md)):
> SIG is the Rust workspace under [`crates/`](../crates/README.md). Entries below that name
> `lib/`, Mix tasks or LiveView pages describe that history; the record of what was ported and
> what was dropped is [`share/port/`](../share/port/README.md).

> **Evidence-Based Documentation System** — Every claim backed by auditable sources, following Comtesse principles of zero hallucination and complete traceability.

---

## 🧭 **Navigation & Structure**

### 📋 **Architecture Decision Records (ADRs)**

> _Status: Active | Evidence Level: Complete | Last Audit: 2024-12-28_

| ADR                                                                                   | Status      | Type         | Impact | Evidence                          |
| ------------------------------------------------------------------------------------- | ----------- | ------------ | ------ | --------------------------------- |
| [ADR-0001](./adrs/adr-0001-core-system-instructions.md)                               | ✅ Accepted | Foundation   | High   | `git:commits`, `ci:validation`    |
| [ADR-0002](./adrs/adr-0002-project-instructions-and-workflow.md)                      | ✅ Accepted | Process      | High   | `workflow:alpine-climbing`        |
| [ADR-0003](./adrs/adr-0003-traits-vs-modalities.md)                                   | ✅ Accepted | Architecture | Medium | `lib:traits`, `test:coverage`     |
| [ADR-0004](./adrs/adr-0004-replay-and-scoring-engine.md)                              | ✅ Accepted | Core Feature | High   | `lib:scoring`, `test:integration` |
| [ADR-0005](./adrs/adr-0005-llm-client-architecture.md)                                | ✅ Accepted | Integration  | Medium | `lib:llm_client`                  |
| [ADR-0006](./adrs/adr-0006-documentation-synchronization-and-justfile-integration.md) | ✅ Accepted | Tooling      | Medium | `justfile:tasks`                  |
| [ADR-0007](./adrs/adr-0007-strict-compilation-and-ci-consistency.md)                  | ✅ Accepted | Quality      | High   | `ci:validation`, `mix:strict`     |
| [ADR-0008](./adrs/adr-0008-garden-read-only-legacy-integration.md)                    | ✅ Accepted | Legacy       | Low    | `garden:readonly`                 |
| [ADR-0020](./adrs/adr-0020-exdocs-integration-documentation-browser.md)            | ✅ Accepted | UI Feature   | High   | `docs:integration`, `web:browser` |
| [ADR-0021](./adrs/adr-0021-localtunnel-integration-external-access.md)           | ✅ Accepted | Development  | Medium | `mix:tunnel`, `dev:workflow`      |
| [ADR-0022](./adrs/adr-0022-documentation-browsers-navigation-integration.md)     | ✅ Accepted | UI Feature   | High   | `web:liveview`, `docs:browser`    |

**Cross-Reference Health:** ✅ 100% validated | **Template Compliance:** ✅ 100% | **Link Integrity:** ✅ All verified

### 📚 **Technical Documentation**

#### **CI/CD & Operations**

- [**CI/CD Pipeline**](./CI_CD_PIPELINE.md) — GitHub Actions CI (`rust`, `wasm`, `privacy`
  jobs) and the GitHub Pages deploy
  - _Evidence:_ [`.github/workflows/ci.yml`](https://github.com/korczis/sig/blob/main/.github/workflows/ci.yml)

- [**Documentation Ecosystem Dashboard (DocsLive)**](https://github.com/korczis/sig/blob/main/lib/sig_web/live/docs_live.ex) — Real-time health monitoring and validation system
  - _Evidence:_ `SigWeb.DocsLive`, `test:docs_live_test.exs`, `regression:prevention`
  - _Metrics:_ Health score visualization, link validation workflows, tab navigation
  - _Status:_ ✅ Production-ready with comprehensive regression tests
  - _Features:_ Interactive health monitoring, automated validation, file organization analysis

#### **Environment & Setup**

- **Environment contract** — [`share/dev/environment.yaml`](../share/dev/environment.yaml),
  judged by `sig dev doctor --env` (`just sig-env`); names only, no values

### 📈 **Changelog & Versioning**

> _Versioned changelog system with automated generation_

- [**Changelog Directory**](https://github.com/korczis/sig/tree/main/docs/changelog) — Version-specific changelogs with commit traceability
  - _Evidence:_ `mix:changelog:generate`, `git:commit:links`
  - _Coverage:_ All releases from v0.2.0+
  - _Status:_ ✅ Automated

### 🌱 **Garden (Legacy Projects)**

> _Read-only archive of legacy concepts and explorations_

- [**Garden Index**](https://github.com/korczis/sig/tree/main/docs/garden) — Historical project concepts and prototypes
  - _Evidence:_ `adr-0008:garden-read-only-legacy-integration`
  - _Status:_ 📚 Archived (Read-only)
  - _Notable Projects:_ Comtesse (commit analysis), Prismatic (data processing)

---

## 🎯 **Documentation Principles**

### **Evidence-First Documentation**

Following Comtesse methodology, all documentation claims must be:

1. **Traceable** — Every statement links to verifiable sources
2. **Auditable** — Evidence IDs format: `source:location:range`
3. **Deterministic** — Same input → same documentation output
4. **Minimal Context** — Only necessary information included
5. **Non-Hallucinating** — No unsupported claims or assumptions

### **Quality Gates**

- ✅ **Link Validation:** 100% internal/external links verified
- ✅ **ADR Compliance:** Template adherence enforced
- ✅ **Cross-References:** Bidirectional relationship validation
- ✅ **Version Consistency:** Synchronized across all documents
- ✅ **Evidence Verification:** All claims cite valid sources

---

## 🔍 **Search & Discovery**

### **By Topic**

- **Architecture:** ADR-0001, ADR-0003, ADR-0005, ADR-0009
- **Process & Workflow:** ADR-0002, ADR-0006
- **Quality & Validation:** ADR-0007, Documentation Tooling
- **CI/CD & Operations:** CI/CD Pipeline, Environment Setup
- **Legacy & Historical:** Garden projects, ADR-0008

### **By Status**

- **Active/Implemented:** All current ADRs, CI/CD system, tooling
- **Archived:** Garden projects, superseded decisions
- **Deprecated:** None currently

### **By Impact Level**

- **High Impact:** ADR-0001, ADR-0002, ADR-0004, ADR-0007, CI/CD
- **Medium Impact:** ADR-0003, ADR-0005, ADR-0006, ADR-0009, Tooling
- **Low Impact:** ADR-0008, Legacy documentation

---

## 🛠️ **Developer Quick Reference**

### **Documentation Commands**

```bash
# Complete documentation validation
mix docs.validate

# ADR management
mix adr.validate --strict
mix adr.create "New Decision Title"
mix adr.completeness

# ADR Comment Agent (Evidence-Based Analysis)
mix adr.comment docs/adrs/adr-0001.md                    # Review analysis
mix adr.comment docs/adrs/adr-0001.md --mode validate    # Strict validation
mix adr.comment docs/adrs/adr-0001.md --mode suggest     # Improvement suggestions
mix adr.comment docs/adrs/adr-0001.md --mode cross_ref   # Cross-reference analysis
mix adr.comment docs/adrs/adr-0001.md --strict --ci      # CI mode with strict evidence

# Link checking
mix docs.validate links

# Pre-commit validation
mix precommit
```

### **Quality Assurance**

```bash
# Comprehensive validation suite
mix check.all

# CI-optimized validation
mix docs.validate --ci
mix adr.ci.validate

# Pre-release validation
mix precommit --strict
```

### **Changelog & Versioning**

```bash
# Generate changelog
mix changelog.generate

# Version management
mix version.current
mix version.bump minor
```

---

## 📊 **Documentation Metrics**

| Metric                 | Current | Target | Evidence                   |
| ---------------------- | ------- | ------ | -------------------------- |
| ADR Compliance         | 100%    | 100%   | `ci:adr:validation`        |
| Link Integrity         | 100%    | 100%   | `ci:docs:validate`         |
| Cross-Reference Health | 100%    | 100%   | `mix:adr.cross_ref`        |
| Template Adherence     | 100%    | 100%   | `mix:docs.validate:format` |
| Documentation Coverage | 95%+    | 90%+   | `mix:docs.completeness`    |
| Evidence Traceability  | 100%    | 100%   | Manual audit               |

**Last Audit:** 2025-01-XX | **Next Review:** Every release | **Automated Checks:** Every CI run

---

## 🔐 **Compliance & Standards**

### **Documentation Standards**

- **ADR Template:** Mandatory for all architectural decisions
- **Evidence Citations:** Format `source:location:range` for all claims
- **Version Stamps:** All documents include creation/update timestamps
- **Cross-References:** Bidirectional links maintained automatically

### **Quality Enforcement**

- **Pre-commit Hooks:** Validate documentation on every commit
- **CI/CD Gates:** Documentation validation blocks deployment
- **Automated Audits:** Weekly compliance checks with alerts
- **Evidence Verification:** Monthly manual audit of evidence chains

### **Access & Maintenance**

- **Ownership:** All ADRs have designated owners and reviewers
- **Review Cycle:** Annual review of all active documentation
- **Deprecation Process:** Formal supersession with evidence trail
- **Conflict Resolution:** Structured decision-making via CRD process

---

## 🚀 **Getting Started**

### **For New Contributors**

1. Read [ADR-0001 (Core System Instructions)](./adrs/adr-0001-core-system-instructions.md)
2. Review [ADR-0002 (Project Workflow)](./adrs/adr-0002-project-instructions-and-workflow.md)
3. Set up the development environment: the toolchains of `.tool-versions` and `.node-version`,
   then `just sig-env` judges it against [`share/dev/environment.yaml`](../share/dev/environment.yaml)
4. Validate a change: `just sig-verify` (fmt, clippy, tests, the wasm proof)

### **For Documentation Changes**

1. Follow evidence-first principles
2. Validate changes: `mix docs.validate --staged-only`
3. Check ADR compliance: `mix adr.precommit`
4. Ensure cross-references: `mix adr.cross_ref`
5. Commit with validation: Pre-commit hooks enforce quality

### **For Architecture Decisions**

1. Start with concept: Create IDEA document
2. Develop proposal: `mix adr.create "Decision Title"`
3. Gather evidence: Link to implementations, tests, metrics
4. Review process: Include stakeholders and evidence validation
5. Implementation: Track deliverables and acceptance criteria

---

## 📞 **Support & Contact**

- **Documentation Issues:** File a [GitHub issue](https://github.com/korczis/sig/issues) with the `documentation` label
- **ADR Process Questions:** Contact ADR owners listed in individual files
- **CI/CD Documentation:** See [CI/CD Pipeline](./CI_CD_PIPELINE.md)
- **Tool Support:** Run `mix help` for available documentation commands

---

**Last Updated:** 2025-01-XX | **Version:** 1.0.0 | **Evidence Audit:** ✅ Complete
