#!/usr/bin/env bash
set -euo pipefail

# ─────────────────────────────────────────────────────────────
# Git Hooks Installation Script
# Sets up local git hooks for the Prismatic Phoenix project
# ─────────────────────────────────────────────────────────────

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Logging functions
log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# Check if we're in a git repository
if ! git rev-parse --git-dir > /dev/null 2>&1; then
    log_error "Not in a git repository"
    exit 1
fi

# Get the git hooks directory
GIT_HOOKS_DIR="$(git rev-parse --git-dir)/hooks"
PROJECT_HOOKS_DIR=".githooks"

log_info "Installing Git hooks..."
log_info "Git hooks directory: $GIT_HOOKS_DIR"
log_info "Project hooks directory: $PROJECT_HOOKS_DIR"

# Check if project hooks directory exists
if [[ ! -d "$PROJECT_HOOKS_DIR" ]]; then
    log_error "Project hooks directory '$PROJECT_HOOKS_DIR' not found"
    exit 1
fi

# Create git hooks directory if it doesn't exist
mkdir -p "$GIT_HOOKS_DIR"

# Install each hook
HOOKS_INSTALLED=0
HOOKS_FAILED=0

for hook_file in "$PROJECT_HOOKS_DIR"/*; do
    if [[ -f "$hook_file" && "$hook_file" != *.sh ]]; then
        hook_name=$(basename "$hook_file")
        
        # Skip non-hook files
        if [[ "$hook_name" == "install.sh" || "$hook_name" == "README.md" ]]; then
            continue
        fi
        
        log_info "Installing $hook_name hook..."
        
        # Make source hook executable
        chmod +x "$hook_file"
        
        # Copy to git hooks directory
        if cp "$hook_file" "$GIT_HOOKS_DIR/$hook_name"; then
            # Make git hook executable
            chmod +x "$GIT_HOOKS_DIR/$hook_name"
            log_success "$hook_name hook installed"
            ((HOOKS_INSTALLED++))
        else
            log_error "Failed to install $hook_name hook"
            ((HOOKS_FAILED++))
        fi
    fi
done

# Summary
echo
if [[ $HOOKS_FAILED -eq 0 ]]; then
    log_success "All $HOOKS_INSTALLED Git hooks installed successfully! ✨"
    echo
    log_info "Installed hooks:"
    for hook_file in "$PROJECT_HOOKS_DIR"/*; do
        if [[ -f "$hook_file" && "$hook_file" != *.sh && "$(basename "$hook_file")" != "README.md" ]]; then
            echo "  - $(basename "$hook_file")"
        fi
    done
    echo
    log_info "To uninstall hooks, remove files from: $GIT_HOOKS_DIR"
    log_info "To skip hooks temporarily, use: git commit --no-verify"
else
    log_error "$HOOKS_FAILED hooks failed to install, $HOOKS_INSTALLED succeeded"
    exit 1
fi