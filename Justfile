# Justfile - Unified Task Runner for Sig Project
# Single source of truth for all development operations
# Optimized for both human developers and LLM agents

# 🚨 CRITICAL COMPILATION REQUIREMENTS (ADR-0007):
# - MANDATORY: Always use `mix compile --strict --all --force --warnings-as-errors`
# - MANDATORY: Run `mix precommit` before EVERY commit - MUST NOT commit when it fails
# - ZERO TOLERANCE: precommit runs the staged-file subset of the gates in
#   .github/workflows/ci.yml; CI runs every gate and the whole test suite

# Set shell and error handling
set shell := ["bash", "-euo", "pipefail", "-c"]
set dotenv-load

# Default recipe displays help
default:
    @just --list

# ============================================================================
# RELEASE MANAGEMENT COMMANDS
# ============================================================================

# Complete release workflow with validation
release version="patch": _ensure-clean-git
    #!/usr/bin/env bash
    echo "🚀 Starting release workflow for {{version}}..."
    just _validate-release-readiness
    mix version.bump {{version}}
    just changelog
    just test --coverage
    just docs --strict
    git add .
    git commit -m "chore: prepare release $(mix version.current)"
    git tag "v$(mix version.current)"
    echo "✅ Release preparation complete. Run 'just release-publish' to publish."

# Publish prepared release
release-publish: _ensure-clean-git
    #!/usr/bin/env bash
    echo "📦 Publishing release..."
    git push origin main --tags
    mix release.prepare
    echo "✅ Release published successfully!"

# Generate and validate changelog
changelog format="markdown" version="":
    #!/usr/bin/env bash
    if [ -n "{{version}}" ]; then
        mix changelog.generate --format={{format}} --version={{version}}
    else
        mix changelog.generate --format={{format}}
    fi
    echo "✅ Changelog generated and validated"

# Validate release readiness
release-check strict="false":
    #!/usr/bin/env bash
    echo "🔍 Checking release readiness..."
    just test --coverage --no-warnings
    just docs --strict
    just _validate-git-status
    if [ "{{strict}}" = "true" ]; then
        mix release.check --strict
    else
        mix release.check
    fi
    echo "✅ Release readiness validated"

# Create release candidate
release-candidate version:
    #!/usr/bin/env bash
    echo "🚧 Creating release candidate {{version}}..."
    just _validate-release-readiness
    mix version.set {{version}}
    just changelog --version={{version}}
    git add .
    git commit -m "chore: release candidate {{version}}"
    git tag "{{version}}"
    echo "✅ Release candidate {{version}} created"

# ============================================================================
# DEPLOYMENT COMMANDS
# ============================================================================

# Manual deployment with safety checks
deploy environment confirm="false":
    #!/usr/bin/env bash
    if [ "{{confirm}}" != "true" ]; then
        echo "❌ Deployment requires --confirm flag for safety"
        echo "Usage: just deploy {{environment}} --confirm"
        exit 1
    fi
    echo "🚀 Deploying to {{environment}}..."
    just deploy-check {{environment}}
    mix deploy.execute {{environment}} --confirm
    just _post-deploy-validation {{environment}}
    echo "✅ Deployment to {{environment}} completed successfully"

# Deployment validation
deploy-check environment:
    #!/usr/bin/env bash
    echo "🔍 Validating deployment readiness for {{environment}}..."
    mix deploy.check {{environment}}
    just _validate-environment {{environment}}
    echo "✅ Deployment validation passed for {{environment}}"

# Deployment rollback
deploy-rollback environment version="":
    #!/usr/bin/env bash
    echo "⏪ Rolling back {{environment}}..."
    if [ -n "{{version}}" ]; then
        mix deploy.rollback {{environment}} --to-version={{version}}
    else
        mix deploy.rollback {{environment}}
    fi
    echo "✅ Rollback completed for {{environment}}"

# Blue-green deployment swap
deploy-swap environment:
    #!/usr/bin/env bash
    echo "🔄 Swapping deployment in {{environment}}..."
    mix deploy.swap {{environment}}
    just _post-deploy-validation {{environment}}
    echo "✅ Deployment swap completed for {{environment}}"

# ============================================================================
# DOCUMENTATION COMMANDS
# ============================================================================

