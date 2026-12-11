# Models Directory

## Overview

The `models/` directory is the centralized hub for all local model assets, configurations, and management tooling in the Sig project. This system provides comprehensive model lifecycle management from development through deployment.

## 🏗️ Architecture

### Directory Structure

<!-- contents:begin -->
- [_index.md](_index.md) - section index for the documentation site (Zola)
- [lm-studio/](lm-studio/) - LM Studio integration profiles
- [prismatic-sig/](prismatic-sig/) - the primary Sig model configuration
- [qwen2.5/](qwen2.5/) - base model variants
- [scripts/](scripts/) - `build.sh` builds a model, `smoke.sh` runs the smoke tests
<!-- contents:end -->

`.gitignore` keeps model artifacts and caches out of git. `mix docs.sync --check` keeps this list
equal to the directory.

### Model Directory Pattern

Each model follows a consistent structure:

```
<model-name>/
├── Modelfile                   # Ollama model definition
├── config.toml                 # Runtime configuration
├── README.md                   # Model-specific documentation
├── prompts/                    # Prompt template library
│   ├── SYSTEM_CORE.md         # Core system prompts
│   ├── ALPINE_RULES.md        # Development methodology
│   ├── SIG_PERSONA.md         # Model personality/behavior
│   ├── OUTPUT_MODES.md        # Response formatting
│   ├── UI_UX_CANON.md         # User experience guidelines
│   └── ELIXIR_DX.md          # Elixir-specific expertise
├── eval/                       # Evaluation and testing
│   ├── eval-prompts.md        # Evaluation scenarios
│   ├── rubric.md              # Quality assessment criteria
│   ├── smoke.sh               # Quick validation tests
│   └── contract_check.exs     # Behavioral contract validation
└── examples/                   # Usage demonstrations
    ├── run-align.sh           # Alignment examples
    └── broadway-explanation.md # Technical explanations
```

## 🛠️ Development Workflow

### Building Models

```bash
# Using Justfile (recommended)
just models-build prismatic-sig

# Using Mix tasks directly
mix models.build prismatic-sig

# Using shell scripts
./models/scripts/build.sh prismatic-sig
```

### Testing and Validation

```bash
# Smoke tests for rapid validation
just models-smoke prismatic-sig
mix models.smoke prismatic-sig

# Comprehensive evaluation
just models-eval prismatic-sig
mix models.eval prismatic-sig
```

### Model Information

```bash
# List all available models
mix models.list

# Get detailed information about a specific model
mix models.info prismatic-sig
```

## 🚀 Deployment

### Local Development

Models are primarily designed for local development using Ollama:

```bash
# Build and run locally
just models-build prismatic-sig
ollama run prismatic-sig
```

### Environment Deployment

```bash
# Deploy to development environment
just models-deploy prismatic-sig dev

# Deploy to production (requires confirmation)
just models-deploy prismatic-sig prod --confirm
```

## 📊 Model Management Features

### Configuration Management

Each model includes a `config.toml` file with:

- **Runtime Parameters** - Temperature, top-p, top-k settings
- **Stop Tokens** - Custom conversation delimiters  
- **System Prompts** - Behavioral and personality configuration
- **Platform Settings** - Deployment-specific configurations

### Prompt Engineering

Modular prompt system with:

- **Core Prompts** - Foundational system instructions
- **Domain-Specific** - Specialized knowledge areas
- **Behavioral** - Personality and interaction patterns
- **Output Formatting** - Response structure and style

### Quality Assurance

Comprehensive evaluation system:

- **Smoke Tests** - Rapid functionality validation
- **Evaluation Harnesses** - Systematic quality assessment
- **Contract Checking** - Behavioral compliance validation
- **Performance Benchmarks** - Response quality metrics

## 📚 Model Catalog

### Primary Models

- **[prismatic-sig](prismatic-sig/README.md)** - Primary Sig model based on Qwen2.5 Coder 7B
  - Specialized in Elixir/Phoenix development
  - Advanced cognitive reasoning capabilities
  - Multi-agent system expertise

### Base Models

- **[qwen2.5](qwen2.5/README.md)** - Base model variants
  - Original Qwen2.5 configurations
  - Experimental parameter tuning
  - Performance benchmarking

### Platform Integrations

- **[lm-studio](lm-studio/README.md)** - LM Studio deployment profiles
  - Alternative deployment platform
  - GUI-based model management
  - Custom parameter interfaces

## 🔧 Development Tools

### Mix Tasks (Mandatory Dot Notation)

- `mix models.build <target>` - Build model from Modelfile
- `mix models.smoke <target>` - Execute smoke tests
- `mix models.eval <target>` - Run evaluation harness
- `mix models.deploy <target> <environment>` - Deploy to environment
- `mix models.list` - List available models
- `mix models.info <target>` - Display model information

### Shell Scripts

- `scripts/build.sh` - Automated model building with dependency checks
- `scripts/smoke.sh` - Rapid validation testing across multiple models

### Justfile Integration

Unified task runner interface:

- `just models-build <target>` - Build specified model
- `just models-smoke <target>` - Smoke test model
- `just models-eval <target>` - Evaluate model performance
- `just models-deploy <target> <env>` - Deploy model to environment

## 🚨 Requirements and Dependencies

### System Requirements

- **Ollama** - Primary model runtime environment
- **Elixir** - Mix task execution and contract validation
- **Shell** - Bash-compatible shell for automation scripts

### Optional Dependencies

- **LM Studio** - Alternative model runtime
- **Docker** - Containerized deployment options
- **Git LFS** - Large model file management (if needed)

## 🔒 Security and Best Practices

### Model Security

- **Validation** - All models undergo smoke testing before deployment
- **Contract Checking** - Behavioral compliance validation
- **Access Control** - Environment-based deployment controls

### Development Guidelines

- **Documentation** - All models require comprehensive README files
- **Versioning** - Model configurations tracked in version control
- **Testing** - Mandatory evaluation harnesses for quality assurance
- **Standards Compliance** - All tools follow project conventions (dot notation, etc.)

## 🚀 Getting Started

1. **Explore Existing Models**
   ```bash
   mix models.list
   mix models.info prismatic-sig
   ```

2. **Build and Test**
   ```bash
   just models-build prismatic-sig
   just models-smoke prismatic-sig
   ```

3. **Customize and Evaluate**
   - Modify `config.toml` for parameter tuning
   - Update `prompts/` for behavioral customization
   - Run `just models-eval prismatic-sig` for quality assessment

4. **Deploy**
   ```bash
   just models-deploy prismatic-sig dev
   ```

## 📋 Related Documentation

- [ADR-0012: Models Directory Architecture](../docs/adrs/adr-0012-models-directory.md)
- [ADR-0009: Mix Task Architecture](../docs/adrs/adr-0009-mix-task-architecture-dot-notation.md)
- [ADR-0006: Documentation Synchronization](../docs/adrs/adr-0006-documentation-synchronization-and-justfile-integration.md)

---

**Last Updated**: December 19, 2024  
**Maintained By**: Sig Development Team  
**Architecture**: ADR-0012 Models Directory Architecture