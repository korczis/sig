#!/usr/bin/env bash
# setup-env.sh - Comprehensive environment setup script for Sig project
#
# This script automates the complete environment setup process for new developers
# and provides utilities for maintaining existing development environments.
#
# Usage:
#   ./scripts/setup-env.sh                    # Interactive setup
#   ./scripts/setup-env.sh --auto             # Automated setup with defaults
#   ./scripts/setup-env.sh --check            # Check current environment
#   ./scripts/setup-env.sh --reset            # Reset environment
#   ./scripts/setup-env.sh --help             # Show help
#
# Requirements:
#   - macOS, Linux, or WSL2
#   - Internet connection
#   - Basic development tools (git, curl)
#
# Security:
#   - Never commits secrets to git
#   - Uses secure defaults
#   - Validates all inputs
#   - Follows security best practices
#
# ADR Compliance:
#   - Follows ADR-0001 (Core System Instructions)
#   - Follows ADR-0002 (Alpine-climbing methodology)

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_NAME="sig"
REQUIRED_ELIXIR_VERSION="1.18.4"
REQUIRED_ERLANG_VERSION="28"
REQUIRED_NODE_VERSION="20"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
NC='\033[0m' # No Color

# =============================================================================
# UTILITY FUNCTIONS
# =============================================================================

log_info() {
    echo -e "${GREEN}ℹ️  $1${NC}"
}

log_warn() {
    echo -e "${YELLOW}⚠️  $1${NC}"
}

log_error() {
    echo -e "${RED}❌ $1${NC}"
}

log_success() {
    echo -e "${GREEN}✅ $1${NC}"
}

log_step() {
    echo -e "${BLUE}🔄 $1${NC}"
}

log_header() {
    echo -e "\n${PURPLE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${WHITE}$1${NC}"
    echo -e "${PURPLE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}\n"
}

ask_yes_no() {
    local question="$1"
    local default="${2:-y}"

    while true; do
        if [ "$default" = "y" ]; then
            read -p "$(echo -e "${CYAN}$question [Y/n]: ${NC}")" yn
            yn=${yn:-y}
        else
            read -p "$(echo -e "${CYAN}$question [y/N]: ${NC}")" yn
            yn=${yn:-n}
        fi

        case $yn in
            [Yy]* ) return 0;;
            [Nn]* ) return 1;;
            * ) echo "Please answer yes or no.";;
        esac
    done
}

command_exists() {
    command -v "$1" >/dev/null 2>&1
}

detect_os() {
    case "$(uname -s)" in
        Darwin)
            echo "macos"
            ;;
        Linux)
            if grep -q Microsoft /proc/version 2>/dev/null; then
                echo "wsl"
            else
                echo "linux"
            fi
            ;;
        *)
            echo "unknown"
            ;;
    esac
}

detect_package_manager() {
    if command_exists brew; then
        echo "brew"
    elif command_exists apt; then
        echo "apt"
    elif command_exists yum; then
        echo "yum"
    elif command_exists dnf; then
        echo "dnf"
    elif command_exists pacman; then
        echo "pacman"
    else
        echo "unknown"
    fi
}

# =============================================================================
# SYSTEM DETECTION
# =============================================================================

detect_environment() {
    log_step "Detecting system environment..."

    OS=$(detect_os)
    PACKAGE_MANAGER=$(detect_package_manager)

    log_info "Operating System: $OS"
    log_info "Package Manager: $PACKAGE_MANAGER"

    # Set OS-specific variables
    case $OS in
        macos)
            POSTGRES_SERVICE="postgresql"
            ;;
        linux|wsl)
            POSTGRES_SERVICE="postgresql"
            ;;
        *)
            log_error "Unsupported operating system: $OS"
            exit 1
            ;;
    esac
}

# =============================================================================
# DEPENDENCY INSTALLATION
# =============================================================================

install_brew() {
    if ! command_exists brew; then
        log_step "Installing Homebrew..."
        /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

        # Add brew to PATH for current session
        if [ "$OS" = "linux" ] || [ "$OS" = "wsl" ]; then
            echo 'eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"' >> ~/.bashrc
            eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
        fi

        log_success "Homebrew installed successfully"
    else
        log_info "Homebrew already installed"
    fi
}

