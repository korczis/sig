#!/bin/bash
# models/scripts/build.sh - Automated model building script
# Part of the Sig project models directory architecture

set -euo pipefail

# Configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODELS_DIR="$(dirname "$SCRIPT_DIR")"
PROJECT_ROOT="$(dirname "$MODELS_DIR")"

# Color output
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

# Usage information
usage() {
    cat << EOF
Usage: $0 [OPTIONS] <model-name>

Build a model from its configuration in the models directory.

OPTIONS:
    -h, --help          Show this help message
    -v, --verbose       Enable verbose output
    -f, --force         Force rebuild even if model exists
    -n, --dry-run       Show what would be built without executing
    --validate-only     Only validate configuration without building

ARGUMENTS:
    model-name          Name of the model to build (e.g., prismatic-sig)

EXAMPLES:
    $0 prismatic-sig                    # Build the prismatic-sig model
    $0 --force prismatic-sig            # Force rebuild of prismatic-sig
    $0 --dry-run qwen2.5                # Show build plan for qwen2.5
    $0 --validate-only prismatic-sig    # Only validate configuration

AVAILABLE MODELS:
EOF
    if [ -d "$MODELS_DIR" ]; then
        find "$MODELS_DIR" -maxdepth 1 -type d -name "*" | grep -v "^$MODELS_DIR$" | grep -v scripts | while read -r dir; do
            model_name=$(basename "$dir")
            if [ -f "$dir/Modelfile" ]; then
                echo "    - $model_name"
            fi
        done
    fi
}

# Validate dependencies
check_dependencies() {
    log_info "Checking dependencies..."
    
    local deps_ok=true
    
    # Check for Ollama
    if ! command -v ollama &> /dev/null; then
        log_error "Ollama is not installed or not in PATH"
        log_info "Install from: https://ollama.com/"
        deps_ok=false
    fi
    
    # Check for toml parsing (if needed)
    if ! command -v yq &> /dev/null && ! command -v jq &> /dev/null; then
        log_warning "Neither yq nor jq found - config parsing may be limited"
    fi
    
    if [ "$deps_ok" != true ]; then
        log_error "Missing required dependencies"
        return 1
    fi
    
    log_success "Dependencies check passed"
}

# Validate model directory
validate_model_directory() {
    local model_name=$1
    local model_dir="$MODELS_DIR/$model_name"
    
    log_info "Validating model directory: $model_name"
    
    if [ ! -d "$model_dir" ]; then
        log_error "Model directory does not exist: $model_dir"
        return 1
    fi
    
    if [ ! -f "$model_dir/Modelfile" ]; then
        log_error "Modelfile not found: $model_dir/Modelfile"
        return 1
    fi
    
    if [ ! -f "$model_dir/config.toml" ]; then
        log_warning "config.toml not found - using defaults"
    fi
    
    if [ ! -f "$model_dir/README.md" ]; then
        log_warning "README.md not found - documentation missing"
    fi
    
    log_success "Model directory validation passed"
}

# Parse model configuration
parse_model_config() {
    local model_name=$1
    local model_dir="$MODELS_DIR/$model_name"
    local config_file="$model_dir/config.toml"
    
    # Set defaults
    MODEL_TEMPERATURE="0.7"
    MODEL_TOP_P="0.9"
    MODEL_TOP_K="40"
    MODEL_DESCRIPTION="$model_name model"
    
    if [ -f "$config_file" ]; then
        log_info "Parsing configuration from $config_file"
        
        # Try to parse TOML (basic parsing - would benefit from proper TOML parser)
        if grep -q "temperature" "$config_file"; then
            MODEL_TEMPERATURE=$(grep "temperature" "$config_file" | sed 's/.*=\s*//' | tr -d ' "')
        fi
        
        if grep -q "top_p" "$config_file"; then
            MODEL_TOP_P=$(grep "top_p" "$config_file" | sed 's/.*=\s*//' | tr -d ' "')
        fi
        
        if grep -q "top_k" "$config_file"; then
            MODEL_TOP_K=$(grep "top_k" "$config_file" | sed 's/.*=\s*//' | tr -d ' "')
        fi
        
        if grep -q "description" "$config_file"; then
            MODEL_DESCRIPTION=$(grep "description" "$config_file" | sed 's/.*=\s*//' | tr -d '"')
        fi
    else
        log_info "Using default configuration"
    fi
    
    log_info "Configuration: temp=$MODEL_TEMPERATURE, top_p=$MODEL_TOP_P, top_k=$MODEL_TOP_K"
}

