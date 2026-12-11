# ADR-XXXX: [Title]

**Date:** [YYYY-MM-DD]
**Status:** [Proposed | Accepted | Deprecated | Superseded]
**Commit Hash:** [Will be filled automatically]

## Metadata

**Tags:** [architecture, design, implementation, security, performance]
**Related Versions:** [List of versions that implement this ADR]
**Changelog Impact:** [high | medium | low]
**User Groups Affected:** [developers, managers, end-users]

## Summary

Brief one-paragraph summary of the architectural decision and its impact.

## Context

What is the issue that we're seeing that is motivating this decision or change?

### Problem Statement

Clear description of the problem we're trying to solve.

### Current State

Description of how things work currently (if applicable).

### Requirements

- Functional requirements
- Non-functional requirements
- Constraints and assumptions

## Decision

What is the change that we're proposing and/or doing?

### Chosen Solution

Detailed description of the solution we've chosen.

### Architecture Overview

```mermaid
graph TD
    A[Component A] --> B[Component B]
    B --> C[Component C]
```

### Implementation Approach

High-level implementation strategy and key technical decisions.

## Consequences

What becomes easier or more difficult to do because of this change?

### Positive Consequences

- Benefits gained from this decision
- Problems solved
- Capabilities enabled

### Negative Consequences

- Trade-offs made
- New risks introduced
- Complexity added

### Neutral Consequences

- Changes that are neither positive nor negative

## Alternatives Considered

What other options did we look at?

### Alternative 1: [Name]

**Description:** Brief description of the alternative.

**Pros:**
- Advantage 1
- Advantage 2

**Cons:**
- Disadvantage 1
- Disadvantage 2

**Why rejected:** Reason for not choosing this option.

### Alternative 2: [Name]

**Description:** Brief description of the alternative.

**Pros:**
- Advantage 1
- Advantage 2

**Cons:**
- Disadvantage 1
- Disadvantage 2

**Why rejected:** Reason for not choosing this option.

## Implementation Plan

### Phase 1: [Phase Name]

**Timeline:** [Duration]
**Deliverables:**
- Deliverable 1
- Deliverable 2

**Success Criteria:**
- Criterion 1
- Criterion 2

### Phase 2: [Phase Name]

**Timeline:** [Duration]
**Deliverables:**
- Deliverable 1
- Deliverable 2

**Success Criteria:**
- Criterion 1
- Criterion 2

## Impact Analysis

### Developer Impact

**What's New for Developers:**
- New tools and workflows available
- Changed development processes
- New skills or knowledge required

**Migration Required:**
- Code changes needed
- Configuration updates
- Development environment updates

### Manager Impact

**What's New for Managers:**
- Process improvements
- Resource allocation changes
- Timeline impacts

**Benefits:**
- Operational improvements
- Risk reductions
- Cost implications

### End User Impact

**What's New for End Users:**
- User experience changes
- New features available
- Performance improvements

**Migration Required:**
- User action needed
- Training requirements
- Compatibility considerations

## Risks and Mitigation

### Technical Risks

| Risk | Probability | Impact | Mitigation Strategy |
|------|------------|--------|-------------------|
| Risk 1 | High/Med/Low | High/Med/Low | Mitigation approach |
| Risk 2 | High/Med/Low | High/Med/Low | Mitigation approach |

### Operational Risks

| Risk | Probability | Impact | Mitigation Strategy |
|------|------------|--------|-------------------|
| Risk 1 | High/Med/Low | High/Med/Low | Mitigation approach |
| Risk 2 | High/Med/Low | High/Med/Low | Mitigation approach |

## Monitoring and Success Metrics

### Key Performance Indicators (KPIs)

- **Metric 1:** Target value and measurement method
- **Metric 2:** Target value and measurement method
- **Metric 3:** Target value and measurement method

### Success Criteria

- [ ] Success criterion 1
- [ ] Success criterion 2
- [ ] Success criterion 3

### Monitoring Plan

**Monitoring Frequency:** [Daily/Weekly/Monthly]
**Review Schedule:** [When and how often to review]
**Responsible Party:** [Who monitors and reports]

## Related Decisions

### Supersedes

- `[ADR-XXXX](adr-XXXX-title.md)` - Brief description of relationship

### Superseded By

- `[ADR-XXXX](adr-XXXX-title.md)` - Brief description of relationship

### Related

- `[ADR-XXXX](adr-XXXX-title.md)` - Brief description of relationship
- `[ADR-XXXX](adr-XXXX-title.md)` - Brief description of relationship

### Depends On

- `[ADR-XXXX](adr-XXXX-title.md)` - Brief description of dependency

### Influences

- `[ADR-XXXX](adr-XXXX-title.md)` - Brief description of influence

## Documentation Updates

### Documentation to Update

- [ ] [README.md](../../README.md) - Section to update
- [ ] [AGENTS.md](../../AGENTS.md) - Guidelines to add
- [ ] [Environment Guide](../../docs/ENVIRONMENT.md) - Configuration changes
- [ ] API Documentation (`mix docs`, served at `/docs/api/`) - API changes
- [ ] [Development Tooling](../../lib/mix/TOOLING.md) - Tool updates

### New Documentation Required

- [ ] Migration guide for version X.X.X
- [ ] Developer tutorial for new feature
- [ ] Operational runbook updates

## References

### External Resources

- `[Resource 1](URL)` - Description of resource
- `[Resource 2](URL)` - Description of resource

### Internal Resources

- `[Internal Doc 1](path)` - Description
- `[Internal Doc 2](path)` - Description

### Research and Analysis

- `[Research Document](path)` - Findings summary
- `[Proof of Concept](path)` - Results and learnings

---

## Changelog Integration

This ADR will automatically appear in changelogs for versions that implement it.

**Template Version:** 1.0
**Last Updated:** [Will be filled automatically]
**Review Status:** [Pending | Approved | Needs Updates]

---

*This ADR follows the project's [ADR-0001](../../docs/adrs/adr-0001-core-system-instructions.md) (Core System Instructions) and [ADR-0002](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) (Project Instructions & Workflow) for architectural decision documentation and alpine-climbing methodology.*
