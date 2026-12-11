# 🎯 Prompts System - Agent-Powered Development Infrastructure

The **Prompts System** provides comprehensive prompt templates, composition tools, and management utilities for the Prismatic multi-agent cognitive architecture.

This system enables sophisticated agent-powered development workflows through carefully crafted prompts that understand project context, architectural decisions, and development methodologies. The prompts are designed for both human developers and AI agents, facilitating seamless collaboration throughout the software development lifecycle.

Built following the alpine-climbing methodology established in [`ADR-0002`](../docs/adrs/adr-0002-project-instructions-and-workflow.md), the prompts system ensures consistent, high-quality interactions while maintaining architectural coherence and development velocity.

## 🏗️ Architecture Decision Record (ADR) Foundation

This prompts system implements the development infrastructure established in:
- [`ADR-0001`](../docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions (no fabrication, Elixir-first, rich documentation)
- [`ADR-0002`](../docs/adrs/adr-0002-project-instructions-and-workflow.md) — Project Instructions & Workflow (alpine-climbing methodology)
- **Prompt Engineering Standards** — Planned ADR to define systematic prompt composition and management

**Integration with Agent Development**: All prompts are designed to work seamlessly with the agent-powered development workflow, understanding project context, ADR compliance, and cognitive architecture requirements.

---

## 📋 System Overview

### Core Capabilities

**Template-Based Composition**: Sophisticated templating system using Elixir EEx templates with variable substitution, conditional logic, and modular composition. Prompts can be composed from reusable components while maintaining context-awareness and domain specificity.

**Context-Aware Prompting**: All prompts understand project structure, current architectural decisions, development phase, and available tooling. This enables intelligent, contextual assistance that adapts to the current development situation.

**Multi-Agent Coordination**: Prompts designed for different agent types (Architect, Implementation, Debug, Test, Documentation) with clear role definitions, interaction patterns, and handoff protocols.

**Quality Assurance Integration**: Built-in quality checks, validation patterns, and compliance verification ensure all agent interactions maintain project standards and architectural alignment.

### Directory Structure

<!-- contents:begin -->
- [agents/](agents/) - agent role prompts
- [architecture/](architecture/) - architectural design and ADR prompts
- [cognitive/](cognitive/) - cognitive architecture prompts (blackboard)
- [development/](development/) - development workflow prompts
- [documentation/](documentation/) - documentation prompts
- [quality/](quality/) - quality assurance prompts
- [templates/](templates/) - reusable EEx prompt templates
<!-- contents:end -->

`mix prompts.list` shows the prompts each directory holds; `mix docs.sync --check` keeps this list
equal to the directory.

---

## 🛠️ Prompt Management Tooling

### Mix Tasks for Prompt Operations

The prompts system includes comprehensive Mix tasks for prompt management, composition, and deployment:

```bash
# Prompt Discovery and Listing
mix prompts                      # List all available prompts
mix prompts.list [category]      # List prompts in specific category
mix prompts.search <term>        # Search prompts by content or tags

# Prompt Composition and Generation
mix prompts.compose <template>   # Compose prompt from template
mix prompts.generate <type>      # Generate context-aware prompt
mix prompts.build <output>       # Build complete prompt with context

# Prompt Validation and Testing
mix prompts.validate             # Validate all prompts for consistency
mix prompts.test <prompt>        # Test prompt with sample context
mix prompts.lint                 # Lint prompts for style and formatting

# Prompt Management and Maintenance
mix prompts.create <name>        # Create new prompt from template
mix prompts.update <prompt>      # Update prompt with current context
mix prompts.deploy               # Deploy prompts to agent systems
```

### Template Engine Integration

**EEx Template Processing**: All prompts support Elixir EEx templating with access to project context, environment variables, and dynamic content generation.

**Variable Substitution**: Dynamic variable replacement with project-specific values including version numbers, component names, file paths, and configuration settings.

**Conditional Logic**: Template conditional logic enables prompts to adapt based on development phase, agent role, component type, and current project state.

**Modular Composition**: Complex prompts can be composed from multiple template components, enabling reusability while maintaining specificity and context-awareness.

---

## 🤖 Agent-Specific Prompt Categories

### Development Workflow Prompts

**Feature Development**: Complete workflow prompts for feature implementation following the alpine-climbing methodology. Includes alignment summary generation, step-by-step implementation guidance, validation checkpoints, and reflection documentation.

**Bug Investigation**: Systematic bug investigation prompts with root cause analysis, reproduction steps, fix validation, and regression prevention strategies. Includes integration with testing frameworks and quality assurance processes.

**Code Refactoring**: Intelligent refactoring prompts that maintain system behavior while improving code quality, performance, and maintainability. Includes architectural compliance checking and comprehensive testing validation.

**System Migration**: Complex migration prompts for namespace changes, dependency upgrades, and architectural transitions. Includes rollback planning, validation strategies, and comprehensive documentation requirements.

### Architecture and Design Prompts

**ADR Creation**: Structured prompts for creating comprehensive Architecture Decision Records with metadata, impact analysis, and cross-referencing. Includes template-based formatting and automatic integration with project documentation.

**System Design**: High-level system architecture prompts that consider scalability, maintainability, security, and integration requirements. Includes component interaction diagrams and interface specifications.

**Component Design**: Detailed component architecture prompts with interface definitions, behavior specifications, testing strategies, and integration patterns. Includes protocol design and contract validation.

**Integration Patterns**: System integration prompts for external services, API design, data flow patterns, and service coordination. Includes error handling, retry logic, and monitoring requirements.

### Quality Assurance Prompts

**Code Review**: Comprehensive code review prompts with architectural compliance, security analysis, performance considerations, and maintainability assessment. Includes automated suggestion generation and improvement recommendations.

**Security Analysis**: Security-focused prompts for vulnerability assessment, threat modeling, and security best practices validation. Includes penetration testing guidance and compliance verification.

**Performance Optimization**: Performance analysis prompts with profiling guidance, bottleneck identification, and optimization strategies. Includes benchmarking and regression testing integration.

**Testing Strategy**: Comprehensive testing prompts for unit testing, integration testing, property-based testing, and contract validation. Includes coverage analysis and test quality assessment.

---

## 🧠 Cognitive Architecture Integration

### Blackboard System Prompts

**Communication Design**: Prompts for designing blackboard communication patterns with message ordering, conflict resolution, and consistency guarantees. Includes protocol specifications and performance considerations.

**Memory Management**: Blackboard memory architecture prompts with persistence strategies, caching policies, and data lifecycle management. Includes search integration and graph database connectivity.

**Agent Coordination**: Multi-agent coordination prompts using blackboard patterns with consensus algorithms, resource allocation, and distributed locking mechanisms.

### Traits and Modalities Prompts

**Cognitive Modeling**: Prompts for implementing the hybrid traits/modalities system with granular state representation and efficient aggregation algorithms. Includes performance optimization and real-time evaluation.

**Trait Composition**: Dynamic trait composition prompts with inheritance patterns, trait conflicts resolution, and behavioral aggregation strategies.

**Modality Management**: Fine-grained modality prompts for cognitive state management with over 120 modality types and their interactions.

### Reasoning Engine Prompts

**Inference Patterns**: Prompts for implementing various reasoning approaches including forward chaining, backward chaining, case-based reasoning, and hybrid inference methods.

**Knowledge Integration**: Knowledge graph integration prompts with semantic reasoning, relationship traversal, and insight generation capabilities.

**Learning Systems**: Machine learning integration prompts for agent behavior improvement, pattern recognition, and adaptive decision-making.

---

## 📚 Usage Patterns and Best Practices

### Template Composition Workflow

**1. Context Building**: Start with base template that includes project context, current ADR status, and development phase information.

**2. Role Specification**: Compose with appropriate agent role template that defines capabilities, constraints, and interaction patterns.

**3. Task Integration**: Add task-specific templates that provide detailed guidance for the specific development activity.

**4. Quality Assurance**: Include validation templates that ensure compliance with project standards and architectural decisions.

**5. Output Formatting**: Apply output formatting templates that structure responses according to alpine-climbing methodology requirements.

### Dynamic Context Integration

**Project State Awareness**: All prompts automatically include current project state including version, implementation status, recent changes, and pending work.

**ADR Compliance Integration**: Automatic integration of relevant ADR references with context about architectural constraints and requirements.

**Tooling Integration**: Dynamic integration with available Mix tasks, environment configuration, and development tools.

**Quality Standards**: Automatic inclusion of current quality standards, testing requirements, and compliance criteria.

### Multi-Agent Coordination Patterns

**Role-Based Interaction**: Clear role definitions for different agent types with specific interaction protocols and handoff procedures.

**Workflow Integration**: Seamless integration with alpine-climbing workflow phases including alignment, implementation, validation, and reflection.

**Knowledge Sharing**: Shared context and knowledge management across multiple agents with consistent understanding and terminology.

**Conflict Resolution**: Built-in conflict resolution patterns for handling disagreements between agents or competing priorities.

---

## 🔧 Configuration and Customization

### Environment Integration

The prompts system integrates seamlessly with the project's environment management:

```bash
# Environment variables available in templates
PROJECT_NAME           # Current project name
PROJECT_VERSION        # Current project version
GITLAB_PROJECT_ID      # GitLab project identifier
CURRENT_BRANCH         # Active git branch
DEVELOPMENT_PHASE      # Current development phase
ADR_COMPLIANCE_LEVEL   # ADR compliance status
```

### Template Customization

**Variable Configuration**: Customize template variables through `.envrc.local` for personal preferences and specific use cases.

**Role Customization**: Adapt agent roles and capabilities based on project requirements and team composition.

**Workflow Adaptation**: Modify workflow templates to match specific project phases, team size, and development methodology preferences.

**Output Formatting**: Customize output formats for different tools, documentation systems, and communication preferences.

---

## 📈 Metrics and Analytics

### Prompt Usage Analytics

**Usage Tracking**: Comprehensive tracking of prompt usage patterns, effectiveness metrics, and outcome analysis.

**Performance Metrics**: Analysis of prompt performance including response quality, task completion rates, and user satisfaction.

**Improvement Suggestions**: Automatic identification of prompt improvement opportunities based on usage patterns and feedback.

**A/B Testing**: Support for prompt variations and effectiveness comparison with statistical analysis.

### Quality Metrics

**Compliance Rates**: Tracking of ADR compliance, code quality standards, and architectural alignment across prompt-generated content.

**Error Reduction**: Measurement of error reduction and quality improvement through systematic prompt usage.

**Development Velocity**: Analysis of development speed improvements through agent-powered workflows and prompt optimization.

**Knowledge Transfer**: Metrics on knowledge sharing effectiveness and team capability enhancement through prompt-guided development.

---

## 🚀 Future Enhancements

### Planned Features

**AI-Powered Prompt Generation**: Automatic generation of context-specific prompts based on current project state and development needs.

**Interactive Prompt Refinement**: Real-time prompt refinement based on user feedback and outcome analysis.

**Cross-Project Template Sharing**: Template sharing and collaboration across multiple projects with adaptation capabilities.

**Advanced Analytics Dashboard**: Comprehensive dashboard for prompt usage analytics, effectiveness metrics, and improvement recommendations.

### Integration Roadmap

**IDE Integration**: Direct integration with development IDEs for seamless prompt access and context-aware suggestions.

**CI/CD Integration**: Automatic prompt deployment and validation within the CI/CD pipeline.

**External Tool Integration**: Integration with external development tools, documentation systems, and project management platforms.

**Machine Learning Enhancement**: Machine learning-powered prompt optimization based on usage patterns and outcome analysis.

---

## 🔗 Related Documentation

### Core Project Documents
- [README.md](../README.md) - Project overview and comprehensive guide
- [AGENTS.md](../AGENTS.md) - Agent rules and development standards
- [PROJECT_INSTRUCTIONS.md](../docs/root/PROJECT_INSTRUCTIONS.md) - Detailed workflow instructions
- [SYSTEM_INSTRUCTIONS.md](../docs/root/SYSTEM_INSTRUCTIONS.md) - Foundational system instructions

### Architecture Documentation
- [`ADR-0001`](../docs/adrs/adr-0001-core-system-instructions.md) - Core System Instructions
- [`ADR-0002`](../docs/adrs/adr-0002-project-instructions-and-workflow.md) - Alpine-climbing methodology
- [All ADRs](../docs/adrs/) - Complete architectural decision documentation

### Development Resources
- [Environment Guide](../docs/ENVIRONMENT.md) - Comprehensive environment setup
- [Development Tooling](../lib/mix/TOOLING.md) - Complete tooling documentation
- [Component Documentation](../lib/) - Individual component guides

### Usage Examples
- [Development Prompts](development/) - Feature development, bug fixing, refactoring
- [Architecture Prompts](architecture/) - ADR creation, system design, integration
- [Quality Prompts](quality/) - Code review, security analysis, testing strategy

---

*The Prompts System represents a breakthrough in agent-powered development infrastructure, enabling sophisticated human-AI collaboration through carefully crafted, context-aware prompt engineering.*

**System Status**: Production-ready with comprehensive templating and tooling
**Integration Level**: Full project integration with Mix tasks and environment management
**Agent Compatibility**: Designed for multi-agent coordination and role-based interaction
**Last Updated**: December 19, 2024
