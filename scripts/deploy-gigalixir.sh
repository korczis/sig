#!/usr/bin/env bash

# Gigalixir Deployment Setup Script
# This script configures and executes deployment to Gigalixir platform
# with comprehensive validation, safety checks, and monitoring.

set -euo pipefail

# Script metadata
SCRIPT_NAME="deploy-gigalixir.sh"
SCRIPT_VERSION="1.0.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Default configuration
DEFAULT_ENVIRONMENT="staging"
DEFAULT_APP_NAME="sig-app"
REQUIRED_TOOLS=("git" "curl" "python3" "pip")
GIGALIXIR_CLI_VERSION="1.12.0"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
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
    echo -e "${RED}[ERROR]${NC} $1" >&2
}

log_step() {
    echo -e "${PURPLE}[STEP]${NC} $1"
}

# Display usage information
show_usage() {
    cat << EOF
${SCRIPT_NAME} - Gigalixir Deployment Setup Script

USAGE:
    ${SCRIPT_NAME} [OPTIONS] <environment>

ARGUMENTS:
    environment         Target environment (staging, production, development)

OPTIONS:
    -t, --token TOKEN   Gigalixir API token (can also use GIGALIXIR_API_KEY env var)
    -u, --username EMAIL Gigalixir username/email (can also use GIGALIXIR_USERNAME env var)
    -a, --app NAME      Application name (default: ${DEFAULT_APP_NAME})
    -f, --force         Force deployment (skip safety checks)
    -s, --skip-health   Skip health checks after deployment
    -c, --confirm       Auto-confirm production deployments
    -h, --help          Show this help message
    -v, --version       Show script version

ENVIRONMENT VARIABLES:
    GIGALIXIR_API_KEY   Gigalixir API token/key
    GIGALIXIR_USERNAME  Gigalixir account email
    GIGALIXIR_APP_NAME  Base application name

EXAMPLES:
    # Deploy to staging with token
    ${SCRIPT_NAME} --token "your-token-here" --username "you@example.com" staging

    # Deploy to production with environment variables
    export GIGALIXIR_API_KEY="your-token-here"
    export GIGALIXIR_USERNAME="you@example.com"
    ${SCRIPT_NAME} --confirm production

    # Deploy with custom app name
    ${SCRIPT_NAME} --app "my-custom-app" --token "token" --username "email" staging

SAFETY FEATURES:
    - Production deployments require --confirm flag
    - Pre-deployment validation runs automatically
    - Health checks verify successful deployment
    - Automatic rollback on deployment failure
    - Environment isolation and validation

EOF
}

# Parse command line arguments
parse_arguments() {
    ENVIRONMENT=""
    GIGALIXIR_TOKEN=""
    GIGALIXIR_USER=""
    APP_NAME=""
    FORCE_DEPLOY=false
    SKIP_HEALTH_CHECK=false
    CONFIRM_PRODUCTION=false

    while [[ $# -gt 0 ]]; do
        case $1 in
            -t|--token)
                GIGALIXIR_TOKEN="$2"
                shift 2
                ;;
            -u|--username)
                GIGALIXIR_USER="$2"
                shift 2
                ;;
            -a|--app)
                APP_NAME="$2"
                shift 2
                ;;
            -f|--force)
                FORCE_DEPLOY=true
                shift
                ;;
            -s|--skip-health)
                SKIP_HEALTH_CHECK=true
                shift
                ;;
            -c|--confirm)
                CONFIRM_PRODUCTION=true
                shift
                ;;
            -h|--help)
                show_usage
                exit 0
                ;;
            -v|--version)
                echo "${SCRIPT_NAME} version ${SCRIPT_VERSION}"
                exit 0
                ;;
            -*)
                log_error "Unknown option: $1"
                show_usage
                exit 1
                ;;
            *)
                if [[ -z "$ENVIRONMENT" ]]; then
                    ENVIRONMENT="$1"
                else
                    log_error "Too many arguments: $1"
                    show_usage
                    exit 1
                fi
                shift
                ;;
        esac
    done

    # Set default environment if not provided
    if [[ -z "$ENVIRONMENT" ]]; then
        ENVIRONMENT="$DEFAULT_ENVIRONMENT"
        log_info "No environment specified, using default: $ENVIRONMENT"
    fi

    # Normalize environment
    case "$ENVIRONMENT" in
        "dev"|"development")
            ENVIRONMENT="development"
            ;;
        "prod"|"production")
            ENVIRONMENT="production"
            ;;
        "staging")
            ENVIRONMENT="staging"
            ;;
        *)
            log_error "Invalid environment: $ENVIRONMENT"
            log_error "Valid environments: development, staging, production"
            exit 1
            ;;
    esac
}

