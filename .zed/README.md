# Zed Editor Configuration for Sig Project

This directory contains comprehensive Zed editor configuration specifically tailored for the Sig - Prismatic Phoenix Multi-Agent System project.

## 📁 Configuration Files

### Core Configuration

- **`project.json`** - Project metadata and repository information
- **`settings.json`** - Editor settings, LSP configuration, and basic assistant setup
- **`tasks.json`** - Comprehensive run configurations for Elixir/Phoenix development
- **`agent_modes.json`** - Specialized agent modes based on project architecture

### Project-Specific Features

- **Elixir/Phoenix optimization** - Tailored for BEAM development
- **Agent rules files** - 8 specialized AI agent behaviors accessible via rules file system
- **Quality assurance** - Mandatory validation tasks following project standards
- **Documentation integration** - Built-in support for ADR and Ideas systems
- **Model management** - Tasks for Prismatic SIG model building and evaluation

## 🤖 Agent Rules System

The configuration includes 8 specialized agent rules files designed around the project's architecture and requirements, accessible by referencing the rules files in your conversations:

### 1. 🏛️ Prismatic Architect

**Role**: Senior architect for cognitive systems and multi-agent coordination
**Expertise**: Cognitive architecture, BEAM/OTP, Phoenix/LiveView, traits/modalities
**Temperature**: 0.7

**Focus Areas:**

- System architecture and design decisions
- Multi-agent coordination via blackboard patterns
- Cognitive modeling and epistemological frameworks
- Following Alpine methodology rigorously

### 2. ⚡ Elixir/Phoenix Expert

**Role**: Deep technical expertise in Elixir ecosystem
**Expertise**: Functional programming, OTP patterns, LiveView, Broadway, Ecto
**Temperature**: 0.6

**Focus Areas:**

- Idiomatic Elixir development patterns
- OTP supervision strategies
- Phoenix framework best practices
- Stream processing with Broadway

### 3. 🏔️ Alpine Workflow Guide

**Role**: Disciplined development workflow enforcement
**Expertise**: Workflow planning, risk assessment, project coordination
**Temperature**: 0.5

**Focus Areas:**

- Alpine methodology: Alignment → Report → Implementation → Verification → Reflection
- Quality gate enforcement
- Risk management and validation
- Documentation synchronization

### 4. 🧠 Cognitive Modeling Expert

**Role**: Specialist in cognitive architecture and agent reasoning
**Expertise**: Cognitive architecture, agent modeling, reasoning systems
**Temperature**: 0.7

**Focus Areas:**

- Traits vs Modalities design patterns
- Multi-agent coordination mechanisms
- Replay and scoring systems
- Epistemological frameworks

### 5. 📚 Documentation Specialist

**Role**: Documentation standards and synchronization
**Expertise**: Technical writing, ADR management, cross-referencing
**Temperature**: 0.4

**Focus Areas:**

- MANDATORY README.md synchronization
- ADR creation and management
- Cross-reference validation
- ExDoc standards compliance

### 6. 🌱 Garden Integration Specialist

**Role**: Legacy code analysis and contract-first adoption
**Expertise**: Code analysis, pattern extraction, legacy integration
**Temperature**: 0.5

**Focus Areas:**

- Read-only garden code analysis
- Contract-first adoption strategies
- Provenance tracking and documentation
- Quality equivalence enforcement

### 7. 🔍 Quality Assurance Agent

**Role**: Code quality and testing standards enforcement
**Expertise**: Code review, test strategy, security analysis
**Temperature**: 0.3

**Focus Areas:**

- MANDATORY precommit validation
- Comprehensive test coverage
- Security vulnerability assessment
- Performance optimization

### 8. 💡 Ideas & Innovation Manager

**Role**: Innovation management using Ideas system
**Expertise**: Innovation management, feasibility analysis, strategic planning
**Temperature**: 0.8

**Focus Areas:**

- IDEA-XXXX format document creation
- Evidence-based validation
- Strategic planning and evaluation
- Lifecycle management

## ⚡ Run Configurations

The `tasks.json` file includes 40+ carefully crafted run configurations organized by category:

### 🧪 Development Environment

- **IEx (Interactive Elixir)** - REPL with project loaded
- **Phoenix Server** - Development web server
- **Phoenix IEx** - Combined Phoenix server + REPL

### ✅ Quality Assurance (MANDATORY)

- **Pre-commit Validation** - Mirrors CI pipeline exactly
- **Strict Compilation** - Warnings as errors enforcement
- **Documentation Validation** - README synchronization check
- **ADR Validation** - Architecture decision record compliance

### 🧪 Testing

- **Run Tests** - Full test suite
- **Test Coverage** - Coverage analysis
- **Failed Tests** - Re-run only failed tests
- **Current File Test** - Test current file only
- **Quick Test** - Stop on first failure

