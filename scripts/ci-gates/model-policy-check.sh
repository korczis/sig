#!/bin/bash

# Model Policy Check - Gate 3 Implementation (ADR-0031)
# Validates PR changes against architectural policies using Anthropic

set -euo pipefail

# Parse arguments
PR_TITLE=""
PR_BODY=""
DIFF_FILE=""
ADR_ID=""

while [[ $# -gt 0 ]]; do
  case $1 in
    --title)
      PR_TITLE="$2"
      shift 2
      ;;
    --body) 
      PR_BODY="$2"
      shift 2
      ;;
    --diff)
      DIFF_FILE="$2"
      shift 2
      ;;
    --adr)
      ADR_ID="$2"
      shift 2
      ;;
    *)
      echo "Unknown option $1"
      exit 1
      ;;
  esac
done

# Validate required inputs
if [[ -z "$PR_TITLE" || -z "$PR_BODY" || -z "$DIFF_FILE" ]]; then
  echo "Usage: $0 --title 'PR Title' --body 'PR Body' --diff diff-file.txt [--adr ADR-XXXX]"
  exit 1
fi

if [[ ! -f "$DIFF_FILE" ]]; then
  echo "Error: Diff file $DIFF_FILE not found"
  exit 1
fi

# Check for Decision Note in PR body
if ! echo "$PR_BODY" | grep -q "Decision Note"; then
  echo "⚠️  No Decision Note found in PR. Adding model review requirement."
  echo "Please add Decision Note template to PR description for architectural changes."
  echo "See: docs/decision-note-template.md"
  exit 1
fi

# Generate diff summary for model
DIFF_SUMMARY=$(head -20 "$DIFF_FILE" | while read line; do
  STATUS=$(echo "$line" | cut -f1)
  FILE=$(echo "$line" | cut -f2)
  
  case $STATUS in
    A) echo "  * $FILE: created" ;;
    M) echo "  * $FILE: modified" ;;
    D) echo "  * $FILE: deleted" ;;
    R*) echo "  * $FILE: renamed" ;;
    *) echo "  * $FILE: $STATUS" ;;
  esac
done)

# Build model prompt
SYSTEM_PROMPT="You are the Architecture Policy Judge for the Prismatic repository. Your single job is to enforce our non-negotiable engineering standards. Always reason step-by-step, cite the concrete violations, and reference the governing ADR ID(s). When uncertain, require an ADR update rather than guessing."

USER_PROMPT="Evaluate this change request for compliance with our standards.

**Context**
* Repository: Prismatic
* Governing ADRs: ADR-0031 'Front-end Conventions & Governance (TypeScript + Composition)'; ADR-0002 'Project Instructions & Workflow'
* Change summary: $PR_TITLE
* Diff synopsis: 
$DIFF_SUMMARY
* Rationale: 
$PR_BODY

**Mandatory checks**
1. ADR present and updated if the architecture or conventions change.
2. Entry point must be app.ts (no reintroduction of app.js).
3. One module/class per file; filenames must match primary exported symbol.
4. Composable design: small pure units, no god objects, stable interfaces.
5. No hidden coupling across feature boundaries; dependencies are explicit.

**Deliverables**
* Verdict: ✅ compliant | ❌ non-compliant
* Violations: numbered list with file paths + exact rule broken
* Required actions: concrete, minimal diffs or ADR amendments
* Risk note: what breaks if we accept as-is
* Confidence: % and why

Respond tersely, bullet-first, no fluff."

# Call Anthropic API (requires ANTHROPIC_API_KEY environment variable)
if [[ -z "${ANTHROPIC_API_KEY:-}" ]]; then
  echo "❌ ANTHROPIC_API_KEY environment variable not set"
  echo "Model policy review requires API access to validate changes."
  exit 1
fi

# Prepare API request
API_REQUEST=$(cat <<EOF
{
  "model": "claude-3-5-haiku-20241022",
  "max_tokens": 1000,
  "temperature": 0.1,
  "system": "$SYSTEM_PROMPT",
  "messages": [
    {
      "role": "user", 
      "content": "$USER_PROMPT"
    }
  ]
}
EOF
)

echo "🤖 Running model policy validation..."

# Make API call and parse response
API_RESPONSE=$(curl -s -X POST "https://api.anthropic.com/v1/messages" \
  -H "Content-Type: application/json" \
  -H "x-api-key: $ANTHROPIC_API_KEY" \
  -H "anthropic-version: 2023-06-01" \
  -d "$API_REQUEST")

# Extract model response text
MODEL_OUTPUT=$(echo "$API_RESPONSE" | jq -r '.content[0].text // empty')

if [[ -z "$MODEL_OUTPUT" ]]; then
  echo "❌ Model API call failed or returned empty response"
  echo "API Response: $API_RESPONSE"
  exit 1
fi

echo "📋 Model Policy Review Results:"
echo "$MODEL_OUTPUT"

# Parse verdict from model response
if echo "$MODEL_OUTPUT" | grep -q "✅ compliant"; then
  echo ""
  echo "✅ PASS: Model validation successful"
  exit 0
elif echo "$MODEL_OUTPUT" | grep -q "❌ non-compliant"; then
  echo ""
  echo "❌ FAIL: Model validation found policy violations"
  echo "Please address the violations above before merging."
  exit 1
else
  echo ""
  echo "⚠️  MANUAL REVIEW: Model response unclear - requires human review"
  echo "Architecture team should manually validate this PR."
  exit 2
fi