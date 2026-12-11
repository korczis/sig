#!/bin/bash
# models/scripts/smoke.sh - Smoke testing script for models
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

# Test configuration
TIMEOUT_SECONDS=30
MAX_TOKENS=100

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
Usage: $0 [OPTIONS] [model-name]

Run smoke tests on models to validate basic functionality.

OPTIONS:
    -h, --help          Show this help message
    -v, --verbose       Enable verbose output
    -a, --all           Test all available models
    -q, --quick         Run quick tests only (skip comprehensive tests)
    -t, --timeout SEC   Set timeout for individual tests (default: $TIMEOUT_SECONDS)
    --max-tokens NUM    Maximum tokens per test (default: $MAX_TOKENS)

ARGUMENTS:
    model-name          Name of the model to test (optional if --all is used)

EXAMPLES:
    $0 prismatic-sig                # Test the prismatic-sig model
    $0 --all                        # Test all available models
    $0 --quick prismatic-sig        # Quick test of prismatic-sig
    $0 --verbose --all              # Verbose testing of all models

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

# Check if model exists in Ollama
check_model_exists() {
    local model_name=$1
    
    if ollama list | grep -q "^$model_name"; then
        return 0
    else
        return 1
    fi
}

# Basic connectivity test
test_basic_connectivity() {
    local model_name=$1
    
    log_info "Testing basic connectivity for: $model_name"
    
    local test_prompt="Hello, can you respond with 'OK' to confirm you're working?"
    local response
    
    if response=$(timeout "$TIMEOUT_SECONDS" ollama run "$model_name" "$test_prompt" 2>&1); then
        if [[ "$response" == *"OK"* ]] || [[ "$response" == *"ok"* ]]; then
            log_success "Basic connectivity test passed"
            return 0
        else
            log_warning "Model responded but didn't include 'OK': $response"
            return 1
        fi
    else
        log_error "Basic connectivity test failed: $response"
        return 1
    fi
}

# Code understanding test (for Sig models)
test_code_understanding() {
    local model_name=$1
    
    log_info "Testing code understanding for: $model_name"
    
    local test_prompt="What programming language is this code written in? \`def hello(name), do: \"Hello, \#{name}!\"\`"
    local response
    
    if response=$(timeout "$TIMEOUT_SECONDS" ollama run "$model_name" "$test_prompt" 2>&1); then
        if [[ "$response" == *"Elixir"* ]] || [[ "$response" == *"elixir"* ]]; then
            log_success "Code understanding test passed"
            return 0
        else
            log_warning "Model didn't identify Elixir correctly: $response"
            return 1
        fi
    else
        log_error "Code understanding test failed: $response"
        return 1
    fi
}

# Reasoning test
test_reasoning() {
    local model_name=$1
    
    log_info "Testing reasoning capabilities for: $model_name"
    
    local test_prompt="If a Phoenix LiveView process crashes, what happens to the user's session? Answer briefly."
    local response
    
    if response=$(timeout "$TIMEOUT_SECONDS" ollama run "$model_name" "$test_prompt" 2>&1); then
        if [[ "$response" == *"restart"* ]] || [[ "$response" == *"reconnect"* ]] || [[ "$response" == *"recover"* ]]; then
            log_success "Reasoning test passed"
            return 0
        else
            log_warning "Reasoning test unclear: $response"
            return 1
        fi
    else
        log_error "Reasoning test failed: $response"
        return 1
    fi
}

# System prompt adherence test
test_system_prompt_adherence() {
    local model_name=$1
    local model_dir="$MODELS_DIR/$model_name"
    
    log_info "Testing system prompt adherence for: $model_name"
    
    # Check if model has Prismatic-specific behavior
    local test_prompt="Are you a Prismatic SIG agent? Answer with just 'yes' or 'no'."
    local response
    
    if response=$(timeout "$TIMEOUT_SECONDS" ollama run "$model_name" "$test_prompt" 2>&1); then
        if [[ "$model_name" == *"prismatic"* ]] || [[ "$model_name" == *"sig"* ]]; then
            if [[ "$response" == *"yes"* ]] || [[ "$response" == *"Yes"* ]]; then
                log_success "System prompt adherence test passed"
                return 0
            else
                log_warning "Model didn't identify as Prismatic SIG: $response"
                return 1
            fi
        else
            log_success "System prompt adherence test passed (non-Prismatic model)"
            return 0
        fi
    else
        log_error "System prompt adherence test failed: $response"
        return 1
    fi
}

# Performance test (response time)
test_performance() {
    local model_name=$1
    
    log_info "Testing performance for: $model_name"
    
    local test_prompt="What is 2+2?"
    local start_time=$(date +%s)
    local response
    
    if response=$(timeout "$TIMEOUT_SECONDS" ollama run "$model_name" "$test_prompt" 2>&1); then
        local end_time=$(date +%s)
        local duration=$((end_time - start_time))
        
        if [ "$duration" -le "$TIMEOUT_SECONDS" ]; then
            log_success "Performance test passed (${duration}s response time)"
            return 0
        else
            log_warning "Performance test slow (${duration}s response time)"
            return 1
        fi
    else
        log_error "Performance test failed: $response"
        return 1
    fi
}

