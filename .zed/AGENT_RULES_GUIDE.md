# 🤖 Agent Rules Guide - Zed Editor Configuration

**Zed Agent Rules System for Prismatic SIG Project**

Since Zed's profiles feature doesn't currently support our specialized agent configurations as expected, we've implemented a **rules file approach** that provides the same specialized AI assistance through Zed's rules system.

## 🎯 Overview

Instead of dropdown profiles, we use specialized **rules files** that you can reference in your Zed assistant conversations. Each rules file contains the complete behavioral instructions, expertise areas, and standards for a specific agent role.

## 📁 Available Agent Rules Files

### 1. 🏛️ Prismatic Architect (`prismatic-architect.md`)
**When to use**: System architecture, cognitive modeling, multi-agent coordination
**Expertise**: BEAM/OTP, cognitive architecture, epistemological frameworks, blackboard patterns
**Temperature**: 0.7 (balanced creativity for architecture decisions)

### 2. ⚡ Elixir/Phoenix Expert (`elixir-expert.md`)  
**When to use**: Elixir/Phoenix development, OTP patterns, LiveView implementation
**Expertise**: Functional programming, GenServer patterns, LiveView, Broadway, Ecto
**Temperature**: 0.6 (focused technical implementation)

### 3. 🏔️ Alpine Workflow Guide (`alpine-workflow.md`)
**When to use**: Project planning, workflow enforcement, risk management
**Expertise**: Alpine methodology, quality gates, documentation synchronization
**Temperature**: 0.5 (disciplined, methodical approach)

### 4. 🧠 Cognitive Modeling Expert (`cognitive-expert.md`)
**When to use**: Agent behavior design, traits/modalities, learning systems
**Expertise**: Cognitive architecture, agent reasoning, epistemology, multi-agent systems
**Temperature**: 0.7 (creative problem solving for cognitive challenges)

### 5. 📚 Documentation Specialist (`doc-specialist.md`)
**When to use**: Documentation work, README synchronization, ADR management
**Expertise**: Technical writing, cross-referencing, ExDoc standards, ADR compliance
**Temperature**: 0.4 (precise, consistent documentation)

### 6. 🌱 Garden Integration Specialist (`garden-specialist.md`)
**When to use**: Legacy code analysis, contract-first adoption from garden
**Expertise**: Code analysis, pattern extraction, behavior contracts, provenance tracking
**Temperature**: 0.5 (methodical analysis approach)

### 7. 🔍 Quality Assurance Agent (`qa-agent.md`)
**When to use**: Code review, testing standards, precommit validation
**Expertise**: Code quality, test strategy, security analysis, performance optimization
**Temperature**: 0.3 (focused on standards and quality)

### 8. 💡 Ideas & Innovation Manager (`ideas-manager.md`)
**When to use**: Innovation planning, IDEA-XXXX documents, strategic planning
**Expertise**: Innovation management, feasibility analysis, strategic planning, lifecycle management
**Temperature**: 0.8 (high creativity for innovation)

## 🚀 How to Use Agent Rules

### Method 1: Direct Reference (Recommended)
When starting a conversation in Zed's agent panel:

```
@.zed/prismatic-architect.md

I need to design a new multi-agent coordination system for...
```

This tells the agent to follow the specific rules and behaviors defined in that file.

### Method 2: Context Addition
Add rules files as context during conversation:

1. Type `@` in the message box
2. Select the appropriate rules file (e.g., `@.zed/elixir-expert.md`)
3. Ask your question

### Method 3: Role Declaration
Start your message by declaring the role:

```
Acting as the Prismatic Architect (following .zed/prismatic-architect.md rules):

Please analyze the current blackboard architecture and suggest improvements...
```

## 📋 Agent Selection Guide

### For Different Tasks:

**🏗️ System Architecture & Design**
→ Use `@.zed/prismatic-architect.md`
- Multi-agent system design
- Cognitive architecture decisions
- BEAM/OTP supervision trees
- Blackboard pattern implementation
- ADR creation for architectural decisions

**⚡ Elixir/Phoenix Development**
→ Use `@.zed/elixir-expert.md`
- Writing Elixir modules and functions
- Phoenix LiveView implementation
- GenServer/GenStage/Broadway patterns
- Ecto schema and migration work
- OTP application structure

**📋 Project Planning & Workflow**
→ Use `@.zed/alpine-workflow.md`
- Breaking down complex tasks
- Alpine methodology enforcement
- Risk assessment and mitigation
- Quality gate planning
- Implementation strategy

**🧠 Cognitive & Agent Behavior**
→ Use `@.zed/cognitive-expert.md`
- Agent reasoning systems
- Traits vs modalities design
- Learning and adaptation mechanisms
- Multi-agent coordination patterns
- Epistemological frameworks

**📚 Documentation Work**
→ Use `@.zed/doc-specialist.md`
- README.md synchronization
- ADR writing and updates
- API documentation
- Cross-reference validation
- ExDoc generation

**🌱 Legacy Code Integration**
→ Use `@.zed/garden-specialist.md`
- Garden code analysis
- Contract-first adoption
- Pattern extraction
- Provenance documentation
- Integration planning

**🔍 Quality Assurance**
→ Use `@.zed/qa-agent.md`
- Code reviews
- Test strategy planning
- Precommit validation
- Security analysis
- Performance optimization

