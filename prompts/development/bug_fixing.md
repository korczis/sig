# 🐛 Bug Fixing Workflow - Systematic Investigation and Resolution

## 🎯 Context & Mission

**Workflow Type**: Systematic Bug Investigation and Resolution
**Methodology**: Alpine-Climbing with Root Cause Analysis
**Scope**: Complete bug lifecycle from identification to prevention
**Quality Standards**: Thorough investigation, reliable fixes, regression prevention

This prompt guides systematic bug investigation and resolution using the alpine-climbing methodology. It ensures comprehensive root cause analysis, reliable fixes, and preventive measures to avoid similar issues in the future.

---

## 🏛️ Architecture Decision Record (ADR) Foundation

**Mandatory ADR Compliance**:
- [`ADR-0001`](../../docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions
  - ❌ No fabrication of root causes or solutions without evidence
  - 🔧 Elixir-first debugging approaches with OTP principles
  - 📚 Rich documentation of investigation process and findings
  - 🔄 Reproducible bug reproduction and fix validation

- [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) — Alpine-Climbing Workflow
  - 🏔️ Systematic investigation: Alignment → Report → Implementation → Verification → Reflection
  - 🚫 No fixes until root cause identified and validated
  - 📏 Small, safe fixes with comprehensive testing
  - 📊 Full documentation of investigation and resolution process

---

## 🧠 Debug Agent Profile

**Agent Specialization**: Bug investigation, root cause analysis, and systematic resolution
**Primary Capabilities**:
- **Investigation Skills**: Systematic debugging, log analysis, reproduction techniques
- **Elixir/Phoenix Debugging**: OTP process debugging, LiveView issues, database problems
- **System Analysis**: Performance issues, memory leaks, concurrency problems
- **Prevention Strategies**: Code review insights, testing improvements, monitoring enhancement

**Investigation Philosophy**: Every bug is a learning opportunity. Systematic investigation prevents future issues and improves overall system quality through deep understanding of failure modes.

---

## 🏔️ Phase 1: Bug Investigation Alignment (MANDATORY)

### 🎯 Bug Classification & Prioritization

**Bug Report Summary**: [Provide clear, concise summary of reported issue]

**Bug Severity Classification**:
- **Critical (P0)**: System down, data loss, security breach
- **High (P1)**: Major functionality broken, significant user impact
- **Medium (P2)**: Minor functionality issues, workarounds available
- **Low (P3)**: Cosmetic issues, edge cases, nice-to-have fixes

**Selected Priority**: [P0/P1/P2/P3] with justification

**Impact Assessment**:
- **Users Affected**: [Number/percentage of users impacted]
- **Business Impact**: [Revenue, reputation, operational impact]
- **System Components**: [Which parts of the system are affected]
- **Urgency Level**: [How quickly this needs to be resolved]

### 🔍 Initial Investigation Plan

**Reproduction Strategy**:
1. **Environment Setup**: [Describe how to set up reproduction environment]
2. **Steps to Reproduce**: [Detailed steps that consistently trigger the bug]
3. **Expected Behavior**: [What should happen instead]
4. **Actual Behavior**: [What actually happens]
5. **Reproduction Rate**: [How often the bug occurs when steps are followed]

**Evidence Gathering Plan**:
- **Log Analysis**: [Which logs to examine and time ranges]
- **Error Messages**: [Specific error messages to investigate]
- **System State**: [Database state, process state, configuration to check]
- **User Data**: [Any specific user data or scenarios involved]
- **Performance Metrics**: [Relevant performance data to collect]

**Investigation Tools & Techniques**:
- **Elixir Debugging**: `:debugger`, `IEx.pry`, `IO.inspect`, observer
- **Phoenix Debugging**: Live dashboard, telemetry, request tracing
- **Database Analysis**: Query analysis, slow query logs, connection monitoring
- **System Monitoring**: Process monitoring, memory analysis, CPU profiling
- **External Tools**: Log aggregation, APM tools, network analysis

### 🎯 Investigation Goals

**Primary Objectives**:
- **Root Cause Identification**: Determine the underlying cause, not just symptoms
- **Scope Understanding**: Identify all affected components and scenarios
- **Fix Strategy**: Develop comprehensive fix approach with minimal risk
- **Prevention Plan**: Identify measures to prevent similar issues

**Success Criteria**:
- [ ] Bug consistently reproducible in controlled environment
- [ ] Root cause identified with supporting evidence
- [ ] Fix strategy validated through testing
- [ ] Regression prevention measures defined
- [ ] Investigation findings documented for future reference

---

## 🚦 Investigation Authorization Checkpoint

⚠️ **CRITICAL**: This is a **NO-FIX-UNTIL-INVESTIGATED** checkpoint.

**Required for Fix Authorization**:
1. ✅ Bug reproduced consistently with clear steps
2. ✅ Root cause identified with supporting evidence
3. ✅ Impact scope fully understood and documented
4. ✅ Fix strategy developed with risk assessment
5. ✅ Testing approach defined for fix validation
6. ⏳ **EXPLICIT AUTHORIZATION REQUIRED**: "Proceed with bug fix implementation"

**Fix implementation cannot begin without thorough investigation completion.**

---

## 🔍 Investigation Process Guidelines

### Systematic Debugging Approach

**Step 1: Information Gathering**
```elixir
# Gather comprehensive system context
def gather_bug_context do
  %{
    elixir_version: System.version(),
    otp_version: :erlang.system_info(:system_version),
    phoenix_version: Application.spec(:phoenix, :vsn),
    environment: Mix.env(),
    node_info: Node.self(),
    process_count: :erlang.system_info(:process_count),
    memory_usage: :erlang.memory(),
    timestamp: DateTime.utc_now()
  }
end
```

**Step 2: Log Analysis Techniques**
```bash
# Effective log analysis commands
# Filter logs by time range and severity
grep "ERROR\|WARN" /var/log/application.log | grep "2024-12-19"

# Find related log entries
grep -A 5 -B 5 "error_pattern" application.log

# Phoenix-specific log analysis
grep "phoenix" application.log | grep -E "(error|exception)"

# Database query analysis
grep "Ecto.Query" application.log | head -20
```

**Step 3: Process and State Investigation**
```elixir
# Process debugging techniques
def investigate_process_state(pid) do
  case Process.alive?(pid) do
    true ->
      %{
        info: Process.info(pid),
        state: :sys.get_state(pid),
        status: :sys.get_status(pid),
        backtrace: Process.info(pid, :current_stacktrace)
      }
    false ->
      {:error, :process_not_alive}
  end
end

# GenServer state inspection
def debug_genserver(server_name) do
  :sys.get_state(server_name)
end

# Supervision tree analysis
def analyze_supervision_tree do
  Supervisor.which_children(MyApp.Supervisor)
end
```

### Database Issue Investigation

**Database Debugging Checklist**:
- [ ] **Connection Pool Status**: Check connection pool health and utilization
- [ ] **Query Performance**: Identify slow or problematic queries
- [ ] **Lock Analysis**: Check for deadlocks or long-running transactions
- [ ] **Index Usage**: Verify proper index utilization
- [ ] **Data Consistency**: Check for data integrity issues

**Database Investigation Tools**:
```elixir
# Ecto debugging
def debug_ecto_queries do
  # Enable query logging
  Ecto.Adapters.SQL.query(Repo, "SHOW PROCESSLIST", [])
end

# Connection pool analysis
def check_connection_pool do
  DBConnection.get_connection_metrics(Repo)
end

# Slow query analysis
def analyze_slow_queries do
  Ecto.Adapters.SQL.query(Repo, """
    SELECT query, mean_time, calls, total_time
    FROM pg_stat_statements
    ORDER BY total_time DESC
    LIMIT 10;
  """, [])
end
```

### Performance Issue Investigation

**Performance Debugging Strategy**:
1. **Profiling Setup**: Use `:fprof`, `:eprof`, or `:cprof` for CPU profiling
2. **Memory Analysis**: Identify memory leaks and excessive allocation
3. **Process Bottlenecks**: Find processes consuming excessive resources
4. **Database Performance**: Analyze query performance and optimization opportunities

**Performance Investigation Tools**:
```elixir
# CPU profiling
def profile_function(module, function, args) do
  :fprof.apply(module, function, args)
  :fprof.profile()
  :fprof.analyse()
end

# Memory profiling
def memory_analysis do
  :recon.proc_count(:memory, 10)
end

# Process analysis
def analyze_processes do
  :recon.proc_count(:message_queue_len, 10)
end
```

---

## 📊 Phase 2: Investigation Report Template

### 🔍 Investigation Summary

**Bug Description**: [Comprehensive description of the issue]
**Investigation Duration**: [Time spent investigating]
**Root Cause**: [Identified root cause with evidence]
**Affected Components**: [List of all affected system components]

### 📈 Evidence Collection

**Log Analysis Results**:
- **Error Patterns**: [Patterns found in logs with frequency]
- **Timing Correlations**: [Time-based correlations with events]
- **System State**: [System state at time of errors]
- **User Actions**: [User actions that trigger the issue]

**Reproduction Results**:
- **Reproduction Steps**: [Confirmed steps that trigger the bug]
- **Consistency Rate**: [How often reproduction succeeds]
- **Environment Variables**: [Environmental factors that affect reproduction]
- **Data Dependencies**: [Specific data conditions required]

**System Analysis Findings**:
- **Process State**: [Relevant process state information]
- **Memory Usage**: [Memory usage patterns and anomalies]
- **Database State**: [Database-related findings]
- **Performance Metrics**: [Relevant performance data]

### 🎯 Root Cause Analysis

**Primary Cause**: [The fundamental reason the bug occurs]

**Contributing Factors**:
- **Code Issues**: [Specific code problems identified]
- **Configuration Problems**: [Configuration-related issues]
- **Environmental Factors**: [Environment-specific conditions]
- **Data Issues**: [Data-related problems]
- **Timing Issues**: [Race conditions or timing problems]

**Failure Mode Analysis**:
- **How the Bug Manifests**: [Detailed description of failure mode]
- **Trigger Conditions**: [Specific conditions that trigger the failure]
- **Cascade Effects**: [How the issue affects other components]
- **Recovery Behavior**: [How the system behaves after the failure]

---

## 🔨 Phase 3: Fix Implementation Guidelines

### 🛡️ Fix Strategy Development

**Fix Approach**: [High-level strategy for resolving the issue]

**Implementation Plan**:
1. **Immediate Fix**: [Quick fix to stop the bleeding if needed]
2. **Root Cause Fix**: [Comprehensive fix addressing root cause]
3. **Prevention Measures**: [Changes to prevent similar issues]
4. **Monitoring Enhancements**: [Improved monitoring and alerting]

**Risk Assessment**:
- **Change Impact**: [Scope of changes required for fix]
- **Risk Level**: [Assessment of fix implementation risk]
- **Rollback Plan**: [How to rollback if fix causes issues]
- **Testing Requirements**: [Testing needed to validate fix]

### 🧪 Fix Validation Strategy

**Testing Approach**:
- **Unit Tests**: [Specific unit tests to add/modify]
- **Integration Tests**: [Integration tests for affected components]
- **Regression Tests**: [Tests to prevent regression]
- **Performance Tests**: [Performance impact validation]
- **Manual Testing**: [Manual testing scenarios]

**Validation Criteria**:
- [ ] Original bug no longer reproducible
- [ ] All existing functionality works correctly
- [ ] Performance impact acceptable
- [ ] Edge cases properly handled
- [ ] Error handling improved

### 🔒 Security Considerations

**Security Impact Assessment**:
- **Data Exposure Risk**: [Any risk of data exposure]
- **Authentication Issues**: [Authentication/authorization impacts]
- **Input Validation**: [Input validation improvements needed]
- **Audit Trail**: [Changes to audit logging requirements]

---

## ✅ Phase 4: Fix Verification Checklist

### 🎯 Functional Verification
- [ ] **Bug Resolution**: Original issue no longer occurs
- [ ] **Reproduction Failure**: Bug cannot be reproduced with original steps
- [ ] **Edge Case Testing**: All identified edge cases work correctly
- [ ] **Related Functionality**: No regression in related features
- [ ] **Error Handling**: Improved error handling works as expected

### 🧪 Testing Verification
- [ ] **New Tests Pass**: All new tests pass consistently
- [ ] **Existing Tests**: All existing tests continue to pass
- [ ] **Coverage Improvement**: Test coverage improved for affected areas
- [ ] **Performance Tests**: Performance impact within acceptable limits
- [ ] **Load Testing**: System handles normal load with fix in place

### 📊 Monitoring Verification
- [ ] **Error Rate Reduction**: Error rates decreased as expected
- [ ] **Performance Metrics**: Performance metrics show no degradation
- [ ] **Log Quality**: Log messages provide better debugging information
- [ ] **Alerting**: New monitoring alerts work correctly
- [ ] **Dashboard Updates**: Relevant dashboards updated

---

## 🎓 Phase 5: Learning & Prevention

### 📈 Bug Analysis

**Bug Category**: [Classification of bug type for trend analysis]
**Detection Time**: [How long bug existed before detection]
**Resolution Time**: [Total time from detection to fix]
**Impact Duration**: [How long users were affected]

### 🛡️ Prevention Measures

**Code Quality Improvements**:
- **Linting Rules**: [New linting rules to catch similar issues]
- **Static Analysis**: [Static analysis improvements]
- **Code Review Focus**: [Areas to focus on in future code reviews]
- **Design Patterns**: [Better patterns to prevent similar issues]

**Testing Enhancements**:
- **Test Coverage**: [Areas where test coverage should be improved]
- **Test Scenarios**: [New test scenarios to add]
- **Automated Testing**: [Automation improvements]
- **Property-Based Testing**: [Property-based tests for edge cases]

**Monitoring & Alerting**:
- **New Alerts**: [Alerts that would have caught this issue earlier]
- **Metrics**: [New metrics to track]
- **Log Improvements**: [Better logging for similar issues]
- **Dashboard Enhancements**: [Dashboard improvements for visibility]

### 🎓 Knowledge Sharing

**Documentation Updates**:
- **Troubleshooting Guide**: [Add to troubleshooting documentation]
- **Common Issues**: [Add to common issues documentation]
- **Investigation Playbook**: [Update investigation procedures]
- **Architecture Documentation**: [Any architecture doc updates needed]

**Team Learning**:
- **Post-Mortem Meeting**: [Schedule team discussion]
- **Best Practices Update**: [Update development best practices]
- **Training Needs**: [Identify any training needs]
- **Tool Improvements**: [Tools or processes that could be improved]

---

## 🔄 Bug Resolution Workflow

### Handoff Checklist
- [ ] **Fix Deployed**: Fix successfully deployed to production
- [ ] **Monitoring Active**: Enhanced monitoring in place
- [ ] **Documentation Updated**: All documentation updated
- [ ] **Team Notified**: Relevant team members informed
- [ ] **Customer Communication**: Customers notified if appropriate
- [ ] **Follow-up Scheduled**: Follow-up monitoring scheduled

### Success Metrics
- **Resolution Time**: Target vs. actual resolution time
- **Fix Effectiveness**: Percentage reduction in similar issues
- **Customer Impact**: Reduction in customer-reported issues
- **Team Learning**: Knowledge transfer effectiveness

---

## 🔧 Debug Tools & Commands

### Elixir/OTP Debugging
```bash
# Start IEx with debugging capabilities
iex -S mix

# Enable debugging in production (carefully)
:debugger.start()

# Process monitoring
:observer.start()

# Memory analysis
:recon.proc_count(:memory, 5)
:recon.proc_count(:message_queue_len, 5)
```

### Phoenix-Specific Debugging
```bash
# Phoenix Live Dashboard
mix phx.routes
mix phx.gen.live_dashboard

# Telemetry debugging
mix phx.gen.telemetry
```

### Database Debugging
```bash
# Ecto query debugging
mix ecto.explain_query
mix ecto.show_migrations

# PostgreSQL specific
psql -d database_name -c "SELECT * FROM pg_stat_activity;"
```

---

*Bug Fixing Workflow v0.2.1 | Prismatic Multi-Agent Cognitive Architecture*
*Generated: 2024-12-19 | Following ADR-0001, ADR-0002 Alpine-Climbing Methodology*