# Load model-specific smoke tests
run_model_specific_tests() {
    local model_name=$1
    local model_dir="$MODELS_DIR/$model_name"
    local smoke_script="$model_dir/eval/smoke.sh"
    
    if [ -f "$smoke_script" ]; then
        log_info "Running model-specific smoke tests: $smoke_script"
        if bash "$smoke_script" "$model_name"; then
            log_success "Model-specific smoke tests passed"
            return 0
        else
            log_error "Model-specific smoke tests failed"
            return 1
        fi
    else
        log_info "No model-specific smoke tests found"
        return 0
    fi
}

# Run comprehensive smoke test suite
run_smoke_tests() {
    local model_name=$1
    local quick_mode=$2
    
    local tests_passed=0
    local tests_total=0
    
    log_info "Starting smoke tests for: $model_name"
    
    # Check if model exists
    if ! check_model_exists "$model_name"; then
        log_error "Model not found in Ollama: $model_name"
        log_info "Build the model first: just models-build $model_name"
        return 1
    fi
    
    # Basic tests (always run)
    tests_total=$((tests_total + 1))
    if test_basic_connectivity "$model_name"; then
        tests_passed=$((tests_passed + 1))
    fi
    
    tests_total=$((tests_total + 1))
    if test_performance "$model_name"; then
        tests_passed=$((tests_passed + 1))
    fi
    
    # Skip comprehensive tests in quick mode
    if [ "$quick_mode" != "true" ]; then
        tests_total=$((tests_total + 1))
        if test_code_understanding "$model_name"; then
            tests_passed=$((tests_passed + 1))
        fi
        
        tests_total=$((tests_total + 1))
        if test_reasoning "$model_name"; then
            tests_passed=$((tests_passed + 1))
        fi
        
        tests_total=$((tests_total + 1))
        if test_system_prompt_adherence "$model_name"; then
            tests_passed=$((tests_passed + 1))
        fi
        
        tests_total=$((tests_total + 1))
        if run_model_specific_tests "$model_name"; then
            tests_passed=$((tests_passed + 1))
        fi
    fi
    
    # Report results
    log_info "Smoke test results for $model_name: $tests_passed/$tests_total tests passed"
    
    if [ "$tests_passed" -eq "$tests_total" ]; then
        log_success "All smoke tests passed for: $model_name"
        return 0
    else
        log_error "Some smoke tests failed for: $model_name"
        return 1
    fi
}

# Get list of available models
get_available_models() {
    if [ -d "$MODELS_DIR" ]; then
        find "$MODELS_DIR" -maxdepth 1 -type d -name "*" | grep -v "^$MODELS_DIR$" | grep -v scripts | while read -r dir; do
            model_name=$(basename "$dir")
            if [ -f "$dir/Modelfile" ]; then
                echo "$model_name"
            fi
        done
    fi
}

# Main execution
main() {
    local model_name=""
    local verbose=false
    local test_all=false
    local quick_mode=false
    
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
            -a|--all)
                test_all=true
                shift
                ;;
            -q|--quick)
                quick_mode=true
                shift
                ;;
            -t|--timeout)
                TIMEOUT_SECONDS=$2
                shift 2
                ;;
            --max-tokens)
                MAX_TOKENS=$2
                shift 2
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
                    log_error "Multiple model names provided. Use one at a time or --all."
                    usage
                    exit 1
                fi
                shift
                ;;
        esac
    done
    
    # Validate arguments
    if [ "$test_all" != "true" ] && [ -z "$model_name" ]; then
        log_error "Model name is required unless --all is specified"
        usage
        exit 1
    fi
    
    # Check dependencies
    if ! command -v ollama &> /dev/null; then
        log_error "Ollama is not installed or not in PATH"
        exit 1
    fi
    
    # Main execution flow
    local overall_success=true
    
    if [ "$test_all" == "true" ]; then
        log_info "Testing all available models"
        local models
        models=$(get_available_models)
        
        if [ -z "$models" ]; then
            log_error "No models found in $MODELS_DIR"
            exit 1
        fi
        
        while IFS= read -r model; do
            echo ""
            log_info "Testing model: $model"
            if ! run_smoke_tests "$model" "$quick_mode"; then
                overall_success=false
            fi
        done <<< "$models"
    else
        run_smoke_tests "$model_name" "$quick_mode"
        overall_success=$?
    fi
    
    echo ""
    if [ "$overall_success" == "true" ] || [ $overall_success -eq 0 ]; then
        log_success "Smoke testing completed successfully"
        exit 0
    else
        log_error "Some smoke tests failed"
        exit 1
    fi
}

# Execute main function with all arguments
main "$@"