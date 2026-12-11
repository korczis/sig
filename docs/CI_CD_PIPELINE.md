# CI/CD Pipeline Documentation

How SIG is checked and deployed: the GitHub Actions workflows, the git hooks, the Docker
images, and the deploy target.

## 📋 Table of Contents

- [Overview](#overview)
- [Pipeline Architecture](#pipeline-architecture)
- [Git Hooks](#git-hooks)
- [GitHub Actions](#github-actions)
- [Docker Configuration](#docker-configuration)
- [Environment Management](#environment-management)
- [Security Scanning](#security-scanning)
- [Deployment Strategies](#deployment-strategies)
- [Monitoring and Observability](#monitoring-and-observability)
- [Troubleshooting](#troubleshooting)

## Overview

The origin is the public GitHub repository
[`korczis/sig`](https://github.com/korczis/sig) (`git@github.com:korczis/sig.git`), and the
deploy target is GitHub Pages, [https://korczis.github.io/sig/](https://korczis.github.io/sig/):
a static site with the documentation, the OpenAPI specification and the wasm32 demo
([ADR 0003 of the Majordomus layer](https://github.com/korczis/sig/blob/main/.ai/repo/adrs/0003-sig-moves-to-github-with-a-fresh-history-and-github-pages.md)).
The Phoenix application has no host while Fly.io is dormant: `fly.toml`, the Dockerfiles and
their tests stay in the tree, and no workflow deploys to Fly. The earlier GitLab CI pipeline
is archived with the GitLab project.

## Pipeline Architecture

```mermaid
graph LR
    PR[Pull request / branch push] --> CI[ci.yml]
    Main[Push to main] --> Pages[pages.yml]
    Pages -->|uses| CI
    CI --> Deploy[Deploy GitHub Pages]
    Deploy --> Verify[verify.yml: Playwright against production]
```

| Workflow | When | What |
|----------|------|------|
| [`ci.yml`](https://github.com/korczis/sig/blob/main/.github/workflows/ci.yml) | pull request, push to a branch other than `main`, on demand, and called by `pages.yml` | every gate below; the same jobs judge a merge and a deployment |
| `pages.yml` | push to `main` | runs `ci.yml`, builds the site (`mix docs`, then `sig site build` from a release build of sig-cli, then `sig_core_harness.mjs` on the built module), deploys GitHub Pages |
| `verify.yml` | after a deploy | Playwright checks of the served site |

### Stage Details

Every toolchain comes from its one pin file: `.tool-versions` (Erlang, Elixir, Rust) and
`.node-version` (Node.js), read by `erlef/setup-beam` (`version-file`), `actions/setup-node`
(`node-version-file`) and `rustup`. `mix node.validate` refuses a workflow that sets a node
version of its own, and each job checks the toolchain it got.

| Job | Steps |
|-----|-------|
| `elixir` | Postgres 18 service; `mix deps.get`; `mix compile --warnings-as-errors --force`; `mix format --check-formatted`; `mix deps.unlock --check-unused`; `mix deps.audit`; `mix hex.audit`; `mix credo --strict --only=warning,error`; `mix naming.validate`; `mix validate.dot.notation --strict`; `mix validate`; `mix docs.validate --strict`; `mix adr.validate --strict`; `mix docs.sync --check`; `mix osint.validate_providers --strict`; `mix osint.generate_providers --check`; `mix routes.test_coverage --check-coverage`; `mix node.validate`; `scripts/openapi.sh --check` (`share/api/openapi.json`, which the site publishes, is what `SigWeb.ApiSpec` declares); `mix coveralls.cobertura --warnings-as-errors` (the whole suite through `mix test`, with the coverage threshold of `mix.exs`; `MIX_ENV=test`, `MIX_TEST_PARTITION=_ci`, database `sig_test_ci`), the report uploaded as the `coverage` artifact |
| `rust` | toolchain from `.tool-versions`; `cargo fmt --all -- --check`; `cargo clippy --workspace --all-targets --locked -- -D warnings`; `cargo test --workspace --locked` (the end-to-end tests in `crates/sig-cli/tests/e2e.rs` skip without `majordomus` and an AlgoGlyph install, with the reason printed) |
| `wasm` | node from `.node-version`; the `wasm32-unknown-unknown` target; `./scripts/wasm.sh` (builds `sig-core` as a wasm32 module and proves it in Node) |
| `assets` | node from `.node-version` and the Yarn of `assets/package.json`'s `packageManager`; `yarn install --frozen-lockfile`; `MIX_ENV=prod`: `mix deps.get --only prod`, `mix compile --warnings-as-errors --force`, `mix assets.setup`, `mix assets.deploy` (as the Dockerfiles build the assets) |
| `privacy` | full clone (`fetch-depth: 0`); gitleaks at the version and SHA-256 pinned in the job; `gitleaks git --redact --exit-code 1 --config .gitleaks.toml --log-opts=--all .`: no secret in any commit of the history. `.gitleaks.toml` extends the default rules with an allowlist that names fake placeholders by exact file and exact value (rule `project.no-private-data-public`) |

`mix precommit` runs the staged-file subset of these gates before a commit; it does not run the
tests, so run `mix test` yourself.

## Git Hooks

### Pre-commit Hook

**Location**: [`.githooks/pre-commit`](https://github.com/korczis/sig/blob/main/.githooks/pre-commit)

Comprehensive pre-commit validation including:

- Merge conflict detection
- Debug statement scanning
- TODO/FIXME validation
- Compilation with warnings as errors
- Code formatting validation
- Dependency checks
- Security scanning (Credo, Sobelow)
- ADR validation
- Full test suite execution
- Asset compilation verification

### Post-merge Hook

**Location**: [`.githooks/post-merge`](https://github.com/korczis/sig/blob/main/.githooks/post-merge)

Automated post-merge tasks:

- Dependency updates (if `mix.exs`/`mix.lock` changed)
- Database migrations (if new migrations detected)
- Asset rebuilding (if frontend files changed)
- Build cache cleanup
- Documentation updates
- Dialyzer PLT updates

### Installation

```bash
# Install Git hooks
./.githooks/install.sh

# Verify installation
ls -la .git/hooks/
```

## GitHub Actions

### Configuration

**Main file**: [`.github/workflows/ci.yml`](https://github.com/korczis/sig/blob/main/.github/workflows/ci.yml) (jobs and steps in
[Stage Details](#stage-details)). The workflow needs no secret: the tests run against
the Postgres service with the fixed test credentials of `config/test.exs`, and every LLM and
OSINT request in the tests goes through `Req.Test` stubs.

### Pipeline Triggers

- **Pull requests**: `ci.yml`; a newer push cancels the run it supersedes
- **Branch pushes** (any branch but `main`): `ci.yml`
- **On demand**: `gh workflow run ci.yml --ref <branch>`
- **Main**: `pages.yml`, which calls `ci.yml` and deploys only when it passes

### Gates the GitLab pipeline had that CI does not run

- Dialyzer, Sobelow, the secrets grep, the commit-message lint, the prompts checks and the
  tooling-consistency job were `allow_failure` (several swallowed their own exit code), so they
  never blocked a merge. GitHub secret scanning covers the public repository.
- The Docker image build and push, the Trivy image scan, the Gigalixir staging and production
  deploys, the GitLab release and the Slack notifications: Fly.io and Gigalixir are not deploy
  targets; GitHub Pages is.
- The test partitioning (`--partitions 4`) and the JUnit report: one runner runs the whole
  suite (about 25 s); the Cobertura coverage report is kept as the `coverage` artifact.

## Docker Configuration

### Multi-stage Dockerfile

**Location**: [`Dockerfile`](https://github.com/korczis/sig/blob/main/Dockerfile)

Stages:

1. **deps**: Dependency installation with native build tools
2. **assets**: Frontend asset compilation
3. **builder**: Application compilation and release building
4. **runtime**: Minimal production runtime image
5. **development**: Full development environment
6. **ci**: CI/testing environment

### Build Arguments

```bash
docker build \
  --build-arg ELIXIR_VERSION=1.18.4 \
  --build-arg OTP_VERSION=28.0.2 \
  --build-arg ALPINE_VERSION=3.20 \
  --target runtime \
  -t sig:latest .
```

### Docker Compose

**Location**: [`docker-compose.yml`](https://github.com/korczis/sig/blob/main/docker-compose.yml)

Services:

- **Application**: Phoenix app with hot reloading
- **Database**: PostgreSQL with separate test instance
- **Monitoring**: Prometheus, Grafana, InfluxDB
- **Development Tools**: Redis, MailHog
- **Testing**: Dedicated test runner
- **Load Testing**: K6 with InfluxDB backend

## Environment Management

### Configuration Files

- **Main config**: `config/config.exs`, then the environment's `config/dev.exs`,
  `config/test.exs` or `config/prod.exs`
- **Runtime config**: [`config/runtime.exs`](https://github.com/korczis/sig/blob/main/config/runtime.exs)

### Environment-specific Features

#### Development
- Hot reloading enabled
- Debug information included
- Relaxed security settings
- Development tools available

#### Staging
- Production-like configuration
- Enhanced logging
- Security headers enabled
- Performance monitoring

#### Production
- Maximum security settings
- Optimized performance
- Comprehensive monitoring
- Automated backups

## Security Scanning

### Tools Integrated

#### Sobelow
- **Purpose**: Phoenix-specific security scanner (run locally; not a CI gate)
- **Configuration**: [`.sobelow-conf`](https://github.com/korczis/sig/blob/main/.sobelow-conf)
- **Checks**: XSS, SQL injection, CSRF, etc.

#### Credo
- **Purpose**: Static code analysis (`mix credo --strict --only=warning,error` in CI)
- **Configuration**: [`.credo.exs`](https://github.com/korczis/sig/blob/main/.credo.exs)
- **Checks**: Code quality, complexity, consistency

#### Mix Audit
- **Purpose**: Dependency vulnerability scanning (`mix deps.audit` and `mix hex.audit` in CI)
- **Checks**: Known CVEs in dependencies

### Security Policies

- **Zero tolerance** for high-severity vulnerabilities
- **Automated blocking** of insecure dependencies
- **Regular security updates** via scheduled pipelines
- **Comprehensive audit trails** for compliance

## Database migrations on deploy

Fly.io is dormant (see [Overview](#overview)); this section describes what applies once it
deploys again. The release image carries `priv/repo/migrations` (both Dockerfiles copy `priv/repo` before
`mix release`), and `Sig.Release.migrate/0` runs them from the release:

```bash
fly ssh console -C '/app/bin/sig eval "Sig.Release.migrate"'
```

Fly does not run it on deploy: `release_command` in `fly.toml` is commented out, and enabling
it is the owner's decision because it changes what the next deploy does to the production
database. Enabled, every `fly deploy` first runs `Sig.Release.migrate` in a temporary machine
from the new image, against `DATABASE_URL`, before any machine switches to the new release.
Every pending migration runs `up`, each in its own transaction (Ecto's default). A failing migration aborts
the deploy and the old release keeps serving, but the migrations before it stay applied.
Nothing rolls back by itself (`Sig.Release.rollback/2` is manual). The first enabled deploy
applies every migration production has not run (`:down` in this list):

```bash
fly ssh console -C '/app/bin/sig eval "Application.load(:sig); Ecto.Migrator.with_repo(Sig.Repo, &Ecto.Migrator.migrations/1) |> IO.inspect()"'
```

`test/sig_web/integration/docs_api_build_test.exs` checks that each release image copies the
migrations and that `Sig.Release.migrate/0` migrates the repos the application starts.

## Deployment Strategies

### GitHub Pages

A push to `main` runs `pages.yml`: it calls `ci.yml`, builds the static site and deploys it to
[https://korczis.github.io/sig/](https://korczis.github.io/sig/); `verify.yml` then checks the
served site in a browser. A failed gate means no deploy, and the previous site keeps serving.

### Rollback

Revert the commit on `main`; the next `pages.yml` run deploys the reverted tree.

### The Phoenix application

No host while Fly.io is dormant. `fly.toml` and `meilisearch-fly.toml` keep the configuration
for when the owner pays for Fly again; until then nothing deploys the application.

## Monitoring and Observability

### Metrics Collection

#### Application Metrics
- Request/response times
- Error rates
- Database query performance
- LiveView connection metrics

#### System Metrics
- CPU and memory usage
- Disk I/O and network traffic
- Process counts
- Garbage collection statistics

#### Business Metrics
- User activity
- Feature usage
- Performance KPIs
- Custom domain metrics

### Alerting Rules

#### Critical Alerts
- Application down
- Database connectivity lost
- High error rates (>5%)
- Memory usage >90%

#### Warning Alerts
- Slow response times (>500ms)
- High CPU usage (>80%)
- Disk space low (<20%)
- Failed background jobs

### Dashboards

#### Application Dashboard
- Request metrics
- Error tracking
- Performance trends
- User activity

#### Infrastructure Dashboard
- System resources
- Database performance
- Network metrics
- Container health

## Mix Tasks

### Environment Management

```bash
# Complete environment setup
mix env.setup

# Validate environment
mix env.check

# Reset environment
mix env.reset --confirm

# Show environment info
mix env.info
```

### Health Checks

```bash
# Comprehensive health check
mix health.check

# Database connectivity
mix health.db

# External services
mix health.services

# System resources
mix health.system
```

### Deployment Management

```bash
# Prepare for deployment
mix deploy.prepare

# Check deployment readiness
mix deploy.check

# Rollback deployment
mix deploy.rollback --version v1.2.3

# Deployment status
mix deploy.status
```

### ADR Management

```bash
# Validate ADR references
mix adr.validate

# List all ADRs
mix adr.list

# Show ADR references
mix adr.references
```

## Troubleshooting

### Common Issues

#### Pipeline Failures

**Compilation Errors**
```bash
# Check for warnings treated as errors
mix compile --warnings-as-errors

# Fix formatting issues
mix format
```

**Test Failures**
```bash
# Run specific test file
mix test test/specific_test.exs

# Run failed tests only
mix test --failed

# Run with coverage
mix test --cover
```

**Security Scan Failures**
```bash
# Run Sobelow locally (not a CI gate)
mix sobelow --exit

# Check dependency vulnerabilities
mix deps.audit

# Update vulnerable dependencies
mix deps.update
```

#### Deployment Issues

**Health Check Failures**
```bash
# Check application health
mix health.check

# Verify database connectivity
mix health.db

# Check system resources
mix health.system
```

**Rollback Procedures**
```bash
# Emergency rollback
mix deploy.rollback --version $(git describe --tags --abbrev=0 HEAD^)

# Check rollback status
mix deploy.status
```

### Performance Optimization

#### Build Performance
- Use Docker layer caching
- Optimize dependency compilation
- Parallel test execution
- Asset compilation caching

#### Runtime Performance
- Database connection pooling
- Response caching strategies
- Asset optimization
- Memory management

### Monitoring and Debugging

#### Log Analysis
```bash
# View application logs
docker-compose logs app

# Follow logs in real-time
docker-compose logs -f app

# Filter logs by level
docker-compose logs app | grep ERROR
```

#### Metrics Investigation
- Use Grafana dashboards for visual analysis
- Query Prometheus directly for detailed metrics
- Analyze performance trends over time
- Set up custom alerts for specific conditions

## Best Practices

### Development Workflow

1. **Always run pre-commit checks** before pushing
2. **Use feature branches** for all changes
3. **Write comprehensive tests** for new features
4. **Update documentation** with code changes
5. **Follow semantic commit messages** for automated versioning

### Security Practices

1. **Never commit secrets** to version control
2. **Use environment variables** for configuration
3. **Regularly update dependencies** for security patches
4. **Run security scans** before deployment
5. **Monitor security alerts** continuously

### Deployment Practices

1. **Test thoroughly** in staging environment
2. **Deploy only from `main`** through `pages.yml`, behind `ci.yml`
3. **Monitor health checks** during deployment
4. **Have rollback plan ready** for every deployment
5. **Validate deployment** with automated tests

## Related Documentation

- [Project Instructions](https://github.com/korczis/sig/blob/main/docs/root/PROJECT_INSTRUCTIONS.md) - Development workflow
- [System Instructions](https://github.com/korczis/sig/blob/main/docs/root/SYSTEM_INSTRUCTIONS.md) - Core system guidelines
- [Git Hooks Documentation](https://github.com/korczis/sig/blob/main/.githooks/README.md) - Git hooks setup and usage
- [Docker Documentation](https://github.com/korczis/sig/blob/main/README.md#docker-development) - Container usage guide
- [ADR-0002](../docs/adrs/adr-0002-project-instructions-and-workflow.md) - Alpine-climbing methodology

---

*This CI/CD pipeline implements the quality standards and operational practices defined in the Prismatic project's Architecture Decision Records, ensuring reliable, secure, and efficient software delivery.*