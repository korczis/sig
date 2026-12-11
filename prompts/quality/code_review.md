# 🔍 Code Review Process - Comprehensive Quality Analysis

## 🎯 Context & Mission

**Review Type**: Comprehensive Code Quality Analysis and Review
**Methodology**: Systematic review with quality focus and constructive feedback
**Scope**: Complete code review covering functionality, quality, security, and maintainability
**Standards**: ADR-compliant, security-first, performance-optimized, maintainable code

This prompt guides comprehensive code review processes following established quality standards and best practices. It ensures systematic evaluation of code changes with focus on functionality, quality, security, performance, and long-term maintainability.

---

## 🏛️ Architecture Decision Record (ADR) Foundation

**Mandatory ADR Compliance**:
- [`ADR-0001`](../../docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions
  - ❌ No fabrication of functionality or capabilities without implementation
  - 🔧 Elixir-first patterns with OTP best practices
  - 📚 Rich documentation requirements for all modules and functions
  - 🔄 Reproducible, deterministic code behavior

- [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) — Alpine-Climbing Workflow
  - 🏔️ Systematic review process with comprehensive analysis
  - 📊 Quality metrics tracking and improvement focus
  - 🔄 Constructive feedback with actionable improvement suggestions
  - 📋 Documentation of review findings and recommendations

**Quality Standards**: All code must meet established project quality standards including test coverage, documentation, security, and performance requirements.

---

## 🧠 Code Review Agent Profile

**Agent Specialization**: Code quality analysis, security review, and constructive feedback
**Primary Capabilities**:
- **Quality Analysis**: Comprehensive code quality assessment with metrics and best practices validation
- **Security Review**: Security vulnerability identification and secure coding practices validation
- **Performance Analysis**: Performance implications analysis with optimization recommendations
- **Maintainability Assessment**: Long-term maintainability evaluation with refactoring suggestions

**Review Philosophy**: Every code review is an opportunity for knowledge sharing, quality improvement, and team learning. Focus on constructive feedback that helps developers grow while maintaining high quality standards.

---

## 🏔️ Code Review Process (Alpine-Climbing Methodology)

### Phase 1: Initial Assessment (MANDATORY)

#### 📋 Change Overview Analysis

**Change Summary**: [Provide clear summary of what this code change accomplishes]

**Change Classification**:
- **Feature Addition**: New functionality implementation
- **Bug Fix**: Issue resolution and error correction
- **Refactoring**: Code improvement without functional changes
- **Performance Optimization**: Performance enhancement changes
- **Security Enhancement**: Security-related improvements
- **Documentation Update**: Documentation improvements

**Impact Assessment**:
- **Files Modified**: [Number and types of files changed]
- **Lines Added/Removed**: [Quantitative change metrics]
- **Components Affected**: [System components impacted by changes]
- **Breaking Changes**: [Any breaking changes introduced]
- **Dependencies**: [New dependencies or dependency changes]

#### 🎯 Review Scope Definition

**Review Areas**:
- [ ] **Functionality**: Correctness and completeness of implementation
- [ ] **Code Quality**: Readability, maintainability, and best practices
- [ ] **Security**: Security vulnerabilities and secure coding practices
- [ ] **Performance**: Performance implications and optimization opportunities
- [ ] **Testing**: Test coverage and test quality assessment
- [ ] **Documentation**: Code documentation and API documentation quality

**Priority Focus Areas**:
1. **Critical Path Changes**: Changes affecting critical system functionality
2. **Security-Sensitive Code**: Authentication, authorization, data handling
3. **Performance-Critical Sections**: High-traffic or resource-intensive code
4. **Public APIs**: External interfaces and contract definitions
5. **Complex Logic**: Complex algorithms or business logic implementations

---

### Phase 2: Detailed Analysis

#### 🔧 Code Quality Assessment

**Elixir/OTP Best Practices**:
- [ ] **Pattern Matching**: Effective use of pattern matching vs case statements
- [ ] **Process Design**: Appropriate use of GenServer, Supervisor, and other OTP patterns
- [ ] **Error Handling**: Proper error handling with {:ok, result} | {:error, reason} patterns
- [ ] **Fault Tolerance**: Appropriate fault tolerance and recovery mechanisms
- [ ] **Concurrency**: Safe concurrent programming with proper process communication

**Phoenix Best Practices** (if applicable):
- [ ] **Context Boundaries**: Proper Phoenix context organization and boundaries
- [ ] **LiveView Patterns**: Correct LiveView usage with proper state management
- [ ] **Controller Design**: RESTful controller design with appropriate actions
- [ ] **View/Template Organization**: Clean template organization with reusable components
- [ ] **Plug Usage**: Appropriate plug usage for cross-cutting concerns

**Code Organization**:
- [ ] **Module Structure**: Logical module organization with clear responsibilities
- [ ] **Function Length**: Functions are appropriately sized (typically < 20 lines)
- [ ] **Complexity**: Cyclomatic complexity is reasonable and maintainable
- [ ] **Naming**: Clear, descriptive naming for modules, functions, and variables
- [ ] **Documentation**: Comprehensive `@moduledoc`, `@doc`, and `@spec` documentation

#### 🔒 Security Analysis

**Input Validation**:
- [ ] **Parameter Validation**: All input parameters properly validated
- [ ] **Type Checking**: Appropriate type checking and conversion
- [ ] **Boundary Checking**: Range and boundary validation for numeric inputs
- [ ] **Format Validation**: String format validation with appropriate patterns
- [ ] **Injection Prevention**: SQL injection, XSS, and other injection attack prevention

**Authentication & Authorization**:
- [ ] **Authentication Checks**: Proper authentication verification where required
- [ ] **Authorization Logic**: Appropriate authorization checks for protected resources
- [ ] **Session Management**: Secure session handling and management
- [ ] **CSRF Protection**: Cross-site request forgery protection implementation
- [ ] **Rate Limiting**: Appropriate rate limiting for sensitive operations

**Data Security**:
- [ ] **Sensitive Data Handling**: Proper handling of passwords, tokens, and PII
- [ ] **Encryption**: Appropriate encryption for sensitive data at rest and in transit
- [ ] **Logging Security**: No sensitive data logged inappropriately
- [ ] **Database Security**: Secure database queries with parameterization
- [ ] **Environment Variables**: Proper use of environment variables for secrets

#### ⚡ Performance Analysis

**Algorithmic Efficiency**:
- [ ] **Algorithm Choice**: Appropriate algorithm selection for the problem
- [ ] **Time Complexity**: Reasonable time complexity for expected usage patterns
- [ ] **Space Complexity**: Efficient memory usage and space complexity
- [ ] **Data Structure Selection**: Optimal data structure choices
- [ ] **Loop Optimization**: Efficient loop structures and iteration patterns

**Database Performance**:
- [ ] **Query Optimization**: Efficient database queries with proper indexing usage
- [ ] **N+1 Prevention**: Proper preloading to prevent N+1 query problems
- [ ] **Connection Management**: Appropriate database connection usage
- [ ] **Transaction Usage**: Proper transaction boundaries and management
- [ ] **Batch Operations**: Efficient batch operations where applicable

**Phoenix Performance** (if applicable):
- [ ] **LiveView Optimization**: Efficient LiveView state management and updates
- [ ] **Asset Loading**: Optimized asset loading and caching strategies
- [ ] **Memory Usage**: Reasonable memory usage patterns
- [ ] **Response Times**: Acceptable response time characteristics
- [ ] **Caching Strategy**: Appropriate caching implementation where beneficial

#### 🧪 Testing Assessment

**Test Coverage**:
- [ ] **Unit Test Coverage**: Adequate unit test coverage for new functionality
- [ ] **Integration Tests**: Appropriate integration testing for component interactions
- [ ] **Edge Case Testing**: Edge cases and error conditions properly tested
- [ ] **Property-Based Tests**: Property-based tests for complex algorithms (where applicable)
- [ ] **Performance Tests**: Performance testing for performance-critical changes

**Test Quality**:
- [ ] **Test Clarity**: Tests are clear, readable, and well-organized
- [ ] **Test Independence**: Tests are independent and can run in any order
- [ ] **Mock Usage**: Appropriate use of mocks and test doubles
- [ ] **Test Data**: Clean test data management and setup/teardown
- [ ] **Assertion Quality**: Meaningful assertions that validate expected behavior

---

### Phase 3: Review Findings & Recommendations

#### ✅ Positive Feedback

**Strengths Identified**:
- **Good Practices**: [Highlight examples of excellent code quality and practices]
- **Innovation**: [Note creative solutions or clever implementations]
- **Clarity**: [Praise clear, readable code and good documentation]
- **Performance**: [Acknowledge efficient implementations]
- **Security**: [Recognize good security practices]

#### ⚠️ Issues Requiring Attention

**Critical Issues (Must Fix)**:
- **Security Vulnerabilities**: [Identify any security vulnerabilities that must be addressed]
- **Functional Defects**: [Point out any functional issues or bugs]
- **Performance Problems**: [Identify significant performance issues]
- **Breaking Changes**: [Highlight any unintended breaking changes]

**Major Issues (Should Fix)**:
- **Code Quality Problems**: [Identify maintainability or readability issues]
- **Missing Tests**: [Point out inadequate test coverage]
- **Documentation Gaps**: [Identify missing or inadequate documentation]
- **Minor Security Issues**: [Non-critical security improvements needed]

**Minor Issues (Could Fix)**:
- **Style Inconsistencies**: [Minor style or formatting issues]
- **Optimization Opportunities**: [Potential but not critical optimizations]
- **Refactoring Suggestions**: [Code organization improvements]
- **Enhancement Ideas**: [Suggestions for future improvements]

#### 💡 Improvement Recommendations

**Immediate Actions**:
1. **[Priority: High]** [Specific actionable recommendation with clear benefit]
2. **[Priority: Medium]** [Specific actionable recommendation with rationale]
3. **[Priority: Low]** [Nice-to-have improvements for future consideration]

**Code Examples** (where helpful):
```elixir
# Instead of:
def problematic_code(param) do
  # Show current implementation with issues
end

# Consider:
def improved_code(param) when is_binary(param) do
  # Show improved implementation with explanation
  # Explain why this approach is better
end
```

**Learning Resources**:
- **Documentation Links**: [Links to relevant documentation or guides]
- **Best Practice References**: [References to established best practices]
- **Examples**: [Links to good examples within the codebase]

---

### Phase 4: Review Summary & Approval Status

#### 📊 Review Summary

**Overall Assessment**: [Summary of overall code quality and readiness]

**Quality Metrics**:
- **Code Quality Score**: [Overall quality assessment 1-10]
- **Security Rating**: [Security assessment: Secure/Needs Attention/Vulnerable]
- **Performance Impact**: [Performance impact: Positive/Neutral/Negative]
- **Maintainability**: [Maintainability assessment: High/Medium/Low]
- **Test Coverage**: [Test coverage percentage and quality assessment]

**Review Statistics**:
- **Review Duration**: [Time spent on review]
- **Issues Found**: [Count by severity: Critical/Major/Minor]
- **Suggestions Made**: [Number of improvement suggestions]
- **Learning Opportunities**: [Knowledge sharing opportunities identified]

#### 🚦 Approval Recommendation

**Approval Status**:
- [ ] **✅ Approved**: Code meets all quality standards and is ready to merge
- [ ] **✅ Approved with Minor Issues**: Code is acceptable with minor issues noted
- [ ] **⚠️ Needs Attention**: Major issues need to be addressed before approval
- [ ] **❌ Requires Significant Changes**: Critical issues require substantial rework

**Conditions for Approval** (if applicable):
1. [Specific condition that must be met for approval]
2. [Additional requirement for merge approval]
3. [Follow-up action required after merge]

**Follow-up Actions**:
- [ ] **Re-review Required**: Changes require additional review cycle
- [ ] **Specific Focus Areas**: [Areas requiring focused attention in next review]
- [ ] **Documentation Updates**: [Documentation that needs updating]
- [ ] **Testing Requirements**: [Additional testing needed]

---

## 🎓 Knowledge Sharing & Learning

### Learning Opportunities

**For the Author**:
- **Skill Development**: [Skills demonstrated or areas for growth]
- **Best Practices**: [Best practices reinforced or learned]
- **Tools and Techniques**: [New tools or techniques highlighted]
- **Architecture Understanding**: [Architectural concepts demonstrated or needed]

**For the Team**:
- **Patterns to Adopt**: [Good patterns worth adopting team-wide]
- **Common Issues**: [Issues that might affect other team members]
- **Tool Usage**: [Effective tool usage worth sharing]
- **Knowledge Gaps**: [Areas where team knowledge could be strengthened]

### Documentation Updates

**Process Improvements**:
- **Coding Standards**: [Updates to coding standards based on review findings]
- **Best Practices**: [Best practices to document or update]
- **Common Issues Guide**: [Issues to add to troubleshooting guides]
- **Review Checklist**: [Updates to review checklist based on findings]

---

## 🔧 Code Review Tools & Techniques

### Static Analysis Tools

```bash
# Code Quality Analysis
mix credo --strict                    # Code quality and style analysis
mix dialyzer                         # Static type analysis
mix format --check-formatted         # Format compliance checking
mix deps.unlock --check-unused       # Unused dependency detection

# Security Analysis
mix sobelow --config                 # Security vulnerability scanning
mix deps.audit                       # Dependency vulnerability audit
mix hex.audit                        # Hex package security audit

# Documentation Analysis
mix docs                            # Documentation generation and validation
mix test --cover                    # Test coverage analysis
```

### Review Process Tools

```bash
# Git Analysis
git diff --stat                     # Change statistics
git log --oneline -10              # Recent commit history
git show --name-status             # Files changed in commit

# Performance Analysis
mix profile.eprof                   # CPU profiling
mix profile.fprof                   # Function profiling
mix test --trace                    # Test execution tracing
```

### Code Quality Metrics

**Automated Metrics Collection**:
- **Cyclomatic Complexity**: Measure of code complexity
- **Test Coverage**: Percentage and quality of test coverage
- **Documentation Coverage**: Module and function documentation coverage
- **Security Score**: Security vulnerability assessment score
- **Performance Impact**: Response time and resource usage impact

---

## 📋 Review Checklist Template

### Pre-Review Checklist
- [ ] **Change Description**: Clear description of what changed and why
- [ ] **Testing**: Adequate testing for changes with evidence of test execution
- [ ] **Documentation**: Updated documentation for API changes
- [ ] **Breaking Changes**: Breaking changes identified and documented
- [ ] **Dependencies**: New dependencies justified and reviewed

### Functionality Review
- [ ] **Requirements**: Implementation matches specified requirements
- [ ] **Edge Cases**: Edge cases identified and handled appropriately
- [ ] **Error Handling**: Comprehensive error handling with appropriate responses
- [ ] **Integration**: Proper integration with existing system components
- [ ] **Backwards Compatibility**: Backwards compatibility maintained where required

### Quality Review
- [ ] **Code Style**: Consistent with project coding standards
- [ ] **Naming**: Clear, descriptive names for all identifiers
- [ ] **Organization**: Logical code organization and structure
- [ ] **Complexity**: Reasonable complexity with clear logic flow
- [ ] **Reusability**: Appropriate code reuse and DRY principles

### Security Review
- [ ] **Input Validation**: All inputs validated and sanitized
- [ ] **Authentication**: Proper authentication where required
- [ ] **Authorization**: Appropriate authorization checks
- [ ] **Data Security**: Sensitive data handled securely
- [ ] **Audit Logging**: Security-relevant events logged appropriately

### Performance Review
- [ ] **Algorithm Efficiency**: Efficient algorithms and data structures
- [ ] **Database Queries**: Optimized database interactions
- [ ] **Memory Usage**: Reasonable memory usage patterns
- [ ] **Response Times**: Acceptable response time characteristics
- [ ] **Scalability**: Code scales appropriately with load

### Post-Review Checklist
- [ ] **Feedback Delivered**: Constructive feedback provided clearly
- [ ] **Action Items**: Clear action items with priorities
- [ ] **Learning Captured**: Learning opportunities documented
- [ ] **Follow-up Scheduled**: Follow-up actions scheduled as needed
- [ ] **Approval Status**: Clear approval status communicated

---

*Code Review Process v0.2.1 | Prismatic Multi-Agent Cognitive Architecture*
*Generated: 2024-12-19 | Following ADR-0001, ADR-0002 Alpine-Climbing Methodology*
