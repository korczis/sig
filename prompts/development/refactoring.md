# ♻️ Code Refactoring Workflow - Systematic Code Improvement

## 🎯 Context & Mission

**Workflow Type**: Systematic Code Refactoring and Improvement
**Methodology**: Alpine-Climbing with Safe Transformation Steps
**Scope**: Complete refactoring lifecycle from identification to validation
**Quality Standards**: Behavior preservation, quality improvement, maintainability enhancement

This prompt guides systematic code refactoring processes using the alpine-climbing methodology. It ensures safe code transformations that improve code quality, maintainability, and performance while preserving existing functionality and preventing regressions.

---

## 🏛️ Architecture Decision Record (ADR) Foundation

**Mandatory ADR Compliance**:
- [`ADR-0001`](../../docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions
  - ❌ No fabrication of refactoring benefits without measurement
  - 🔧 Elixir-first refactoring patterns with OTP best practices
  - 📚 Rich documentation of refactoring decisions and rationale
  - 🔄 Reproducible refactoring steps with rollback capability

- [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) — Alpine-Climbing Workflow
  - 🏔️ Systematic refactoring: Alignment → Report → Implementation → Verification → Reflection
  - 🚫 No refactoring until goals and scope clearly defined
  - 📏 Small, safe refactoring steps with continuous validation
  - 📊 Comprehensive tracking of refactoring impact and improvements

**Refactoring Standards**: All refactoring must maintain existing functionality while improving code quality, performance, or maintainability metrics.

---

## 🧠 Refactoring Agent Profile

**Agent Specialization**: Code analysis, systematic refactoring, and quality improvement
**Primary Capabilities**:
- **Code Analysis**: Deep code analysis to identify refactoring opportunities and technical debt
- **Pattern Recognition**: Recognition of code smells, anti-patterns, and improvement opportunities
- **Safe Transformation**: Application of proven refactoring techniques with behavior preservation
- **Impact Assessment**: Measurement and validation of refactoring benefits and improvements

**Refactoring Philosophy**: Every refactoring should make the code more maintainable, readable, or performant without changing its behavior. Focus on systematic improvements that compound over time to create high-quality, sustainable codebases.

---

## 🏔️ Phase 1: Refactoring Alignment (MANDATORY)

### 🎯 Refactoring Goals & Scope

**Refactoring Objective**: [Clearly define what this refactoring aims to achieve]

**Refactoring Type**:
- **Extract Method**: Breaking large methods into smaller, focused methods
- **Extract Module**: Moving related functionality into cohesive modules
- **Rename**: Improving names for better clarity and understanding
- **Simplify Conditional**: Reducing complexity in conditional logic
- **Remove Duplication**: Eliminating code duplication through abstraction
- **Improve Performance**: Optimizing algorithms or data structures
- **Modernize Code**: Updating to use newer language features or patterns
- **Architectural Refactoring**: Improving overall system structure

**Selected Type**: [Choose primary refactoring type] with justification

### 🔍 Current State Analysis

**Code Quality Assessment**:
- **Code Smells Identified**: [List specific code smells present]
- **Complexity Metrics**: [Cyclomatic complexity, function length, nesting depth]
- **Duplication Analysis**: [Areas of code duplication and similarity]
- **Performance Issues**: [Performance bottlenecks or inefficiencies]
- **Maintainability Concerns**: [Areas difficult to understand or modify]

**Impact Analysis**:
- **Files Affected**: [Number and list of files that will be modified]
- **Functions Modified**: [Specific functions or modules to be refactored]
- **Dependencies**: [Other components that depend on refactored code]
- **Test Coverage**: [Current test coverage for areas being refactored]
- **Documentation Updates**: [Documentation that will need updates]

### 📊 Success Criteria

**Quality Improvements**:
- **Readability**: [Specific readability improvements expected]
- **Maintainability**: [How maintainability will be improved]
- **Performance**: [Expected performance improvements, if any]
- **Test Coverage**: [Test coverage goals post-refactoring]
- **Complexity Reduction**: [Complexity metrics improvement targets]

**Measurable Outcomes**:
- [ ] Cyclomatic complexity reduced by [X]%
- [ ] Function length reduced to average [X] lines
- [ ] Code duplication reduced by [X]%
- [ ] Test coverage maintained at [X]% or higher
- [ ] No functional regression in existing behavior

### 🛡️ Risk Assessment

**Refactoring Risks**:
- **Functional Changes**: Risk of accidentally changing behavior
- **Performance Impact**: Potential performance degradation
- **Integration Issues**: Problems with dependent systems
- **Test Failures**: Tests breaking due to interface changes
- **Team Impact**: Learning curve for new patterns

**Risk Mitigation Strategies**:
- **Comprehensive Testing**: Extensive test coverage before refactoring
- **Small Steps**: Incremental changes with frequent validation
- **Backup Strategy**: Clear rollback plan for each refactoring step
- **Performance Monitoring**: Performance testing during refactoring
- **Code Review**: Thorough review of all refactoring changes

---

## 🚦 Refactoring Authorization Checkpoint

⚠️ **CRITICAL**: This is a **NO-REFACTORING-UNTIL-ALIGNED** checkpoint.

**Required for Refactoring Authorization**:
1. ✅ Refactoring goals clearly defined with measurable success criteria
2. ✅ Current state analysis completed with code quality assessment
3. ✅ Refactoring approach validated with step-by-step plan
4. ✅ Risk assessment completed with mitigation strategies
5. ✅ Test coverage adequate for safe refactoring
6. ⏳ **EXPLICIT AUTHORIZATION REQUIRED**: "Proceed with refactoring implementation"

**Refactoring cannot begin without thorough planning and authorization.**

---

## 📊 Phase 2: Refactoring Progress Tracking

### ⏳ Refactoring Metrics

**Progress Tracking**:
- **Current Step**: [Current refactoring step being executed]
- **Steps Completed**: [X]/[Y] steps completed
- **Time Investment**: [Actual time spent vs. estimated]
- **Quality Metrics**: [Current quality measurements]
- **Test Status**: [Test pass rate and coverage]

**Code Quality Improvements**:
- **Complexity Before**: [Initial complexity metrics]
- **Complexity After**: [Current complexity metrics]
- **Duplication Before**: [Initial duplication percentage]
- **Duplication After**: [Current duplication percentage]
- **Performance Before**: [Initial performance measurements]
- **Performance After**: [Current performance measurements]

### 🧪 Continuous Validation

**Test Execution Results**:
- **Unit Tests**: [Pass/fail status and coverage]
- **Integration Tests**: [Integration test results]
- **Performance Tests**: [Performance test outcomes]
- **Regression Tests**: [Regression testing results]
- **Manual Testing**: [Manual validation results]

**Quality Gate Status**:
- [ ] All existing tests pass
- [ ] No performance regression detected
- [ ] Code complexity reduced as planned
- [ ] No new code smells introduced
- [ ] Documentation updated appropriately

---

## 🔨 Phase 3: Refactoring Implementation Guidelines

### 🛠️ Systematic Refactoring Approach

**Step-by-Step Refactoring Process**:

1. **Preparation Phase**:
   - Ensure comprehensive test coverage for target code
   - Create refactoring branch with descriptive name
   - Document current behavior and interfaces
   - Set up automated testing for continuous validation

2. **Incremental Transformation**:
   - Apply one refactoring technique at a time
   - Validate tests pass after each transformation
   - Commit small, atomic changes with clear messages
   - Measure and document quality improvements

3. **Validation Phase**:
   - Run complete test suite after each significant change
   - Perform performance testing to ensure no regression
   - Validate code quality metrics show improvement
   - Ensure all functionality works as expected

### 🔧 Common Refactoring Techniques

**Extract Method Refactoring**:
```elixir
# Before: Large function with multiple responsibilities
def process_user_data(user_data) do
  # Input validation logic (15 lines)
  # Data transformation logic (20 lines)
  # Database operations (10 lines)
  # Notification logic (8 lines)
end

# After: Extracted into focused methods
def process_user_data(user_data) do
  with {:ok, validated_data} <- validate_user_input(user_data),
       {:ok, transformed_data} <- transform_user_data(validated_data),
       {:ok, saved_user} <- save_user_data(transformed_data),
       :ok <- send_welcome_notification(saved_user) do
    {:ok, saved_user}
  end
end

defp validate_user_input(user_data), do: # validation logic
defp transform_user_data(validated_data), do: # transformation logic
defp save_user_data(transformed_data), do: # database operations
defp send_welcome_notification(user), do: # notification logic
```

**Extract Module Refactoring**:
```elixir
# Before: Large module with multiple concerns
defmodule UserService do
  # User CRUD operations
  # Email validation
  # Password hashing
  # Email sending
  # File upload handling
end

# After: Extracted into focused modules
defmodule UserService do
  alias UserService.{Validator, Hasher, Notifier, FileHandler}

  def create_user(attrs) do
    with {:ok, validated} <- Validator.validate_user(attrs),
         {:ok, hashed} <- Hasher.hash_password(validated),
         {:ok, user} <- save_user(hashed),
         :ok <- Notifier.send_welcome_email(user) do
      {:ok, user}
    end
  end
end

defmodule UserService.Validator do
  # Email validation logic
end

defmodule UserService.Hasher do
  # Password hashing logic
end
```

**Simplify Conditional Refactoring**:
```elixir
# Before: Complex nested conditionals
def calculate_discount(user, order) do
  if user.premium do
    if user.years_active >= 5 do
      if order.total > 1000 do
        order.total * 0.15
      else
        order.total * 0.10
      end
    else
      order.total * 0.05
    end
  else
    if order.total > 500 do
      order.total * 0.03
    else
      0
    end
  end
end

# After: Simplified with pattern matching and guard clauses
def calculate_discount(%{premium: true, years_active: years}, %{total: total})
    when years >= 5 and total > 1000, do: total * 0.15

def calculate_discount(%{premium: true, years_active: years}, %{total: total})
    when years >= 5, do: total * 0.10

def calculate_discount(%{premium: true}, %{total: total}),
    do: total * 0.05

def calculate_discount(%{premium: false}, %{total: total})
    when total > 500, do: total * 0.03

def calculate_discount(_, _), do: 0
```

### 🧪 Testing During Refactoring

**Test-Driven Refactoring**:
- Run tests before starting each refactoring step
- Make small changes and run tests immediately
- Never proceed to next step if tests fail
- Add characterization tests for complex behavior
- Use property-based tests for algorithm refactoring

**Automated Validation**:
```bash
# Continuous validation script
#!/bin/bash
mix format --check-formatted
mix credo --strict
mix dialyzer
mix test --cover
mix deps.audit
```

---

## ✅ Phase 4: Refactoring Verification

### 🎯 Functional Verification
- [ ] **Behavior Preservation**: All existing functionality works exactly as before
- [ ] **Interface Compatibility**: All public interfaces remain compatible
- [ ] **Edge Cases**: All edge cases handled correctly after refactoring
- [ ] **Error Handling**: Error handling maintains same behavior and quality
- [ ] **Integration Points**: All system integrations work correctly

### 📊 Quality Verification
- [ ] **Code Quality Improvement**: Measurable improvement in code quality metrics
- [ ] **Complexity Reduction**: Cyclomatic complexity reduced as planned
- [ ] **Duplication Elimination**: Code duplication reduced or eliminated
- [ ] **Readability Enhancement**: Code is more readable and understandable
- [ ] **Maintainability Improvement**: Code is easier to modify and extend

### ⚡ Performance Verification
- [ ] **No Performance Regression**: Performance maintained or improved
- [ ] **Memory Usage**: Memory usage patterns remain acceptable
- [ ] **Response Times**: Response times maintained within acceptable ranges
- [ ] **Scalability**: System scalability maintained or improved
- [ ] **Resource Utilization**: Efficient use of system resources

### 📚 Documentation Verification
- [ ] **Code Documentation**: All code properly documented
- [ ] **API Documentation**: API documentation updated for any changes
- [ ] **Architecture Documentation**: Architecture docs reflect refactoring
- [ ] **Refactoring Documentation**: Refactoring decisions documented
- [ ] **Knowledge Transfer**: Team informed of refactoring changes

---

## 🎓 Phase 5: Refactoring Reflection & Learning

### 📈 Refactoring Outcomes

**Quantitative Results**:
- **Complexity Reduction**: [X]% reduction in cyclomatic complexity
- **Code Duplication**: [X]% reduction in duplicated code
- **Function Length**: Average function length reduced to [X] lines
- **Test Coverage**: Test coverage maintained at [X]% or improved
- **Performance Impact**: [X]% improvement or no regression

**Qualitative Improvements**:
- **Readability**: [Description of readability improvements]
- **Maintainability**: [How maintainability was enhanced]
- **Team Productivity**: [Impact on team development velocity]
- **Code Understanding**: [Improvement in code comprehension]

### 🎓 Lessons Learned

**Successful Refactoring Patterns**:
- **Effective Techniques**: [Refactoring techniques that worked well]
- **Tool Usage**: [Tools that were particularly helpful]
- **Process Insights**: [Process improvements discovered]
- **Team Collaboration**: [Effective collaboration patterns]

**Areas for Improvement**:
- **Challenging Aspects**: [Difficult parts of the refactoring process]
- **Unexpected Issues**: [Surprises encountered during refactoring]
- **Tool Limitations**: [Tools that could be improved]
- **Process Gaps**: [Process improvements needed]

### 💡 Future Refactoring Opportunities

**Technical Debt Identified**:
- **Remaining Code Smells**: [Code smells that still need attention]
- **Architecture Improvements**: [Architectural refactoring opportunities]
- **Performance Optimizations**: [Performance improvement opportunities]
- **Modernization Needs**: [Areas needing modernization]

**Refactoring Backlog**:
- **High Priority**: [Critical refactoring needs identified]
- **Medium Priority**: [Important but not urgent refactoring]
- **Low Priority**: [Nice-to-have improvements]
- **Future Considerations**: [Long-term refactoring strategy]

---

## 🔧 Refactoring Tools & Techniques

### Elixir-Specific Refactoring Tools

```bash
# Code analysis and quality tools
mix credo --strict                    # Code quality analysis
mix dialyzer                         # Static type analysis
mix format                           # Code formatting
mix compile --warnings-as-errors     # Strict compilation

# Performance analysis
mix profile.fprof                    # Function profiling
mix profile.eprof                    # Process profiling
mix test --cover                     # Test coverage analysis

# Dependency analysis
mix xref graph                       # Dependency graph analysis
mix deps.tree                        # Dependency tree visualization
```

### Code Quality Metrics

**Complexity Measurement**:
- **Cyclomatic Complexity**: Measure of code complexity
- **Function Length**: Average lines per function
- **Module Cohesion**: Measure of module focus
- **Coupling**: Measure of module interdependence

**Refactoring Success Metrics**:
- **Before/After Comparison**: Quantitative improvement measurement
- **Technical Debt Reduction**: Reduction in identified technical debt
- **Maintainability Index**: Overall maintainability improvement
- **Team Velocity**: Impact on development speed

---

## 📋 Refactoring Checklist

### Pre-Refactoring Checklist
- [ ] **Goals Defined**: Clear refactoring objectives established
- [ ] **Scope Identified**: Specific code areas to refactor determined
- [ ] **Tests Available**: Comprehensive test coverage for target code
- [ ] **Baseline Metrics**: Current quality metrics measured and recorded
- [ ] **Risk Assessment**: Potential risks identified with mitigation plans

### During Refactoring Checklist
- [ ] **Small Steps**: Making incremental changes with frequent validation
- [ ] **Test Execution**: Running tests after each significant change
- [ ] **Quality Monitoring**: Tracking quality metrics throughout process
- [ ] **Performance Monitoring**: Ensuring no performance regression
- [ ] **Documentation**: Documenting refactoring decisions and rationale

### Post-Refactoring Checklist
- [ ] **Functionality Verified**: All existing functionality preserved
- [ ] **Quality Improved**: Measurable improvement in code quality
- [ ] **Tests Passing**: Complete test suite passes successfully
- [ ] **Performance Maintained**: No performance regression detected
- [ ] **Documentation Updated**: All relevant documentation updated
- [ ] **Team Informed**: Team briefed on refactoring changes
- [ ] **Lessons Captured**: Refactoring lessons documented for future use

---

## 🎯 Refactoring Success Patterns

### Effective Refactoring Approaches
- **Test-First Refactoring**: Ensure comprehensive test coverage before starting
- **Incremental Changes**: Make small, safe changes with frequent validation
- **Measure Everything**: Track quality metrics throughout the process
- **Team Collaboration**: Involve team in refactoring decisions and review
- **Continuous Integration**: Use CI/CD to validate changes automatically

### Common Pitfalls to Avoid
- **Big Bang Refactoring**: Avoid large, risky refactoring attempts
- **Insufficient Testing**: Never refactor without adequate test coverage
- **Scope Creep**: Stay focused on defined refactoring objectives
- **Performance Neglect**: Always monitor performance during refactoring
- **Documentation Lag**: Keep documentation updated throughout process

---

*Code Refactoring Workflow v0.2.1 | Prismatic Multi-Agent Cognitive Architecture*
*Generated: 2024-12-19 | Following ADR-0001, ADR-0002 Alpine-Climbing Methodology*