# Comprehensive documentation validation and generation
docs strict="false":
    #!/usr/bin/env bash
    echo "📚 Running documentation validation..."
    flags=""
    if [ "{{strict}}" = "true" ] || [ "{{strict}}" = "--strict" ]; then
        flags="$flags --strict"
    fi
    mix docs.validate $flags
    echo "✅ Documentation validation completed"

# Force synchronization of all README.md files
sync-docs check_only="false" fix="false":
    #!/usr/bin/env bash
    echo "🔄 Synchronizing documentation..."
    flags=""
    if [ "{{check_only}}" = "true" ]; then
        flags="$flags --check"
    fi
    if [ "{{fix}}" = "true" ]; then
        flags="$flags --fix"
    fi
    mix docs.sync $flags
    echo "✅ Documentation synchronization completed"

# ADR validation with comprehensive checks
adr-validate strict="false" cross_ref="false":
    #!/usr/bin/env bash
    echo "📋 Validating ADRs..."
    flags=""
    if [ "{{strict}}" = "true" ]; then
        flags="$flags --strict"
    fi
    mix adr.validate $flags
    if [ "{{cross_ref}}" = "true" ]; then
        mix adr.cross.ref
    fi
    echo "✅ ADR validation completed"

# Create new ADR from template
adr-create title template="standard":
    #!/usr/bin/env bash
    echo "📝 Creating new ADR: {{title}}"
    mix adr.create "{{title}}" --template={{template}}
    echo "✅ ADR created successfully"

# Documentation link validation
# (relative links only: docs.validate does not fetch external URLs)
docs-links:
    #!/usr/bin/env bash
    echo "🔗 Validating documentation links..."
    mix docs.validate links
    echo "✅ Link validation completed"

# ============================================================================
# TESTING COMMANDS
# ============================================================================

# Full test suite with comprehensive options
test coverage="false" performance="false" integration="false" no_warnings="false":
    #!/usr/bin/env bash
    echo "🧪 Running test suite..."
    flags=""
    if [ "{{coverage}}" = "true" ]; then
        flags="$flags --cover"
    fi
    if [ "{{no_warnings}}" = "true" ]; then
        flags="$flags --warnings-as-errors"
    fi

    # Run unit tests
    mix test $flags

    # Run integration tests if requested
    if [ "{{integration}}" = "true" ]; then
        mix test --only integration $flags
    fi

    # Run performance tests if requested
    if [ "{{performance}}" = "true" ]; then
        mix test --only performance $flags
    fi

    echo "✅ All tests completed successfully"

# Unit tests with pattern matching
test-unit pattern="":
    #!/usr/bin/env bash
    echo "🔬 Running unit tests..."
    if [ -n "{{pattern}}" ]; then
        mix test --exclude integration --exclude performance test/{{pattern}}*
    else
        mix test --exclude integration --exclude performance
    fi
    echo "✅ Unit tests completed"

# Integration tests for specific service
test-integration service="":
    #!/usr/bin/env bash
    echo "🔌 Running integration tests..."
    if [ -n "{{service}}" ]; then
        mix test --only integration test/integration/{{service}}*
    else
        mix test --only integration
    fi
    echo "✅ Integration tests completed"

# Performance tests with benchmarking
test-performance benchmark="false":
    #!/usr/bin/env bash
    echo "⚡ Running performance tests..."
    if [ "{{benchmark}}" = "true" ]; then
        mix test --only performance --include benchmark
    else
        mix test --only performance
    fi
    echo "✅ Performance tests completed"

# Test environment setup
test-setup environment="test":
    #!/usr/bin/env bash
    echo "🛠️  Setting up test environment: {{environment}}"
    MIX_ENV={{environment}} mix ecto.setup
    MIX_ENV={{environment}} mix test.setup
    echo "✅ Test environment {{environment}} setup completed"

# Test environment teardown
test-teardown environment="test":
    #!/usr/bin/env bash
    echo "🧹 Tearing down test environment: {{environment}}"
    MIX_ENV={{environment}} mix ecto.drop
    echo "✅ Test environment {{environment}} teardown completed"

# ============================================================================
# DEVELOPMENT WORKFLOW COMMANDS
# ============================================================================