install_asdf() {
    if ! command_exists asdf; then
        log_step "Installing ASDF version manager..."

        case $PACKAGE_MANAGER in
            brew)
                brew install asdf
                echo -e "\n. $(brew --prefix asdf)/libexec/asdf.sh" >> ~/.bashrc
                echo -e "\n. $(brew --prefix asdf)/etc/bash_completion.d/asdf.bash" >> ~/.bashrc
                ;;
            apt)
                git clone https://github.com/asdf-vm/asdf.git ~/.asdf --branch v0.14.0
                echo -e "\n. ~/.asdf/asdf.sh" >> ~/.bashrc
                echo -e "\n. ~/.asdf/completions/asdf.bash" >> ~/.bashrc
                ;;
            *)
                log_error "Unsupported package manager for ASDF installation: $PACKAGE_MANAGER"
                return 1
                ;;
        esac

        # Source asdf for current session
        if [ -f ~/.asdf/asdf.sh ]; then
            . ~/.asdf/asdf.sh
        elif command_exists brew; then
            . $(brew --prefix asdf)/libexec/asdf.sh
        fi

        log_success "ASDF installed successfully"
    else
        log_info "ASDF already installed"
    fi
}

install_direnv() {
    if ! command_exists direnv; then
        log_step "Installing direnv..."

        case $PACKAGE_MANAGER in
            brew)
                brew install direnv
                ;;
            apt)
                sudo apt update && sudo apt install -y direnv
                ;;
            *)
                # Manual installation
                curl -sfL https://direnv.net/install.sh | bash
                ;;
        esac

        # Add direnv hook to shell
        local shell_rc=""
        case $SHELL in
            */bash)
                shell_rc="$HOME/.bashrc"
                echo 'eval "$(direnv hook bash)"' >> "$shell_rc"
                ;;
            */zsh)
                shell_rc="$HOME/.zshrc"
                echo 'eval "$(direnv hook zsh)"' >> "$shell_rc"
                ;;
            *)
                log_warn "Unsupported shell: $SHELL. Please add direnv hook manually."
                ;;
        esac

        log_success "Direnv installed successfully"
        log_info "Please restart your shell or run: source $shell_rc"
    else
        log_info "Direnv already installed"
    fi
}

install_postgresql() {
    local pg_version=""

    case $PACKAGE_MANAGER in
        brew)
            if ! brew list postgresql@15 >/dev/null 2>&1; then
                log_step "Installing PostgreSQL 15..."
                brew install postgresql@15
                brew services start postgresql@15
                pg_version="15"
            else
                log_info "PostgreSQL already installed"
                pg_version=$(brew list --versions postgresql@15 | awk '{print $2}' | cut -d. -f1)
            fi
            ;;
        apt)
            if ! dpkg -l | grep -q postgresql; then
                log_step "Installing PostgreSQL..."
                sudo apt update
                sudo apt install -y postgresql postgresql-contrib
                sudo systemctl start postgresql
                sudo systemctl enable postgresql
            else
                log_info "PostgreSQL already installed"
            fi
            ;;
        *)
            log_error "Unsupported package manager for PostgreSQL installation: $PACKAGE_MANAGER"
            return 1
            ;;
    esac

    log_success "PostgreSQL installation completed"
}

install_language_versions() {
    cd "$PROJECT_ROOT"

    # Install ASDF plugins
    log_step "Installing ASDF plugins..."
    asdf plugin add erlang https://github.com/asdf-vm/asdf-erlang.git 2>/dev/null || true
    asdf plugin add elixir https://github.com/asdf-vm/asdf-elixir.git 2>/dev/null || true
    asdf plugin add nodejs https://github.com/asdf-vm/asdf-nodejs.git 2>/dev/null || true

    # Install versions from .tool-versions
    if [ -f .tool-versions ]; then
        log_step "Installing language versions from .tool-versions..."
        asdf install
    else
        log_step "Installing default language versions..."
        asdf install erlang $REQUIRED_ERLANG_VERSION
        asdf install elixir $REQUIRED_ELIXIR_VERSION
        asdf install nodejs $REQUIRED_NODE_VERSION

        # Create .tool-versions
        cat > .tool-versions << EOF
erlang $REQUIRED_ERLANG_VERSION
elixir $REQUIRED_ELIXIR_VERSION
nodejs $REQUIRED_NODE_VERSION
EOF
    fi

    log_success "Language versions installed successfully"
}

# =============================================================================
# ENVIRONMENT CONFIGURATION
# =============================================================================

setup_environment_files() {
    cd "$PROJECT_ROOT"

    log_step "Setting up environment configuration..."

    # Create .envrc.local if it doesn't exist
    if [ ! -f .envrc.local ]; then
        if [ -f .envrc.example ]; then
            log_step "Creating .envrc.local from template..."
            cp .envrc.example .envrc.local

            # Generate SECRET_KEY_BASE
            if command_exists mix; then
                log_step "Generating SECRET_KEY_BASE..."
                SECRET_KEY_BASE=$(mix phx.gen.secret)
                echo "" >> .envrc.local
                echo "# Generated secrets" >> .envrc.local
                echo "export SECRET_KEY_BASE=\"$SECRET_KEY_BASE\"" >> .envrc.local
            else
                log_warn "Mix not available yet - SECRET_KEY_BASE will need to be generated later"
            fi

            log_success ".envrc.local created successfully"
            log_info "Please edit .envrc.local to add your GitLab token and other secrets"
        else
            log_error ".envrc.example not found - cannot create .envrc.local"
            return 1
        fi
    else
        log_info ".envrc.local already exists"
    fi

    # Allow direnv
    if command_exists direnv; then
        log_step "Allowing direnv configuration..."
        direnv allow
        log_success "Direnv configuration allowed"
    else
        log_warn "Direnv not available - please run 'direnv allow' after installation"
    fi
}

