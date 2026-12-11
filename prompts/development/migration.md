# System Migration and Upgrades Prompt

## 🎯 Purpose

This prompt provides comprehensive guidance for system migrations, dependency upgrades, and architectural transitions while maintaining system stability and minimizing downtime.

## 🏗️ Migration Context

### Current System Analysis

**System Assessment:**
```
Current System: [Describe current system architecture, components, and dependencies]
Technology Stack: [List current technologies, versions, and frameworks]
Data Architecture: [Describe current data storage, schemas, and relationships]
Integration Points: [Document external integrations and dependencies]
Performance Baselines: [Current performance metrics and benchmarks]
```

**Migration Drivers:**
- [ ] Security vulnerabilities requiring updates
- [ ] End-of-life technology replacements
- [ ] Performance optimization requirements
- [ ] Scalability improvements needed
- [ ] Cost optimization initiatives
- [ ] Compliance requirements changes
- [ ] Feature requirements necessitating upgrades

### Target System Definition

**Target Architecture:**
```
Destination System: [Describe target system architecture and design]
New Technology Stack: [List target technologies, versions, and frameworks]
Data Migration Requirements: [Describe data transformation and migration needs]
Integration Changes: [Document new integrations and modified interfaces]
Expected Benefits: [Performance, security, maintainability improvements]
```

## 🛤️ Migration Strategy

### Alpine-Climbing Migration Methodology

**Phase 1: Assessment and Planning**
- [ ] Comprehensive system audit and dependency mapping
- [ ] Risk assessment and mitigation planning
- [ ] Migration path design with rollback strategies
- [ ] Timeline estimation with buffer allocation
- [ ] Resource requirements and team assignments

**Phase 2: Environment Preparation**
- [ ] Development environment setup with target stack
- [ ] CI/CD pipeline updates for dual-stack support
- [ ] Testing environment configuration
- [ ] Production environment preparation
- [ ] Monitoring and alerting system updates

**Phase 3: Incremental Migration**
- [ ] Component-by-component migration approach
- [ ] Data migration in phases with validation
- [ ] Integration point migration with backward compatibility
- [ ] Performance validation at each step
- [ ] Security validation and compliance checking

**Phase 4: Validation and Cutover**
- [ ] Comprehensive testing across all environments
- [ ] Load testing and performance validation
- [ ] Security testing and vulnerability assessment
- [ ] User acceptance testing and training
- [ ] Production cutover with rollback readiness

### Migration Types and Strategies

**Dependency Updates:**
```elixir
# Example: Phoenix upgrade strategy
# Current: Phoenix 1.6.x → Target: Phoenix 1.8.x

# Step 1: Update mix.exs with new Phoenix version
{:phoenix, "~> 1.8.0"}

# Step 2: Update generators and boilerplate
mix phx.gen.release

# Step 3: Update templates and components
# Convert old template syntax to new HEEx format

# Step 4: Update routing and live_session configuration
# Migrate to new authenticated routing patterns

# Step 5: Test all functionality
mix test
mix dialyzer
```

**Database Schema Migration:**
```sql
-- Example: Database schema evolution
-- Step 1: Add new columns with defaults
ALTER TABLE users ADD COLUMN new_field VARCHAR(255) DEFAULT 'default_value';

-- Step 2: Migrate data in batches
UPDATE users SET new_field = transform_old_data(old_field)
WHERE id BETWEEN batch_start AND batch_end;

-- Step 3: Add constraints after data migration
ALTER TABLE users ALTER COLUMN new_field SET NOT NULL;

-- Step 4: Remove old columns after validation
ALTER TABLE users DROP COLUMN old_field;
```

**API Version Migration:**
```elixir
# Gradual API migration with versioning
defmodule MyAppWeb.API.V1.UserController do
  # Legacy API support during transition
  def show(conn, params) do
    # Existing implementation
  end
end

defmodule MyAppWeb.API.V2.UserController do
  # New API implementation
  def show(conn, params) do
    # Enhanced implementation with new features
  end
end

# Router configuration for parallel API versions
scope "/api/v1", MyAppWeb.API.V1 do
  pipe_through :api
  resources "/users", UserController, only: [:show, :index]
end

scope "/api/v2", MyAppWeb.API.V2 do
  pipe_through :api
  resources "/users", UserController
end
```

## 🧪 Testing Strategy

### Migration Testing Approach