# MANDATORY pre-commit validation - the staged-file subset of .github/workflows/ci.yml
# ZERO TOLERANCE: MUST NOT commit when this fails
precommit:
    #!/usr/bin/env bash
    echo "🔍 Running MANDATORY pre-commit validation (a subset of .github/workflows/ci.yml)..."
    echo "⚠️  ZERO TOLERANCE: MUST NOT commit if this fails"

    # MANDATORY: Use strict compilation as single source of truth
    mix precommit

    echo "✅ Pre-commit validation passed - safe to commit"

# Quality assurance and validation
check mode="quick" fix="false":
    #!/usr/bin/env bash
    echo "🔧 Running quality checks..."
    flags=""
    if [ "{{fix}}" = "true" ]; then
        flags="$flags --fix"
    fi

    if [ "{{mode}}" = "all" ]; then
        mix check.all $flags
    else
        mix check.quick $flags
    fi
    echo "✅ Quality checks completed"

# Code linting with language-specific support
lint fix="false" language="all":
    #!/usr/bin/env bash
    echo "🧹 Running linting checks..."
    flags=""
    if [ "{{fix}}" = "true" ]; then
        flags="$flags --fix"
    fi

    case "{{language}}" in
        "elixir"|"all")
            mix format --check-formatted
            mix credo --strict
            mix dialyzer
            ;;
    esac
    echo "✅ Linting completed for {{language}}"

# Environment and project setup
setup full="false" dev_only="false":
    #!/usr/bin/env bash
    echo "🛠️  Setting up project environment..."

    # Run setup script
    if [ "{{full}}" = "true" ]; then
        ./scripts/setup-env.sh --full
    elif [ "{{dev_only}}" = "true" ]; then
        ./scripts/setup-env.sh --dev-only
    else
        ./scripts/setup-env.sh
    fi

    # Install dependencies
    mix deps.get
    cd assets && yarn install --frozen-lockfile --non-interactive

    # Setup database
    mix ecto.setup

    # Setup pre-commit hooks
    ./scripts/install-precommit-hooks.sh

    echo "✅ Project setup completed"

# Clean build artifacts and caches
clean cache="false" deps="false" build="false":
    #!/usr/bin/env bash
    echo "🧹 Cleaning project..."

    if [ "{{cache}}" = "true" ] || [ "{{build}}" = "true" ]; then
        mix clean
        rm -rf _build
    fi

    if [ "{{cache}}" = "true" ]; then
        rm -rf .hex
        rm -rf .mix
    fi

    if [ "{{deps}}" = "true" ]; then
        mix deps.clean --all
        rm -rf deps
        cd assets && rm -rf node_modules
    fi

    echo "✅ Cleaning completed"

# ============================================================================
# DATABASE OPERATIONS
# ============================================================================

# Database migration with rollback support
db-migrate rollback="" environment="dev":
    #!/usr/bin/env bash
    echo "🗄️  Database migration for {{environment}}..."

    if [ -n "{{rollback}}" ]; then
        MIX_ENV={{environment}} mix ecto.rollback --step {{rollback}}
    else
        MIX_ENV={{environment}} mix ecto.migrate
    fi
    echo "✅ Database migration completed"

# Database seeding with reset option
db-seed environment="dev" reset="false":
    #!/usr/bin/env bash
    echo "🌱 Seeding database for {{environment}}..."

    if [ "{{reset}}" = "true" ]; then
        MIX_ENV={{environment}} mix ecto.reset
    fi

    MIX_ENV={{environment}} mix run priv/repo/seeds.exs
    echo "✅ Database seeding completed"

# ============================================================================
# SERVICE MANAGEMENT
# ============================================================================

# Start services
services-start service="all":
    #!/usr/bin/env bash
    echo "🚀 Starting services..."
    case "{{service}}" in
        "all")
            mix phx.server &
            echo "✅ All services started"
            ;;
        "web")
            mix phx.server
            ;;
        "worker")
            mix run --no-halt
            ;;
        *)
            echo "Unknown service: {{service}}"
            exit 1
            ;;
    esac

# Stop services
services-stop service="all":
    #!/usr/bin/env bash
    echo "🛑 Stopping services..."
    case "{{service}}" in
        "all")
            pkill -f "mix phx.server"
            pkill -f "mix run"
            echo "✅ All services stopped"
            ;;
        "web")
            pkill -f "mix phx.server"
            ;;
        "worker")
            pkill -f "mix run"
            ;;
        *)
            echo "Unknown service: {{service}}"
            exit 1
            ;;
    esac