setup_database() {
    log_step "Setting up database..."

    cd "$PROJECT_ROOT"

    # Check if database exists and is accessible
    if mix run -e "Ecto.Adapters.SQL.query!(Sig.Repo, \"SELECT 1\")" >/dev/null 2>&1; then
        log_info "Database already accessible"
        return 0
    fi

    # Create databases
    log_step "Creating databases..."
    if mix ecto.create; then
        log_success "Development database created"
    else
        log_warn "Development database creation failed or already exists"
    fi

    if MIX_ENV=test mix ecto.create; then
        log_success "Test database created"
    else
        log_warn "Test database creation failed or already exists"
    fi

    # Run migrations
    log_step "Running database migrations..."
    if mix ecto.migrate; then
        log_success "Database migrations completed"
    else
        log_warn "Database migrations failed"
    fi

    if MIX_ENV=test mix ecto.migrate; then
        log_success "Test database migrations completed"
    else
        log_warn "Test database migrations failed"
    fi
}

install_project_dependencies() {
    cd "$PROJECT_ROOT"

    log_step "Installing project dependencies..."

    # Install Hex and Rebar
    log_step "Installing Hex and Rebar..."
    mix local.hex --force
    mix local.rebar --force

    # Install dependencies
    log_step "Installing Elixir dependencies..."
    mix deps.get

    # Compile dependencies
    log_step "Compiling dependencies..."
    mix deps.compile

    # Install assets dependencies
    if [ -f assets/package.json ]; then
        log_step "Installing JavaScript packages (yarn, from assets/yarn.lock)..."
        (cd assets && yarn install --frozen-lockfile --non-interactive)
    fi

    # Setup assets
    log_step "Setting up assets..."
    mix assets.setup

    log_success "Project dependencies installed successfully"
}

# =============================================================================
# VALIDATION
# =============================================================================

