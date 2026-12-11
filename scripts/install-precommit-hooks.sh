#!/usr/bin/env bash

# scripts/install-precommit-hooks.sh
# Comprehensive pre-commit hook installation script for Sig project
#
# This script installs and configures comprehensive pre-commit hooks that enforce
# documentation consistency, ADR compliance, and code quality standards established
# in the project's Architecture Decision Records (ADRs).
#
# Architecture Decision Record (ADR) Compliance:
# - ADR-0001: Core System Instructions (no fabrication, Elixir-first, rich documentation)
# - ADR-0002: Project Instructions & Workflow (alpine-climbing methodology)
#
# Usage:
#   ./scripts/install-precommit-hooks.sh
#   ./scripts/install-precommit-hooks.sh --force    # Overwrite existing hooks
#   ./scripts/install-precommit-hooks.sh --uninstall # Remove hooks

set -euo pipefail

# Script configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
HOOKS_DIR="${PROJECT_ROOT}/.git/hooks"
BACKUP_DIR="${PROJECT_ROOT}/.git/hooks.backup.$(date +%s)"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Logging functions
log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Help function
show_help() {
    cat << EOF
Pre-commit Hooks Installation Script for Sig Project

This script installs comprehensive pre-commit hooks that enforce:
- Documentation consistency and validation
- ADR (Architecture Decision Record) compliance
- Code quality and format standards
- Semantic commit message validation
- Environment configuration validation

USAGE:
    $0 [OPTIONS]

OPTIONS:
    --help          Show this help message
    --force         Overwrite existing hooks without backup
    --uninstall     Remove installed hooks and restore backups
    --dry-run       Show what would be installed without making changes
    --verbose       Enable verbose output

EXAMPLES:
    $0                      # Install hooks with backup of existing
    $0 --force             # Force installation, overwriting existing
    $0 --uninstall         # Remove hooks and restore backups
    $0 --dry-run           # Preview what would be installed

ARCHITECTURE COMPLIANCE:
    This script implements pre-commit validation requirements from:
    - ADR-0001: Core System Instructions
    - ADR-0002: Project Instructions & Workflow

For more information, see:
- docs/adrs/adr-0001-core-system-instructions.md
- docs/adrs/adr-0002-project-instructions-and-workflow.md
- AGENTS.md (Agent development standards)

EOF
}

# Parse command line arguments
FORCE=false
UNINSTALL=false
DRY_RUN=false
VERBOSE=false

while [[ $# -gt 0 ]]; do
    case $1 in
        --help|-h)
            show_help
            exit 0
            ;;
        --force)
            FORCE=true
            shift
            ;;
        --uninstall)
            UNINSTALL=true
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --verbose|-v)
            VERBOSE=true
            shift
            ;;
        *)
            log_error "Unknown option: $1"
            echo "Use --help for usage information"
            exit 1
            ;;
    esac
done

# Verbose logging
verbose_log() {
    if [[ "$VERBOSE" == true ]]; then
        log_info "$1"
    fi
}

# Check if we're in a git repository
check_git_repo() {
    if [[ ! -d "${PROJECT_ROOT}/.git" ]]; then
        log_error "Not in a git repository. Please run from the project root."
        exit 1
    fi
}

# Check prerequisites
check_prerequisites() {
    verbose_log "Checking prerequisites..."

    # Check if Mix is available
    if ! command -v mix &> /dev/null; then
        log_error "Mix (Elixir) is not installed or not in PATH"
        exit 1
    fi

    # Check if the project has the required Mix tasks
    cd "${PROJECT_ROOT}"

    if ! mix help | grep -q "adr"; then
        log_warning "ADR Mix tasks not found. Some validations may fail."
    fi

    if ! mix help | grep -q "docs.validate"; then
        log_warning "Documentation validation tasks not found. Some validations may fail."
    fi

    verbose_log "Prerequisites check completed"
}