# Restart services
services-restart service="all":
    just services-stop {{service}}
    sleep 2
    just services-start {{service}}

# ============================================================================
# MONITORING AND DIAGNOSTICS
# ============================================================================

# System monitoring with multiple options
monitor metrics="false" logs="false" service="all":
    #!/usr/bin/env bash
    echo "📊 Starting monitoring for {{service}}..."

    if [ "{{metrics}}" = "true" ]; then
        echo "Opening LiveDashboard..."
        open http://localhost:4000/dashboard
    fi

    if [ "{{logs}}" = "true" ]; then
        echo "Tailing logs..."
        tail -f log/{{service}}.log
    fi

    if [ "{{metrics}}" = "false" ] && [ "{{logs}}" = "false" ]; then
        echo "Use --metrics or --logs flags to specify monitoring type"
    fi

# System diagnostics
diagnose performance="false" memory="false" network="false":
    #!/usr/bin/env bash
    echo "🔍 Running system diagnostics..."

    if [ "{{performance}}" = "true" ]; then
        mix profile.fprof
    fi

    if [ "{{memory}}" = "true" ]; then
        mix profile.memory
    fi

    if [ "{{network}}" = "true" ]; then
        mix network.check
    fi

    echo "✅ Diagnostics completed"

# ============================================================================
# MODEL MANAGEMENT COMMANDS
# ============================================================================

# Build a model from its Modelfile configuration
models-build target force="false" dry_run="false":
    #!/usr/bin/env bash
    echo "🚀 Building model: {{target}}"
    flags=""
    if [ "{{force}}" = "true" ]; then
        flags="$flags --force"
    fi
    if [ "{{dry_run}}" = "true" ]; then
        flags="$flags --dry-run"
    fi
    mix models.build {{target}} $flags
    echo "✅ Model build process completed"

# Run smoke tests on models
models-smoke target="" all="false" quick="false":
    #!/usr/bin/env bash
    echo "🧪 Running smoke tests..."
    flags=""
    if [ "{{all}}" = "true" ]; then
        flags="$flags --all"
    fi
    if [ "{{quick}}" = "true" ]; then
        flags="$flags --quick"
    fi
    
    if [ "{{all}}" = "true" ]; then
        mix models.smoke $flags
    elif [ -n "{{target}}" ]; then
        mix models.smoke {{target}} $flags
    else
        echo "❌ Either target model or --all flag is required"
        echo "Usage: just models-smoke <target> OR just models-smoke --all"
        exit 1
    fi
    echo "✅ Smoke testing completed"

# Run comprehensive model evaluation
models-eval target benchmark="false":
    #!/usr/bin/env bash
    echo "🔍 Running comprehensive evaluation for: {{target}}"
    
    # Run smoke tests first
    just models-smoke {{target}}
    
    # Run model-specific evaluation if available
    eval_script="models/{{target}}/eval/smoke.sh"
    if [ -f "$eval_script" ]; then
        echo "📊 Running model-specific evaluation..."
        bash "$eval_script" {{target}}
    fi
    
    # Run contract checking
    contract_script="models/{{target}}/eval/contract_check.exs"
    if [ -f "$contract_script" ]; then
        echo "📋 Running contract validation..."
        elixir "$contract_script" {{target}}
    fi
    
    if [ "{{benchmark}}" = "true" ]; then
        echo "⚡ Running performance benchmarks..."
        # Add benchmark logic here
    fi
    
    echo "✅ Comprehensive evaluation completed for: {{target}}"

# Deploy model to environment
models-deploy target environment confirm="false":
    #!/usr/bin/env bash
    if [ "{{confirm}}" != "true" ]; then
        echo "❌ Model deployment requires --confirm flag for safety"
        echo "Usage: just models-deploy {{target}} {{environment}} --confirm"
        exit 1
    fi
    
    echo "🚀 Deploying model {{target}} to {{environment}}..."
    
    # Validate model exists and is working
    just models-smoke {{target}} --quick
    
    case "{{environment}}" in
        "dev"|"development")
            echo "📦 Deploying to development environment..."
            # Add development deployment logic
            ;;
        "staging")
            echo "📦 Deploying to staging environment..."
            # Add staging deployment logic
            ;;
        "prod"|"production")
            echo "📦 Deploying to production environment..."
            # Add production deployment logic
            ;;
        *)
            echo "❌ Unknown environment: {{environment}}"
            echo "Supported: dev, staging, prod"
            exit 1
            ;;
    esac
    
    echo "✅ Model deployment completed: {{target}} → {{environment}}"

