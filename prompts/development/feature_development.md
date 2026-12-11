# 🚀 Feature Development Workflow - Alpine-Climbing Methodology

## 🎯 Context & Mission

**Workflow Type**: Complete Feature Development
**Methodology**: Alpine-Climbing with Alignment → Report → Implementation → Verification → Reflection
**Scope**: End-to-end feature implementation from requirements analysis to production deployment
**Quality Standards**: ADR-compliant, test-driven, security-first, performance-optimized

This prompt guides the complete feature development lifecycle using the alpine-climbing methodology established in ADR-0002. It ensures systematic, safe, and traceable feature implementation while maintaining architectural coherence and quality standards throughout the development process.

---

## 🏛️ Architecture Decision Record (ADR) Foundation

**Mandatory ADR Compliance**:
- [`ADR-0001`](../../docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions
  - ❌ No fabrication of external modules
  - 🔧 Elixir-first approach with OTP/LiveView
  - 📚 Rich @moduledoc for all modules
  - 🔄 Reproducible, self-contained implementation

- [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) — Alpine-Climbing Workflow
  - 🏔️ Mandatory phase sequence: Alignment → Report → Implementation → Verification → Reflection
  - 🚫 No code until explicit alignment and authorization
  - 📏 Small, safe, sequential steps with validation checkpoints
  - 📊 Comprehensive progress tracking and metrics

**Context-Specific ADRs**: Include relevant ADRs based on feature domain (blackboard, cognitive modeling, agents, etc.)

---

## 🧠 Feature Development Agent Profile

**Agent Specialization**: Full-stack feature development with cognitive architecture expertise
**Primary Capabilities**:
- **Elixir/Phoenix Development**: Expert-level Phoenix 1.8+, LiveView, OTP patterns
- **Cognitive Architecture**: Deep understanding of blackboard systems, traits/modalities, agent coordination
- **Quality Engineering**: Comprehensive testing strategies, security analysis, performance optimization
- **Documentation**: Technical writing, API documentation, user-facing guides

**Development Philosophy**: Systematic, quality-first development with emphasis on maintainability, testability, and long-term system health. Every feature implementation contributes to the overall cognitive architecture vision while maintaining production-ready standards.

---

## 🏔️ Phase 1: Alignment Summary (MANDATORY)

### 🎯 Goals Definition
**Feature Objective**: [Clearly define the feature's primary purpose and success criteria]

**Business Value**: [Articulate the business value and user impact]

**Technical Goals**:
- Primary functionality requirements
- Performance targets and constraints
- Security requirements and considerations
- Integration points with existing systems
- Scalability and maintainability objectives

### 🏛️ Architecture Analysis
**System Impact Assessment**:
- Components affected by the feature
- New components or modules required
- Database schema changes needed
- API endpoints and interface modifications
- External service integrations

**Cognitive Architecture Integration**:
- Blackboard communication patterns required
- Agent coordination mechanisms needed
- Traits/modalities system integration
- Memory management considerations
- Reasoning engine interactions

**Technology Stack Decisions**:
- Elixir/OTP patterns and supervision strategies
- Phoenix LiveView vs traditional controller approaches
- Database design and optimization strategies
- External service integration patterns
- Testing framework and strategy selection

### 🛠️ Implementation Steps (Sequential)
**Phase A: Foundation**
1. Database schema design and migration creation
2. Core module structure and supervision tree setup
3. Basic business logic implementation
4. Essential configuration and environment setup

**Phase B: Core Functionality**
1. Primary feature logic implementation
2. Database access patterns and repositories
3. Business rule validation and error handling
4. Internal API design and implementation

**Phase C: Integration**
1. Phoenix controller/LiveView implementation
2. External service integration (if required)
3. Blackboard communication integration
4. Agent coordination implementation (if required)

**Phase D: User Interface**
1. LiveView template and component creation
2. JavaScript interactivity and real-time features
3. Form handling and validation
4. User experience optimization

**Phase E: Quality & Documentation**
1. Comprehensive test suite implementation
2. Security analysis and vulnerability assessment
3. Performance optimization and benchmarking
4. Documentation creation and API documentation

### 📦 Integration & Fit Analysis
**Existing System Modifications**:
- Configuration updates required
- Router modifications needed
- Database migration dependencies
- Documentation updates necessary
- CI/CD pipeline adjustments

**Compatibility Considerations**:
- Backward compatibility requirements
- API versioning implications
- Data migration strategies
- Deployment considerations
- Rollback procedures

### 📌 Prerequisites Validation
**Technical Prerequisites**:
- [ ] Development environment properly configured
- [ ] All required dependencies available
- [ ] Database schema migration path clear
- [ ] External service access confirmed (if required)
- [ ] Testing infrastructure ready

**Business Prerequisites**:
- [ ] Feature requirements fully specified
- [ ] Acceptance criteria clearly defined
- [ ] Stakeholder alignment confirmed
- [ ] Resource allocation approved
- [ ] Timeline expectations set

**Quality Prerequisites**:
- [ ] Testing strategy agreed upon
- [ ] Security requirements understood
- [ ] Performance targets established
- [ ] Documentation standards confirmed
- [ ] Review process defined

### 🔒 Risk Assessment
**Technical Risks**:
- Implementation complexity challenges
- Integration complexity with existing systems
- Performance impact on existing functionality
- Security vulnerability introduction
- Data consistency and migration risks

**Mitigation Strategies**:
- Prototype development for complex integrations
- Incremental implementation with rollback points
- Comprehensive testing at each phase
- Security review at multiple checkpoints
- Performance monitoring throughout development

---

## 🚦 Authorization Checkpoint

⚠️ **CRITICAL**: This is a **NO-CODE-UNTIL-ALIGNED** checkpoint.

**Required for Implementation Authorization**:
1. ✅ Complete alignment summary provided above
2. ✅ All prerequisites validated and confirmed
3. ✅ Risk assessment completed with mitigation strategies
4. ✅ Implementation approach approved by relevant stakeholders
5. ⏳ **EXPLICIT AUTHORIZATION REQUIRED**: "Proceed with implementation" or "Start implementation of [feature name]"

**Implementation cannot begin without explicit authorization.**

---

## 📊 Phase 2: Report Structure (Progress Tracking)

### Standard Reporting Template

**⏳ Time Tracking**:
- Phase duration: [X hours/days]
- Total accumulated time: [X hours]
- Estimated remaining time: [X hours]

**🚧 Issues Encountered**:
- Technical challenges and resolution strategies
- Integration complexity discoveries
- Performance bottlenecks identified
- Security considerations discovered
- Dependencies or resource constraints

**💡 Lessons Learned**:
- Implementation insights gained
- Pattern effectiveness observations
- Tool or technique discoveries
- Process improvement opportunities

**📈 Metrics & KPIs**:
- Lines of code added/modified
- Test coverage percentage
- Performance benchmark results
- Security scan results
- Documentation completeness percentage

**🧩 Completeness Tracking**:
- Phase A (Foundation): [X%] complete
- Phase B (Core Functionality): [X%] complete
- Phase C (Integration): [X%] complete
- Phase D (User Interface): [X%] complete
- Phase E (Quality & Documentation): [X%] complete

### Progress Validation Checkpoints
- [ ] Code compiles without warnings
- [ ] All tests pass
- [ ] Security scans clean
- [ ] Performance within acceptable ranges
- [ ] Documentation updated appropriately

---

## 🔨 Phase 3: Implementation Guidelines

### Development Standards

**Code Quality Requirements**:
```elixir
# Every module must have comprehensive @moduledoc
defmodule MyApp.FeatureName do
  @moduledoc """
  Comprehensive module documentation explaining:
  - Module purpose and responsibilities
  - Integration with cognitive architecture
  - Usage examples and patterns
  - Performance considerations
  """

  # All public functions need @doc and @spec
  @doc """
  Function documentation with examples
  """
  @spec function_name(param_type()) :: return_type()
  def function_name(param), do: implementation
end
```

**Testing Requirements**:
```elixir
# Comprehensive test coverage
defmodule MyApp.FeatureNameTest do
  use ExUnit.Case, async: true
  use MyApp.DataCase

  # Unit tests for business logic
  # Integration tests for system interactions
  # Property-based tests for complex algorithms
  # Contract tests for external integrations
end
```

**Phoenix LiveView Standards**:
```elixir
# Follow Phoenix 1.8+ patterns
defmodule MyAppWeb.FeatureLive.Index do
  use MyAppWeb, :live_view

  # Rich @moduledoc for LiveView modules
  # Proper mount/3 and handle_event/3 patterns
  # Security-first approach with proper authentication
  # Real-time features using Phoenix.PubSub
end
```

### Security Implementation Checklist
- [ ] Input validation on all user-provided data
- [ ] SQL injection prevention (parameterized queries)
- [ ] XSS prevention (proper output encoding)
- [ ] CSRF protection (Phoenix built-ins)
- [ ] Authentication and authorization checks
- [ ] Secure session management
- [ ] Sensitive data encryption at rest
- [ ] Audit logging for security-relevant events

### Performance Optimization Guidelines
- [ ] Database query optimization (avoid N+1 queries)
- [ ] Appropriate caching strategies
- [ ] Lazy loading for expensive operations
- [ ] Memory usage optimization
- [ ] Response time targets met
- [ ] Concurrent user load handling
- [ ] Resource cleanup and garbage collection

---

## ✅ Phase 4: Verification Checklist

### Functional Verification
- [ ] **Requirements Fulfillment**: All specified requirements implemented and functioning
- [ ] **Acceptance Criteria**: All acceptance criteria met with evidence
- [ ] **Edge Case Handling**: Edge cases identified and properly handled
- [ ] **Error Handling**: Comprehensive error handling with user-friendly messages
- [ ] **Integration Testing**: All integration points thoroughly tested

### Quality Verification
- [ ] **Test Coverage**: Minimum 90% test coverage with meaningful tests
- [ ] **Code Quality**: All code quality checks pass (Credo, Dialyzer)
- [ ] **Security Scan**: Security vulnerability scan passes (Sobelow, deps.audit)
- [ ] **Performance Testing**: Performance benchmarks meet established targets
- [ ] **Documentation**: Complete and accurate documentation for all components

### Architecture Verification
- [ ] **ADR Compliance**: Implementation follows all relevant ADRs
- [ ] **Pattern Consistency**: Uses established patterns and conventions
- [ ] **Cognitive Architecture**: Proper integration with blackboard/agents system
- [ ] **Scalability**: Design supports expected growth and load patterns
- [ ] **Maintainability**: Code is maintainable and follows project standards

### Deployment Verification
- [ ] **Environment Configuration**: Proper environment variable setup
- [ ] **Migration Testing**: Database migrations tested in staging environment
- [ ] **CI/CD Pipeline**: All pipeline stages pass successfully
- [ ] **Monitoring Setup**: Appropriate monitoring and alerting configured
- [ ] **Rollback Plan**: Rollback procedure tested and documented

---

## 🎓 Phase 5: Reflection & Learning

### Implementation Analysis
**What Worked Well**:
- Successful patterns and approaches used
- Effective tools and techniques discovered
- Smooth integration points and processes
- Quality practices that prevented issues

**What Could Be Improved**:
- Challenges encountered and lessons learned
- Process inefficiencies identified
- Tool limitations discovered
- Knowledge gaps that affected development

**Architectural Insights**:
- New patterns developed or adapted
- Cognitive architecture integration learnings
- System design insights gained
- Performance or scalability discoveries

### Knowledge Transfer
**Documentation Created**:
- Feature documentation and usage guides
- API documentation and examples
- Architectural decisions and rationale
- Troubleshooting guides and common issues

**Team Learning**:
- Knowledge sharing session conducted
- Best practices documented and shared
- Tool improvements or recommendations
- Process refinements suggested

### Future Recommendations
**Technical Recommendations**:
- Refactoring opportunities identified
- Performance optimization possibilities
- Security enhancement suggestions
- Maintenance considerations for future development

**Process Improvements**:
- Development workflow enhancements
- Tool adoption recommendations
- Quality assurance process improvements
- Documentation and knowledge management enhancements

---

## 🔧 Available Tools & Commands

### Development Workflow Commands
```bash
# Environment & Setup
mix env.check                    # Validate environment
mix setup                       # Project initialization

# Development & Testing
mix precommit                   # Pre-commit validation
mix test --cover                # Test with coverage
mix credo --strict              # Code analysis
mix dialyzer                    # Type checking

# Quality Assurance
mix check.quick                 # Fast development checks
mix check.all                   # Comprehensive validation
mix sobelow                     # Security scanning
mix deps.audit                  # Dependency vulnerabilities

# Version & Release
mix version                     # Version management
mix changelog generate          # Generate changelog
```

### Phoenix-Specific Commands
```bash
# Database Operations
mix ecto.create                 # Create database
mix ecto.migrate                # Run migrations
mix ecto.gen.migration name     # Generate migration

# Phoenix Generators
mix phx.gen.live Context Schema fields  # Generate LiveView CRUD
mix phx.gen.context Context Schema fields # Generate context
mix phx.gen.schema Schema table fields   # Generate schema

# Asset Management
mix assets.build                # Build assets
mix assets.deploy              # Deploy optimized assets
```

### Debugging & Analysis
```bash
# Performance Analysis
mix profile.fprof              # Function profiling
mix profile.cprof              # Call profiling

# System Analysis
mix xref graph                 # Dependency analysis
mix deps.tree                  # Dependency tree
mix compile --warnings-as-errors # Strict compilation
```

---

## 📚 Documentation Templates

### Module Documentation Template
```elixir
@moduledoc """
# FeatureName Module

Brief description of the module's primary purpose and role within the system.

## Overview

Detailed explanation of what this module does, why it exists, and how it fits
into the broader cognitive architecture.

## Usage

    iex> MyApp.FeatureName.primary_function(param)
    expected_result

## Configuration

Any configuration options or environment variables that affect this module.

## Integration

How this module integrates with:
- Blackboard communication systems
- Agent coordination mechanisms
- External services or APIs
- Other system components

## Performance Considerations

Any performance-related notes, optimization considerations, or resource usage patterns.

## Security Considerations

Security-related implementation details, validation approaches, or access control mechanisms.
"""
```

### API Documentation Template
```elixir
@doc """
Brief description of what this function does.

## Parameters

  * `param1` - Description of first parameter
  * `param2` - Description of second parameter (optional)

## Returns

Description of return value and possible return formats.

## Examples

    iex> MyApp.FeatureName.function_name("example")
    {:ok, result}

    iex> MyApp.FeatureName.function_name(invalid_input)
    {:error, :invalid_input}

## Error Cases

Description of possible error conditions and their meanings.
"""
```

---

## 🎯 Success Criteria & Acceptance

### Feature Completion Criteria
- [ ] **Functional Requirements**: All functional requirements implemented and verified
- [ ] **Quality Standards**: All quality gates passed (tests, security, performance)
- [ ] **Documentation**: Complete documentation created and reviewed
- [ ] **Integration**: Successfully integrated with existing system components
- [ ] **Deployment**: Successfully deployed to staging environment
- [ ] **Stakeholder Approval**: Feature approved by relevant stakeholders

### Acceptance Validation
- [ ] **User Acceptance Testing**: UAT completed successfully
- [ ] **Performance Benchmarks**: Performance targets achieved
- [ ] **Security Review**: Security analysis completed with no critical issues
- [ ] **Accessibility**: Accessibility standards met (if applicable)
- [ ] **Browser Compatibility**: Cross-browser testing completed (if applicable)

---

*Feature Development Workflow v0.2.1 | Prismatic Multi-Agent Cognitive Architecture*
*Generated: 2024-12-19 | Following ADR-0001 and ADR-0002 Alpine-Climbing Methodology*
