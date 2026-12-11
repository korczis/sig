# Git Hooks Configuration

This directory contains Git hooks for the Prismatic Phoenix project that enforce code quality and automate common tasks.

## Available Hooks

### Pre-commit Hook
**File:** [`pre-commit`](pre-commit)

Runs comprehensive code quality checks before allowing commits:

- **Merge conflict detection** - Prevents commits with unresolved conflicts
- **Debug statement detection** - Warns about `IO.inspect`, `IEx.pry`, `dbg()` calls
- **TODO/FIXME validation** - Ensures TODOs reference issue numbers
- **Compilation check** - Verifies code compiles with warnings as errors
- **Format validation** - Ensures code follows Elixir formatting standards
- **Dependency check** - Validates no unused dependencies
- **Credo linting** - Static code analysis (if available)
- **Security scanning** - Sobelow security checks (if available)
- **ADR validation** - Ensures Architecture Decision Record consistency
- **Test execution** - Runs full test suite
- **Documentation check** - Validates docs can be generated
- **Asset compilation** - Ensures frontend assets compile
- **Large file detection** - Warns about files >10MB
- **Sensitive data check** - Scans for potential secrets/passwords

### Post-merge Hook
**File:** [`post-merge`](post-merge)

Automates tasks after successful merge operations:

- **Dependency updates** - Runs `mix deps.get` if `mix.exs`/`mix.lock` changed
- **Database migrations** - Applies new migrations automatically
- **Asset rebuilding** - Recompiles assets if frontend files changed
- **Build cache cleanup** - Clears stale artifacts after dependency changes
- **Documentation updates** - Regenerates docs if code changed
- **Dialyzer PLT updates** - Updates type analysis cache
- **Health checks** - Runs quick compilation and smoke tests

## Installation

### Automatic Installation
Run the installation script to set up all hooks:

```bash
./.githooks/install.sh
```

### Manual Installation
Copy hooks to your local `.git/hooks/` directory:

```bash
cp .githooks/pre-commit .git/hooks/
cp .githooks/post-merge .git/hooks/
chmod +x .git/hooks/pre-commit
chmod +x .git/hooks/post-merge
```

## Usage

### Normal Operation
Hooks run automatically:
- **Pre-commit** runs when you execute `git commit`
- **Post-merge** runs after `git merge` or `git pull`

### Bypassing Hooks
To skip pre-commit checks (not recommended):
```bash
git commit --no-verify
```

### Testing Hooks
Test hooks manually:
```bash
# Test pre-commit hook
./.githooks/pre-commit

# Test post-merge hook
./.githooks/post-merge
```

## Configuration

### Environment Variables
- `SKIP_TESTS=true` - Skip test execution in pre-commit
- `SKIP_SECURITY=true` - Skip security scans
- `SKIP_DOCS=true` - Skip documentation checks

### Customization
Edit hook files directly to modify behavior. Key areas:

- **Check selection** - Comment out unwanted checks
- **Failure handling** - Change `allow_failure` flags
- **Tool availability** - Modify tool detection logic

## Integration with Mix Tasks

The hooks integrate with existing Mix aliases:
- Uses `mix precommit` for core quality checks
- Leverages `mix adr.validate` for ADR consistency
- Utilizes `mix assets.build` for frontend compilation

## Troubleshooting

### Common Issues

**Hook not executing:**
- Ensure hooks are executable: `chmod +x .git/hooks/*`
- Check hook file syntax with `bash -n .githooks/pre-commit`

**Tests failing:**
- Run `mix test` manually to see detailed output
- Use `mix test --failed` to re-run only failed tests

**Format issues:**
- Run `mix format` to auto-fix formatting
- Check `.formatter.exs` configuration

**Dependency issues:**
- Run `mix deps.get` to update dependencies
- Use `mix deps.unlock --unused` to clean unused deps

### Performance Optimization

For large repositories, consider:
- Limiting test execution to changed files only
- Caching compilation artifacts
- Running expensive checks only on CI

## Related Documentation

- [Project Instructions](../docs/root/PROJECT_INSTRUCTIONS.md) - Development workflow
- [ADR-0002](../docs/adrs/adr-0002-project-instructions-and-workflow.md) - Alpine-climbing methodology
- [Mix Tasks](../lib/mix/README.md) - Custom Mix task documentation

---

*These Git hooks enforce the quality standards and workflow defined in the Prismatic project's Architecture Decision Records.*