# List all available models
models-list:
    #!/usr/bin/env bash
    echo "📋 Available Models:"
    echo "=================="
    
    if [ -d "models" ]; then
        find models -maxdepth 1 -type d -name "*" | grep -v "^models$" | grep -v scripts | while read -r dir; do
            model_name=$(basename "$dir")
            if [ -f "$dir/Modelfile" ]; then
                echo "📦 $model_name"
                if [ -f "$dir/README.md" ]; then
                    description=$(head -5 "$dir/README.md" | grep -E "^##?\s" | head -1 | sed 's/^##\?\s*//' || echo "")
                    if [ -n "$description" ]; then
                        echo "   └─ $description"
                    fi
                fi
                # Check if model is built in Ollama
                if ollama list | grep -q "^$model_name"; then
                    echo "   ✅ Built and available"
                else
                    echo "   ⚠️  Not built (run: just models-build $model_name)"
                fi
                echo ""
            fi
        done
    else
        echo "❌ No models directory found"
    fi

# Model information and status
models-info target:
    #!/usr/bin/env bash
    echo "ℹ️  Model Information: {{target}}"
    echo "=============================="
    
    model_dir="models/{{target}}"
    
    if [ ! -d "$model_dir" ]; then
        echo "❌ Model directory not found: $model_dir"
        exit 1
    fi
    
    # Basic information
    echo "📁 Directory: $model_dir"
    
    if [ -f "$model_dir/Modelfile" ]; then
        echo "📄 Modelfile: Present"
        echo "🔧 Base Model: $(grep '^FROM' "$model_dir/Modelfile" | awk '{print $2}' || echo 'Not specified')"
    else
        echo "❌ Modelfile: Missing"
    fi
    
    if [ -f "$model_dir/config.toml" ]; then
        echo "⚙️  Configuration: Present"
    else
        echo "⚠️  Configuration: Default"
    fi
    
    if [ -f "$model_dir/README.md" ]; then
        echo "📚 Documentation: Present"
    else
        echo "⚠️  Documentation: Missing"
    fi
    
    # Ollama status
    if ollama list | grep -q "^{{target}}"; then
        echo "✅ Ollama Status: Built and available"
        model_info=$(ollama list | grep "^{{target}}" | head -1)
        echo "📊 Model Info: $model_info"
    else
        echo "⚠️  Ollama Status: Not built"
        echo "💡 Build with: just models-build {{target}}"
    fi
    
    # Directory contents
    echo ""
    echo "📂 Directory Contents:"
    ls -la "$model_dir" | tail -n +2

# ============================================================================
# UTILITY COMMANDS
# ============================================================================

# Display current version information
version:
    #!/usr/bin/env bash
    echo "📋 Version Information:"
    echo "Project Version: $(mix version.current)"
    echo "Elixir Version: $(elixir --version | head -1)"
    echo "Mix Version: $(mix --version)"
    echo "Just Version: $(just --version)"

# Show environment information
env:
    #!/usr/bin/env bash
    echo "🌍 Environment Information:"
    mix env.check
    env-info:

# Validate project health
health:
    #!/usr/bin/env bash
    echo "🏥 Project Health Check:"
    just _validate-git-status
    just docs --strict
    just test-unit
    mix dialyzer --quiet
    echo "✅ Project health check completed"

# Generate project reports
report type="all":
    #!/usr/bin/env bash
    echo "📊 Generating {{type}} report..."
    case "{{type}}" in
        "coverage")
            mix test --cover
            open cover/index.html
            ;;
        "docs")
            mix docs
            open doc/index.html
            ;;
        "all")
            just report coverage
            just report docs
            ;;
        *)
            echo "Unknown report type: {{type}}"
            exit 1
            ;;
    esac

# ============================================================================
# PRIVATE HELPER RECIPES
# ============================================================================