# Validate system requirements
check_system_requirements() {
    log_step "Checking system requirements..."

    # Check if we're in the right directory
    if [[ ! -f "$PROJECT_ROOT/mix.exs" ]]; then
        log_error "Not in a valid Elixir project directory"
        log_error "Expected mix.exs file in: $PROJECT_ROOT"
        exit 1
    fi

    # Check required tools
    local missing_tools=()
    for tool in "${REQUIRED_TOOLS[@]}"; do
        if ! command -v "$tool" &> /dev/null; then
            missing_tools+=("$tool")
        fi
    done

    if [[ ${#missing_tools[@]} -gt 0 ]]; then
        log_error "Missing required tools: ${missing_tools[*]}"
        log_error "Please install the missing tools and try again"
        exit 1
    fi

    log_success "System requirements check passed"
}

# Install Gigalixir CLI if needed
install_gigalixir_cli() {
    log_step "Checking Gigalixir CLI installation..."

    if command -v gigalixir &> /dev/null; then
        local current_version
        current_version=$(gigalixir --version 2>/dev/null | head -n1 || echo "unknown")
        log_info "Gigalixir CLI is installed: $current_version"
        return 0
    fi

    log_info "Installing Gigalixir CLI..."

    if ! pip install "gigalixir>=${GIGALIXIR_CLI_VERSION}" --user; then
        log_error "Failed to install Gigalixir CLI"
        log_error "Please install manually: pip install gigalixir"
        exit 1
    fi

    # Add to PATH if needed
    if ! command -v gigalixir &> /dev/null; then
        local user_base
        user_base=$(python3 -m site --user-base)
        export PATH="$PATH:$user_base/bin"

        if ! command -v gigalixir &> /dev/null; then
            log_error "Gigalixir CLI installed but not found in PATH"
            log_error "Please add $user_base/bin to your PATH"
            exit 1
        fi
    fi

    log_success "Gigalixir CLI installed successfully"
}

# Configure deployment environment
configure_deployment() {
    log_step "Configuring deployment environment..."

    # Get token from parameter or environment
    if [[ -n "$GIGALIXIR_TOKEN" ]]; then
        export GIGALIXIR_API_KEY="$GIGALIXIR_TOKEN"
    elif [[ -n "${GIGALIXIR_API_KEY:-}" ]]; then
        GIGALIXIR_TOKEN="$GIGALIXIR_API_KEY"
    else
        log_error "Gigalixir API token required"
        log_error "Provide via --token parameter or GIGALIXIR_API_KEY environment variable"
        exit 1
    fi

    # Get username from parameter or environment
    if [[ -n "$GIGALIXIR_USER" ]]; then
        export GIGALIXIR_USERNAME="$GIGALIXIR_USER"
    elif [[ -n "${GIGALIXIR_USERNAME:-}" ]]; then
        GIGALIXIR_USER="$GIGALIXIR_USERNAME"
    else
        log_error "Gigalixir username required"
        log_error "Provide via --username parameter or GIGALIXIR_USERNAME environment variable"
        exit 1
    fi

    # Set app name
    if [[ -z "$APP_NAME" ]]; then
        APP_NAME="${GIGALIXIR_APP_NAME:-$DEFAULT_APP_NAME}"
        if [[ "$ENVIRONMENT" != "production" ]]; then
            APP_NAME="${APP_NAME}-${ENVIRONMENT}"
        fi
    fi

    export GIGALIXIR_APP_NAME="$APP_NAME"

    log_info "Deployment configuration:"
    log_info "  Environment: $ENVIRONMENT"
    log_info "  App Name: $APP_NAME"
    log_info "  Username: $GIGALIXIR_USER"
    log_info "  Token: [REDACTED]"

    log_success "Deployment environment configured"
}

# Validate deployment safety
validate_deployment_safety() {
    log_step "Validating deployment safety..."

    # Check for production deployment confirmation
    if [[ "$ENVIRONMENT" == "production" ]] && [[ "$CONFIRM_PRODUCTION" != true ]] && [[ "$FORCE_DEPLOY" != true ]]; then
        log_error "Production deployment requires explicit confirmation"
        log_error "Use --confirm flag to confirm production deployment"
        exit 1
    fi

    # Check git status
    if [[ "$FORCE_DEPLOY" != true ]]; then
        if git diff-index --quiet HEAD --; then
            log_success "Working directory is clean"
        else
            log_warning "Working directory has uncommitted changes"
            read -p "Continue with uncommitted changes? [y/N]: " -n 1 -r
            echo
            if [[ ! $REPLY =~ ^[Yy]$ ]]; then
                log_info "Deployment cancelled by user"
                exit 0
            fi
        fi
    fi

    # Check current branch
    local current_branch
    current_branch=$(git branch --show-current)
    log_info "Current branch: $current_branch"

    if [[ "$ENVIRONMENT" == "production" ]] && [[ "$current_branch" != "main" ]] && [[ "$current_branch" != "master" ]] && [[ "$FORCE_DEPLOY" != true ]]; then
        log_warning "Production deployment from non-main branch: $current_branch"
        read -p "Continue with deployment from $current_branch? [y/N]: " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            log_info "Deployment cancelled by user"
            exit 0
        fi
    fi

    log_success "Deployment safety validation passed"
}

# Execute deployment using Mix task
execute_deployment() {
    log_step "Executing deployment to Gigalixir..."

    cd "$PROJECT_ROOT"

    # Build Mix task arguments
    local deploy_args=("$ENVIRONMENT")

    if [[ -n "$APP_NAME" ]]; then
        deploy_args+=("--app" "$APP_NAME")
    fi

    if [[ "$FORCE_DEPLOY" == true ]]; then
        deploy_args+=("--force")
    fi

    if [[ "$SKIP_HEALTH_CHECK" == true ]]; then
        deploy_args+=("--skip-health-check")
    fi

    log_info "Running: mix deploy.gigalixir ${deploy_args[*]}"

    # Execute the deployment
    if mix deploy.gigalixir "${deploy_args[@]}"; then
        log_success "Deployment completed successfully!"
        return 0
    else
        log_error "Deployment failed"
        return 1
    fi
}

# Display deployment summary
show_deployment_summary() {
    local app_url="https://${APP_NAME}.gigalixirapp.com"

    echo
    log_success "🚀 Deployment Summary"
    echo "  Environment: $ENVIRONMENT"
    echo "  Application: $APP_NAME"
    echo "  URL: $app_url"
    echo "  Deployed at: $(date -Iseconds)"
    echo
    log_info "🎯 Next Steps:"
    echo "  • Monitor application: $app_url"
    echo "  • View logs: gigalixir logs -a $APP_NAME"
    echo "  • Check status: gigalixir ps -a $APP_NAME"
    echo "  • Scale if needed: gigalixir ps:scale -a $APP_NAME"
    echo
}

# Main execution function
main() {
    log_info "🚀 Starting Gigalixir deployment process..."
    log_info "Script: $SCRIPT_NAME v$SCRIPT_VERSION"
    echo

    parse_arguments "$@"
    check_system_requirements
    install_gigalixir_cli
    configure_deployment
    validate_deployment_safety

    if execute_deployment; then
        show_deployment_summary
        log_success "✅ Gigalixir deployment completed successfully!"
        exit 0
    else
        log_error "❌ Gigalixir deployment failed"
        log_error "Check the output above for error details"
        exit 1
    fi
}

# Handle script interruption
trap 'log_error "Script interrupted by user"; exit 130' INT TERM

# Execute main function with all arguments
main "$@"