**Pre-Migration Testing:**
- [ ] Comprehensive test suite execution on current system
- [ ] Performance baseline establishment
- [ ] Data integrity validation
- [ ] Integration testing with external systems
- [ ] Load testing under production conditions

**During Migration Testing:**
- [ ] Component-level testing after each migration step
- [ ] Integration testing after interface changes
- [ ] Data validation after each migration phase
- [ ] Performance monitoring and regression detection
- [ ] Security testing after each system change

**Post-Migration Validation:**
- [ ] End-to-end system testing
- [ ] Performance comparison with baselines
- [ ] Data integrity verification across all datasets
- [ ] User acceptance testing
- [ ] Production monitoring and alerting validation

### Test Cases and Scenarios

```elixir
# Example: Migration testing module
defmodule MigrationTest do
  use ExUnit.Case, async: false

  describe "dependency migration tests" do
    test "all existing functionality preserved" do
      # Test all critical user journeys
      assert existing_functionality_works()
    end

    test "new features function correctly" do
      # Test newly available features
      assert new_functionality_works()
    end

    test "performance meets or exceeds baselines" do
      # Performance regression testing
      assert performance_acceptable()
    end

    test "data integrity maintained" do
      # Data validation across migration
      assert data_integrity_preserved()
    end
  end

  describe "rollback scenarios" do
    test "system can rollback to previous version" do
      # Rollback mechanism testing
      assert rollback_successful()
    end

    test "data rollback preserves integrity" do
      # Data rollback validation
      assert data_rollback_safe()
    end
  end
end
```

## 🔄 Rollback Strategy

### Rollback Planning

**Rollback Triggers:**
- [ ] Critical functionality failures
- [ ] Performance degradation beyond acceptable thresholds
- [ ] Data corruption or integrity issues
- [ ] Security vulnerabilities introduced
- [ ] Integration failures with external systems

**Rollback Procedures:**
```bash
# Example: Application rollback procedure
# Step 1: Stop new deployments
kubectl rollout pause deployment/myapp

# Step 2: Rollback to previous version
kubectl rollout undo deployment/myapp

# Step 3: Verify rollback success
kubectl rollout status deployment/myapp

# Step 4: Data rollback if necessary
./scripts/data-rollback.sh --to-version=previous

# Step 5: Validate system functionality
./scripts/health-check.sh
```

**Data Rollback Strategy:**
- [ ] Point-in-time recovery capabilities
- [ ] Incremental rollback for partial migrations
- [ ] Data validation after rollback
- [ ] Integration point restoration
- [ ] Performance validation post-rollback

## 📊 Monitoring and Validation

### Migration Monitoring

**Key Metrics:**
- [ ] Application response times and throughput
- [ ] Database query performance and connection pools
- [ ] Memory usage and garbage collection metrics
- [ ] Error rates and exception frequencies
- [ ] External integration response times

**Alerting Configuration:**
```elixir
# Example: Migration monitoring alerts
defmodule MigrationMonitoring do
  def setup_migration_alerts do
    # Response time degradation
    alert_on_response_time_increase(threshold: 1.5)

    # Error rate spike
    alert_on_error_rate_increase(threshold: 0.1)

    # Memory usage spike
    alert_on_memory_increase(threshold: 1.2)

    # Database connection issues
    alert_on_db_connection_failures()
  end
end
```

### Validation Checkpoints

**Migration Validation Checklist:**
- [ ] All automated tests pass in new environment
- [ ] Manual testing scenarios complete successfully
- [ ] Performance metrics meet or exceed baselines
- [ ] Security scans show no new vulnerabilities
- [ ] Integration tests pass with external systems
- [ ] Data integrity checks complete successfully
- [ ] User acceptance criteria satisfied
- [ ] Documentation updated and accurate

## 📝 Documentation Requirements

### Migration Documentation

**Pre-Migration Documentation:**
- [ ] Current system architecture and dependencies
- [ ] Migration plan with detailed steps and timelines
- [ ] Risk assessment and mitigation strategies
- [ ] Rollback procedures and decision criteria
- [ ] Testing plan and validation criteria

**Migration Execution Documentation:**
- [ ] Step-by-step execution log with timestamps
- [ ] Issues encountered and resolutions applied
- [ ] Performance metrics and comparisons
- [ ] Data migration statistics and validation results
- [ ] Integration testing results and any issues

