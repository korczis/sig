#!/bin/bash

# Structure Check - Gate 1 Implementation (ADR-0031)
# Enforces single-responsibility files and prevents app.js reintroduction

set -euo pipefail

echo "🔍 Running Frontend Structure Validation (ADR-0031 Gate 1)"

VIOLATIONS=0

# Check 1: No app.js allowed
if [[ -f "assets/js/app.js" ]]; then
  echo "❌ VIOLATION: app.js detected in assets/js/"
  echo "   Rule: Entry point must be app.ts only (ADR-0031)"
  echo "   Fix: Rename to app.ts and update imports"
  VIOLATIONS=$((VIOLATIONS + 1))
fi

# Check 2: TypeScript files should exist for new frontend code
if [[ ! -f "assets/js/app.ts" ]] && [[ -f "assets/js/app.js" ]]; then
  echo "❌ VIOLATION: Missing app.ts entry point"
  echo "   Rule: TypeScript migration required (ADR-0031)"
  echo "   Fix: Migrate app.js to app.ts"
  VIOLATIONS=$((VIOLATIONS + 1))
fi

# Check 3: Single primary export per file (simplified check)
echo "📁 Checking for multiple exports per file..."

find assets/js -name "*.ts" -o -name "*.tsx" | while read -r file; do
  if [[ -f "$file" ]]; then
    # Count export statements (excluding re-exports)
    EXPORT_COUNT=$(grep -c "^export \(class\|function\|const\|interface\|type\)" "$file" 2>/dev/null || echo 0)
    DEFAULT_EXPORT=$(grep -c "^export default" "$file" 2>/dev/null || echo 0)
    TOTAL_EXPORTS=$((EXPORT_COUNT + DEFAULT_EXPORT))
    
    if [[ $TOTAL_EXPORTS -gt 1 ]]; then
      echo "⚠️  MULTIPLE EXPORTS: $file has $TOTAL_EXPORTS primary exports"
      echo "   Rule: One primary export per file (ADR-0031)"
      echo "   Fix: Split into separate files or use index.ts for grouping"
      # Note: This is a warning, not a hard failure for now
    fi
  fi
done

# Check 4: Filename conventions (TypeScript files)
echo "📝 Checking filename conventions..."

find assets/js -name "*.ts" -o -name "*.tsx" | while read -r file; do
  if [[ -f "$file" ]]; then
    BASENAME=$(basename "$file" | sed 's/\.(ts|tsx)$//')
    
    # Skip special files
    if [[ "$BASENAME" == "app" || "$BASENAME" == "index" ]]; then
      continue
    fi
    
    # Check if file has export matching filename (basic check)
    if ! grep -q "export.*$BASENAME" "$file" 2>/dev/null; then
      echo "⚠️  NAMING: $file may not export symbol matching filename"
      echo "   Rule: Filename should match primary export (ADR-0031)"
      echo "   Note: Manual review recommended"
    fi
  fi
done

# Check 5: No mixed JS/TS patterns in same directory
JS_COUNT=$(find assets/js -maxdepth 1 -name "*.js" | wc -l)
TS_COUNT=$(find assets/js -maxdepth 1 -name "*.ts" -o -name "*.tsx" | wc -l)

if [[ $JS_COUNT -gt 0 ]] && [[ $TS_COUNT -gt 0 ]]; then
  echo "⚠️  MIXED PATTERNS: Both .js and .ts files found in assets/js/"
  echo "   Rule: Prefer consistent TypeScript migration (ADR-0031)"
  echo "   Note: Migration should be systematic, not piecemeal"
fi

# Summary
echo ""
if [[ $VIOLATIONS -eq 0 ]]; then
  echo "✅ PASS: Structure validation successful"
  echo "   Files comply with ADR-0031 frontend conventions"
  exit 0
else
  echo "❌ FAIL: $VIOLATIONS structure violations found"
  echo "   Please fix violations above before merging"
  exit 1
fi