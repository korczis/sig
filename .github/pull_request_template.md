## Summary

What changes and why.

## Verification

- [ ] `just verify` (cargo fmt, clippy, tests, the wasm32 proof)
- [ ] `just gates` (every gate that needs no build, with its self-test)
- [ ] `just readme` when Markdown or the data a derived region reads changed (the pre-commit hook
      refuses a stale region; `just readme-check` is the gate)
- [ ] `just site-check` when `site/`, `e2e/` or `scripts/` changed (it runs every script test)
- [ ] Every document the change makes stale is updated in the same change (README, crates,
      e2e, `.ai/repo`)
- [ ] A decision that changes what SIG is or how it works has an ADR under `.ai/repo/adrs/`