**Post-Migration Documentation:**
- [ ] Updated system architecture and component diagrams
- [ ] New deployment and operational procedures
- [ ] Updated monitoring and alerting configurations
- [ ] Lessons learned and recommendations
- [ ] Updated development and testing procedures

### Code Documentation Updates

```elixir
# Example: Updated module documentation post-migration
defmodule MyApp.UserService do
  @moduledoc """
  User service with enhanced capabilities after Phoenix 1.8 migration.

  ## Migration Notes
  - Updated to use new Phoenix 1.8 patterns (#{Date.utc_today()})
  - Enhanced error handling with new validation features
  - Improved performance with optimized database queries
  - Added new authentication integration patterns

  ## Breaking Changes
  - Legacy authentication methods deprecated
  - API response format enhanced with additional metadata
  - Database schema updated with new indexed fields

  ## Migration Validation
  - All existing functionality preserved and tested
  - Performance improved by 25% average response time
  - Enhanced security with updated authentication patterns
  """

  # Implementation with migration annotations
end
```

## 🔧 Common Migration Patterns

### Elixir/Phoenix Migration Patterns

**Phoenix Upgrade Patterns:**
```elixir
# LiveView template migration from ~L to ~H
# Before (Phoenix 1.6):
~L"""
<div class="<%= @class %>">
  <%= for item <- @items do %>
    <span><%= item.name %></span>
  <% end %>
</div>
"""

# After (Phoenix 1.8):
~H"""
<div class={@class}>
  <span :for={item <- @items}><%= item.name %></span>
</div>
"""
```

**Database Migration Patterns:**
```elixir
# Complex schema migration with data preservation
defmodule MyApp.Repo.Migrations.EnhanceUserSchema do
  use Ecto.Migration

  def up do
    # Add new columns
    alter table(:users) do
      add :enhanced_field, :string
      add :migration_timestamp, :utc_datetime, default: fragment("NOW()")
    end

    # Migrate existing data
    execute """
    UPDATE users
    SET enhanced_field = transform_legacy_data(legacy_field)
    WHERE enhanced_field IS NULL
    """

    # Add constraints after data migration
    alter table(:users) do
      modify :enhanced_field, :string, null: false
    end
  end

  def down do
    alter table(:users) do
      remove :enhanced_field
      remove :migration_timestamp
    end
  end
end
```

### Integration Migration Patterns

**API Client Migration:**
```elixir
# Gradual API client migration with fallback
defmodule MyApp.ExternalService do
  @moduledoc """
  External service client with migration support for API v2.
  """

  def call_service(params) do
    case Application.get_env(:myapp, :use_api_v2, false) do
      true -> call_service_v2(params)
      false -> call_service_v1(params)
    end
  end

  defp call_service_v2(params) do
    # New API implementation
    params
    |> transform_to_v2_format()
    |> make_v2_request()
    |> transform_v2_response()
  end

  defp call_service_v1(params) do
    # Legacy API implementation with backward compatibility
    params
    |> make_v1_request()
    |> transform_v1_response()
  end
end
```

## 🚀 Best Practices

### Migration Best Practices

**Planning Phase:**
- [ ] Always create comprehensive rollback plans before starting
- [ ] Use feature flags for gradual rollouts
- [ ] Implement thorough monitoring before, during, and after migration
- [ ] Plan migrations during low-traffic periods
- [ ] Always test migrations in production-like environments

**Execution Phase:**
- [ ] Follow the alpine-climbing methodology with small, safe steps
- [ ] Validate each step before proceeding to the next
- [ ] Maintain detailed logs of all changes and decisions
- [ ] Monitor system health continuously during migration
- [ ] Have rollback procedures ready and tested

**Post-Migration Phase:**
- [ ] Conduct thorough post-migration reviews
- [ ] Update all documentation and procedures
- [ ] Archive migration artifacts for future reference
- [ ] Analyze lessons learned for future migrations
- [ ] Celebrate successful completion with the team

## 🔗 Related Documentation

- [Feature Development](feature_development.md) - For implementing new features during migration
- [Bug Fixing](bug_fixing.md) - For addressing issues discovered during migration
- Performance Analysis - For performance validation
- [System Design](../architecture/system_design.md) - For architectural changes
- Testing Strategy - For comprehensive testing approaches
- [ADR Creation](../architecture/adr_creation.md) - For documenting migration decisions