# Backup existing hooks
backup_existing_hooks() {
    if [[ -d "${HOOKS_DIR}" ]] && [[ "$(ls -A "${HOOKS_DIR}" 2>/dev/null)" ]]; then
        log_info "Backing up existing hooks to ${BACKUP_DIR}"

        if [[ "$DRY_RUN" == false ]]; then
            mkdir -p "${BACKUP_DIR}"
            cp -r "${HOOKS_DIR}/"* "${BACKUP_DIR}/"
        fi
    fi
}

# Uninstall hooks
uninstall_hooks() {
    log_info "Uninstalling pre-commit hooks..."

    # Remove our hooks
    local hooks=("pre-commit" "commit-msg" "pre-push")

    for hook in "${hooks[@]}"; do
        local hook_file="${HOOKS_DIR}/${hook}"
        if [[ -f "${hook_file}" ]]; then
            verbose_log "Removing ${hook_file}"
            if [[ "$DRY_RUN" == false ]]; then
                rm -f "${hook_file}"
            fi
        fi
    done

    # Restore backups if they exist
    local latest_backup=""
    if [[ -d "${PROJECT_ROOT}/.git" ]]; then
        latest_backup=$(find "${PROJECT_ROOT}/.git" -name "hooks.backup.*" -type d 2>/dev/null | sort -r | head -n1)
    fi

    if [[ -n "${latest_backup}" ]]; then
        log_info "Restoring hooks from backup: ${latest_backup}"
        if [[ "$DRY_RUN" == false ]]; then
            if [[ -d "${HOOKS_DIR}" ]]; then
                rm -rf "${HOOKS_DIR}"
            fi
            mv "${latest_backup}" "${HOOKS_DIR}"
        fi
    fi

    log_success "Pre-commit hooks uninstalled successfully"
}

# Create pre-commit hook
create_pre_commit_hook() {
    local hook_file="${HOOKS_DIR}/pre-commit"

    verbose_log "Creating pre-commit hook: ${hook_file}"

    if [[ "$DRY_RUN" == true ]]; then
        echo "Would create: ${hook_file}"
        return
    fi

    cat > "${hook_file}" << 'EOF'
#!/usr/bin/env bash
#
# Pre-commit hook for Sig project
# Comprehensive validation following ADR-0001 and ADR-0002
#
# This hook validates:
# - Code format and compilation
# - Documentation consistency
# - ADR compliance
# - Environment configuration
# - Basic security checks

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[PRE-COMMIT]${NC} $1"; }
log_success() { echo -e "${GREEN}[PRE-COMMIT]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[PRE-COMMIT]${NC} $1"; }
log_error() { echo -e "${RED}[PRE-COMMIT]${NC} $1"; }

# Check if we can skip validation (for emergency commits)
if [[ "${SKIP_PRECOMMIT:-}" == "1" ]]; then
    log_warning "Skipping pre-commit validation (SKIP_PRECOMMIT=1)"
    exit 0
fi

log_info "Running pre-commit validation..."

# Get list of staged files
STAGED_FILES=$(git diff --cached --name-only)
STAGED_MD_FILES=$(echo "$STAGED_FILES" | grep '\.md$' || true)

# 1. Format validation
log_info "Checking code format..."
if ! mix format --check-formatted; then
    log_error "Code formatting issues detected. Run 'mix format' to fix."
    exit 1
fi

# 2. Compilation check
log_info "Checking compilation..."
if ! mix compile --warnings-as-errors; then
    log_error "Compilation failed with warnings as errors."
    exit 1
fi

# 3. Quick quality check
log_info "Running quick quality checks..."
if ! mix credo --strict --only=warning,error; then
    log_error "Code quality issues detected. Fix the issues or use SKIP_PRECOMMIT=1 for emergency commits."
    exit 1
fi

# 4. Documentation validation (only if markdown files are staged)
if [[ -n "$STAGED_MD_FILES" ]]; then
    log_info "Validating documentation changes..."

    # Check for ADR compliance if ADR files are modified
    if echo "$STAGED_MD_FILES" | grep -q "docs/adrs/"; then
        log_info "Validating ADR compliance..."
        if command -v mix && mix help | grep -q "adr.precommit"; then
            if ! mix adr.precommit --staged-only; then
                log_error "ADR validation failed. Please fix ADR compliance issues."
                exit 1
            fi
        else
            log_warning "ADR validation not available. Please ensure ADR compliance manually."
        fi
    fi

    # Basic documentation validation
    if command -v mix && mix help | grep -q "docs.validate"; then
        log_info "Validating documentation consistency..."
        if ! mix docs.validate --quick --staged-only 2>/dev/null; then
            log_warning "Documentation validation issues detected. Consider running 'mix docs.validate' for details."
        fi
    fi
fi

# 5. Environment configuration check
log_info "Checking environment configuration..."
if [[ -f ".envrc" ]] && command -v mix && mix help | grep -q "env.check"; then
    if ! mix env.check --quick 2>/dev/null; then
        log_warning "Environment configuration issues detected. Run 'mix env.check' for details."
    fi
fi

# 6. Security check - scan for potential secrets
log_info "Scanning for potential secrets..."
if echo "$STAGED_FILES" | xargs grep -l "glpat-\|sk-\|pk_\|AKIA" 2>/dev/null; then
    log_error "Potential secrets detected in staged files. Please remove them before committing."
    exit 1
fi

# 7. Large file check
log_info "Checking for large files..."
for file in $STAGED_FILES; do
    if [[ -f "$file" ]] && [[ $(stat -f%z "$file" 2>/dev/null || stat -c%s "$file" 2>/dev/null) -gt 1048576 ]]; then
        log_error "Large file detected: $file (>1MB). Consider using Git LFS or removing."
        exit 1
    fi
done

log_success "Pre-commit validation passed"

# Show helpful reminder
echo ""
log_info "Pre-commit validation completed successfully!"
log_info "Remember to:"
log_info "  • Use conventional commit format (feat:, fix:, docs:, etc.)"
log_info "  • Reference relevant ADRs in significant changes"
log_info "  • Run 'mix precommit' for full validation before pushing"
echo ""

exit 0
EOF

    chmod +x "${hook_file}"
}

