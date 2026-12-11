# Mix Task Tooling Documentation

This document describes the comprehensive mix task tooling available in the Sig project for development, release management, and CI/CD operations.

## Overview

The project includes a rich set of mix tasks organized into several categories:

- **Version Management** - Semantic versioning and release preparation
- **Changelog Generation** - Automated changelog from conventional commits
- **Release Management** - End-to-end release workflow
- **GitLab Integration** - CI/CD and project management
- **Git Flow** - Enhanced git workflow utilities
- **Development Tools** - Environment setup and health checks
- **Documentation** - ADR validation and doc generation
- **Prompts System** - Agent-powered development prompts and composition

## Quick Start

### Basic Release Workflow

```bash
# Check current version and status
mix version.current

# Prepare a patch release
mix release.prepare

# Check if ready for release
mix release.check

# Publish the release
mix release.publish
```

### Development Workflow

```bash
# Setup development environment
mix setup

# Run pre-commit checks
mix precommit

# Run comprehensive quality checks
mix check.all

# Quick development checks
mix check.quick
```

## Version Management

### mix version.current

Display the current project version with detailed breakdown.

```bash
mix version.current
# Output:
# 📦 Current version: 0.1.0
#    Major: 0
#    Minor: 1
#    Patch: 0
```

### mix version.bump [type] [options]

Bump the project version following semantic versioning.

**Types:**

- `major` - Breaking changes (0.1.0 → 1.0.0)
- `minor` - New features (0.1.0 → 0.2.0)
- `patch` - Bug fixes (0.1.0 → 0.1.1)

**Options:**

- `--pre <type>` - Add pre-release (e.g., `alpha`, `beta`, `rc`)
- `--build <meta>` - Add build metadata
- `--commit` - Auto-commit the version change
- `--tag` - Auto-create git tag
- `--dry-run` - Show what would happen without making changes

**Examples:**

```bash
# Bump patch version
mix version.bump patch

# Bump minor with pre-release
mix version.bump minor --pre alpha

# Bump major with commit and tag
mix version.bump major --commit --tag

# Dry run to preview changes
mix version.bump minor --dry-run
```

### mix version.tag [options]

Create a git tag for the current version.

**Options:**

- `--dry-run` - Preview tag creation

### mix version.check

Validate that the current version follows semantic versioning and check project status.

## Changelog Management

### mix changelog.generate [options]

Generate changelog from git commits using conventional commits format.

**Options:**

- `--since <ref>` - Start from specific git reference
- `--until <ref>` - End at specific git reference
- `--format <type>` - Output format (`conventional` or `keep_a_changelog`)
- `--output <file>` - Output file path (default: CHANGELOG.md)
- `--dry-run` - Preview changelog without writing

**Examples:**

```bash
# Generate changelog from last tag to HEAD
mix changelog.generate

# Generate from specific range
mix changelog.generate --since v0.1.0 --until HEAD

# Preview without writing
mix changelog.generate --dry-run
```

### mix changelog.validate [options]

Validate existing changelog format and content.

### mix changelog.publish [options]

Publish changelog (future: integrate with GitLab releases).

### Conventional Commits Support

The changelog generator recognizes these conventional commit types:

- `feat:` → ✨ Features
- `fix:` → 🐛 Bug Fixes
- `docs:` → 📚 Documentation
- `style:` → 💎 Style
- `refactor:` → ♻️ Code Refactoring
- `perf:` → ⚡ Performance Improvements
- `test:` → 🚨 Tests
- `build:` → 👷 Build System
- `ci:` → 💚 Continuous Integration
- `chore:` → 🔧 Chores
- `revert:` → ⏪ Reverts

Breaking changes are detected by `!` suffix or `BREAKING CHANGE:` in body.

## Release Management

### mix release.check

Comprehensive pre-release validation including:

- Version format validation
- Git working directory status
- Changelog existence and format
- Dependency checks
- Quality checks (tests, linting, formatting)

### mix release.prepare [type] [options]

Prepare a new release with full workflow:

1. Run quality checks
2. Generate changelog
3. Bump version
4. Format code
5. Commit changes (if configured)

**Examples:**

```bash
# Prepare patch release
mix release.prepare patch

# Prepare minor with pre-release
mix release.prepare minor --pre beta

# Dry run preparation
mix release.prepare major --dry-run
```

### mix release.publish [options]

Publish the prepared release:

1. Final validation checks
2. Create and push git tags
3. Create GitLab release (if configured)
4. Publish to Hex (if configured)

**Options:**

- `--force` - Skip final validation
- `--dry-run` - Preview publication

## GitLab Integration

### mix gitlab.status

Show GitLab project status and recent activity.

### mix gitlab.create.mr [options]

Create merge request via GitLab API.

**Options:**

- `--source <branch>` - Source branch
- `--target <branch>` - Target branch (default: main)
- `--title <title>` - MR title
- `--description <desc>` - MR description
- `--assignee <user>` - Assignee username
- `--labels <labels>` - Comma-separated labels
- `--draft` - Create as draft MR
- `--dry-run` - Preview MR creation