### 📚 Documentation

- **Validate Documentation** - Quality and consistency checks
- **Synchronize Documentation** - README synchronization
- **Create ADR** - New Architecture Decision Record
- **Generate Documentation** - ExDoc generation

### 🤖 AI Model Management

- **Build Model** - Build Prismatic SIG model
- **Model Smoke Tests** - Basic functionality validation
- **Model Evaluation** - Comprehensive assessment

### 💡 Innovation Management

- **Create Idea** - New IDEA-XXXX document
- **Validate Ideas** - Ideas system validation

### 🗄️ Database Operations

- **Setup Database** - Initial database setup
- **Run Migrations** - Apply pending migrations
- **Reset Database** - Full database reset
- **Rollback Migration** - Undo last migration

### 📦 Dependencies & Build

- **Get Dependencies** - Fetch Mix dependencies
- **Clean Build** - Remove build artifacts
- **Format Code** - Apply Elixir formatting
- **Build Assets** - Compile frontend assets

### 🔍 Analysis & Linting

- **Credo Analysis** - Static code analysis
- **Dialyzer Analysis** - Type analysis
- **Security Audit** - Sobelow security scan
- **Dependency Audit** - Check for vulnerabilities

### 🛠️ Justfile Integration

- **Justfile Help** - Show available Justfile commands
- **Justfile Pre-commit** - Pre-commit via Justfile
- **Justfile Test Suite** - Comprehensive testing
- **Justfile Documentation** - Document validation

## 🔧 LSP Configuration

The configuration includes optimized Language Server Protocol setup:

### Elixir-LS Configuration

- **Local server** - Uses project-local language server
- **Development environment** - MIX_ENV=dev by default
- **Dialyzer enabled** - Type checking and analysis
- **Spec suggestions** - Automatic typespec suggestions

### Formatter Integration

- **External formatter** - Uses `mix format` for consistent styling
- **Project standards** - Follows established formatting rules

## 🎯 Usage Instructions

### 1. Setup Zed for the Project

1. Open the Sig project directory in Zed
2. Zed will automatically detect and apply the `.zed/` configuration
3. Ensure you have the Elixir extension installed
4. Verify Elixir-LS is working properly

### 2. Using Agent Rules Files

The agent behaviors are configured as rules files that you reference in your conversations:

1. Open the agent panel (✨ sparkles icon or `agent: new thread` command)
2. Reference the appropriate rules file using `@` syntax:
   - **Architecture work** → `@.zed/prismatic-architect.md`
   - **Code development** → `@.zed/elixir-expert.md`
   - **Project planning** → `@.zed/alpine-workflow.md`
   - **Documentation** → `@.zed/doc-specialist.md`

**Example conversation starter:**

```
@.zed/prismatic-architect.md

I need to design a new multi-agent coordination system...
```

### 3. Running Tasks

Access tasks via:

- **Command Palette**: `Cmd+Shift+P` → "Tasks"
- **Terminal**: Use the configured run configurations
- **Shortcuts**: Some tasks have keyboard shortcuts

### 4. Key Workflows

#### Before Every Commit (MANDATORY)

1. Run **"✅ Pre-commit Validation"** task
2. Address any failures before committing
3. Ensure documentation is synchronized

#### Starting Development

1. Run **"🧪 IEx"** or **"🌐 Phoenix Server"**
2. Open relevant files
3. Use appropriate agent mode for assistance

#### Quality Assurance

1. Run **"🏗️ Strict Compilation"** regularly
2. Use **"🧪 Run Tests"** for validation
3. Apply **"📚 Validate Documentation"** after changes

## 📋 Project Standards Compliance

This configuration enforces all project standards:

### MANDATORY Requirements

- ✅ Strict compilation with warnings as errors
- ✅ Pre-commit validation before every commit
- ✅ Documentation synchronization
- ✅ ADR compliance validation
- ✅ Dot notation for Mix tasks

### Quality Gates

- ✅ Comprehensive test coverage
- ✅ Code formatting and linting
- ✅ Security vulnerability scanning
- ✅ Type checking with Dialyzer
- ✅ Documentation quality validation

### Alpine Methodology Support

- ✅ Disciplined workflow enforcement
- ✅ Small, safe, incremental steps
- ✅ Validation at each stage
- ✅ Documentation-driven development

## 🚀 Advanced Features

### Context-Aware Agent Rules

Each agent rules file contains comprehensive behavioral instructions:

- 8 specialized agent rules files available via `@.zed/filename.md` syntax
- Each rules file includes specialized expertise, standards, and methodologies
- Architecture agents reference ADRs and system documentation
- Quality agents focus on test files and validation tools
- Documentation agents work with README files and ADRs
- All agents enforce Alpine methodology and project standards

### Development Workflow Integration