# Create commit-msg hook
create_commit_msg_hook() {
    local hook_file="${HOOKS_DIR}/commit-msg"

    verbose_log "Creating commit-msg hook: ${hook_file}"

    if [[ "$DRY_RUN" == true ]]; then
        echo "Would create: ${hook_file}"
        return
    fi

    cat > "${hook_file}" << 'EOF'
#!/usr/bin/env bash
#
# Commit message hook for Sig project
# Validates commit message format following conventional commits
#
# Enforces:
# - Conventional commit format (type(scope): description)
# - ADR references for architectural changes
# - Appropriate commit types

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[COMMIT-MSG]${NC} $1"; }
log_success() { echo -e "${GREEN}[COMMIT-MSG]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[COMMIT-MSG]${NC} $1"; }
log_error() { echo -e "${RED}[COMMIT-MSG]${NC} $1"; }

# Get commit message
COMMIT_MSG_FILE="$1"
COMMIT_MSG=$(cat "$COMMIT_MSG_FILE")

# Skip validation for merge commits
if [[ "$COMMIT_MSG" =~ ^Merge ]]; then
    log_info "Skipping validation for merge commit"
    exit 0
fi

# Skip validation for revert commits
if [[ "$COMMIT_MSG" =~ ^Revert ]]; then
    log_info "Skipping validation for revert commit"
    exit 0
fi

# Skip validation if SKIP_COMMIT_MSG is set
if [[ "${SKIP_COMMIT_MSG:-}" == "1" ]]; then
    log_warning "Skipping commit message validation (SKIP_COMMIT_MSG=1)"
    exit 0
fi

log_info "Validating commit message format..."

# Conventional commit pattern
CONVENTIONAL_PATTERN="^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert)(\(.+\))?: .{1,50}"

# Check basic conventional commit format
if ! echo "$COMMIT_MSG" | grep -qE "$CONVENTIONAL_PATTERN"; then
    log_error "Commit message does not follow conventional commit format!"
    echo ""
    echo "Expected format: type(scope): description"
    echo ""
    echo "Types:"
    echo "  feat     - New feature"
    echo "  fix      - Bug fix"
    echo "  docs     - Documentation changes"
    echo "  style    - Code style changes (formatting, etc.)"
    echo "  refactor - Code refactoring"
    echo "  perf     - Performance improvements"
    echo "  test     - Test changes"
    echo "  build    - Build system changes"
    echo "  ci       - CI/CD changes"
    echo "  chore    - Maintenance tasks"
    echo "  revert   - Revert previous commit"
    echo ""
    echo "Examples:"
    echo "  feat(agents): add multi-agent coordination system"
    echo "  fix(adr): resolve broken cross-references"
    echo "  docs(readme): update installation instructions"
    echo ""
    echo "Your message: $COMMIT_MSG"
    exit 1
fi

# Check for appropriate ADR references in significant changes
if echo "$COMMIT_MSG" | grep -qE "^(feat|refactor|build)"; then
    # Get list of changed files
    CHANGED_FILES=$(git diff --cached --name-only)

    # Check if architectural files are modified
    if echo "$CHANGED_FILES" | grep -qE "(lib/|config/|mix\.exs)"; then
        if ! echo "$COMMIT_MSG" | grep -qE "ADR-[0-9]+"; then
            log_warning "Consider referencing relevant ADR for architectural changes"
            log_warning "Example: feat(core): implement new feature per ADR-0003"
        fi
    fi
fi

# Check commit message length
FIRST_LINE=$(echo "$COMMIT_MSG" | head -n1)
if [[ ${#FIRST_LINE} -gt 72 ]]; then
    log_error "Commit message first line is too long (${#FIRST_LINE} > 72 characters)"
    exit 1
fi

# Check for imperative mood (basic check)
if echo "$FIRST_LINE" | grep -qE "(added|fixed|changed|updated|removed)"; then
    log_warning "Consider using imperative mood (add, fix, change, update, remove)"
    log_warning "Example: 'fix bug' instead of 'fixed bug'"
fi

# Validate body format if present
if [[ $(echo "$COMMIT_MSG" | wc -l) -gt 1 ]]; then
    # Check for blank line after subject
    SECOND_LINE=$(echo "$COMMIT_MSG" | sed -n '2p')
    if [[ -n "$SECOND_LINE" ]]; then
        log_error "Commit message should have a blank line after the subject line"
        exit 1
    fi
fi

log_success "Commit message validation passed"

exit 0
EOF

    chmod +x "${hook_file}"
}

# Create pre-push hook
create_pre_push_hook() {
    local hook_file="${HOOKS_DIR}/pre-push"

    verbose_log "Creating pre-push hook: ${hook_file}"

    if [[ "$DRY_RUN" == true ]]; then
        echo "Would create: ${hook_file}"
        return
    fi

    cat > "${hook_file}" << 'EOF'
#!/usr/bin/env bash
#
# Pre-push hook for Sig project
# Comprehensive validation before pushing to remote
#
# Performs:
# - Full test suite
# - Documentation validation
# - ADR compliance check
# - Security audit
# - Quality assurance

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[PRE-PUSH]${NC} $1"; }
log_success() { echo -e "${GREEN}[PRE-PUSH]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[PRE-PUSH]${NC} $1"; }
log_error() { echo -e "${RED}[PRE-PUSH]${NC} $1"; }

# Check if we can skip validation
if [[ "${SKIP_PREPUSH:-}" == "1" ]]; then
    log_warning "Skipping pre-push validation (SKIP_PREPUSH=1)"
    exit 0
fi

# Get push information
remote="$1"
remote_url="$2"

# Read from stdin
while IFS=' ' read local_ref local_sha remote_ref remote_sha; do
    # Skip if deleting a branch
    if [[ "$local_sha" == "0000000000000000000000000000000000000000" ]]; then
        log_info "Deleting branch, skipping validation"
        continue
    fi

    # Get branch name
    if [[ "$local_ref" =~ refs/heads/(.+)$ ]]; then
        branch="${BASH_REMATCH[1]}"
    else
        branch="unknown"
    fi

    log_info "Validating push to $remote/$branch..."

    # 1. Run full pre-commit validation
    log_info "Running comprehensive pre-commit validation..."
    if ! mix precommit; then
        log_error "Pre-commit validation failed"
        exit 1
    fi

    # 2. Run tests
    log_info "Running test suite..."
    if ! mix test; then
        log_error "Tests failed"
        exit 1
    fi

    # 3. Documentation validation (more thorough than pre-commit)
    log_info "Running comprehensive documentation validation..."
    if command -v mix && mix help | grep -q "docs.validate"; then
        if ! mix docs.validate --format text 2>/dev/null; then
            log_error "Documentation validation failed"
            exit 1
        fi
    fi

    # 4. ADR compliance check
    log_info "Checking ADR compliance..."
    if command -v mix && mix help | grep -q "adr.validate"; then
        if ! mix adr.validate; then
            log_error "ADR compliance check failed"
            exit 1
        fi
    fi

    # 5. Security audit
    log_info "Running security audit..."
    if command -v mix && mix help | grep -q "deps.audit"; then
        if ! mix deps.audit 2>/dev/null; then
            log_warning "Security audit found issues. Review before pushing to production."
        fi
    fi

    # 6. Quality check
    log_info "Running comprehensive quality check..."
    if ! mix check.quick; then
        log_error "Quality check failed"
        exit 1
    fi

    # 7. Check for main/master branch specific rules
    if [[ "$branch" == "main" || "$branch" == "master" ]]; then
        log_info "Additional validation for protected branch: $branch"

        # Ensure all ADRs are properly linked
        if command -v mix && mix help | grep -q "adr.cross_ref"; then
            if ! mix adr.cross_ref; then
                log_error "ADR cross-reference validation failed for protected branch"
                exit 1
            fi
        fi

        # Ensure documentation is complete
        if command -v mix && mix help | grep -q "docs.validate"; then
            if ! mix docs.validate --strict; then
                log_error "Strict documentation validation failed for protected branch"
                exit 1
            fi
        fi
    fi

    log_success "Pre-push validation completed for $branch"
done

log_success "All pre-push validations passed!"

# Helpful reminder
echo ""
log_info "Pre-push validation completed successfully!"
log_info "Your changes will now be pushed to $remote"
echo ""

exit 0
EOF

    chmod +x "${hook_file}"
}

# Install all hooks
install_hooks() {
    log_info "Installing pre-commit hooks..."

    # Create hooks directory if it doesn't exist
    if [[ "$DRY_RUN" == false ]]; then
        mkdir -p "${HOOKS_DIR}"
    fi

    # Check for existing hooks and backup if needed
    if [[ "$FORCE" == false ]]; then
        backup_existing_hooks
    fi

    # Create individual hooks
    create_pre_commit_hook
    create_commit_msg_hook
    create_pre_push_hook

    if [[ "$DRY_RUN" == false ]]; then
        log_success "Pre-commit hooks installed successfully!"
        echo ""
        log_info "Hooks installed:"
        log_info "  • pre-commit  - Format, compile, and quality checks"
        log_info "  • commit-msg  - Conventional commit format validation"
        log_info "  • pre-push    - Comprehensive validation before push"
        echo ""
        log_info "To bypass hooks temporarily:"
        log_info "  • SKIP_PRECOMMIT=1 git commit    - Skip pre-commit validation"
        log_info "  • SKIP_COMMIT_MSG=1 git commit   - Skip commit message validation"
        log_info "  • SKIP_PREPUSH=1 git push       - Skip pre-push validation"
        log_info "  • git commit --no-verify         - Skip all commit hooks"
        log_info "  • git push --no-verify           - Skip pre-push hook"
        echo ""
        log_info "For comprehensive validation, run: mix precommit"
    else
        log_info "Dry run completed. No files were modified."
    fi
}

# Main execution
main() {
    log_info "Sig Project Pre-commit Hooks Setup"
    log_info "=================================="

    check_git_repo

    if [[ "$UNINSTALL" == true ]]; then
        uninstall_hooks
        exit 0
    fi

    check_prerequisites
    install_hooks

    log_success "Setup completed successfully!"
}

# Run main function
main "$@"