### mix gitlab.create.issue [options]

Create issue via GitLab API.

**Options:**

- `--title <title>` - Issue title (required)
- `--description <desc>` - Issue description
- `--assignee <user>` - Assignee username
- `--labels <labels>` - Comma-separated labels
- `--dry-run` - Preview issue creation

### mix gitlab.create.release [options]

Create GitLab release for current version.

**Options:**

- `--tag <tag>` - Git tag (defaults to current version)
- `--name <name>` - Release name
- `--description <desc>` - Release description
- `--dry-run` - Preview release creation

## Git Flow Utilities

### mix git.status

Enhanced git status with project context.

### mix git.clean

Clean git working directory and remove untracked files.

### mix git.hooks.install

Install git hooks for automated checks.

### mix git.hooks.uninstall

Remove installed git hooks.

## Development Tools

### mix env.setup

Setup development environment including:

- Environment variable templates
- Configuration validation
- Service dependency checks

### mix health.check

Comprehensive system health check:

- Database connectivity
- External service availability
- Configuration validation
- Performance metrics

### mix dev.setup

Complete development setup workflow.

## Documentation Tools

### mix adr.validate

Validate Architecture Decision Records (ADRs) format and links.

### mix docs.generate

Generate comprehensive project documentation.

## Quality Assurance Aliases

### mix precommit

Standard pre-commit checks:

```bash
mix precommit
# Runs: compile, deps.unlock, format check, credo, test
```

### mix check.all

Comprehensive quality checks:

```bash
mix check.all
# Runs: compile, deps check, format check, credo, sobelow, ADR validation, tests, dialyzer
```

### mix check.quick

Quick development checks:

```bash
mix check.quick
# Runs: compile, format check, credo (warnings/errors only), tests (fail fast)
```

## Configuration

### Version Management Configuration

Add to `mix.exs`:

```elixir
def project do
  [
    version_config: [
      commit_message: "chore: bump version to {{version}}",
      tag_prefix: "v",
      tag_message: "Release {{version}}",
      auto_commit: true,
      auto_tag: false
    ]
  ]
end
```

### Changelog Configuration

```elixir
def project do
  [
    changelog: [
      format: :conventional,  # :conventional | :keep_a_changelog
      sections: [
        feat: "✨ Features",
        fix: "🐛 Bug Fixes",
        # ... other sections
      ],
      unreleased_title: "Unreleased",
      file_name: "CHANGELOG.md"
    ]
  ]
end
```

### GitLab Configuration

Set environment variables:

```bash
export GITLAB_TOKEN="your-gitlab-token"
export GITLAB_PROJECT_ID="your-project-id"
export GITLAB_BASE_URL="https://gitlab.com"  # Optional
```

Or configure in `config/dev.exs`:

```elixir
config :sig, :gitlab,
  token: System.get_env("GITLAB_TOKEN"),
  project_id: System.get_env("GITLAB_PROJECT_ID"),
  base_url: System.get_env("GITLAB_BASE_URL", "https://gitlab.com")
```

## CI/CD Integration

### GitLab CI Example

```yaml
# .gitlab-ci.yml
stages:
  - validate
  - test
  - release

validate:
  stage: validate
  script:
    - mix check.all

release:
  stage: release
  script:
    - mix release.check
    - mix release.publish
  only:
    - tags
```

### GitHub Actions Example

```yaml
# .github/workflows/release.yml
name: Release
on:
  push:
    tags: ["v*"]

jobs:
  release:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v3
      - uses: erlef/setup-beam@v1
        with:
          elixir-version: "1.18.4"
          otp-version: "28"
      - run: mix deps.get
      - run: mix release.check
      - run: mix release.publish
```

## Best Practices

### Semantic Versioning

- Use `patch` for bug fixes and small improvements
- Use `minor` for new features that are backward compatible
- Use `major` for breaking changes
- Use pre-release versions (`alpha`, `beta`, `rc`) for testing

### Conventional Commits

Structure commits as: `type(scope): description`

Examples:

```
feat(auth): add OAuth2 authentication
fix(api): resolve null pointer exception
docs(readme): update installation instructions
chore(deps): bump lodash from 4.17.20 to 4.17.21
```

### Release Workflow

1. Work on features in branches
2. Use conventional commits
3. Run `mix precommit` before committing
4. Create merge requests
5. Use `mix release.prepare` for releases
6. Validate with `mix release.check`
7. Publish with `mix release.publish`

### Development Workflow

1. Run `mix dev.setup` for initial setup
2. Use `mix check.quick` during development
3. Use `mix precommit` before pushing
4. Use `mix check.all` before releases

## Troubleshooting

### Common Issues

**Version bump fails:**

- Ensure git working directory is clean
- Check that version format in `mix.exs` is valid
- Verify git configuration (user.name, user.email)