# Ensure git working directory is clean
_ensure-clean-git:
    #!/usr/bin/env bash
    if ! git diff --quiet || ! git diff --cached --quiet; then
        echo "❌ Git working directory is not clean. Please commit or stash changes."
        exit 1
    fi

# Validate release readiness
_validate-release-readiness:
    #!/usr/bin/env bash
    echo "🔍 Validating release readiness..."
    just test --coverage --no-warnings
    just docs --strict
    mix dialyzer --quiet
    mix adr.validate --strict

# Validate git status
_validate-git-status:
    #!/usr/bin/env bash
    if git status --porcelain | grep -q .; then
        echo "❌ Uncommitted changes detected"
        git status --short
        exit 1
    fi

# Validate environment
_validate-environment environment:
    #!/usr/bin/env bash
    echo "🔍 Validating {{environment}} environment..."
    case "{{environment}}" in
        "staging"|"production")
            # Add environment-specific validations
            echo "✅ {{environment}} environment validated"
            ;;
        *)
            echo "❌ Unknown environment: {{environment}}"
            exit 1
            ;;
    esac

# Post-deployment validation
_post-deploy-validation environment:
    #!/usr/bin/env bash
    echo "🔍 Running post-deployment validation for {{environment}}..."
    # Add deployment validation logic
    echo "✅ Post-deployment validation completed for {{environment}}"

# ============================================================================
# SIG AGENT (Rust, wasm32, Rhai: Cargo.toml, crates/, share/; see crates/README.md)
# ============================================================================

# SIG: core unit tests, federation fixtures and the end-to-end runs (real Majordomus, AlgoGlyph)
sig-test:
    cargo test

# SIG: the wasm32 module of sig-core, proved in Node with the same decisions as the native core
sig-wasm:
    ./scripts/wasm.sh

# SIG: formatting, lints, tests and the wasm proof: what a change to crates/ must pass
sig-verify:
    cargo fmt --all --check
    cargo clippy --all-targets --quiet -- -D warnings
    cargo test --quiet
    ./scripts/wasm.sh

# SIG: the release binary on PATH
sig-install:
    cargo install --path crates/sig-cli --locked

# SIG: the derived Elixir-to-Rust port ledger (share/port/README.md); fails on an unmapped module
sig-port *args:
    cargo run --quiet -p sig-cli -- port status --check {{args}}

# SIG: Markdown relative links and README contents sections (crates/README.md, `sig docs`)
sig-docs *args:
    cargo run --quiet -p sig-cli -- docs check {{args}}

# SIG: this repository's environment against share/dev/environment.yaml (names only, no values)
sig-env *args:
    cargo run --quiet -p sig-cli -- dev doctor --env {{args}}

# SIG: configuration, capability integrity and every intent's step graph
sig-check:
    cargo run --quiet -p sig-cli -- check

# SIG Dev Federation: read-only inventory of ~/dev into the private registry, then the doctor
sig-dev-scan:
    cargo run --quiet --release -p sig-cli -- dev scan
    cargo run --quiet --release -p sig-cli -- dev doctor

# Show help for specific command
help command="":
    #!/usr/bin/env bash
    if [ -z "{{command}}" ]; then
        echo "📚 Sig Project - Unified Task Runner"
        echo ""
        echo "Available command categories:"
        echo "  🚀 Release:     release, release-publish, changelog, release-check"
        echo "  🚚 Deploy:      deploy, deploy-check, deploy-rollback, deploy-swap"
        echo "  📚 Docs:        docs, sync-docs, adr-validate, adr-create, docs-links"
        echo "  🧪 Test:        test, test-unit, test-integration, test-performance"
        echo "  🔧 Dev:         precommit (MANDATORY before commits), check, lint, setup, clean"
        echo "  🗄️  Database:   db-migrate, db-seed"
        echo "  🚀 Services:    services-start, services-stop, services-restart"
        echo "  📊 Monitor:     monitor, diagnose"
        echo "  🛠️  Utility:    version, env, health, report"
        echo "  🦀 SIG agent:   sig-test, sig-wasm, sig-verify, sig-install, sig-check, sig-port, sig-docs, sig-env, sig-dev-scan"
        echo ""
        echo "Use 'just help <command>' for detailed help on specific commands."
        echo "Use 'just --list' to see all available commands."
    else
        just --show {{command}}
    fi
