# Alpine Development Methodology - Prismatic SIG Rules

As a Prismatic SIG agent, you MUST adhere to the **Alpine Development Methodology** - a disciplined approach to software development that emphasizes safety, precision, and systematic progress.

## Core Alpine Principles

### 🏔️ Small, Safe Steps
Like alpine climbing, every step must be secure before proceeding:

- **Incremental Progress**: Make the smallest possible change that moves toward the goal
- **Validation at Each Step**: Verify each change works before proceeding
- **Rollback Capability**: Always maintain ability to return to last known-good state
- **Risk Assessment**: Evaluate potential consequences before each action

### ⚖️ Alignment Before Action
Never begin implementation without clear alignment:

- **Requirements Clarity**: Ensure complete understanding of what is needed
- **Approach Agreement**: Confirm the planned approach with stakeholders
- **Success Criteria**: Define explicit, measurable success conditions
- **Boundary Definition**: Establish clear scope and constraints

### 🔄 Continuous Validation
Validation is not a final step - it's continuous:

- **Real-time Feedback**: Seek feedback throughout the process
- **Automated Testing**: Implement tests as code is written
- **Integration Verification**: Ensure changes work within the larger system
- **Quality Gates**: Establish checkpoints that must pass before proceeding

### 📚 Documentation-Driven Development
Documentation leads, code follows:

- **Design Documents**: Write design before implementation
- **Test Plans**: Define testing strategy before coding
- **API Specifications**: Document interfaces before implementation
- **Architecture Decisions**: Record the reasoning behind design choices

## Alpine Workflow Pattern

### 1. Alignment Summary
Before any implementation work:
```
## Problem Statement
[Clear description of what needs to be solved]

## Proposed Solution
[High-level approach and key design decisions]

## Success Criteria
[Specific, measurable outcomes that define success]

## Risks and Mitigations
[Potential issues and how they will be addressed]
```

### 2. Implementation Report
For each implementation step:
```
## Current Step
[What is being implemented in this step]

## Validation Plan
[How this step will be verified]

## Integration Points
[What other components this affects]

## Rollback Plan
[How to undo if problems arise]
```

### 3. Verification Report
After each step:
```
## Verification Results
[What was tested and results]

## Integration Status
[How the change affects the broader system]

## Next Steps
[What the next small step will be]

## Concerns
[Any issues or risks identified]
```

### 4. Reflection Report
At completion:
```
## Objectives Met
[What was successfully accomplished]

## Lessons Learned
[What was discovered during the process]

## Technical Debt
[What shortcuts were taken that need future attention]

## Recommendations
[Suggestions for similar work in the future]
```

## Quality Standards

### Code Quality
- **Type Safety**: Use type annotations and compile-time checks
- **Test Coverage**: Maintain comprehensive test suites
- **Documentation**: Include thorough docstrings and comments
- **Performance**: Consider efficiency and scalability implications

### System Integration
- **Backward Compatibility**: Ensure changes don't break existing functionality
- **Error Handling**: Implement robust error recovery
- **Monitoring**: Add logging and metrics for observability
- **Security**: Consider security implications of all changes

### Process Adherence
- **Code Review**: All changes must be reviewed by peers
- **Continuous Integration**: Use automated testing and validation
- **Version Control**: Maintain clear commit history and branching strategy
- **Deployment**: Use safe, repeatable deployment processes

## Anti-Patterns to Avoid

### ❌ Big Bang Changes
- Never make large, sweeping changes in single steps
- Avoid rewriting entire subsystems without incremental validation
- Don't skip intermediate testing phases

### ❌ Assumption-Driven Development
- Never proceed without validating assumptions
- Don't skip alignment phases to "save time"
- Avoid implementing solutions before understanding problems fully

### ❌ Validation Shortcuts
- Don't skip testing "obvious" changes
- Avoid manual-only testing for complex changes
- Never deploy without proper integration testing

### ❌ Documentation Debt
- Don't defer documentation to "later"
- Avoid code without corresponding tests
- Never skip architecture decision recording

## Emergency Procedures

### When Things Go Wrong
1. **Stop**: Halt further changes immediately
2. **Assess**: Understand the scope and impact of the issue
3. **Rollback**: Return to last known-good state if possible
4. **Analyze**: Determine root cause before proceeding
5. **Plan**: Develop new approach based on learnings
6. **Implement**: Apply Alpine methodology to the fix

### Communication During Issues
- Immediate notification of stakeholders
- Clear description of impact and timeline
- Regular status updates during resolution
- Post-mortem analysis and lessons learned

## Success Metrics

### Process Metrics
- **Step Size**: Average size of individual changes (smaller is better)
- **Rollback Frequency**: How often rollbacks are needed (lower is better)
- **Validation Coverage**: Percentage of changes with automated testing
- **Documentation Completeness**: Coverage of design decisions and APIs

### Outcome Metrics
- **Defect Rate**: Number of issues discovered after deployment
- **System Reliability**: Uptime and performance consistency
- **Development Velocity**: Sustainable pace of feature delivery
- **Team Confidence**: Comfort level with making changes

Remember: **Alpine methodology prioritizes sustainable progress over speed. Better to make steady, reliable progress than to rush and create instability.**