**Changelog generation empty:**

- Ensure commits follow conventional format
- Check git history exists (`git log`)
- Verify git tags exist for range detection

**GitLab API errors:**

- Verify `GITLAB_TOKEN` is set and valid
- Check `GITLAB_PROJECT_ID` is correct
- Ensure token has required permissions

**Test failures in CI:**

- Check database setup in CI environment
- Verify all dependencies are installed
- Review CI-specific configuration

### Getting Help

Run any task with `--help` for detailed options:

```bash
mix version.bump --help
mix changelog.generate --help
mix gitlab.create.mr --help
```

Check task documentation:

```bash
mix help version.bump
mix help changelog.generate
```

## Contributing

When adding new mix tasks:

1. Place in appropriate category directory under `lib/mix/tasks/`
2. Follow existing naming conventions
3. Include comprehensive `@moduledoc` with examples
4. Add appropriate `@shortdoc` description
5. Support `--dry-run` option where applicable
6. Include configuration examples
7. Add validation and error handling
8. Update this documentation

## Future Enhancements

Planned improvements:

- **Enhanced GitLab Integration**: Full release automation
- **Hex Publishing**: Automated package publishing
- **Multi-repository Support**: Monorepo tooling
- **Advanced Analytics**: Release metrics and insights
- **Custom Workflows**: Configurable release pipelines
- **Integration Testing**: End-to-end workflow validation

## Prompts System

The prompts system provides comprehensive prompt management, composition, and deployment capabilities for agent-powered development workflows.

### mix prompts

List all available prompts organized by category.

```bash
mix prompts
# Shows all prompts by category with descriptions

mix prompts --verbose
# Include system information and detailed metadata
```

### mix prompts.list [category]

List prompts in specific category.

```bash
# List development workflow prompts
mix prompts.list development

# List architecture decision prompts
mix prompts.list architecture

# List agent-specific prompts
mix prompts.list agents
```

**Available Categories:**

- `templates` - Reusable prompt templates with EEx composition
- `development` - Development workflow prompts
- `architecture` - Architectural design and decision prompts
- `documentation` - Documentation creation and maintenance
- `agents` - Agent-specific prompts and roles
- `quality` - Quality assurance and validation prompts
- `cognitive` - Cognitive architecture specific prompts

### mix prompts.search <term>

Search prompts by content or metadata.

```bash
# Search for architecture-related prompts
mix prompts.search architecture

# Search for debugging prompts
mix prompts.search debug

# Verbose search with match details
mix prompts.search feature --verbose
```

### mix prompts.compose <template>

Compose prompt from template with current project context.

```bash
# Compose feature development prompt
mix prompts.compose development/feature_development

# Compose with custom context
mix prompts.compose architecture/adr_creation --context project_context.json

# Save composed prompt to file
mix prompts.compose templates/base --output generated_prompt.md
```

### mix prompts.generate <type>

Generate context-aware prompt for specific development task.

```bash
# Generate debugging prompt with current context
mix prompts.generate debug

# Generate architecture prompt
mix prompts.generate architecture

# Generate with enhanced context
mix prompts.generate feature --verbose
```

### mix prompts.validate

Validate all prompts for consistency and correctness.

```bash
mix prompts.validate
# Validates templates, metadata, cross-references, formatting

mix prompts.validate --verbose
# Detailed validation results with specific issues
```

### mix prompts.create <name>

Create new prompt from template.

```bash
# Create new development prompt
mix prompts.create new_workflow --category development

# Create with specific template
mix prompts.create custom_agent --category agents --template agent_role

# Preview creation without writing files
mix prompts.create test_prompt --dry-run
```

### Prompt Template Features

**EEx Template Engine**: All prompts support Elixir EEx templating with access to:

- Project context (name, version, branch)
- Environment variables and configuration
- ADR compliance information
- Git status and commit history
- Dynamic content generation

**Context Variables Available**:

```elixir
@project_name      # Current project name
@project_version   # Current project version
@current_branch    # Active git branch
@environment       # Mix environment (dev/test/prod)
@timestamp         # Current UTC timestamp
@adr_compliance    # ADR compliance status
```

**Template Composition**: Complex prompts can be composed from multiple template components:

```bash
# Base template with agent role
mix prompts.compose templates/base --template agent_role

# Full context prompt with all integrations
mix prompts.build comprehensive_prompt.md --template full_context
```

### Quality Assurance Integration

**Prompt Linting**:

```bash
# Check prompt formatting and style
mix prompts.lint

# Validate template syntax
mix prompts.test templates/base

# Check cross-reference consistency
mix prompts.validate --links
```

**Agent Integration Testing**:

```bash
# Test prompt with sample context
mix prompts.test development/feature_development --context test_data.json

# Validate agent compatibility
mix prompts.validate --agent-compatibility
```

---

_This tooling follows the project's ADR-0001 (Core System Instructions) and ADR-0002 (Project Instructions & Workflow) for consistency and maintainability._
