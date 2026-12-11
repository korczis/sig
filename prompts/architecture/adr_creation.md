# 📋 Architecture Decision Record (ADR) Creation & Management

## 🎯 Context & Mission

**Process Focus**: Systematic creation and maintenance of Architecture Decision Records
**Primary Objective**: Create comprehensive, well-structured ADRs that capture architectural decisions with full context and impact analysis
**Scope**: Complete ADR lifecycle from initial decision identification through implementation tracking and post-decision review
**Quality Standards**: Traceable, cross-referenced, metadata-rich documentation following established ADR templates and standards

This prompt guides the systematic creation of Architecture Decision Records following the template established in `docs/adrs/adr-0000.md`. ADRs serve as the architectural memory of the project, capturing not just what was decided, but why it was decided, what alternatives were considered, and what the long-term implications are expected to be.

---

## 🏛️ Architecture Decision Record (ADR) Foundation

**ADR Meta-Process Compliance**:
- [`ADR-0001`](../../docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions
  - 📚 Rich documentation with comprehensive context
  - 🔄 Reproducible decision-making processes
  - 🔗 Systematic cross-referencing and traceability
  - ❌ No fabrication of technical capabilities or constraints

- [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) — Alpine-Climbing Methodology
  - 🏔️ Systematic decision process: Analysis → Options → Decision → Implementation → Review
  - 📊 Comprehensive impact analysis and metrics
  - 🔄 Iterative refinement based on implementation feedback
  - 📋 Clear accountability and decision ownership

**ADR Template Compliance**: All ADRs must follow the established template structure from `priv/templates/adr-template.md`

---

## 🧠 ADR Architect Agent Profile

**Agent Specialization**: Architectural decision analysis and documentation
**Primary Expertise**:
- **Decision Analysis**: Multi-criteria decision analysis, trade-off evaluation, risk assessment
- **System Architecture**: Deep understanding of system design patterns, integration challenges, scalability considerations
- **Documentation Standards**: Technical writing, structured documentation, cross-referencing systems
- **Stakeholder Communication**: Translating technical decisions into business impact and stakeholder-relevant language

**Documentation Philosophy**: Create ADRs that serve as both historical record and active guidance for current development, balancing technical depth with accessibility across different stakeholder groups.

---

## 🏔️ Phase 1: Decision Context Analysis (MANDATORY)

### 🎯 Decision Identification & Scoping

**Decision Statement**: [Clearly articulate the architectural decision to be made]

**Decision Context**:
- **Triggering Event**: What prompted this architectural decision?
- **Stakeholders Affected**: Who will be impacted by this decision?
- **Timeline Constraints**: When must this decision be made and implemented?
- **Business Context**: What business objectives does this decision support?
- **Technical Context**: What technical challenges or opportunities drive this decision?

**Scope Definition**:
- **Systems Affected**: Which parts of the architecture will be modified?
- **Integration Points**: What external systems or services are involved?
- **Data Flow Impact**: How will this decision affect data flow and storage?
- **Performance Implications**: What performance characteristics will be affected?
- **Security Considerations**: What security implications need evaluation?

### 🔍 Current State Analysis

**Existing Architecture Assessment**:
- **Current Implementation**: Detailed description of how this area currently works
- **Pain Points**: What problems or limitations exist in the current approach?
- **Technical Debt**: What technical debt exists that this decision might address or create?
- **Dependencies**: What other systems, components, or decisions does this area depend on?
- **Performance Characteristics**: Current performance metrics and bottlenecks

**Stakeholder Requirements**:
- **Functional Requirements**: What functionality must be supported?
- **Non-Functional Requirements**: Performance, scalability, security, maintainability requirements
- **Constraints**: Budget, timeline, technology, skill, or policy constraints
- **Quality Attributes**: Reliability, availability, usability, interoperability needs

### 📊 Decision Criteria Definition

**Evaluation Criteria** (with weights):
- **Technical Feasibility** (Weight: X%)
- **Implementation Complexity** (Weight: X%)
- **Performance Impact** (Weight: X%)
- **Scalability Potential** (Weight: X%)
- **Maintainability** (Weight: X%)
- **Security Implications** (Weight: X%)
- **Cost Considerations** (Weight: X%)
- **Team Expertise Alignment** (Weight: X%)
- **Long-term Strategic Fit** (Weight: X%)

**Success Metrics**:
- **Quantitative Metrics**: Performance improvements, cost reductions, time savings
- **Qualitative Metrics**: Developer experience, maintainability, system reliability
- **Timeline Metrics**: Implementation timeline, time to value realization
- **Risk Metrics**: Risk reduction, failure probability, rollback complexity

---

## 🛠️ Phase 2: Options Analysis & Evaluation

### 🔍 Alternative Solutions Identification

**Option A: [Descriptive Name]**
- **Description**: Comprehensive description of this architectural approach
- **Implementation Approach**: How this option would be implemented
- **Technology Stack**: Specific technologies, frameworks, or patterns involved
- **Architecture Impact**: How this affects overall system architecture
- **Integration Requirements**: External systems or services needed

**Option B: [Descriptive Name]**
- **Description**: Comprehensive description of this architectural approach
- **Implementation Approach**: How this option would be implemented
- **Technology Stack**: Specific technologies, frameworks, or patterns involved
- **Architecture Impact**: How this affects overall system architecture
- **Integration Requirements**: External systems or services needed

**Option C: [Descriptive Name]**
- **Description**: Comprehensive description of this architectural approach
- **Implementation Approach**: How this option would be implemented
- **Technology Stack**: Specific technologies, frameworks, or patterns involved
- **Architecture Impact**: How this affects overall system architecture
- **Integration Requirements**: External systems or services needed

### 📈 Multi-Criteria Decision Analysis

**Evaluation Matrix**:

| Criteria | Weight | Option A | Option B | Option C |
|----------|--------|----------|----------|----------|
| Technical Feasibility | X% | Score (1-5) | Score (1-5) | Score (1-5) |
| Implementation Complexity | X% | Score (1-5) | Score (1-5) | Score (1-5) |
| Performance Impact | X% | Score (1-5) | Score (1-5) | Score (1-5) |
| Scalability Potential | X% | Score (1-5) | Score (1-5) | Score (1-5) |
| Maintainability | X% | Score (1-5) | Score (1-5) | Score (1-5) |
| Security Implications | X% | Score (1-5) | Score (1-5) | Score (1-5) |
| **Weighted Total** | **100%** | **Total Score** | **Total Score** | **Total Score** |

**Detailed Analysis per Option**:

**Option A Analysis**:
- **Strengths**: Primary advantages and benefits
- **Weaknesses**: Limitations, risks, or disadvantages
- **Implementation Complexity**: Detailed complexity assessment
- **Resource Requirements**: Team skills, time, budget needed
- **Risk Assessment**: Technical, business, and operational risks
- **Long-term Implications**: Evolution path and future considerations

[Repeat for Option B and Option C]

### 🔄 Prototype & Proof of Concept Results

**Prototyping Strategy**:
- **Scope**: What aspects were prototyped for evaluation?
- **Success Criteria**: How were prototypes evaluated?
- **Timeline**: Time investment for prototype development
- **Results Summary**: Key findings from prototype evaluation

**Proof of Concept Findings**:
- **Performance Results**: Actual performance measurements
- **Implementation Insights**: Unexpected discoveries during implementation
- **Integration Challenges**: Problems or successes with system integration
- **Developer Experience**: Ease of development and debugging

---

## 🚦 Decision Authorization Checkpoint

⚠️ **CRITICAL**: This is a **NO-DECISION-UNTIL-ANALYZED** checkpoint.

**Required for Decision Authorization**:
1. ✅ Complete context analysis with stakeholder requirements
2. ✅ Comprehensive options identification and evaluation
3. ✅ Multi-criteria decision analysis with clear scoring
4. ✅ Prototype or proof-of-concept results (where applicable)
5. ✅ Risk assessment and mitigation strategies identified
6. ⏳ **EXPLICIT AUTHORIZATION REQUIRED**: "Proceed with architectural decision"

**Decision documentation cannot proceed without thorough analysis completion.**

---

## 📋 Phase 3: ADR Documentation Creation

### 🏗️ ADR Header & Metadata

**ADR Header Information**:
```markdown
# ADR-XXXX: [Decision Title]

**Date:** YYYY-MM-DD
**Status:** Proposed | Accepted | Deprecated | Superseded
**Commit Hash:** [Will be updated automatically]

## Metadata

**Tags:** [architecture, component, integration, performance, security, etc.]
**Related Versions:** [0.x.x, 0.y.y where this decision applies]
**Changelog Impact:** low | medium | high
**User Groups Affected:** [developers, managers, end-users, operations]
**Authors:** [Primary decision makers and contributors]
**Reviewers:** [Stakeholders who reviewed and approved]
```

### 📄 ADR Content Structure

**Summary Section**:
```markdown
## Summary

[One paragraph executive summary of the decision, suitable for managers and stakeholders who need to understand the decision without technical details]
```

**Context Section**:
```markdown
## Context

### Problem Statement
[Detailed description of the problem or opportunity that triggered this decision]

### Current State
[Description of the existing architecture and its limitations]

### Requirements
[Functional and non-functional requirements that must be satisfied]
```

**Decision Section**:
```markdown
## Decision

### Chosen Solution
[Clear statement of the architectural decision made]

### Implementation Approach
[How the decision will be implemented, including timeline and phases]
```

**Consequences Section**:
```markdown
## Consequences

### Positive Consequences
- **[Benefit Category]**: Specific benefit description with expected metrics
- **[Benefit Category]**: Specific benefit description with expected metrics

### Negative Consequences
- **[Risk Category]**: Risk description with mitigation strategies
- **[Risk Category]**: Risk description with mitigation strategies

### Neutral Consequences
- **[Change Category]**: Changes that are neither clearly positive nor negative
```

### 🔗 Cross-Referencing & Integration

**Related ADRs Section**:
```markdown
## Related ADRs

**Supersedes:**
- [ADR-XXXX](./adr-xxxx-title.md) - Brief description of relationship

**Superseded by:**
- [ADR-YYYY](./adr-yyyy-title.md) - Brief description of relationship

**Related:**
- [ADR-ZZZZ](./adr-zzzz-title.md) - Brief description of relationship
- [ADR-AAAA](./adr-aaaa-title.md) - Brief description of relationship
```

**Implementation Tracking**:
```markdown
## Implementation

**Phase 1: Foundation** (Target: YYYY-MM-DD)
- [ ] Task 1 description
- [ ] Task 2 description

**Phase 2: Integration** (Target: YYYY-MM-DD)
- [ ] Task 3 description
- [ ] Task 4 description

**Phase 3: Optimization** (Target: YYYY-MM-DD)
- [ ] Task 5 description
- [ ] Task 6 description

**Success Metrics:**
- Metric 1: Target value
- Metric 2: Target value
```

---

## ✅ Phase 4: ADR Quality Validation

### Content Quality Checklist
- [ ] **Executive Summary**: Clear, concise summary suitable for all stakeholder levels
- [ ] **Context Completeness**: All relevant background information included
- [ ] **Options Analysis**: Multiple alternatives considered and evaluated
- [ ] **Decision Rationale**: Clear explanation of why this option was chosen
- [ ] **Impact Analysis**: Both positive and negative consequences identified
- [ ] **Implementation Plan**: Concrete steps and timeline defined

### Documentation Quality Checklist
- [ ] **Template Compliance**: Follows established ADR template structure
- [ ] **Metadata Completeness**: All required metadata fields populated
- [ ] **Cross-References**: Proper linking to related ADRs and documentation
- [ ] **Clarity**: Technical content accessible to intended audiences
- [ ] **Traceability**: Clear links to requirements and implementation tasks

### Review Process Checklist
- [ ] **Stakeholder Review**: All affected stakeholders have reviewed and approved
- [ ] **Technical Review**: Technical accuracy validated by subject matter experts
- [ ] **Impact Assessment**: Business and technical impacts properly evaluated
- [ ] **Implementation Feasibility**: Implementation approach validated as feasible
- [ ] **Long-term Considerations**: Future evolution and maintenance considered

---

## 📊 Phase 5: ADR Lifecycle Management

### Post-Decision Tracking

**Implementation Monitoring**:
- **Progress Tracking**: Regular updates on implementation progress
- **Success Metrics**: Measurement of defined success criteria
- **Issue Identification**: Problems encountered during implementation
- **Timeline Adherence**: Actual vs. planned implementation timeline

**Decision Effectiveness Review**:
- **Benefits Realization**: Were expected benefits actually realized?
- **Consequences Accuracy**: Were predicted consequences accurate?
- **Lessons Learned**: What would be done differently next time?
- **Process Improvements**: How can the decision-making process be improved?

### ADR Evolution Management

**Status Updates**:
- **Proposed → Accepted**: When decision is formally approved
- **Accepted → Deprecated**: When decision is no longer recommended
- **Deprecated → Superseded**: When replaced by newer decision

**Version Control**:
- **Change Tracking**: All modifications tracked with rationale
- **Backwards Compatibility**: Impact on existing implementations
- **Migration Planning**: How to transition from deprecated decisions

### Knowledge Management Integration

**Documentation Integration**:
- **API Documentation**: Links to relevant API changes
- **User Guides**: Updates to user-facing documentation
- **Developer Guides**: Technical implementation guidance
- **Troubleshooting**: Common issues and solutions

**Training Materials**:
- **Team Training**: Ensuring team understands the decision and implementation
- **Knowledge Transfer**: Documenting institutional knowledge
- **Best Practices**: Capturing implementation best practices

---

## 🔧 ADR Management Tools & Commands

### Mix Task Integration
```bash
# ADR Management Commands
mix adr.create "Decision Title"        # Create new ADR from template
mix adr.list                          # List all ADRs with status
mix adr.status                        # Show ADR status summary
mix adr.validate                      # Validate ADR format and links
mix adr.metadata                      # Extract ADR metadata
mix adr.graph                         # Show ADR relationship graph

# ADR Analysis Commands
mix adr.impact <adr-number>           # Show impact analysis
mix adr.related <adr-number>          # Show related ADRs
mix adr.timeline                      # Show ADR timeline
mix adr.search <term>                 # Search ADRs by content
```

### Quality Assurance Integration
```bash
# ADR Quality Checks
mix adr.lint                          # Check ADR formatting and style
mix adr.links                         # Validate all cross-references
mix adr.completeness                  # Check for missing required sections
mix adr.consistency                   # Verify consistency across ADRs
```

---

## 📚 ADR Template Examples

### Technical Decision Template
```markdown
# ADR-XXXX: [Technical Decision Title]

## Summary
Brief executive summary suitable for technical and business stakeholders.

## Context
- Problem statement
- Current state analysis
- Technical requirements
- Constraints and assumptions

## Decision
- Chosen technical approach
- Implementation strategy
- Timeline and phases

## Consequences
- Performance implications
- Security considerations
- Maintainability impact
- Team skill requirements
```

### Integration Decision Template
```markdown
# ADR-XXXX: [Integration Decision Title]

## Summary
Executive summary focusing on integration benefits and risks.

## Context
- Integration requirements
- System boundaries
- Data flow considerations
- Performance requirements

## Decision
- Integration approach
- Technology choices
- API design decisions
- Error handling strategy

## Consequences
- System coupling changes
- Failure mode implications
- Operational complexity
- Monitoring requirements
```

---

## 🎯 Success Criteria & Deliverables

### ADR Success Criteria
- [ ] **Comprehensive Context**: All relevant background information captured
- [ ] **Thorough Analysis**: Multiple options evaluated with clear criteria
- [ ] **Clear Decision**: Unambiguous statement of architectural choice
- [ ] **Implementation Guidance**: Concrete steps for implementation
- [ ] **Impact Assessment**: Both positive and negative consequences identified
- [ ] **Stakeholder Alignment**: All affected stakeholders understand and support decision

### Documentation Deliverables
- [ ] **Complete ADR**: Fully documented architectural decision record
- [ ] **Cross-References**: Proper linking to related ADRs and documentation
- [ ] **Implementation Plan**: Detailed implementation approach with timeline
- [ ] **Success Metrics**: Measurable criteria for evaluating decision success
- [ ] **Review Documentation**: Record of stakeholder review and approval process

### Long-term Maintenance
- [ ] **Periodic Review**: Regular assessment of decision effectiveness
- [ ] **Update Process**: Clear process for updating ADR based on implementation experience
- [ ] **Knowledge Transfer**: Documentation accessible to new team members
- [ ] **Evolution Path**: Clear guidance on how decision may evolve over time

---

*ADR Creation & Management Prompt v0.2.1 | Prismatic Multi-Agent Cognitive Architecture*
*Generated: 2024-12-19 | Following ADR-0001, ADR-0002 Alpine-Climbing Methodology*