validate_environment() {
    log_step "Validating environment setup..."

    local issues=()

    # Check commands
    local required_commands=("mix" "node" "yarn" "psql" "direnv")
    for cmd in "${required_commands[@]}"; do
        if ! command_exists "$cmd"; then
            issues+=("$cmd command not found")
        fi
    done

    # Check environment variables
    cd "$PROJECT_ROOT"
    if [ ! -f .envrc.local ]; then
        issues+=(".envrc.local file missing")
    fi

    if [ -z "${SECRET_KEY_BASE:-}" ]; then
        issues+=("SECRET_KEY_BASE not set")
    fi

    # Check database connection
    if ! mix run -e "Ecto.Adapters.SQL.query!(Sig.Repo, \"SELECT 1\")" >/dev/null 2>&1; then
        issues+=("Database connection failed")
    fi

    # Check project compilation
    if ! mix compile >/dev/null 2>&1; then
        issues+=("Project compilation failed")
    fi

    # Report results
    if [ ${#issues[@]} -eq 0 ]; then
        log_success "Environment validation passed!"
        return 0
    else
        log_error "Environment validation failed with ${#issues[@]} issues:"
        for issue in "${issues[@]}"; do
            log_error "  - $issue"
        done
        return 1
    fi
}

# =============================================================================
# MAIN SETUP FUNCTIONS
# =============================================================================

interactive_setup() {
    log_header "🚀 Sig Project Environment Setup"

    log_info "This script will set up your development environment for the Sig project."
    log_info "The setup includes:"
    log_info "  • System dependencies (PostgreSQL, Node.js, etc.)"
    log_info "  • Language versions (Elixir, Erlang)"
    log_info "  • Development tools (direnv, ASDF)"
    log_info "  • Project dependencies and configuration"
    log_info "  • Database setup and migrations"
    echo

    if ! ask_yes_no "Do you want to continue with the setup?"; then
        log_info "Setup cancelled by user"
        exit 0
    fi

    # System detection
    detect_environment

    # Install system dependencies
    log_header "📦 Installing System Dependencies"

    if [ "$OS" = "macos" ] && [ "$PACKAGE_MANAGER" != "brew" ]; then
        if ask_yes_no "Install Homebrew package manager?"; then
            install_brew
        fi
    fi

    if ask_yes_no "Install ASDF version manager?"; then
        install_asdf
    fi

    if ask_yes_no "Install direnv for environment management?"; then
        install_direnv
    fi

    if ask_yes_no "Install PostgreSQL database?"; then
        install_postgresql
    fi

    # Install language versions
    log_header "🔧 Installing Language Versions"

    if ask_yes_no "Install Elixir, Erlang, and Node.js versions?"; then
        install_language_versions
    fi

    # Setup environment
    log_header "⚙️ Configuring Environment"

    if ask_yes_no "Set up environment configuration files?"; then
        setup_environment_files
    fi

    # Install project dependencies
    log_header "📚 Installing Project Dependencies"

    if ask_yes_no "Install project dependencies?"; then
        install_project_dependencies
    fi

    # Setup database
    log_header "🗄️ Setting Up Database"

    if ask_yes_no "Set up project database?"; then
        setup_database
    fi

    # Validation
    log_header "✅ Validating Setup"

    if validate_environment; then
        log_header "🎉 Setup Complete!"
        log_success "Your Sig development environment is ready!"
        log_info ""
        log_info "Next steps:"
        log_info "  1. Restart your shell or run: source ~/.bashrc (or ~/.zshrc)"
        log_info "  2. Edit .envrc.local to add your GitLab token"
        log_info "  3. Run: mix phx.server to start the development server"
        log_info "  4. Visit: http://localhost:4000"
        log_info ""
        log_info "For more information, see:"
        log_info "  • README.md - Project overview"
        log_info "  • docs/ENVIRONMENT.md - Environment configuration guide"
        log_info "  • lib/mix/TOOLING.md - Development tooling guide"
    else
        log_error "Setup completed with issues. Please review the errors above."
        exit 1
    fi
}

automated_setup() {
    log_header "🤖 Automated Sig Environment Setup"

    detect_environment
    install_asdf
    install_direnv
    install_postgresql
    install_language_versions
    setup_environment_files
    install_project_dependencies
    setup_database
    validate_environment

    log_success "Automated setup completed!"
}

check_environment() {
    log_header "🔍 Environment Check"

    cd "$PROJECT_ROOT"

    # Run Mix env check if available
    if command_exists mix && mix help env.check >/dev/null 2>&1; then
        mix env.check
    else
        validate_environment
    fi
}

reset_environment() {
    log_header "🔄 Environment Reset"

    log_warn "This will reset your development environment to a clean state."
    log_warn "This action will:"
    log_warn "  • Drop databases"
    log_warn "  • Clean build artifacts"
    log_warn "  • Remove compiled dependencies"
    log_warn "  • Clean asset builds"
    echo

    if ! ask_yes_no "Are you sure you want to reset the environment?" "n"; then
        log_info "Reset cancelled"
        exit 0
    fi

    cd "$PROJECT_ROOT"

    # Stop any running servers
    log_step "Stopping any running servers..."
    pkill -f "mix phx.server" || true
    pkill -f "beam.smp" || true

    # Clean Mix artifacts
    log_step "Cleaning build artifacts..."
    mix clean --all || true

    # Drop databases
    log_step "Dropping databases..."
    mix ecto.drop || true
    MIX_ENV=test mix ecto.drop || true

    # Clean dependencies
    log_step "Cleaning dependencies..."
    mix deps.clean --all || true

    # Clean assets
    log_step "Cleaning assets..."
    rm -rf _build/
    rm -rf deps/
    rm -rf assets/node_modules/
    rm -rf priv/static/assets/

    log_success "Environment reset completed!"
    log_info "Run './scripts/setup-env.sh' to reinitialize"
}

show_help() {
    echo -e "${WHITE}Sig Project Environment Setup Script${NC}"
    echo
    echo "Usage:"
    echo "  $0 [OPTION]"
    echo
    echo "Options:"
    echo "  (no options)    Interactive setup with prompts"
    echo "  --auto          Automated setup with defaults"
    echo "  --check         Check current environment status"
    echo "  --reset         Reset environment to clean state"
    echo "  --help          Show this help message"
    echo
    echo "Examples:"
    echo "  $0              # Interactive setup for new developers"
    echo "  $0 --auto       # Automated setup for CI/containers"
    echo "  $0 --check      # Validate current environment"
    echo "  $0 --reset      # Clean reset before fresh setup"
    echo
    echo "For more information, see docs/ENVIRONMENT.md"
}

# =============================================================================
# MAIN ENTRY POINT
# =============================================================================

main() {
    case "${1:-}" in
        --auto)
            automated_setup
            ;;
        --check)
            check_environment
            ;;
        --reset)
            reset_environment
            ;;
        --help|-h)
            show_help
            ;;
        "")
            interactive_setup
            ;;
        *)
            log_error "Unknown option: $1"
            show_help
            exit 1
            ;;
    esac
}

# Ensure we're in the project directory
cd "$PROJECT_ROOT"

# Run main function with all arguments
main "$@"
