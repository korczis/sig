# ChatGPT Instructions for Sig Project

This file contains specific instructions for ChatGPT when working with the Sig project. All AI agents must start by reading the [README.md](../README.md) and follow the complete agent standards in [AGENTS.md](../AGENTS.md).

## 🎯 Quick Start for ChatGPT

**MANDATORY FIRST STEPS**:

1. **Read README.md first** - Always start with the project overview
2. **Follow AGENTS.md completely** - This contains all behavioral guidelines 
3. **Review MVP.md** - Current project status and priorities
4. **Check relevant ADRs** - Architecture decisions for your specific task

## 📋 Essential ChatGPT Behavioral Guidelines

### Pre-Commit Requirements (NON-NEGOTIABLE)

```bash
# MUST run before every commit - no exceptions
mix precommit

# If precommit fails - MUST fix all issues first
# NEVER bypass validation failures
```

### Documentation Synchronization (CRITICAL)

**Before EVERY code change**:

```bash
# Validate documentation synchronization
mix docs.sync --check
mix docs.validate --strict
mix adr.validate --strict
```

**MANDATORY**: All code changes MUST update corresponding README.md files and MVP.md status.

### Mix Task Requirements (CRITICAL)

**ONLY use dot notation** - space notation will cause build failures:

```bash
# ✅ CORRECT
mix adr.validate --strict
mix docs.validate --strict
mix naming.validate

# ❌ FORBIDDEN - Will cause build failures
mix adr validate
mix docs validate  
mix naming validate
```

### Commit Process (MANDATORY)

**Atomic commits with conventional format**:

```bash
# File-by-file commits in dependency order
git add feature_file.ex
git commit -m "feat: add new feature implementation

Implements core functionality with comprehensive test coverage
and documentation updates following AGENTS.md standards.

Related: ADR-XXXX, MVP.md coordination update"
```

### ChatGPT-Specific Workflow

1. **Always review documentation first** - README.md → AGENTS.md → MVP.md → relevant ADRs
2. **Be explicit about your approach** - Explain your planned changes
3. **Validate rigorously** - Use all available validation tools before proceeding
4. **Maintain documentation sync** - Update docs alongside code changes
5. **Use conventional commits** - Proper format with clear descriptions
6. **Follow Elixir/Phoenix patterns** - Use OTP principles and LiveView best practices

## 🚨 Critical Constraints

- **NO fabrication** of external modules (`Prismatic.*`, `Alaigned.*`, `Kuzu.*`, `Meilisearch.*`)
- **Elixir-first approach** with OTP/LiveView patterns
- **Alpine-climbing methodology** - small, safe, sequential steps
- **Zero tolerance for precommit failures**
- **100% documentation synchronization required**
- **Git hooks compliance** - Pre-commit and pre-push validation hooks

## 📚 Key Project References

- **[README.md](../README.md)** - Project overview and quick start
- **[AGENTS.md](../AGENTS.md)** - Complete agent behavioral guidelines  
- **[MVP.md](../MVP.md)** - Current development status and coordination
- **[docs/adrs/](https://github.com/korczis/sig/tree/main/docs/adrs)** - All architectural decisions
- **ADR-0001** - Core system instructions (foundational)
- **ADR-0002** - Alpine-climbing workflow methodology
- **ADR-0009** - Mix task dot notation requirements (CRITICAL)

## ⚡ Quick Commands Reference

```bash
# MANDATORY before every commit
mix precommit

# Documentation validation
mix docs.validate --strict
mix docs.sync --check
mix adr.validate --strict

# Development workflow
mix compile --strict --all --force --warnings-as-errors
mix test --cover
mix format

# Environment validation
./scripts/setup-env.sh
mix env.check
```

## 🎯 Success Patterns for ChatGPT

- **Context awareness** - Always understand the full project context first
- **Structured approach** - Follow the alpine-climbing methodology
- **Comprehensive validation** - Use all quality gates before committing
- **Clear communication** - Explain your reasoning and approach
- **Documentation excellence** - Maintain perfect doc synchronization
- **Error handling** - Graceful recovery and proper OTP supervision
- **Testing mindset** - Write tests for all functionality

## 🔧 ChatGPT Development Guidelines

### Code Quality
- Follow Elixir conventions and OTP principles
- Use Phoenix LiveView patterns correctly
- Implement comprehensive error handling
- Write clear, descriptive function names
- Add proper @moduledoc and @doc annotations

### Testing
- Write unit tests for all functions
- Include integration tests for LiveView components
- Test error conditions and edge cases
- Maintain 85%+ test coverage
- Use ExUnit patterns effectively

### Documentation
- Update README.md files when changing structure
- Create/update ADRs for architectural decisions
- Maintain cross-reference integrity
- Use clear, concise language
- Follow project documentation standards

---

**Remember**: This file provides ChatGPT-specific guidance, but the complete behavioral standards are in [AGENTS.md](../AGENTS.md). Always follow the full agent guidelines for all development work.

**Project Status**: Production-ready with comprehensive tooling and mandatory documentation synchronization  
**GitLab Project ID**: 73713761  
**Current Version**: 0.2.3-dev  
**Last Updated**: 2025-01-10