**💡 Innovation & Ideas**
→ Use `@.zed/ideas-manager.md`
- IDEA-XXXX document creation
- Feasibility analysis
- Strategic planning
- Innovation evaluation
- Lifecycle management

## 🛠️ Configuration Details

### Current Settings
Your `settings.json` includes:
```json
"assistant": {
  "rules_files": [
    ".zed/prismatic-architect.md",
    ".zed/elixir-expert.md"
  ]
}
```

### Adding More Rules Files
To add more specialized agent rules:

1. Create new `.md` file in `.zed/` directory
2. Add to `rules_files` array in `settings.json`
3. Restart Zed to load new rules

## 🎯 Best Practices

### 1. Specific Agent Selection
Choose the most specific agent for your task:
- **Broad architecture question** → Prismatic Architect
- **Specific Elixir code** → Elixir Expert
- **Documentation update** → Documentation Specialist

### 2. Context Combination
You can combine multiple agents for complex tasks:
```
@.zed/prismatic-architect.md @.zed/elixir-expert.md

I need to design and implement a new GenServer for agent coordination...
```

### 3. Clear Task Definition
Be specific about what you want:
```
@.zed/elixir-expert.md

Please review this GenServer implementation for:
- Proper OTP patterns
- Error handling completeness
- Performance optimization opportunities
```

### 4. Follow Alpine Methodology
All agents enforce Alpine workflow:
- **Alignment**: Understand requirements completely
- **Report**: Document approach and risks
- **Implementation**: Small, safe steps
- **Verification**: Validate each step
- **Reflection**: Document learnings

## ✅ Quality Standards (All Agents)

Every agent follows these mandatory standards:

### Compilation
- `mix compile --strict --all --force --warnings-as-errors`
- Zero warnings tolerance
- Complete typespecs for public functions

### Documentation
- README.md synchronization with all changes
- PLAN.md updates for project coordination
- ADR creation/updates for architecture decisions
- Rich @moduledoc and @doc for all modules

### Testing
- Comprehensive test coverage
- Regression tests for bug fixes (ADR-0028)
- Property-based testing for complex behaviors

### Code Quality
- Idiomatic Elixir patterns
- Proper error handling with tagged tuples
- Security considerations
- Performance optimization

## 🐛 Troubleshooting

### Rules Not Being Applied
1. **Check file path**: Ensure rules file exists in `.zed/` directory
2. **Restart Zed**: Restart to reload rules configuration
3. **Explicit reference**: Use `@.zed/filename.md` syntax
4. **Check syntax**: Ensure Markdown syntax is correct

### Agent Behavior Issues
1. **Be specific**: Clearly reference the rules file you want
2. **Provide context**: Include relevant project files with `@`
3. **Check alignment**: Ensure your request aligns with agent expertise
4. **Follow methodology**: Respect Alpine workflow requirements

### Configuration Problems
1. **Validate JSON**: Check `settings.json` syntax
2. **File permissions**: Ensure rules files are readable
3. **Path correctness**: Use relative paths from project root
4. **Zed version**: Ensure you're using a recent Zed version

## 🔗 Integration with Project Standards

### AGENTS.md Compliance
- All rules files implement AGENTS.md requirements
- Alpine methodology is mandatory across all agents
- Quality gates are enforced uniformly
- Documentation synchronization is required

### ADR Integration
- Agents reference relevant ADRs automatically
- Architecture decisions trigger ADR creation/updates
- Compliance validation is built into all agents

### Mix Task Standards
- Dot notation enforcement (`mix adr.validate`)
- Precommit validation requirements
- Quality gate automation

## 📈 Effectiveness Metrics

Track the effectiveness of agent rules usage:

- **Alignment quality**: How well agents understand requirements
- **Implementation consistency**: Following project standards
- **Documentation synchronization**: README/PLAN/ADR updates
- **Quality gate compliance**: Precommit validation success
- **Code quality improvements**: Reduced technical debt

## 🎉 Success Stories

### Typical Workflows

**Architecture Design Session:**
```
@.zed/prismatic-architect.md

I need to design a new multi-agent blackboard system for coordinating 
between cognitive agents. Please follow Alpine methodology...
```
→ Results in comprehensive architecture design, ADR creation, implementation plan

**Code Implementation:**
```
@.zed/elixir-expert.md

Please implement a GenServer that manages agent state with proper 
supervision, error handling, and telemetry...
```
→ Results in idiomatic Elixir code, comprehensive tests, complete documentation

**Quality Review:**
```
@.zed/qa-agent.md

Please review this module for code quality, testing coverage, 
and adherence to project standards...
```
→ Results in detailed quality assessment, improvement recommendations, compliance validation

---

## 🏁 Quick Start

1. **Open Zed** in your Sig project directory
2. **Open Agent Panel** (✨ sparkles icon)
3. **Reference rules file**: `@.zed/prismatic-architect.md`
4. **Ask your question** with clear context
5. **Follow Alpine methodology** for implementation
6. **Validate results** with appropriate quality gates

The agent rules system provides the same specialized assistance as profiles would, but works reliably with current Zed versions. Each agent maintains deep expertise in their domain while following strict project standards and Alpine methodology.

**Happy architecting! 🏛️⚡🧠**