# Build model with Ollama
build_model() {
    local model_name=$1
    local model_dir="$MODELS_DIR/$model_name"
    local modelfile="$model_dir/Modelfile"
    
    log_info "Building model: $model_name"
    log_info "Model directory: $model_dir"
    log_info "Modelfile: $modelfile"
    
    if [ "$DRY_RUN" == "true" ]; then
        log_info "[DRY RUN] Would execute: ollama create $model_name -f $modelfile"
        return 0
    fi
    
    # Change to model directory for relative path resolution
    cd "$model_dir"
    
    log_info "Executing: ollama create $model_name -f Modelfile"
    
    if ollama create "$model_name" -f "Modelfile"; then
        log_success "Model built successfully: $model_name"
    else
        log_error "Failed to build model: $model_name"
        return 1
    fi
    
    # Verify model was created
    if ollama list | grep -q "$model_name"; then
        log_success "Model verified in Ollama: $model_name"
    else
        log_error "Model not found in Ollama list after build"
        return 1
    fi
}

# Show build plan
show_build_plan() {
    local model_name=$1
    local model_dir="$MODELS_DIR/$model_name"
    
    log_info "Build Plan for: $model_name"
    echo "Model Directory: $model_dir"
    echo "Modelfile: $model_dir/Modelfile"
    echo "Configuration: $model_dir/config.toml"
    echo ""
    
    if [ -f "$model_dir/Modelfile" ]; then
        echo "Modelfile Contents:"
        echo "=================="
        head -20 "$model_dir/Modelfile"
        echo ""
    fi
    
    if [ -f "$model_dir/config.toml" ]; then
        echo "Configuration:"
        echo "=============="
        cat "$model_dir/config.toml"
        echo ""
    fi
}

# Main execution
main() {
    local model_name=""
    local verbose=false
    local force=false
    local validate_only=false
    
    # Parse command line arguments
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help)
                usage
                exit 0
                ;;
            -v|--verbose)
                verbose=true
                shift
                ;;
            -f|--force)
                force=true
                shift
                ;;
            -n|--dry-run)
                DRY_RUN=true
                shift
                ;;
            --validate-only)
                validate_only=true
                shift
                ;;
            -*)
                log_error "Unknown option: $1"
                usage
                exit 1
                ;;
            *)
                if [ -z "$model_name" ]; then
                    model_name=$1
                else
                    log_error "Multiple model names provided. Use one at a time."
                    usage
                    exit 1
                fi
                shift
                ;;
        esac
    done
    
    # Set defaults
    DRY_RUN=${DRY_RUN:-false}
    
    # Validate arguments
    if [ -z "$model_name" ]; then
        log_error "Model name is required"
        usage
        exit 1
    fi
    
    # Main execution flow
    log_info "Starting model build process for: $model_name"
    
    # Check dependencies (skip for validation-only)
    if [ "$validate_only" != "true" ]; then
        check_dependencies
    fi
    
    # Validate model directory
    validate_model_directory "$model_name"
    
    # Parse configuration
    parse_model_config "$model_name"
    
    # Show build plan if dry run or verbose
    if [ "$DRY_RUN" == "true" ] || [ "$verbose" == "true" ]; then
        show_build_plan "$model_name"
    fi
    
    # Exit early if validation-only
    if [ "$validate_only" == "true" ]; then
        log_success "Model configuration validation completed for: $model_name"
        exit 0
    fi
    
    # Check if model already exists (unless force)
    if [ "$force" != "true" ]; then
        if ollama list | grep -q "$model_name"; then
            log_warning "Model already exists: $model_name"
            log_info "Use --force to rebuild"
            exit 0
        fi
    fi
    
    # Build the model
    build_model "$model_name"
    
    log_success "Model build process completed for: $model_name"
    
    # Suggest next steps
    echo ""
    log_info "Next steps:"
    echo "  1. Test the model: just models-smoke $model_name"
    echo "  2. Run evaluation: just models-eval $model_name"
    echo "  3. Start interactive session: ollama run $model_name"
}

# Execute main function with all arguments
main "$@"