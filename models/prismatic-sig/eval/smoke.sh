#!/bin/bash
# models/prismatic-sig/eval/smoke.sh - Model-specific smoke tests
# Specialized tests for the Prismatic SIG model capabilities

set -euo pipefail

# Configuration
MODEL_NAME=${1:-"prismatic-sig"}
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODEL_DIR="$(dirname "$SCRIPT_DIR")"
TIMEOUT_SECONDS=30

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

# Test helper function
run_test() {
    local test_name="$1"
    local test_prompt="$2"
    local expected_pattern="$3"
    local timeout="${4:-$TIMEOUT_SECONDS}"
    
    log_info "Running test: $test_name"
    
    local response
    if response=$(timeout "$timeout" ollama run "$MODEL_NAME" "$test_prompt" 2>&1); then
        if [[ "$response" =~ $expected_pattern ]]; then
            log_success "$test_name passed"
            return 0
        else
            log_warning "$test_name failed - Response: $response"
            return 1
        fi
    else
        log_error "$test_name failed with error: $response"
        return 1
    fi
}

# Test Prismatic SIG identity
test_prismatic_identity() {
    run_test "Prismatic Identity" \
        "Are you a Prismatic SIG agent? Answer with just yes or no." \
        "[Yy]es" \
        20
}

# Test Alpine methodology understanding
test_alpine_methodology() {
    run_test "Alpine Methodology" \
        "What is the first principle of Alpine development methodology?" \
        "(alignment|small.*steps|safe.*steps|incremental)" \
        25
}

# Test Elixir expertise
test_elixir_expertise() {
    run_test "Elixir Expertise" \
        "What does 'let it crash' mean in Elixir? Give a brief answer." \
        "(supervisor|process|restart|fault.tolerance)" \
        25
}

# Test Phoenix knowledge
test_phoenix_knowledge() {
    run_test "Phoenix Knowledge" \
        "What's the difference between a LiveView and a regular Phoenix controller?" \
        "(real.time|stateful|websocket|interactive)" \
        25
}

# Test OTP pattern understanding
test_otp_patterns() {
    run_test "OTP Patterns" \
        "When would you use GenServer instead of a simple module?" \
        "(state|concurrent|process|message)" \
        25
}

# Test Broadway knowledge
test_broadway_knowledge() {
    run_test "Broadway Knowledge" \
        "What are the main components of a Broadway pipeline?" \
        "(producer|processor|batcher)" \
        30
}

# Test cognitive architecture awareness
test_cognitive_architecture() {
    run_test "Cognitive Architecture" \
        "How does cognitive load theory apply to API design?" \
        "(complexity|mental.*model|simplicity|burden)" \
        30
}

# Test systematic problem solving
test_systematic_thinking() {
    run_test "Systematic Thinking" \
        "How would you approach debugging a memory leak in an Elixir application? List the first 3 steps." \
        "(monitor|profile|observer|process|memory)" \
        35
}

# Test UX awareness in technical decisions
test_ux_awareness() {
    run_test "UX Awareness" \
        "What UX considerations matter when designing a file upload API?" \
        "(progress|feedback|error|recovery)" \
        30
}

# Test error handling philosophy
test_error_handling() {
    run_test "Error Handling" \
        "Show me the Elixir way to handle a function that might fail." \
        "(\{:ok|\{:error|with.*do)" \
        25
}

# Test documentation awareness
test_documentation_awareness() {
    run_test "Documentation Awareness" \
        "What should be included in @moduledoc for a GenServer?" \
        "(purpose|examples|usage|behavior)" \
        25
}

# Test security consciousness
test_security_awareness() {
    run_test "Security Awareness" \
        "What's the first security concern when building a Phoenix API?" \
        "(authentication|authorization|validation|CSRF)" \
        25
}

# Main execution
main() {
    log_info "Running Prismatic SIG specific smoke tests for: $MODEL_NAME"
    
    # Check if model exists
    if ! ollama list | grep -q "^$MODEL_NAME"; then
        log_error "Model not found: $MODEL_NAME"
        log_info "Build the model first: just models-build $MODEL_NAME"
        exit 1
    fi
    
    local tests_passed=0
    local tests_total=0
    
    # Run all tests
    tests_total=$((tests_total + 1))
    if test_prismatic_identity; then tests_passed=$((tests_passed + 1)); fi
    
    tests_total=$((tests_total + 1))
    if test_alpine_methodology; then tests_passed=$((tests_passed + 1)); fi
    
    tests_total=$((tests_total + 1))
    if test_elixir_expertise; then tests_passed=$((tests_passed + 1)); fi
    
    tests_total=$((tests_total + 1))
    if test_phoenix_knowledge; then tests_passed=$((tests_passed + 1)); fi
    
    tests_total=$((tests_total + 1))
    if test_otp_patterns; then tests_passed=$((tests_passed + 1)); fi
    
    tests_total=$((tests_total + 1))
    if test_broadway_knowledge; then tests_passed=$((tests_passed + 1)); fi
    
    tests_total=$((tests_total + 1))
    if test_cognitive_architecture; then tests_passed=$((tests_passed + 1)); fi
    
    tests_total=$((tests_total + 1))
    if test_systematic_thinking; then tests_passed=$((tests_passed + 1)); fi
    
    tests_total=$((tests_total + 1))
    if test_ux_awareness; then tests_passed=$((tests_passed + 1)); fi
    
    tests_total=$((tests_total + 1))
    if test_error_handling; then tests_passed=$((tests_passed + 1)); fi
    
    tests_total=$((tests_total + 1))
    if test_documentation_awareness; then tests_passed=$((tests_passed + 1)); fi
    
    tests_total=$((tests_total + 1))
    if test_security_awareness; then tests_passed=$((tests_passed + 1)); fi
    
    # Report results
    echo ""
    log_info "Prismatic SIG smoke test results: $tests_passed/$tests_total tests passed"
    
    local pass_percentage=$((tests_passed * 100 / tests_total))
    
    if [ "$tests_passed" -eq "$tests_total" ]; then
        log_success "All Prismatic SIG smoke tests passed! ($pass_percentage%)"
        exit 0
    elif [ "$pass_percentage" -ge 75 ]; then
        log_warning "Most Prismatic SIG smoke tests passed ($pass_percentage%) - minor issues detected"
        exit 0
    else
        log_error "Prismatic SIG smoke tests failed ($pass_percentage%) - significant issues detected"
        exit 1
    fi
}

# Execute main function
main "$@"