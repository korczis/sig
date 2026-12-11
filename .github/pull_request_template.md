# Pull Request Template

## Overview
Brief description of the change and its purpose.

## ADR Compliance
- **ADR ID**: (Required for architectural changes, e.g., ADR-0031)
- **ADR Link**: `[ADR-XXXX Title](docs/adrs/adr-XXXX-title.md)` (replace with the real link)
- **Impact Assessment**: [ ] No architectural impact | [ ] Minor | [ ] Major

## Frontend Composability Checklist
*(Required for `assets/` changes per ADR-0031)*

- [ ] **Single Responsibility**: Each file has one primary purpose
- [ ] **Named Exports**: Filename matches primary exported symbol  
- [ ] **No Hidden Dependencies**: All imports/dependencies explicit
- [ ] **Pure Functions**: Stateless logic where applicable
- [ ] **Interface Stability**: Breaking changes include migration path

## Migration Delta
*(Required when touching legacy multi-purpose files)*

**Files Split**: 
- `old-file.js` → `NewModule.ts` + `AnotherModule.ts`

**API Changes**:
- [ ] Backwards compatible
- [ ] Breaking changes documented with migration guide

**Dependencies Updated**:
- List any new/removed dependencies

## Testing
- [ ] **Existing tests pass**: `mix test`
- [ ] **New tests added**: For new functionality
- [ ] **Regression tests**: For bug fixes (ADR-0028 compliance)
- [ ] **Frontend tests**: TypeScript compilation + manual verification

## Documentation
- [ ] **README updated**: If user-facing changes
- [ ] **PLAN.md updated**: If scope/priority changes  
- [ ] **Changelog entry**: For notable changes

## Verification Steps
1. Description of how to test the change
2. Expected behavior after change
3. Any setup required for testing

## Risk Assessment
**Low | Medium | High**

- **Blast radius**: What breaks if this fails?
- **Rollback plan**: How to revert if needed?
- **Dependencies**: What else must change?

---

## Decision Note (For Model Review)
*Complete this section for architectural changes requiring model validation*

**Change Summary**: One-paragraph description

**Files Touched**:
- `path/to/file.ext`: [created|modified|deleted] - reason

**Rationale**: Why this approach vs. alternatives

**ADR-0031 Compliance**:
- [ ] Entry point remains `app.ts` (no `app.js` reintroduction)
- [ ] One module/class per file maintained
- [ ] Composable design patterns followed
- [ ] No hidden coupling introduced
- [ ] Architecture changes documented in ADR

---

*Reminder: This PR will be blocked if CI gates fail or model validation flags non-compliance.*