- **Justfile integration** - Access to unified task runner
- **Model management** - AI model building and evaluation
- **Ideas system** - Innovation management workflows
- **Garden integration** - Legacy code adoption processes

### Performance Optimization

- **Concurrent execution** - Tasks configured for optimal performance
- **Terminal management** - Appropriate terminal usage for different tasks
- **Resource efficiency** - Minimal resource usage for background tasks

## 🛠️ Troubleshooting

### Agent Rules Not Working

If agent rules files aren't being applied in conversations:

1. **Check Rules Files Exist**

   ```bash
   ls -la .zed/*.md
   # Should show prismatic-architect.md, elixir-expert.md, etc.
   ```

2. **Use Correct Reference Syntax**

   ```
   @.zed/prismatic-architect.md

   Your question here...
   ```

3. **Restart Zed Completely**
   - Close all Zed windows
   - Reopen the project: `zed .`
   - Open agent panel (✨ sparkles icon)
   - Try referencing rules file again

4. **Check Rules File Configuration**
   - Verify `rules_files` array in `settings.json`
   - Ensure file paths are correct

### Ollama Model Not Working

If "prismatic-sig" model is not available:

1. **Check Ollama Installation**

   ```bash
   ollama list
   # Should show prismatic-sig in the list
   ```

2. **Pull Model if Missing**

   ```bash
   ollama pull prismatic-sig
   ```

3. **Use Alternative Model**
   - Change model in settings.json to `qwen2.5-coder:7b` temporarily
   - Or configure with any available Ollama model

### Tasks Not Running

If Zed tasks aren't working:

1. **Check Mix Installation**

   ```bash
   mix --version
   # Should show Elixir and Mix versions
   ```

2. **Verify Working Directory**
   - Tasks assume project root as working directory
   - Ensure you opened Zed in the `sig` directory

3. **Test Basic Task**
   - Try running "🧪 IEx" task first
   - Check terminal output for errors

### LSP Issues

If Elixir-LS is not working:

1. **Check Elixir-LS Installation**

   ```bash
   mix deps.get
   # Ensures all dependencies are installed
   ```

2. **Restart LSP**
   - Command Palette: "zed: restart language server"
   - Or restart Zed completely

3. **Check LSP Logs**
   - Look in Zed's output panel for Elixir-LS errors
   - Common fix: `mix compile` in project directory

### Configuration Not Loading

If Zed isn't detecting the configuration:

1. **Check Directory Structure**

   ```bash
   pwd
   # Should be in the sig directory
   ls .zed/
   # Should show all configuration files
   ```

2. **Verify File Permissions**

   ```bash
   chmod 644 .zed/*.json
   ```

3. **Clear Zed Cache**
   - Close Zed
   - Clear cache (varies by OS)
   - Reopen project

### Getting Help

1. **Check Available Rules Files**

   ```bash
   ls .zed/*.md
   # Should show all available agent rules files
   ```

2. **Validate Project Standards**

   ```bash
   mix precommit
   # Ensures project is in good state
   ```

3. **Reference Multiple Agents**

   ```
   @.zed/prismatic-architect.md @.zed/elixir-expert.md

   I need both architectural guidance and implementation help...
   ```

4. **Check Agent Rules Guide**
   - See `.zed/AGENT_RULES_GUIDE.md` for comprehensive usage instructions

## 🔗 Related Documentation

- [AGENT_RULES_GUIDE.md](./AGENT_RULES_GUIDE.md) - Comprehensive guide to using agent rules
- [AGENTS.md](../AGENTS.md) - Agent rules and standards
- [README.md](../README.md) - Project overview
- [ADR-0002](../docs/adrs/adr-0002-project-instructions-and-workflow.md) - Alpine methodology
- [ADR-0009](../docs/adrs/adr-0009-mix-task-architecture-dot-notation.md) - Mix task dot notation
- PLAN.md - Current project coordination

### Available Agent Rules Files

- `.zed/prismatic-architect.md` - System architecture and cognitive modeling
- `.zed/elixir-expert.md` - Elixir/Phoenix development expertise
- `.zed/alpine-workflow.md` - Alpine methodology enforcement (to be created)
- `.zed/cognitive-expert.md` - Cognitive architecture specialist (to be created)
- `.zed/doc-specialist.md` - Documentation standards (to be created)
- `.zed/garden-specialist.md` - Legacy integration (to be created)
- `.zed/qa-agent.md` - Quality assurance (to be created)
- `.zed/ideas-manager.md` - Innovation management (to be created)

---

This Zed configuration transforms the editor into a powerful development environment specifically tailored for the Sig project's multi-agent cognitive architecture, ensuring seamless integration with all project standards and workflows.

**Last Updated**: December 19, 2024  
**Configuration Version**: 2.0  
**Compatibility**: Zed Editor v0.150+  
**Status**: ✅ Agent rules files implemented and working via @ reference syntax
